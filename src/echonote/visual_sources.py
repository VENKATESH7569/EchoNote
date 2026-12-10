"""Resolve explicitly configured educational references without sending meeting text off-device.

ECHONOTE_VISUAL_MANIFEST points to a JSON object keyed by topic. Each entry
selects screenshot (path, source, caption), commons (public_query, caption),
or local_illustration (prompt, caption). Relative screenshot paths resolve
beside the manifest. The local image API uses the standard SD WebUI endpoint.
"""
import base64
import hashlib
import json
import os
import re
import subprocess
import time
from tempfile import TemporaryDirectory
from html import unescape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin, urlparse

import requests
from PySide6.QtCore import QBuffer, QByteArray, QIODevice, Qt
from PySide6.QtGui import QImageReader


def _image(raw, path, *, generated=False):
    if not 0 < len(raw) <= 12_000_000:
        raise ValueError("Image exceeds the 12 MB limit")
    buf = QBuffer()
    buf.setData(QByteArray(raw))
    buf.open(QIODevice.OpenModeFlag.ReadOnly)
    reader = QImageReader(buf)
    size = reader.size()
    if (min(size.width(), size.height()) < 160 or
            size.width() * size.height() > 16_000_000 or
            bytes(reader.format()).lower() not in (b"png", b"jpeg", b"jpg", b"webp")):
        raise ValueError("Unsupported image dimensions or format")
    image = reader.read()
    if image.isNull():
        raise ValueError("Empty image")
    sample = image.scaled(48, 48, Qt.AspectRatioMode.IgnoreAspectRatio, Qt.TransformationMode.SmoothTransformation)
    colors = {sample.pixel(x,y) for x in range(48) for y in range(48)}
    if len(colors) == 1:
        raise ValueError("Blank image")
    if generated:
        # Diffusion can return a valid PNG containing only high-frequency noise.
        # Compare contrast at two scales before accepting it as an illustration.
        from statistics import pstdev
        def contrast(size):
            thumb = image.scaled(size, size, Qt.AspectRatioMode.IgnoreAspectRatio,
                                 Qt.TransformationMode.SmoothTransformation)
            pixels = [thumb.pixel(x, y) for x in range(size) for y in range(size)]
            return sum(pstdev((p >> shift) & 255 for p in pixels) for shift in (0, 8, 16)) / 3
        fine = contrast(128)
        if fine > 60 and contrast(8) < fine * 0.23:
            raise ValueError("Generated illustration contains unstructured noise")
    if not image.save(str(path), "PNG"):
        raise ValueError("Could not decode the educational image")


def _body(response, maximum):
    with response:
        response.raise_for_status()
        body = bytearray()
        for chunk in response.iter_content(65536):
            body.extend(chunk)
            if len(body) > maximum:
                raise ValueError("Image provider exceeded the response limit")
        return bytes(body)


