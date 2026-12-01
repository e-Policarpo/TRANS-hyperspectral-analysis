"""
T.R.A.N.S. - Tools for Research and Analysis for Nano Spectroscopy

Update check against the project's GitHub releases.

On startup the packaged app asks GitHub for the latest release. Anything that
goes wrong — no network, GitHub unreachable, rate limited — means "no update",
silently. When a newer release exists the user decides whether to install it.

A release carries up to two assets (built by ``packaging/make_release.py``):

``TRANS-code-<version>-runtime<N>.zip``
    Just ``src/`` (Python + QML) and a manifest: a few MB. Installable when
    ``N`` equals this app's ``RUNTIME`` (``src/version.py``). It is unpacked to
    ``~/.trans_qml/code/<version>/`` and ``run.py`` imports it instead of the
    bundled copy on the next start — no rebuild, no app replacement.
``TRANS-<version>-macOS-arm64.zip``
    The whole app, for releases that change the runtime (new dependency,
    spec or bootstrap change). It replaces the app bundle after TRANS quits.

Running from a source checkout never checks: ``git pull`` is the update.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from typing import Optional

from PySide6.QtCore import Property, QObject, Signal, Slot

from src.utils.app_paths import is_frozen, user_data_dir
from src.version import RUNTIME, __version__

logger = logging.getLogger(__name__)

REPO = "e-Policarpo/TRANS-hyperspectral-analysis"
LATEST_URL = f"https://api.github.com/repos/{REPO}/releases/latest"
# Mirrors run.py's CODE_DIR; run.py cannot import this module.
CODE_DIR = Path.home() / ".trans_qml" / "code"
# Installed updates kept besides the current one, for rolling back by hand.
KEEP_OLD = 1


# ----------------------------------------------------------------- versions

def version_tuple(v: str) -> Optional[tuple]:
    core = v.strip().lstrip("vV").split("-")[0].split("+")[0]
    try:
        return tuple(int(p) for p in core.split("."))
    except ValueError:
        return None


def is_newer(candidate: str, current: str) -> bool:
    a, b = version_tuple(candidate), version_tuple(current)
    if a is None or b is None:
        return False
    n = max(len(a), len(b))
    return a + (0,) * (n - len(a)) > b + (0,) * (n - len(b))


def code_asset_name(version: str, runtime: int) -> str:
    return f"TRANS-code-{version}-runtime{runtime}.zip"


def app_asset_name(version: str) -> str:
    return f"TRANS-{version}-macOS-arm64.zip"


# ------------------------------------------------------------ the check

def check_latest(url: Optional[str] = None, timeout: float = 6.0) -> Optional[dict]:
    """Return the offer for a newer release, or None.

    Raises on network errors — the caller treats every error as "no update".
    The offer is a dict: version, notes, page, kind ('code' | 'app' | 'page'),
    and for 'code'/'app' the asset's url, size and sha256 digest.
    """
    url = url or os.environ.get("TRANS_UPDATE_URL") or LATEST_URL
    req = urllib.request.Request(url, headers={
        "Accept": "application/vnd.github+json",
        "User-Agent": f"TRANS/{__version__}",
    })
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            rel = json.load(resp)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None  # nothing published yet
        raise
    if rel.get("draft") or rel.get("prerelease"):
        return None
    version = str(rel.get("tag_name", "")).lstrip("vV")
    if not is_newer(version, __version__):
        return None
    assets = {a.get("name"): a for a in rel.get("assets", [])}
    offer = {
        "version": version,
        "notes": (rel.get("body") or "").strip(),
        "page": rel.get("html_url", f"https://github.com/{REPO}/releases"),
        "kind": "page",
    }
    code = assets.get(code_asset_name(version, RUNTIME))
    app = assets.get(app_asset_name(version)) if sys.platform == "darwin" else None
    chosen = code or app
    if chosen is not None:
        offer.update(
            kind="code" if code is not None else "app",
            url=chosen["browser_download_url"],
            size=int(chosen.get("size") or 0),
            digest=chosen.get("digest") or "",
        )
    return offer


# -------------------------------------------------------- download/install

def download(offer: dict, dest_dir: Path, progress=lambda f: None) -> Path:
    """Download the offer's asset into dest_dir, verifying size and sha256."""
    dest_dir.mkdir(parents=True, exist_ok=True)
    name = offer["url"].rsplit("/", 1)[-1] or "update.zip"
    dest = dest_dir / name
    part = dest.with_name(name + ".part")
    req = urllib.request.Request(offer["url"], headers={"User-Agent": f"TRANS/{__version__}"})
    sha = hashlib.sha256()
    done = 0
    with urllib.request.urlopen(req, timeout=60) as resp, open(part, "wb") as f:
        total = int(resp.headers.get("Content-Length") or offer.get("size") or 0)
        while True:
            chunk = resp.read(256 * 1024)
            if not chunk:
                break
            f.write(chunk)
            sha.update(chunk)
            done += len(chunk)
            if total:
                progress(done / total)
    if offer.get("size") and done != offer["size"]:
        part.unlink(missing_ok=True)
        raise IOError(f"download incomplete ({done} of {offer['size']} bytes)")
    digest = offer.get("digest") or ""
    if digest.startswith("sha256:") and sha.hexdigest() != digest.split(":", 1)[1].lower():
        part.unlink(missing_ok=True)
        raise IOError("checksum mismatch: the download is corrupt")
    part.replace(dest)
    return dest


