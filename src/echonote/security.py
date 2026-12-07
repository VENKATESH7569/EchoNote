from __future__ import annotations

import base64
import ctypes
import ctypes.wintypes as wintypes
import ipaddress
import os
import re
import sys
import tarfile
import zipfile
from pathlib import Path
from urllib.parse import urlparse

_DPAPI_PREFIX = "dpapi:v1:"
_OBF_PREFIX = "sec:v1:"

TRUSTED_DOWNLOAD_HOSTS = {
    "github.com",
    "githubusercontent.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "raw.githubusercontent.com",
    "huggingface.co",
    "hf.co",
    "cdn-lfs.huggingface.co",
    "cdn-lfs-us-1.huggingface.co",
    "cas-bridge.xethub.hf.co",
    "integrate.api.nvidia.com",
    "api.nvidia.com",
    "api.groq.com",
    "generativelanguage.googleapis.com",
    "en.wikipedia.org",
    "upload.wikimedia.org",
}

_SECRET_RE = re.compile(
    r"(Bearer\s+[A-Za-z0-9._\-]{8,}|nvapi-[A-Za-z0-9_\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|AIza[A-Za-z0-9_\-]{12,}|sk-[A-Za-z0-9_\-]{12,})",
    re.IGNORECASE,
)


def redact_sensitive_text(text: str) -> str:
    """Redacts API keys and bearer tokens before showing messages in UI or logs."""
    if not text:
        return ""
    return _SECRET_RE.sub("[REDACTED_SECRET]", text)


def sanitize_filename_component(name: str, fallback: str = "Meeting_Notes") -> str:
    """Strips path separators, traversal tokens, and control characters from names."""
    cleaned = re.sub(r"[\x00-\x1f<>:\"/\\|?*]+", "", name or "").strip()
    cleaned = cleaned.replace("..", "")
    cleaned = re.sub(r"\s+", " ", cleaned).strip(". ")
    return cleaned[:80] if cleaned else fallback


def _is_loopback_host(host: str) -> bool:
    h = (host or "").strip().lower().strip("[]")
    return h in {"localhost", "127.0.0.1", "::1"}


def validate_https_download_url(url: str) -> str:
    """Allows only HTTPS URLs pointing to EchoNote's trusted model/API hosts."""
    raw = (url or "").strip()
    parsed = urlparse(raw)
    if parsed.scheme.lower() != "https":
        raise ValueError(f"Blocked insecure non-HTTPS URL scheme: {parsed.scheme or 'none'}")
    host = (parsed.hostname or "").lower()
    if not host or (
        host not in TRUSTED_DOWNLOAD_HOSTS
        and not any(host.endswith("." + d) for d in TRUSTED_DOWNLOAD_HOSTS)
    ):
        raise ValueError(f"Blocked untrusted download host: {host or 'unknown'}")
    return raw


def validate_public_media_url(url: str) -> str:
    """Validates remote YouTube/video URLs against SSRF, file://, and LAN probing."""
    raw = (url or "").strip()
    if any(ch in raw for ch in ("\n", "\r", "\x00")):
        raise ValueError("Media URL contains illegal control characters.")
    parsed = urlparse(raw)
    if parsed.scheme.lower() != "https":
        raise ValueError("Only secure https:// video URLs are allowed.")
    host = (parsed.hostname or "").strip().lower().strip("[]")
    if not host or _is_loopback_host(host) or host.endswith((".local", ".internal")):
        raise ValueError(f"Blocked local/internal host in media URL: {host or 'unknown'}")
    try:
        ip = ipaddress.ip_address(host)
        if (
            ip.is_private
            or ip.is_loopback
            or ip.is_link_local
            or ip.is_multicast
            or ip.is_reserved
            or ip.is_unspecified
        ):
            raise ValueError(f"Blocked non-public IP address in media URL: {host}")
    except ValueError as exc:
        if "Blocked non-public IP" in str(exc):
            raise
        # Regular public domain name (not an IP literal)
    return raw


def validate_ollama_base_url(url: str) -> str:
    """Allows http:// strictly for loopback localhost; requires https:// for remote hosts."""
    raw = (url or "").strip().rstrip("/")
    if not raw:
        return "http://localhost:11434"
    parsed = urlparse(raw)
    scheme = parsed.scheme.lower()
    host = (parsed.hostname or "").lower()
    if scheme == "https":
        return raw
    if scheme == "http" and _is_loopback_host(host):
        return raw
    raise ValueError(
        "Remote Ollama servers must use https:// (http:// is allowed only for localhost)."
    )


