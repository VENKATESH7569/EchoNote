"""Local, bounded diagnostics. Never serialize prompts, exceptions or user paths."""
import logging
from logging.handlers import RotatingFileHandler
from pathlib import Path
import sys
import threading
import time
import traceback

log = logging.getLogger("echonote.diagnostics")
log.propagate = False
log.addHandler(logging.NullHandler())


def directory():
    from .models import default_data_root
    return default_data_root() / "logs"


def configure(folder):
    try:
        folder.mkdir(parents=True, exist_ok=True)
        handler = RotatingFileHandler(folder / "backend.log", maxBytes=1048576,
                                      backupCount=3, encoding="utf-8")
        handler.setFormatter(logging.Formatter("%(asctime)s pid=%(process)d thread=%(thread)d %(message)s"))
        log.addHandler(handler)
        log.setLevel(logging.INFO)
        return handler
    except OSError:
        return None


def _frames(stack):
    return " > ".join(f"{Path(f.f_code.co_filename).name}:{n}:{f.f_code.co_name}"
                      for f, n in stack)


def failure(stage, exc, tb=None):
    # Exception messages and Pydantic input values can contain entire transcripts.
    try:
        status = getattr(getattr(exc, "response", None), "status_code", None)
        log.error("failed stage=%s type=%s errno=%s http=%s trace=%s", stage,
                  type(exc).__name__, getattr(exc, "errno", None), status,
                  _frames(traceback.walk_tb(tb or exc.__traceback__)))
    except Exception:
        pass


def start(app):
    from PySide6.QtCore import QTimer
    if not configure(directory()):
        return
    build = Path(sys.executable).parent / "installed-build.txt"
    try:
        version = int(build.read_text().strip())
    except (OSError, ValueError):
        version = 0
    log.info("startup build=%d", version)
    old_hook, old_thread = sys.excepthook, threading.excepthook

    def uncaught(kind, value, tb):
        failure("uncaught", value, tb)
        old_hook(kind, value, tb)

    def worker(args):
        failure("worker", args.exc_value, args.exc_traceback)
        old_thread(args)

    sys.excepthook, threading.excepthook = uncaught, worker
    main = threading.get_ident()
    stopped = threading.Event()
    last = time.monotonic()

    def pulse():
        nonlocal last
        last = time.monotonic()

    def monitor():
        warned = False
        while not stopped.wait(5):
            delay = time.monotonic() - last
            if delay > 15 and not warned:
                frame = sys._current_frames().get(main)
                if frame:
                    log.warning("ui.stalled seconds=%d trace=%s", delay, _frames(traceback.walk_stack(frame)))
                warned = True
            elif delay < 5 and warned:
                log.info("ui.resumed")
                warned = False

    timer = QTimer(app)
    timer.timeout.connect(pulse)
    timer.start(1000)
    app.aboutToQuit.connect(stopped.set)
    threading.Thread(target=monitor, daemon=True).start()
