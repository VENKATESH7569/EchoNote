from pathlib import Path
from unittest.mock import Mock

from echonote.updater import REPOSITORY, WindowsUpdater, available_update


def test_same_version_replacement_uses_build_number_and_expected_asset():
    name = "EchoNote-v1.0.3-Windows-x64.exe"
    url = f"https://github.com/{REPOSITORY}/releases/download/v1.0.3/{name}"
    asset = dict(name=name, browser_download_url=url, digest="sha256:"+"a"*64)
    release = dict(tag_name="v1.0.3", body="<!-- echonote-build:51 -->", assets=[asset])
    assert available_update(release,50) == ("v1.0.3",51,url,"a"*64)
    assert available_update(release,51) is None
    assert available_update(release,52) is None
    asset["browser_download_url"] = "https://example.org/installer.exe"
    assert available_update(release,50) is None


def test_corrupt_installer_never_reaches_install(monkeypatch,tmp_path):
    monkeypatch.setattr("echonote.updater.update_cache", lambda: tmp_path)
    response = Mock()
    response.iter_content.return_value = [b"damaged installer"]
    from contextlib import nullcontext
    monkeypatch.setattr("echonote.updater.requests.get",lambda *a,**kw:nullcontext(response))
    signals=Mock()
    WindowsUpdater.download(signals,("v1.0.3",51,"unused","0"*64))
    signals.downloaded.emit.assert_not_called()
    signals.failed.emit.assert_called_once()
    assert not list(Path(tmp_path).iterdir())


def test_repeated_download_and_cleanup(monkeypatch, tmp_path):
    import hashlib
    from contextlib import nullcontext
    from echonote.updater import clear_update_cache

    monkeypatch.setattr("echonote.updater.update_cache", lambda: tmp_path)
    response = Mock()
    response.iter_content.return_value = [b"installer"]
    monkeypatch.setattr("echonote.updater.requests.get", lambda *a, **kw: nullcontext(response))
    update = ("v1.0.3", 51, "unused", hashlib.sha256(b"installer").hexdigest())
    for _ in range(2):
        WindowsUpdater.download(Mock(), update)
    assert [file.name for file in tmp_path.iterdir()] == ["installer.exe"]
    notes = tmp_path / "notes.txt"
    notes.write_text("keep")
    clear_update_cache()
    assert list(tmp_path.iterdir()) == [notes]


def test_runtime_upgrade_preserves_modified_and_untracked_files(tmp_path):
    from echonote.runtime_files import prune_runtime, write_manifest

    runtime = tmp_path / "_internal"
    runtime.mkdir()
    stale = runtime / "obsolete.dll"
    modified = runtime / "customized.ini"
    keep = runtime / "current.dll"
    for file in (stale, modified, keep):
        file.write_bytes(b"original")
    write_manifest(runtime)
    prune_runtime(tmp_path)
    stale.unlink()
    modified.unlink()
    write_manifest(runtime)
    stale.write_bytes(b"original")
    modified.write_bytes(b"local changes")
    notes = runtime / "meeting.md"
    notes.write_text("meeting")
    prune_runtime(tmp_path)
    prune_runtime(tmp_path)
    assert not stale.exists()
    assert modified.read_bytes() == b"local changes"
    assert keep.exists() and notes.exists()

def test_ignore_is_per_build_and_settings_can_retry(monkeypatch):
    from echonote import updater
    from PySide6.QtWidgets import QMessageBox

    buttons = QMessageBox.StandardButton
    dialog = Mock()
    dialog.StandardButton = buttons
    monkeypatch.setattr(updater, "QMessageBox", dialog)
    thread = Mock()
    monkeypatch.setattr(updater, "Thread", thread)
    state = {}
    controller = Mock(build=7400, manual=False)
    controller.busy.return_value = False
    controller.settings.value.side_effect = lambda name, default, **kw: state.get(name, default)
    controller.settings.setValue.side_effect = state.__setitem__
    controller.settings.remove.side_effect = lambda name: state.pop(name, None)
    update = ("v1.0.3", 7500, "unused", "digest")
    dialog.return_value.exec.return_value = buttons.Ignore
    WindowsUpdater.offer(controller, update)
    WindowsUpdater.offer(controller, update)
    assert state == {"ignoredBuild": 7500}
    assert dialog.call_count == 1
    dialog.return_value.exec.return_value = buttons.No
    WindowsUpdater.offer(controller, ("v1.0.3", 7600, "unused", "digest"))
    assert "build 7600" in dialog.information.call_args.args[-1]
    controller.manual = True
    dialog.return_value.exec.return_value = buttons.Yes
    WindowsUpdater.offer(controller, update)
    thread.return_value.start.assert_called_once()
    assert not state
    controller.build = 7500
    WindowsUpdater.offer(controller, update)
    assert "Repair" in dialog.return_value.setInformativeText.call_args.args[0]
