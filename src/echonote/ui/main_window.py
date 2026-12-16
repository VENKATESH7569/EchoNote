from __future__ import annotations

from PySide6.QtCore import Qt
from PySide6.QtGui import QAction, QColor, QIcon
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon, QMessageBox
from qfluentwidgets import (
    FluentIcon as FIF,
    FluentWindow,
    NavigationItemPosition,
    Theme,
    setTheme,
    setThemeColor,
)

from ..controller import EchoNoteController
from ..models import ListenerStatus, MeetingRecord
from .library_page import LibraryPage
from .listener_page import ListenerPage
from .models_page import ModelsPage
from .speaker_widgets import ManageSpeakersDialog


class EchoNoteMainWindow(FluentWindow):
    def __init__(self, ctrl: EchoNoteController, icon: QIcon | None = None) -> None:
        super().__init__()
        self.ctrl = ctrl
        self._force_quit = False

        setTheme(Theme.DARK)
        setThemeColor(QColor("#6366F1"))

        self.setWindowTitle("EchoNote v1.0.3 — AI Meeting & Video Note Assistant")
        self.resize(1200, 790)
        self.setMinimumSize(920, 620)
        if icon is not None and not icon.isNull():
            self.setWindowIcon(icon)

        self.listener_page = ListenerPage(ctrl, self.hide_to_tray, self)
        self.library_page = LibraryPage(ctrl, self)
        self.models_page = ModelsPage(ctrl, self)

        self.addSubInterface(self.listener_page, FIF.MICROPHONE, "Listener")
        self.addSubInterface(self.library_page, FIF.LIBRARY, "Meetings")
        self.addSubInterface(
            self.models_page,
            FIF.SETTING,
            "AI & Models",
            position=NavigationItemPosition.BOTTOM,
        )

        self.listener_page.open_models_requested.connect(
            lambda: self.switchTo(self.models_page)
        )

        self._setup_tray(icon)
        ctrl.state_changed.connect(self._update_tray_menu)
        ctrl.meeting_saved.connect(self._on_meeting_saved)
        ctrl.speakers_review_requested.connect(self._open_manage_speakers_modal)
        from PySide6.QtCore import QTimer
        QTimer.singleShot(0, ctrl.initialize)

    def _on_meeting_saved(self, record: MeetingRecord) -> None:
        if self.ctrl.status != ListenerStatus.IDLE:
            return
        tab = "explanation" if self.ctrl._open_explanation_id == record.id else None
        self.switchTo(self.library_page)
        self.library_page.select_meeting_by_id(record.id, tab=tab)

    def _open_manage_speakers_modal(self, record: MeetingRecord) -> None:
        if self.ctrl.status != ListenerStatus.IDLE:
            return
        dlg = ManageSpeakersDialog(
            record=record,
            on_apply_cb=lambda m: self.ctrl.apply_speaker_updates_async(record, m),
            parent=self,
        )
        dlg.exec()

    def _setup_tray(self, icon: QIcon | None) -> None:
        self.tray = QSystemTrayIcon(self)
        tray_icon = (
            icon
            if (icon and not icon.isNull())
            else self.style().standardIcon(self.style().StandardPixmap.SP_MediaVolume)
        )
        self.tray.setIcon(tray_icon)
        self.tray.setToolTip("EchoNote — AI Meeting Assistant")

        self.tray_menu = QMenu(self)
        self.act_open = QAction("Open EchoNote", self)
        self.act_toggle = QAction("Start Listening", self)
        self.act_pause = QAction("Pause Listening", self)
        self.act_exit = QAction("Exit EchoNote", self)

        self.act_open.triggered.connect(self.restore_from_tray)
        self.act_toggle.triggered.connect(self._tray_start_stop)
        self.act_pause.triggered.connect(self.ctrl.toggle_pause)
        self.act_exit.triggered.connect(self.quit_app)

        self.tray_menu.addAction(self.act_open)
        self.tray_menu.addAction(self.act_toggle)
        self.tray_menu.addAction(self.act_pause)
        self.tray_menu.addSeparator()
        self.tray_menu.addAction(self.act_exit)

        self.tray.setContextMenu(self.tray_menu)
        self.tray.activated.connect(self._on_tray_activated)
        self.tray.show()
        self._update_tray_menu()

    def _on_tray_activated(self, reason: QSystemTrayIcon.ActivationReason) -> None:
        if reason in (
            QSystemTrayIcon.ActivationReason.Trigger,
            QSystemTrayIcon.ActivationReason.DoubleClick,
        ):
            self.restore_from_tray()

    def _tray_start_stop(self) -> None:
        if self.ctrl.status in (
            ListenerStatus.LISTENING,
            ListenerStatus.PAUSED,
            ListenerStatus.STANDBY,
        ):
            self.ctrl.stop_and_save_async()
        else:
            self.ctrl.start_listening(standby=self.ctrl.settings.auto_detect_meetings)

    def _update_tray_menu(self) -> None:
        st = self.ctrl.status
        active = st in (
            ListenerStatus.LISTENING,
            ListenerStatus.PAUSED,
            ListenerStatus.STANDBY,
        )
        self.act_toggle.setText("Stop & Save Meeting" if active else "Start Listening")
        self.act_pause.setVisible(active)
        self.act_pause.setText(
            "Resume Listening" if st == ListenerStatus.PAUSED else "Pause Listening"
        )
        self.tray.setToolTip(
            "EchoNote — Paused"
            if st == ListenerStatus.PAUSED
            else "EchoNote — Listening & Diarizing"
            if active
            else "EchoNote — Idle in tray"
        )

    def hide_to_tray(self) -> None:
        self.hide()
        self.tray.showMessage(
            "EchoNote is still running",
            "Click the tray icon (or re-run EchoNote) to unhide the window.",
            QSystemTrayIcon.MessageIcon.Information,
            2500,
        )

    def restore_from_tray(self) -> None:
        self.showNormal()
        self.setWindowState(
            (self.windowState() & ~Qt.WindowState.WindowMinimized)
            | Qt.WindowState.WindowActive
        )
        self.raise_()
        self.activateWindow()

    def _saving(self):
        if self.ctrl._generation_count or self.ctrl.status == ListenerStatus.PROCESSING:
            self.restore_from_tray()
            QMessageBox.information(self, "EchoNote is saving",
                "Wait for saving to finish or cancel document generation before quitting.")
            return True
        return False

    def quit_app(self) -> None:
        if self._force_quit or self._saving():
            return
        self._force_quit = True
        self.ctrl.shutdown()
        self.tray.hide()
        QApplication.quit()

    def closeEvent(self, event) -> None:  # noqa: N802
        if self.ctrl.settings.hide_to_tray_on_close and not self._force_quit:
            event.ignore()
            self.hide_to_tray()
            return
        if not self._force_quit:
            if self._saving():
                event.ignore()
                return
            self._force_quit = True
            self.ctrl.shutdown()
            self.tray.hide()
            QApplication.quit()
        super().closeEvent(event)
