"""Track files shipped in the Windows installer's PyInstaller runtime."""
import hashlib
import json
import sys
import tempfile
from pathlib import Path


MANIFEST = "echonote-runtime.json"


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def write_manifest(runtime):
    files = {
        path.relative_to(runtime).as_posix(): digest(path)
        for path in runtime.rglob("*") if path.is_file() and path != runtime / MANIFEST
    }
    (runtime / MANIFEST).write_text(json.dumps(files), encoding="utf-8")


def prune_runtime(install):
    runtime = install / "_internal"
    current = runtime / MANIFEST
    previous = install / MANIFEST
    if not current.is_file() or runtime.resolve() != runtime:
        return
    try:
        snapshot = current.read_bytes()
        if previous.exists():
            old = previous.read_bytes()
            if old == snapshot:
                return
            shipped = json.loads(snapshot)
            for name, checksum in json.loads(old).items():
                path = runtime / name
                if (name in shipped or ":" in name or ".." in Path(name).parts
                        or not path.is_relative_to(runtime) or path.resolve() != path
                        or not path.is_file() or digest(path) != checksum):
                    continue
                path.unlink()
                parent = path.parent
                while parent != runtime:
                    try:
                        parent.rmdir()
                    except OSError:
                        break
                    parent = parent.parent
        with tempfile.NamedTemporaryFile(dir=install, delete=False) as stream:
            pending = Path(stream.name)
            stream.write(snapshot)
        try:
            pending.replace(previous)
        finally:
            pending.unlink(missing_ok=True)
    except (OSError, ValueError, AttributeError):
        # A locked library can be retried on the next launch.
        return


if __name__ == "__main__":
    write_manifest(Path(sys.argv[1]))
