from __future__ import annotations

import sys
from pathlib import Path

from PySide6.QtGui import QIcon
from PySide6.QtNetwork import QLocalServer, QLocalSocket
from PySide6.QtWidgets import QApplication

_IPC_KEY = "echonote_python_single_instance_v1"


def _find_app_icon() -> QIcon | None:
    candidates = [
        Path(__file__).resolve().parents[2] / "windows" / "runner" / "resources" / "app_icon.ico",
        Path(getattr(sys, "_MEIPASS", "")) / "app_icon.ico",
    ]
    for c in candidates:
        if c.exists():
            return QIcon(str(c))
    return None


def main() -> int:
    if sys.platform == "win32":
        import ctypes
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("EchoNote.Desktop")
    app = QApplication(sys.argv)
    app.setApplicationName("EchoNote")
    app.setQuitOnLastWindowClosed(False)

    probe = QLocalSocket()
    probe.connectToServer(_IPC_KEY)
    if probe.waitForConnected(250):
        probe.write(b"SHOW")
        probe.flush()
        probe.waitForBytesWritten(250)
        probe.disconnectFromServer()
        return 0

    QLocalServer.removeServer(_IPC_KEY)
    server = QLocalServer()
    server.listen(_IPC_KEY)

    from .diagnostics import start
    start(app)
    from .controller import EchoNoteController
    from .ui.main_window import EchoNoteMainWindow

    icon = _find_app_icon()
    if icon is not None:
        app.setWindowIcon(icon)
    ctrl = EchoNoteController()
    win = EchoNoteMainWindow(ctrl, icon=icon)

    def _on_new_instance() -> None:
        sock = server.nextPendingConnection()
        if sock:
            sock.waitForReadyRead(200)
            sock.close()
        win.restore_from_tray()

    server.newConnection.connect(_on_new_instance)
    win.show()
    if (sys.platform == "win32" and getattr(sys, "frozen", False)
            and any(Path(sys.executable).parent.glob("unins*.dat"))):
        from .updater import WindowsUpdater
        from .runtime_files import prune_runtime
        prune_runtime(Path(sys.executable).parent)
        win.updater = WindowsUpdater(win)
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