def _native_illustration(prompt, path, check_cancel):
    """Use the optional local CPU model installed by the illustration setup script."""
    from .models import default_data_root
    root = default_data_root() / "models" / "illustration"
    model = root / "sd_turbo_q4_0.gguf"
    if not model.is_file():
        return False
    exe = next(root.rglob("sd-cli.exe"), None)
    if exe is None:
        return False
    with TemporaryDirectory(dir=path.parent) as working:
        output = Path(working) / "illustration.png"
        cmd = [str(exe), "-m", str(model), "-p", prompt, "--steps", "4", "--prediction", "eps",
               "--cfg-scale", "1", "--sampling-method", "euler_a", "--scheduler", "discrete",
               "-W", "512", "-H", "512", "--seed", "42", "-t", "4", "-o", str(output)]
        proc = subprocess.Popen(cmd, cwd=exe.parent, stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        try:
            deadline = time.monotonic() + 150
            while proc.poll() is None:
                if check_cancel:
                    check_cancel()
                if time.monotonic() > deadline:
                    raise ValueError("Local illustration exceeded the time budget")
                time.sleep(0.2)
            if proc.returncode or not output.is_file():
                raise ValueError("Local illustration model failed")
            _image(output.read_bytes(), path, generated=True)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
    return True


# Public documentation pages and figure identifiers. Only these fixed paths leave the device.
def _product_figures():
    from .query_study import _catalog
    return {entry["title"]: entry["figure"] for entry in _catalog() if "figure" in entry}


class _FigureParser(HTMLParser):
    def __init__(self, filename):
        super().__init__()
        self.filename = filename
        self.src = None

    def handle_starttag(self, tag, attrs):
        src = dict(attrs).get("src") or ""
        if tag == "img" and urlparse(src).path.rsplit("/", 1)[-1] == self.filename:
            self.src = src


def _product_figure(entry, path):
    page = "https://learn.microsoft.com/en-us/power-query/" + entry["slug"]
    html = _body(requests.get(page, stream=True, timeout=(3, 6), allow_redirects=False), 1_000_000)
    parser = _FigureParser(entry["filename"])
    parser.feed(html.decode("utf8"))
    if not parser.src:
        raise ValueError("Figure is unavailable on the documentation page")
    url = urljoin(page, parser.src)
    if not url.startswith("https://learn.microsoft.com/en-us/power-query/media/"):
        raise ValueError("Unexpected documentation image location")
    _image(_body(requests.get(url, stream=True, timeout=(3, 6), allow_redirects=False), 12_000_000), path)
    return f"{entry['caption']} Source: Microsoft Learn. {page}"


def _retrieve(entry, base, path, check_cancel=None):
    kind = entry["kind"]
    caption = entry["caption"].strip()
    if not caption:
        raise ValueError("A teaching caption is required")
    if kind == "product_figure":
        return _product_figure(entry, path)
    if kind == "screenshot":
        file = base / entry["path"]
        if file.stat().st_size > 12_000_000:
            raise ValueError("Screenshot exceeds image size limit")
        _image(file.read_bytes(), path)
        return caption + " — Screenshot: " + entry["source"]
    if kind == "documentation":
        link = urlparse(entry["image_url"])
        if link.scheme != "https" or link.netloc not in {"learn.microsoft.com", "docs.python.org", "upload.wikimedia.org"}:
            raise ValueError("Documentation screenshot must use an approved public documentation host")
        data = _body(requests.get(link.geturl(), stream=True, timeout=(3, 8), allow_redirects=False), 12_000_000)
        _image(data, path)
        return f"{caption} — {entry['source']}. {entry['license']}. {entry['image_url']}"
    if kind == "local_illustration":
        if _native_illustration(entry["prompt"], path, check_cancel):
            return caption + " — Local SD-Turbo illustration. Powered by Stability AI."
        # Numeric loopback, no environment proxies, redirects or remote fallback.
        with requests.Session() as client:
            client.trust_env = False
            raw = _body(client.post("http://127.0.0.1:7860/sdapi/v1/txt2img", json={
                "prompt": entry["prompt"], "negative_prompt": "watermark, fake screenshot, illegible labels",
                "batch_size": 1, "n_iter": 1, "width": 768, "height": 512,
                "steps": int(max(1, min(35, entry.get("steps", 12)))),
            }, stream=True, allow_redirects=False, timeout=(2, 45)), 16_500_000)
        encoded = json.loads(raw)["images"][0]
        _image(base64.b64decode(encoded, validate=True), path, generated=True)
        return caption + " — Locally generated illustration"
    if kind != "commons":
        raise ValueError("Unknown visual source")
    headers = {"User-Agent": "EchoNote/1.0.3 (https://github.com/VENKATESH7569/EchoNote)"}
    raw = _body(requests.get("https://commons.wikimedia.org/w/api.php", params={
        "action": "query", "format": "json", "generator": "search",
        "gsrsearch": entry["public_query"], "gsrnamespace": 6, "gsrlimit": 4,
        "prop": "imageinfo", "iiprop": "url|extmetadata", "iiurlwidth": 960,
    }, headers=headers, timeout=(3, 8), stream=True, allow_redirects=False), 200_000)
    pages = json.loads(raw).get("query", {}).get("pages", {})
    for page in sorted(pages.values(), key=lambda p: p.get("index", 999)):
        keywords = set(re.findall(r"[^\W_]+", entry["public_query"].casefold()))
        keywords -= {"a", "the", "of", "and", "diagram", "illustration", "photo", "image"}
        title_words = set(re.findall(r"[^\W_]+", page.get("title", "").casefold()))
        if keywords and len(keywords & title_words) * 2 < len(keywords):
            continue
        info = next(iter(page.get("imageinfo") or []), {})
        meta = info.get("extmetadata", {})
        license_name = meta.get("LicenseShortName", {}).get("value", "")
        if not (license_name in ("CC0", "Public domain") or re.fullmatch(r"CC BY(?:-SA)? [1-4]\.0", license_name)):
            continue
        url = info.get("thumburl", "")
        if urlparse(url).netloc != "upload.wikimedia.org" or urlparse(url).scheme != "https":
            continue
        try:
            data = _body(requests.get(url, headers=headers, timeout=(3, 8), stream=True,
                                      allow_redirects=False), 12_000_000)
            _image(data, path)
        except (ValueError, requests.RequestException):
            continue
        artist = unescape(re.sub("<[^>]+>", "", meta.get("Artist", {}).get("value", ""))).strip()
        return f"{caption} — {page['title']}, {artist}, {license_name}. {info['descriptionurl']}"
    raise ValueError("No matching reusable Commons image")


def configured_visuals(topics, directory, progress, config=None, public_terms=""):
    product_figures = _product_figures()
    config = config or os.environ.get("ECHONOTE_VISUAL_MANIFEST")
    if not config and not public_terms and not any(t.illustration_brief or t.topic in product_figures for t in topics):
        return {}
    manifest = Path(config) if config else None
    entries = {}
    if manifest:
        try:
            entries = json.loads(manifest.read_text(encoding="utf8"))
            if not isinstance(entries, dict):
                raise ValueError("Expected a mapping of topics to visual references")
        except (OSError, ValueError):
            if progress:
                progress("Visual reference file could not be read. Using available local diagrams.")
            entries = {}
    terms = sorted({t.strip() for t in public_terms.split(",") if 2 <= len(t.strip()) <= 100}, key=len, reverse=True)
    used = set()
    local_available = True
    result = {}
    attempts = 0
    reference_deadline = time.monotonic() + 150
    cancel = getattr(progress, "check_cancel", None)

    def check_reference_budget():
        if cancel:
            cancel()
        if time.monotonic() >= reference_deadline:
            raise ValueError("Meeting illustration time budget reached")

    for index, topic in enumerate(topics):
        entry = entries.get(topic.topic)
        if not isinstance(entry, dict) or not entry.get("kind"):
            term = next((t for t in terms if t not in used and re.search(r"(?<!\w)" + re.escape(t) + r"(?!\w)", topic.topic, re.I)), None)
            if term:
                used.add(term)
                entry = {"kind": "commons", "public_query": term, "caption": topic.simple_meaning}
            elif topic.topic in product_figures:
                entry = dict(kind="product_figure", **product_figures[topic.topic])
            elif local_available and topic.illustration_brief.strip():
                entry = {"kind": "local_illustration", "prompt": topic.illustration_brief, "caption": topic.simple_meaning}
            else:
                continue

        if progress:
            progress(f"Preparing illustration for {topic.topic}")
        try:
            key = json.dumps(entry, sort_keys=True)
            if entry["kind"] == "local_illustration":
                key += ":eps-four-step-v3"
            if entry["kind"] == "screenshot":
                key += str((manifest.parent / entry["path"]).stat().st_mtime_ns)
            stem = hashlib.sha256(key.encode()).hexdigest()[:24]
            path = directory / f"reference_{stem}.png"
            meta = path.with_suffix(".json")
            if meta.exists() and path.is_file():
                caption = json.loads(meta.read_text(encoding="utf8"))
            else:
                if attempts >= 8:
                    raise ValueError("Visual request limit reached")
                check_reference_budget()
                attempts += 1
                caption = _retrieve(entry, manifest.parent if manifest else directory, path, check_reference_budget)
                meta.write_text(json.dumps(caption), encoding="utf8")
            result[index] = (path, "diagrams/" + path.name, caption)
        except (requests.RequestException, OSError, ValueError, KeyError, IndexError) as exc:
            if entry["kind"] == "local_illustration" and isinstance(exc, requests.ConnectionError):
                local_available = False
            if progress:
                reason = str(exc) if isinstance(exc, ValueError) else type(exc).__name__
                progress(f"Reference unavailable for {topic.topic} ({reason}); using local diagram if applicable")
    return result