def install_code(zip_path: Path, code_dir: Path = CODE_DIR) -> str:
    """Unpack a code update and make it the one run.py starts. Returns its version."""
    code_dir.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=".staging-", dir=code_dir))
    try:
        with zipfile.ZipFile(zip_path) as z:
            for info in z.infolist():
                target = (staging / info.filename).resolve()
                if staging.resolve() not in target.parents and target != staging.resolve():
                    raise IOError(f"unsafe path in update: {info.filename}")
            z.extractall(staging)
        manifest = json.loads((staging / "manifest.json").read_text(encoding="utf-8"))
        version = str(manifest["version"])
        if manifest.get("runtime") != RUNTIME:
            raise IOError(f"update {version} needs runtime {manifest.get('runtime')}, this app has {RUNTIME}")
        if not (staging / "src" / "main.py").is_file():
            raise IOError("update has no src/main.py")
        # Bytecode now, while the directory is writable: the app runs with
        # dont_write_bytecode, and compiling 120 modules on every start is
        # seconds of startup.
        import compileall
        import py_compile
        # Next to the sources, whatever pycache_prefix Apple's Python sets
        # (run.py clears it in the app too, so this is where it looks).
        prefix, sys.pycache_prefix = sys.pycache_prefix, None
        try:
            compileall.compile_dir(
                str(staging / "src"), quiet=1,
                invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH,
            )
        finally:
            sys.pycache_prefix = prefix
        final = code_dir / version
        if final.exists():
            shutil.rmtree(final)
        staging.replace(final)
    except BaseException:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    tmp = code_dir / "current.tmp"
    tmp.write_text(version + "\n", encoding="utf-8")
    tmp.replace(code_dir / "current")
    (code_dir / "failed").unlink(missing_ok=True)
    _prune(code_dir, keep=version)
    return version


def _prune(code_dir: Path, keep: str) -> None:
    versions = sorted(
        (p for p in code_dir.iterdir() if p.is_dir() and version_tuple(p.name) and p.name != keep),
        key=lambda p: version_tuple(p.name),
    )
    running = os.environ.get("TRANS_CODE_ROOT", "")
    for p in versions[:-KEEP_OLD] if KEEP_OLD else versions:
        if str(p) != running:
            shutil.rmtree(p, ignore_errors=True)


def running_app_bundle() -> Optional[Path]:
    """The .app this process runs from, when frozen on macOS."""
    if not (is_frozen() and sys.platform == "darwin"):
        return None
    exe = Path(sys.executable).resolve()
    for p in exe.parents:
        if p.suffix == ".app":
            return p
    return None


def stage_app(zip_path: Path, staging_root: Path) -> Path:
    """Unpack a full-app download; returns the staged .app."""
    if staging_root.exists():
        shutil.rmtree(staging_root)
    staging_root.mkdir(parents=True)
    subprocess.run(["/usr/bin/ditto", "-x", "-k", str(zip_path), str(staging_root)], check=True)
    apps = list(staging_root.glob("*.app"))
    if len(apps) != 1:
        raise IOError("the download does not contain the app")
    subprocess.run(["/usr/bin/xattr", "-dr", "com.apple.quarantine", str(apps[0])], check=False)
    return apps[0]


# ------------------------------------------------------------ preferences

def _prefs_path() -> Path:
    return user_data_dir() / "update.json"


def _load_prefs() -> dict:
    try:
        return json.loads(_prefs_path().read_text(encoding="utf-8"))
    except Exception:
        return {}


def is_skipped(version: str) -> bool:
    return _load_prefs().get("skipped_version") == version


def skip(version: str) -> None:
    prefs = _load_prefs()
    prefs["skipped_version"] = version
    _prefs_path().write_text(json.dumps(prefs, indent=2), encoding="utf-8")


# --------------------------------------------------------------- QML side

