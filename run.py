#!/usr/bin/env python3
"""
T.R.A.N.S. - Tools for Research and Analysis for Nano Spectroscopy
Application launcher script

Run this script to start the application:
    python run.py

T.R.A.N.S. - Tools for Research and Analysis for Nano Spectroscopy
Made by Eduarda Policarpo, with love 🩵🩷🤍🩷🩵
Contact: eduardapolicarpo.fisica@gmail.com
Date: December 2025
License: GPL

In the packaged app this file is the only Python frozen into the executable;
the ``src`` package ships as plain files. That is what makes code-only
updates possible: an update downloaded by ``src/backend/update_manager.py``
is unpacked under ``~/.trans_qml/code/<version>/`` and, if it suits this
app's runtime, is imported instead of the copy inside the bundle. Changing
this file therefore needs a new app build — raise ``RUNTIME`` in
``src/version.py``.
"""

import json
import os
import re
import sys
from pathlib import Path

# Add project root to path
project_root = Path(__file__).parent
sys.path.insert(0, str(project_root))

# Where installed code updates live. Mirrored by update_manager.CODE_DIR.
CODE_DIR = Path.home() / ".trans_qml" / "code"
CODE_ROOT_ENV = "TRANS_CODE_ROOT"


def _read_version_file(path):
    """(version, runtime) from a src/version.py, read as text, or None."""
    try:
        text = Path(path).read_text(encoding="utf-8")
        version = re.search(r'^__version__\s*=\s*["\']([^"\']+)["\']', text, re.M).group(1)
        runtime = int(re.search(r"^RUNTIME\s*=\s*(\d+)", text, re.M).group(1))
        return version, runtime
    except Exception:
        return None


def _version_tuple(v):
    parts = []
    for p in re.split(r"[.]", v.strip().lstrip("vV").split("-")[0].split("+")[0]):
        if not p.isdigit():
            return None
        parts.append(int(p))
    return tuple(parts)


def _newer(a, b):
    ta, tb = _version_tuple(a), _version_tuple(b)
    if ta is None or tb is None:
        return False
    n = max(len(ta), len(tb))
    return ta + (0,) * (n - len(ta)) > tb + (0,) * (n - len(tb))


def _select_code_root():
    """Directory holding an installed code update to run, or None for the
    code inside the bundle. Only the packaged app uses updates; a source
    checkout always runs itself."""
    inherited = os.environ.get(CODE_ROOT_ENV)
    if inherited:
        # A worker process of the designer pools: use exactly what the
        # parent chose, even if a newer update was installed meanwhile.
        return Path(inherited) if (Path(inherited) / "src" / "main.py").is_file() else None
    if not getattr(sys, "frozen", False) or not hasattr(sys, "_MEIPASS"):
        return None
    bundled = _read_version_file(Path(sys._MEIPASS) / "src" / "version.py")
    if bundled is None:
        return None
    try:
        version = (CODE_DIR / "current").read_text(encoding="utf-8").strip()
        root = CODE_DIR / version
        manifest = json.loads((root / "manifest.json").read_text(encoding="utf-8"))
    except Exception:
        return None
    if manifest.get("runtime") != bundled[1]:
        return None  # built for a different app; needs the full download
    if not _newer(str(manifest.get("version", "")), bundled[0]):
        return None  # the app itself is as new (e.g. replaced by a full update)
    if not (root / "src" / "main.py").is_file():
        return None
    return root


def _drop_src_modules():
    for name in list(sys.modules):
        if name == "src" or name.startswith("src."):
            del sys.modules[name]


def _import_main(root):
    """Import the application from ``root`` (already on sys.path), falling
    back to the bundled code if an installed update fails to import."""
    if root is None:
        from src.main import main
        return main
    try:
        from src.main import main
        return main
    except Exception as exc:
        # A broken update must never stop the app from starting: disable it
        # (update_manager reports this on the next check) and run the
        # bundled code.
        sys.stderr.write(f"code update at {root} failed to load: {exc!r}; using the bundled code\n")
        try:
            (CODE_DIR / "current").replace(CODE_DIR / "failed")
            (CODE_DIR / "failed").write_text(f"{root.name}\n{exc!r}\n", encoding="utf-8")
        except Exception:
            pass
        sys.path.remove(str(root))
        os.environ.pop(CODE_ROOT_ENV, None)
        _drop_src_modules()
        from src.main import main
        return main


if __name__ == "__main__":
    if getattr(sys, "frozen", False):
        # The bundle is signed; Python must not write __pycache__ into it.
        # Bytecode is compiled at build/install time instead.
        sys.dont_write_bytecode = True
        # Apple's Python keeps bytecode under ~/Library/Caches; the app's
        # precompiled .pyc files sit next to the sources instead.
        sys.pycache_prefix = None

    # The code root must be on sys.path before freeze_support(): a pool
    # worker unpickles functions from src.* inside it.
    code_root = _select_code_root()
    if code_root is not None:
        sys.path.insert(0, str(code_root))
        os.environ[CODE_ROOT_ENV] = str(code_root)

    # The designer pools (src/backend/compute_pool.py) spawn worker
    # processes. In the frozen app each worker is this executable started
    # again, and run.py -- not src/main.py -- is the frozen entry point, so
    # freeze_support must be called HERE. It runs before the application
    # import so a worker does not pay for loading Qt, and so it never
    # reaches main(): without it every worker opens another copy of TRANS.
    import multiprocessing
    multiprocessing.freeze_support()

    main = _import_main(code_root)
    sys.exit(main())