def safe_extract_tar(archive_path: Path, dest_dir: Path) -> None:
    """Extracts tar/tar.bz2 safely while blocking symlinks and path traversal."""
    root = dest_dir.resolve()
    root.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive_path, "r:*") as tf:
        for member in tf.getmembers():
            if member.issym() or member.islnk() or member.ischr() or member.isblk() or member.isfifo():
                continue
            target = (root / member.name).resolve()
            if target != root and not target.is_relative_to(root):
                raise ValueError(f"Blocked unsafe tar entry path: {member.name}")
            if member.isdir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            if member.isfile():
                target.parent.mkdir(parents=True, exist_ok=True)
                src = tf.extractfile(member)
                if src is not None:
                    with src, target.open("wb") as dst:
                        while True:
                            chunk = src.read(65536)
                            if not chunk:
                                break
                            dst.write(chunk)


def safe_extract_zip(archive_path: Path, dest_dir: Path) -> None:
    """Extracts zip archives safely while blocking Zip-Slip and symlinks."""
    root = dest_dir.resolve()
    root.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive_path, "r") as zf:
        for info in zf.infolist():
            # Skip Unix symlinks (mode 0120000)
            if (info.external_attr >> 16) & 0o170000 == 0o120000:
                continue
            target = (root / info.filename).resolve()
            if target != root and not target.is_relative_to(root):
                raise ValueError(f"Blocked unsafe zip entry path: {info.filename}")
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info, "r") as src, target.open("wb") as dst:
                while True:
                    chunk = src.read(65536)
                    if not chunk:
                        break
                    dst.write(chunk)


class _DATA_BLOB(ctypes.Structure):
    _fields_ = [
        ("cbData", wintypes.DWORD),
        ("pbData", ctypes.POINTER(ctypes.c_byte)),
    ]


def _win_dpapi_protect(raw: bytes) -> bytes | None:
    if sys.platform != "win32":
        return None
    try:
        crypt32 = ctypes.windll.crypt32
        kernel32 = ctypes.windll.kernel32
        in_buf = (ctypes.c_byte * len(raw)).from_buffer_copy(raw)
        in_blob = _DATA_BLOB(len(raw), in_buf)
        out_blob = _DATA_BLOB()
        # CRYPTPROTECT_UI_FORBIDDEN = 0x1
        if not crypt32.CryptProtectData(
            ctypes.byref(in_blob), None, None, None, None, 0x1, ctypes.byref(out_blob)
        ):
            return None
        try:
            return ctypes.string_at(out_blob.pbData, out_blob.cbData)
        finally:
            kernel32.LocalFree(out_blob.pbData)
    except Exception:
        return None


def _win_dpapi_unprotect(cipher: bytes) -> bytes | None:
    if sys.platform != "win32":
        return None
    try:
        crypt32 = ctypes.windll.crypt32
        kernel32 = ctypes.windll.kernel32
        in_buf = (ctypes.c_byte * len(cipher)).from_buffer_copy(cipher)
        in_blob = _DATA_BLOB(len(cipher), in_buf)
        out_blob = _DATA_BLOB()
        if not crypt32.CryptUnprotectData(
            ctypes.byref(in_blob), None, None, None, None, 0x1, ctypes.byref(out_blob)
        ):
            return None
        try:
            return ctypes.string_at(out_blob.pbData, out_blob.cbData)
        finally:
            kernel32.LocalFree(out_blob.pbData)
    except Exception:
        return None


def protect_secret(plaintext: str) -> str:
    """Encrypts sensitive API keys at rest using Windows DPAPI (per-user crypto)."""
    val = (plaintext or "").strip()
    if not val:
        return ""
    if val.startswith((_DPAPI_PREFIX, _OBF_PREFIX)):
        return val
    raw = val.encode("utf-8")
    protected = _win_dpapi_protect(raw)
    if protected is not None:
        return _DPAPI_PREFIX + base64.b64encode(protected).decode("ascii")
    # Non-Windows fallback obfuscation if run outside Win32
    key = (os.environ.get("USERNAME") or os.environ.get("USER") or "echonote").encode("utf-8")
    masked = bytes(b ^ key[i % len(key)] for i, b in enumerate(raw))
    return _OBF_PREFIX + base64.b64encode(masked).decode("ascii")


def unprotect_secret(token: str) -> str:
    """Decrypts DPAPI-protected API keys (and migrates legacy plaintext transparently)."""
    val = (token or "").strip()
    if not val:
        return ""
    if val.startswith(_DPAPI_PREFIX):
        try:
            cipher = base64.b64decode(val[len(_DPAPI_PREFIX):])
            raw = _win_dpapi_unprotect(cipher)
            return raw.decode("utf-8") if raw is not None else ""
        except Exception:
            return ""
    if val.startswith(_OBF_PREFIX):
        try:
            masked = base64.b64decode(val[len(_OBF_PREFIX):])
            key = (os.environ.get("USERNAME") or os.environ.get("USER") or "echonote").encode("utf-8")
            raw = bytes(b ^ key[i % len(key)] for i, b in enumerate(masked))
            return raw.decode("utf-8")
        except Exception:
            return ""
    # Legacy plaintext string
    return val
