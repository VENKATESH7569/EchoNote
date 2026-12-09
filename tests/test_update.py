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
    import tempfile
    monkeypatch.setattr(tempfile,"tempdir",str(tmp_path))
    response = Mock()
    response.iter_content.return_value = [b"damaged installer"]
    from contextlib import nullcontext
    monkeypatch.setattr("echonote.updater.requests.get",lambda *a,**kw:nullcontext(response))
    signals=Mock()
    WindowsUpdater.download(signals,("v1.0.3",51,"unused","0"*64))
    signals.downloaded.emit.assert_not_called()
    signals.failed.emit.assert_called_once()
    assert not list(Path(tmp_path).iterdir())
