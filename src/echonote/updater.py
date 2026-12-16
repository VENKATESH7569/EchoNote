"""Update installed Windows copies from the release that supplied the package."""
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path
from threading import Thread

import requests
from PySide6.QtCore import QObject, QSettings, QTimer, Signal
from PySide6.QtWidgets import QMessageBox

from . import __version__
from .diagnostics import failure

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

    def __init__(self, window):
        super().__init__(window)
        self.window = window
        clear_update_cache()
        self.settings = QSettings("EchoNote", "Updates")
        try:
            self.build = int((Path(sys.executable).parent / "installed-build.txt").read_text().strip())
        except (OSError, ValueError):
            self.build = 0  # Setup did not confirm completion. Offer a verified repair.
        self.manual = False
        self.active = False
        self.button = window.models_page.update_button
        self.button.show()
        self.button.clicked.connect(lambda: self.start_check(True))
        self.found.connect(self.offer)
        self.downloaded.connect(self.install)
        self.failed.connect(self.show_failure)
        self.timer = QTimer(self)
        self.timer.setSingleShot(True)
        self.timer.timeout.connect(self.start_check)
        self.timer.start(2500)

    def start_check(self, manual=False):
        if self.active:
            return
        self.active = True
        self.manual = manual
        self.button.setEnabled(False)
        self.timer.stop()
        Thread(target=self.check, daemon=True).start()

    def schedule_check(self):
        self.active = False
        self.button.setEnabled(True)
        self.timer.start(6 * 60 * 60 * 1000)

    def show_failure(self, error):
        QMessageBox.warning(self.window, "Update interrupted", error + "\nRetry in Settings > Check for updates.")
        self.schedule_check()

    def check(self):
        try:
            response = requests.get(f"https://api.github.com/repos/{REPOSITORY}/releases/latest", timeout=15)
            response.raise_for_status()
            update = available_update(response.json(), 0)
            if not update:
                raise ValueError("The latest release has no verified Windows installer.")
            self.found.emit(update)
        except (OSError, KeyError, ValueError, requests.RequestException) as error:
            failure('update.check', error)
            if self.manual:
                self.failed.emit(str(error))
            else:
                self.found.emit(None)

    def busy(self):
        ctrl = self.window.ctrl
        return ctrl.status.value not in {"idle", "standby"} or ctrl._generation_count > 0

    def offer(self, update):
        if not update:
            self.schedule_check()
            return
        tag, build, _, _ = update
        installed = f"build {self.build}" if self.build else "installation incomplete"
        details = f"EchoNote for Windows\nInstalled: v{__version__} ({installed})\nAvailable: {tag} (build {build})"
        ignored = self.settings.value("ignoredBuild", 0, type=int)
        if build < self.build or (not self.manual and (build == self.build or build == ignored)):
            if self.manual:
                QMessageBox.information(self.window, "App details", details)
            self.schedule_check()
            return
        if self.busy():
            if self.manual:
                QMessageBox.information(self.window, "App details", details + "\nFinish recording or generating notes before installing.")
                self.schedule_check()
            else:
                QTimer.singleShot(30000, lambda: self.offer(update))
            return
        box = QMessageBox(self.window)
        box.setWindowTitle("EchoNote update")
        box.setText(details)
        box.setInformativeText("Repair this installation?" if build == self.build else "Install the update and restart EchoNote?")
        box.setStandardButtons(QMessageBox.StandardButton.Yes | QMessageBox.StandardButton.No | QMessageBox.StandardButton.Ignore)
        box.setDefaultButton(QMessageBox.StandardButton.No)
        box.setEscapeButton(QMessageBox.StandardButton.No)
        answer = box.exec()
        if answer == QMessageBox.StandardButton.Yes:
            self.settings.remove("ignoredBuild")
            Thread(target=self.download, args=(update,), daemon=True).start()
            return
        if answer == QMessageBox.StandardButton.Ignore:
            self.settings.setValue("ignoredBuild", build)
        else:
            QMessageBox.information(self.window, "App details", details + "\nYou can install from Settings at any time.")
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
            failure('update.download', error)
            if target:
                target.unlink(missing_ok=True)
            self.failed.emit(str(error))

    def install(self, path):
        if self.busy():
            QTimer.singleShot(30000,lambda: self.install(path))
            return
        try:
            subprocess.Popen([path,"/SILENT","/NORESTART","/ECHONOTEUPDATE=1",
                              f"/DIR={Path(sys.executable).parent}", f"/ECHONOTEPID={os.getpid()}"],cwd=os.path.dirname(path))
        except OSError as error:
            failure('update.install', error)
            clear_update_cache()
            self.failed.emit(str(error))
            return
        self.window.quit_app()
