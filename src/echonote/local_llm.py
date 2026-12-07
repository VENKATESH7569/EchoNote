from __future__ import annotations

import atexit
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

import requests


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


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
            flags = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0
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
                "-ngl",
                "99",
            ]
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
    ) -> str | None:
        try:
            port = self._ensure_started(server_exe, model_path)
            resp = requests.post(
                f"http://127.0.0.1:{port}/v1/chat/completions",
                json={
                    "model": Path(model_path).stem,
                    "temperature": 0.25,
                    "max_tokens": 1600,
                    "chat_template_kwargs": {"enable_thinking": False},
                    "response_format": {"type": "json_object", "schema": sys_prompt.schema}
                    if hasattr(sys_prompt, "schema") else {"type": "json_object"},
                    "messages": [
                        {"role": "system", "content": sys_prompt},
                        {"role": "user", "content": user_prompt},
                    ],
                },
                timeout=360,
            )
            if not resp.ok:
                return None
            choices = resp.json().get("choices") or []
            return choices[0]["message"]["content"] if choices else None
        except Exception:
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
