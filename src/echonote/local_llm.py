from __future__ import annotations

from concurrent.futures import CancelledError
import atexit
import json
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

import requests
from .diagnostics import failure


class IncompleteStructuredResponse(RuntimeError):
    """Local model stopped before completing the requested JSON object."""


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class _StreamedObject:
    """Find the root object's end once, even when an escape spans two tokens."""
    def __init__(self):
        self.depth = 0
        self.quoted = False
        self.escaped = False
        self.chunks = []

    def feed(self, chunk):
        if not self.depth:
            start = chunk.find("{")
            if start < 0:
                return None
            chunk = chunk[start:]
        for index, char in enumerate(chunk):
            if self.escaped:
                self.escaped = False
            elif self.quoted and char == "\\":
                self.escaped = True
            elif char == '"':
                self.quoted = not self.quoted
            elif not self.quoted:
                if char == "{":
                    self.depth += 1
                elif char == "}":
                    self.depth -= 1
                    if self.depth == 0:
                        self.chunks.append(chunk[:index + 1])
                        return "".join(self.chunks)
        self.chunks.append(chunk)
        return None


class LocalLlamaServer:
    """Manages an offline llama.cpp server for NVIDIA Nemotron / Qwen GGUF models."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._proc: subprocess.Popen | None = None
        self._port: int = 0
        self._model_path: str = ""
        atexit.register(self.stop)

    def _ensure_started(self, server_exe: str, model_path: str) -> int:
        with self._lock:
            if (
                self._proc is not None
                and self._proc.poll() is None
                and self._model_path == model_path
            ):
                return self._port

            self._stop_locked()
            port = _free_port()
            flags = (subprocess.CREATE_NO_WINDOW | subprocess.BELOW_NORMAL_PRIORITY_CLASS) if sys.platform == "win32" else 0
            cmd = [
                server_exe,
                "-m",
                model_path,
                "--host",
                "127.0.0.1",
                "--port",
                str(port),
                "-c",
                "8192",
                "--threads", str(min(4, max(1, (os.cpu_count() or 4) // 2))),
                "--batch-size", "256",
                "--parallel",
                "1",
                "-ngl",
                "99",
            ]
            if "nemotron-3.5-bolt" in Path(model_path).name.lower():
                cmd.extend(["--reasoning-budget", "0"])
            self._proc = subprocess.Popen(
                cmd,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=flags,
            )
            self._port = port
            self._model_path = model_path

            deadline = time.time() + 45.0
            while time.time() < deadline:
                if self._proc.poll() is not None:
                    self._stop_locked()
                    raise RuntimeError("Local GGUF inference server exited unexpectedly.")
                try:
                    r = requests.get(f"http://127.0.0.1:{port}/health", timeout=1.5)
                    if r.ok:
                        return port
                except Exception:
                    pass
                time.sleep(0.4)
            self._stop_locked()
            raise TimeoutError("Timed out starting local GGUF inference server.")

    def complete(
        self,
        server_exe: str,
        model_path: str,
        sys_prompt: str,
        user_prompt: str,
        *, check_cancel=None,
    ) -> str | None:
        try:
            if check_cancel:
                check_cancel()
            port = self._ensure_started(server_exe, model_path)
            schema = getattr(sys_prompt, "schema", {})
            response_tokens = {"SourceIndex": 220, "Review": 384, "RevisionVerdict": 32,
                               "FactVerdict": 48, "OutlineAudit": 512,
                               "ClassroomBatch": 3072, "SectionGuide": 3072, "Lesson": 3072}
            with requests.post(
                f"http://127.0.0.1:{port}/v1/chat/completions",
                json={
                    "model": Path(model_path).stem,
                    "temperature": 0.0 if schema.get("title") in {"ChapterCoverage", "SubjectMatch"} else 0.25,
                    "max_tokens": min(getattr(sys_prompt, "token_limit", 3072),
                                      response_tokens.get(schema.get("title"), 1600)),
                    "stream": True,
                    "chat_template_kwargs": {"enable_thinking": False},
                    "response_format": {"type": "json_schema", "json_schema": {"name": schema.get("title", "response"), "strict": True, "schema": schema}}
                    if hasattr(sys_prompt, "schema") else {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": sys_prompt},
                        {"role": "user", "content": user_prompt},
                    ],
                },
                stream=True,
                timeout=(10, 360),
            ) as resp:
                resp.raise_for_status()
                parts = []
                structured = _StreamedObject() if schema else None
                for line in resp.iter_lines(chunk_size=512):
                    if check_cancel:
                        check_cancel()
                    if not line.startswith(b"data:"):
                        continue
                    payload = line[5:].strip()
                    if payload == b"[DONE]":
                        break
                    for choice in json.loads(payload).get("choices", []):
                        delta = choice.get("delta", {}).get("content") or ""
                        if structured is not None:
                            result = structured.feed(delta)
                            if result is not None:
                                return result
                        else:
                            parts.append(delta)
                        reason = choice.get("finish_reason")
                        if structured is not None and reason == "length":
                            raise IncompleteStructuredResponse("model reached its output token limit")
                        if reason == "stop":
                            if structured is not None:
                                raise IncompleteStructuredResponse("model stopped before closing the JSON object")
                            return "".join(parts) or None
                if structured is not None:
                    raise IncompleteStructuredResponse("stream ended before the JSON object was complete")
                return None
        except (CancelledError, TimeoutError):
            raise
        except IncompleteStructuredResponse as exc:
            failure("model.truncated", exc)
            raise
        except Exception as exc:
            failure("model.request", exc)
            return None

    def _stop_locked(self) -> None:
        if self._proc is not None:
            try:
                self._proc.terminate()
                self._proc.wait(timeout=3)
            except Exception:
                try:
                    self._proc.kill()
                except Exception:
                    pass
            self._proc = None
            self._port = 0
            self._model_path = ""

    def stop(self) -> None:
        with self._lock:
            self._stop_locked()