class UpdateManager(QObject):
    """Exposed to QML as ``updater``.

    Flow: ``check()`` on startup → ``updateAvailable`` → the user picks
    ``install()``, ``dismiss()`` or ``skipVersion()`` → ``progressChanged`` →
    ``installed`` (code updates take effect on restart; ``restartNow()``) or
    ``failed``.
    """

    updateAvailable = Signal(str, str, str, str)   # version, notes, kind, page
    progressChanged = Signal()
    busyChanged = Signal()
    installed = Signal(str, str)                   # version, kind
    failed = Signal(str)
    _progress_from_thread = Signal(float)
    _finished_from_thread = Signal(str, str, str)  # version, kind, error

    def __init__(self, parent=None):
        super().__init__(parent)
        self._offer: Optional[dict] = None
        self._progress = 0.0
        self._busy = False
        self._relaunch = False
        self._staged_app: Optional[Path] = None
        self._progress_from_thread.connect(self._set_progress)
        self._finished_from_thread.connect(self._on_finished)
        self._available_from_thread.connect(self._on_available)

    _available_from_thread = Signal("QVariant")

    # -- properties
    @Property(str, constant=True)
    def currentVersion(self):
        return __version__

    @Property(str, constant=True)
    def codeSource(self):
        root = os.environ.get("TRANS_CODE_ROOT")
        return f"update {Path(root).name}" if root else ("app bundle" if is_frozen() else "source checkout")

    @Property(float, notify=progressChanged)
    def progress(self):
        return self._progress

    @Property(bool, notify=busyChanged)
    def busy(self):
        return self._busy

    @property
    def relaunch_requested(self) -> bool:
        return self._relaunch

    # -- slots
    @Slot()
    def check(self):
        """Look for an update in the background. Only the packaged app checks."""
        if os.environ.get("TRANS_NO_UPDATE_CHECK"):
            return
        if not is_frozen() and not os.environ.get("TRANS_UPDATE_URL"):
            return
        failed = CODE_DIR / "failed"
        if failed.exists():
            logger.warning("a code update failed to load and was disabled: %s",
                           failed.read_text(encoding="utf-8", errors="replace").strip())

        def work():
            try:
                offer = check_latest()
            except Exception as e:  # offline, DNS, timeout, rate limit
                logger.info("update check skipped: %s", e)
                return
            if offer and not is_skipped(offer["version"]):
                self._available_from_thread.emit(offer)
        threading.Thread(target=work, name="update-check", daemon=True).start()

    @Slot(str)
    def skipVersion(self, version):
        try:
            skip(version)
        except Exception as e:
            logger.warning("could not remember the skipped version: %s", e)
        self._offer = None

    @Slot()
    def dismiss(self):
        self._offer = None

    @Slot()
    def install(self):
        offer = self._offer
        if offer is None or self._busy:
            return
        if offer["kind"] == "page":
            self.openReleasePage()
            return
        self._set_busy(True)
        self._set_progress(0.0)

        def work():
            try:
                cache = Path.home() / "Library" / "Caches" / "TRANS-update" if sys.platform == "darwin" \
                    else user_data_dir() / "update-cache"
                path = download(offer, cache, self._progress_from_thread.emit)
                if offer["kind"] == "code":
                    version = install_code(path)
                    path.unlink(missing_ok=True)
                else:
                    self._staged_app = stage_app(path, cache / "staged")
                    path.unlink(missing_ok=True)
                    version = offer["version"]
                self._finished_from_thread.emit(version, offer["kind"], "")
            except Exception as e:
                logger.exception("update failed")
                self._finished_from_thread.emit(offer["version"], offer["kind"], str(e))
        threading.Thread(target=work, name="update-install", daemon=True).start()

    @Slot()
    def openReleasePage(self):
        from PySide6.QtCore import QUrl
        from PySide6.QtGui import QDesktopServices
        page = (self._offer or {}).get("page") or f"https://github.com/{REPO}/releases"
        QDesktopServices.openUrl(QUrl(page))

    @Slot()
    def requestRelaunch(self):
        """Relaunch after the app quits (main.py calls relaunch())."""
        self._relaunch = True

    # -- after the event loop
    def relaunch(self):
        """Called by main.py once the event loop has ended. A staged full
        update replaces the app even without a relaunch request, so "Later"
        still installs it on quit."""
        if not self._relaunch and self._staged_app is None:
            return
        bundle = running_app_bundle()
        if bundle is None:
            return
        pid = os.getpid()
        if self._staged_app is not None:
            # Replace the bundle once this process is gone, keeping the old
            # one until the new one is in place.
            script = (
                'while kill -0 "$0" 2>/dev/null; do sleep 0.3; done; '
                'old="$1.old-$$"; mv "$1" "$old" && /usr/bin/ditto "$2" "$1" '
                '&& rm -rf "$old" "$2" || { [ -d "$old" ] && [ ! -d "$1" ] && mv "$old" "$1"; }; '
                '[ "$3" = 1 ] && open "$1"'
            )
            args = [str(pid), str(bundle), str(self._staged_app), "1" if self._relaunch else "0"]
        else:
            script = 'while kill -0 "$0" 2>/dev/null; do sleep 0.3; done; open "$1"'
            args = [str(pid), str(bundle)]
        env = {k: v for k, v in os.environ.items() if k != "TRANS_CODE_ROOT"}
        subprocess.Popen(["/bin/sh", "-c", script, *args], env=env, start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # -- main-thread handlers
    def _on_available(self, offer):
        self._offer = dict(offer)
        self.updateAvailable.emit(offer["version"], offer["notes"], offer["kind"], offer["page"])

    def _set_progress(self, value):
        self._progress = float(value)
        self.progressChanged.emit()

    def _set_busy(self, value):
        if self._busy != value:
            self._busy = value
            self.busyChanged.emit()

    def _on_finished(self, version, kind, error):
        self._set_busy(False)
        if error:
            self.failed.emit(error)
        else:
            self._offer = None
            self.installed.emit(version, kind)
