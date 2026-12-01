"""Update check, code-update install and the run.py bootstrap that picks it."""

import hashlib
import http.server
import importlib.util
import json
import sys
import threading
import zipfile
from pathlib import Path

import pytest

from src.backend import update_manager as um
from src.version import RUNTIME, __version__

ROOT = Path(__file__).resolve().parents[2]


def _load_run_py():
    spec = importlib.util.spec_from_file_location("trans_run_bootstrap", ROOT / "run.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _bump(v, by=1):
    parts = [int(p) for p in v.split(".")]
    parts[-1] += by
    return ".".join(map(str, parts))


def _code_zip(path, version, runtime=RUNTIME, main_body="def main():\n    return 0\n"):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("src/__init__.py", "")
        z.writestr("src/main.py", main_body)
        z.writestr("src/version.py", f'__version__ = "{version}"\nRUNTIME = {runtime}\n')
        z.writestr("manifest.json", json.dumps({"version": version, "runtime": runtime}))
    return path


@pytest.fixture
def server(tmp_path):
    """A local stand-in for the GitHub API and asset downloads."""
    handler = lambda *a, **k: http.server.SimpleHTTPRequestHandler(*a, directory=str(tmp_path), **k)  # noqa: E731
    httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    httpd.RequestHandlerClass.log_message = lambda *a: None
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    yield tmp_path, f"http://127.0.0.1:{httpd.server_address[1]}"
    httpd.shutdown()


def _release(dir_, base, version, assets):
    rel = {"tag_name": f"v{version}", "body": "notes", "html_url": "https://example/rel",
           "assets": [{"name": p.name, "browser_download_url": f"{base}/{p.name}", "size": p.stat().st_size,
                       "digest": "sha256:" + hashlib.sha256(p.read_bytes()).hexdigest()} for p in assets]}
    (dir_ / "latest.json").write_text(json.dumps(rel))
    return f"{base}/latest.json"


def test_versions():
    assert um.is_newer("v2.1.1", "2.1.0")
    assert um.is_newer("2.10", "2.9.9")
    assert not um.is_newer("2.1", "2.1.0")
    assert not um.is_newer("garbage", "2.1.0")


def test_no_newer_release(server):
    d, base = server
    url = _release(d, base, __version__, [])
    assert um.check_latest(url) is None


def test_missing_release_is_no_update(server):
    _, base = server
    assert um.check_latest(f"{base}/nothing.json") is None


def test_offline_raises_and_is_caught_by_caller():
    with pytest.raises(OSError):
        um.check_latest("http://127.0.0.1:9/latest.json", timeout=1)


def test_code_offer_download_and_install(server, tmp_path):
    d, base = server
    v = _bump(__version__)
    z = _code_zip(d / um.code_asset_name(v, RUNTIME), v)
    other = _code_zip(d / um.code_asset_name(v, RUNTIME + 1), v, RUNTIME + 1)
    offer = um.check_latest(_release(d, base, v, [z, other]))
    assert offer["kind"] == "code" and offer["version"] == v
    assert offer["url"].endswith(z.name)

    got = um.download(offer, tmp_path / "cache")
    code_dir = tmp_path / "code"
    assert um.install_code(got, code_dir) == v
    assert (code_dir / "current").read_text().strip() == v
    assert (code_dir / v / "src" / "main.py").is_file()
    assert list((code_dir / v / "src").glob("__pycache__/main*.pyc"))


def test_other_runtime_falls_back_to_full_app(server):
    d, base = server
    v = _bump(__version__)
    z = _code_zip(d / um.code_asset_name(v, RUNTIME + 1), v, RUNTIME + 1)
    app = d / um.app_asset_name(v)
    app.write_bytes(b"app")
    offer = um.check_latest(_release(d, base, v, [z, app]))
    assert offer["kind"] == ("app" if sys.platform == "darwin" else "page")


def test_corrupt_download_is_rejected(server, tmp_path):
    d, base = server
    v = _bump(__version__)
    z = _code_zip(d / um.code_asset_name(v, RUNTIME), v)
    offer = um.check_latest(_release(d, base, v, [z]))
    offer["digest"] = "sha256:" + "0" * 64
    with pytest.raises(IOError):
        um.download(offer, tmp_path / "cache")
    assert not list((tmp_path / "cache").glob("*.zip"))


def test_install_refuses_wrong_runtime_and_unsafe_paths(tmp_path):
    with pytest.raises(IOError):
        um.install_code(_code_zip(tmp_path / "a.zip", "9.9.9", RUNTIME + 1), tmp_path / "code")
    evil = tmp_path / "evil.zip"
    with zipfile.ZipFile(evil, "w") as z:
        z.writestr("../escape.py", "")
        z.writestr("manifest.json", json.dumps({"version": "9.9.9", "runtime": RUNTIME}))
    with pytest.raises(IOError):
        um.install_code(evil, tmp_path / "code")
    assert not (tmp_path / "escape.py").exists()
    assert not (tmp_path / "code" / "current").exists()


def test_prune_keeps_current_and_one_older(tmp_path):
    code = tmp_path / "code"
    for v in ("9.0.1", "9.0.2", "9.0.3"):
        um.install_code(_code_zip(tmp_path / f"{v}.zip", v), code)
    assert sorted(p.name for p in code.iterdir() if p.is_dir()) == ["9.0.2", "9.0.3"]


# ------------------------------------------------------------ run.py bootstrap

@pytest.fixture
def frozen_bundle(tmp_path, monkeypatch):
    """Pretend to be the packaged app: a bundle dir with src/version.py."""
    bundle = tmp_path / "bundle"
    (bundle / "src").mkdir(parents=True)
    (bundle / "src" / "version.py").write_text(f'__version__ = "{__version__}"\nRUNTIME = {RUNTIME}\n')
    monkeypatch.setattr(sys, "frozen", True, raising=False)
    monkeypatch.setattr(sys, "_MEIPASS", str(bundle), raising=False)
    monkeypatch.delenv("TRANS_CODE_ROOT", raising=False)
    run = _load_run_py()
    monkeypatch.setattr(run, "CODE_DIR", tmp_path / "code")
    return run, tmp_path / "code"


def test_bootstrap_picks_newer_matching_update(frozen_bundle, tmp_path):
    run, code = frozen_bundle
    assert run._select_code_root() is None
    v = _bump(__version__)
    um.install_code(_code_zip(tmp_path / "u.zip", v), code)
    assert run._select_code_root() == code / v


def test_bootstrap_ignores_update_not_newer_than_bundle(frozen_bundle, tmp_path):
    run, code = frozen_bundle
    um.install_code(_code_zip(tmp_path / "u.zip", __version__), code)
    assert run._select_code_root() is None


def test_bootstrap_ignores_other_runtime(frozen_bundle, tmp_path):
    run, code = frozen_bundle
    v = _bump(__version__)
    root = code / v / "src"
    root.mkdir(parents=True)
    (root / "main.py").write_text("")
    (code / v / "manifest.json").write_text(json.dumps({"version": v, "runtime": RUNTIME + 1}))
    (code / "current").write_text(v)
    assert run._select_code_root() is None


def test_bootstrap_not_used_from_source(tmp_path, monkeypatch):
    monkeypatch.delenv("TRANS_CODE_ROOT", raising=False)
    monkeypatch.setattr(sys, "frozen", False, raising=False)
    run = _load_run_py()
    assert run._select_code_root() is None


def test_broken_update_falls_back_to_bundle(frozen_bundle, tmp_path, monkeypatch):
    run, code = frozen_bundle
    v = _bump(__version__)
    um.install_code(_code_zip(tmp_path / "u.zip", v, main_body="raise RuntimeError('broken')\n"), code)
    root = run._select_code_root()
    assert root == code / v

    saved = {k: m for k, m in sys.modules.items() if k == "src" or k.startswith("src.")}
    monkeypatch.syspath_prepend(str(root))
    try:
        for k in saved:
            del sys.modules[k]
        main = run._import_main(root)
        # Fell back to the real project's src.main and disabled the update.
        assert main.__module__ == "src.main"
        assert Path(sys.modules["src.main"].__file__).resolve().is_relative_to(ROOT)
        assert not (code / "current").exists()
        assert v in (code / "failed").read_text()
    finally:
        for k in [k for k in sys.modules if k == "src" or k.startswith("src.")]:
            del sys.modules[k]
        sys.modules.update(saved)
