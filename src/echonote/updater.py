"""Update installed Windows copies from the release that supplied the package."""
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path
from threading import Thread

import requests
from PySide6.QtCore import QObject, QTimer, Signal
from PySide6.QtWidgets import QMessageBox

REPOSITORY = "VENKATESH7569/EchoNote"


def update_cache():
    return Path(os.environ["LOCALAPPDATA"]) / "EchoNotePy" / "updates"


def clear_update_cache():
    cache = update_cache()
    if cache.is_dir() and cache.resolve() == cache:
        for name in ("installer.exe", "installer.part"):
            try:
                (cache / name).unlink(missing_ok=True)
            except OSError:
                pass  # Setup may still be exiting when it relaunches EchoNote.


def available_update(release, installed):
    match = re.search(r"<!-- echonote-build:(\d+) -->", release.get("body") or "")
    tag = release.get("tag_name", "")
    if not match or int(match[1]) <= installed or not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        return None
    name = f"EchoNote-{tag}-Windows-x64.exe"
    url = f"https://github.com/{REPOSITORY}/releases/download/{tag}/{name}"
    for asset in release.get("assets", []):
        digest = asset.get("digest") or ""
        if asset["name"] == name and asset.get("browser_download_url") == url and re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
            return tag, int(match[1]), url, digest[7:]
    return None


class WindowsUpdater(QObject):
    found = Signal(object)
    downloaded = Signal(str)
    failed = Signal(str)
    check_later = Signal()

    def __init__(self, window):
        super().__init__(window)
        self.window = window
        clear_update_cache()
        self.found.connect(self.offer)
        self.downloaded.connect(self.install)
        self.failed.connect(self.show_failure)
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(lambda: Thread(target=self.check, daemon=True).start())
        self.check_later.connect(self.schedule_check)
        self.timer.start(2500)

    def schedule_check(self):
        self.timer.start(6 * 60 * 60 * 1000)

    def show_failure(self, error):
        QMessageBox.warning(self.window, "Update interrupted", error)
        self.schedule_check()

    def check(self):
        clear_update_cache()
        try:
            build = int((Path(sys._MEIPASS) / "update-build.txt").read_text().strip())
            response = requests.get(f"https://api.github.com/repos/{REPOSITORY}/releases/latest", timeout=10)
            response.raise_for_status()
            update = available_update(response.json(), build)
            if update:
                self.found.emit(update)
                return
        except (OSError, KeyError, ValueError, requests.RequestException):
            pass
        self.check_later.emit()

    def busy(self):
        ctrl = self.window.ctrl
        return ctrl.status.value not in {"idle", "standby"} or ctrl._generation_count > 0

    def offer(self, update):
        if self.busy():
            QTimer.singleShot(30000, lambda: self.offer(update))
        elif QMessageBox.question(self.window, "EchoNote update", f"Install {update[0]} (build {update[1]}) and restart EchoNote?") == QMessageBox.StandardButton.Yes:
            Thread(target=self.download,args=(update,),daemon=True).start()
        else:
            self.schedule_check()

    def download(self, update):
        target = None
        try:
            digest = hashlib.sha256()
            cache = update_cache()
            cache.mkdir(parents=True, exist_ok=True)
            if cache.resolve() != cache:
                raise OSError("Update cache is redirected")
            target = cache / "installer.part"
            target.unlink(missing_ok=True)
            with target.open("xb") as output:
                with requests.get(update[2],stream=True,timeout=(10,60)) as response:
                    response.raise_for_status()
                    for block in response.iter_content(262144):
                        output.write(block)
                        digest.update(block)
            if digest.hexdigest() != update[3]:
                raise ValueError("The downloaded installer failed its integrity check.")
            installer = target.with_name("installer.exe")
            target.replace(installer)
            self.downloaded.emit(str(installer))
        except (OSError, ValueError, requests.RequestException) as error:
            if target:
                target.unlink(missing_ok=True)
            self.failed.emit(str(error))

    def install(self, path):
        if self.busy():
            QTimer.singleShot(30000,lambda: self.install(path))
            return
        try:
            subprocess.Popen([path,"/SILENT","/NORESTART","/ECHONOTEUPDATE=1",
                              f"/DIR={Path(sys.executable).parent}"],cwd=os.path.dirname(path))
        except OSError as error:
            clear_update_cache()
            self.failed.emit(str(error))
            return
        self.window.quit_app()
