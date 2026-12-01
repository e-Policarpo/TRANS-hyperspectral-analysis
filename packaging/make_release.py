#!/usr/bin/env python3
"""
Build the assets of a T.R.A.N.S. release and (with --publish) put them on GitHub.

    python3 packaging/make_release.py                 # code update only
    python3 packaging/make_release.py --app           # + the full app (build it first)
    python3 packaging/make_release.py --app --publish --notes-file NOTES.md

Version and runtime come from ``src/version.py``. Steps:

1. Refuse unless the working tree is clean (the zip is ``git archive`` of HEAD,
   so it carries exactly what is committed).
2. Check the runtime: if anything that is baked into the app changed since
   ``packaging/runtime.lock`` was written — ``run.py``, the PyInstaller spec,
   ``requirements.txt``, or the set of third-party packages ``src`` imports —
   ``RUNTIME`` must have been raised, because installed apps cannot run the
   new code without a new build. Raising it rewrites the lock.
3. ``dist-release/TRANS-code-<version>-runtime<N>.zip``: ``src/`` + manifest.
4. ``--app``: ``dist-release/TRANS-<version>-macOS-arm64.zip`` from the built
   app (``packaging/build_macos.sh``), refusing a build of another version.
5. ``--publish``: ``gh release create v<version>`` with both.

An installed app then offers the update on its next start
(``src/backend/update_manager.py``): the code zip when its runtime matches,
otherwise the full app.
"""

from __future__ import annotations

import argparse
import ast
import hashlib
import io
import json
import re
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / "packaging" / "runtime.lock"
OUT = ROOT / "dist-release"
BAKED = ["run.py", "packaging/TRANS.spec", "requirements.txt"]
APP = Path.home() / "Library" / "Caches" / "TRANS-build" / "dist" / "T.R.A.N.S..app"


def git(*args: str, binary: bool = False):
    out = subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True).stdout
    return out if binary else out.decode()


def read_version() -> tuple[str, int]:
    text = (ROOT / "src" / "version.py").read_text(encoding="utf-8")
    version = re.search(r'^__version__\s*=\s*["\']([^"\']+)', text, re.M).group(1)
    runtime = int(re.search(r"^RUNTIME\s*=\s*(\d+)", text, re.M).group(1))
    return version, runtime


def third_party_imports() -> list[str]:
    """Top-level modules src imports that are neither src nor the stdlib."""
    stdlib = set(getattr(sys, "stdlib_module_names", ())) or _stdlib_fallback()
    found = set()
    for path in (ROOT / "src").rglob("*.py"):
        try:
            tree = ast.parse(path.read_text(encoding="utf-8"))
        except SyntaxError:
            continue
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                names = [a.name for a in node.names]
            elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                names = [node.module]
            else:
                continue
            for n in names:
                top = n.split(".")[0]
                if top not in stdlib and top not in ("src", "__future__"):
                    found.add(top)
    # Modules of src imported by bare name (sys.path tricks inside src).
    local = {p.stem for p in (ROOT / "src").rglob("*.py")} | {p.name for p in (ROOT / "src").rglob("*") if p.is_dir()}
    return sorted(found - local)


def _stdlib_fallback() -> set[str]:
    import pkgutil
    import sysconfig
    stdlib = sysconfig.get_paths()["stdlib"]
    paths = [stdlib, stdlib + "/lib-dynload"]
    return {m.name for m in pkgutil.iter_modules(paths)} | set(sys.builtin_module_names)


def fingerprint() -> str:
    h = hashlib.sha256()
    for rel in BAKED:
        h.update(rel.encode() + b"\0" + (ROOT / rel).read_bytes() + b"\0")
    return h.hexdigest()


def check_runtime(runtime: int) -> None:
    current = {"runtime": runtime, "fingerprint": fingerprint(), "imports": third_party_imports()}
    if not LOCK.exists():
        LOCK.write_text(json.dumps(current, indent=2) + "\n")
        print(f"wrote {LOCK.relative_to(ROOT)} (first release); commit it")
        return
    lock = json.loads(LOCK.read_text())
    if runtime < lock["runtime"]:
        sys.exit(f"error: RUNTIME {runtime} is lower than the locked {lock['runtime']}")
    if runtime == lock["runtime"]:
        problems = []
        if current["fingerprint"] != lock["fingerprint"]:
            problems.append("run.py, packaging/TRANS.spec or requirements.txt changed")
        new = sorted(set(current["imports"]) - set(lock["imports"]))
        if new:
            problems.append("src now imports " + ", ".join(new))
        if problems:
            sys.exit(
                "error: " + "; ".join(problems) + ".\n"
                "Installed apps cannot run this as a code-only update. Raise RUNTIME in\n"
                "src/version.py, rebuild the app (packaging/build_macos.sh) and release with --app."
            )
        return
    LOCK.write_text(json.dumps(current, indent=2) + "\n")
    sys.exit(f"RUNTIME raised to {runtime}: rewrote {LOCK.relative_to(ROOT)}. Commit it, rebuild the app, then run again with --app.")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--app", action="store_true", help="also package the built app")
    ap.add_argument("--publish", action="store_true", help="create the GitHub release with gh")
    ap.add_argument("--notes-file", help="release notes (Markdown)")
    ap.add_argument("--allow-dirty", action="store_true", help=argparse.SUPPRESS)
    args = ap.parse_args()

    version, runtime = read_version()
    if not args.allow_dirty and git("status", "--porcelain").strip():
        sys.exit("error: the working tree has uncommitted changes; the release is built from HEAD")
    check_runtime(runtime)
    if not args.allow_dirty and git("status", "--porcelain").strip():
        sys.exit("error: commit packaging/runtime.lock first")

    OUT.mkdir(exist_ok=True)
    commit = git("rev-parse", "--short", "HEAD").strip()
    code_zip = OUT / f"TRANS-code-{version}-runtime{runtime}.zip"
    tar = git("archive", "--format=zip", "HEAD", "src", binary=True)
    with zipfile.ZipFile(io.BytesIO(tar)) as src_zip, zipfile.ZipFile(code_zip, "w", zipfile.ZIP_DEFLATED) as z:
        for info in src_zip.infolist():
            if info.is_dir():
                continue
            z.writestr(info, src_zip.read(info))
        z.writestr("manifest.json", json.dumps({"version": version, "runtime": runtime, "commit": commit}, indent=2))
    print(f"code update: {code_zip}  ({code_zip.stat().st_size / 1e6:.1f} MB)")
    assets = [code_zip]

    if args.app:
        plist = APP / "Contents" / "Info.plist"
        if not plist.exists():
            sys.exit(f"error: no built app at {APP}; run packaging/build_macos.sh")
        built = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print CFBundleShortVersionString", str(plist)],
                               capture_output=True, text=True).stdout.strip()
        if built != version:
            sys.exit(f"error: the built app is {built}, not {version}; rebuild it")
        app_zip = OUT / f"TRANS-{version}-macOS-arm64.zip"
        app_zip.unlink(missing_ok=True)
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(APP), str(app_zip)], check=True)
        print(f"full app:    {app_zip}  ({app_zip.stat().st_size / 1e6:.0f} MB)")
        assets.append(app_zip)

    if args.publish:
        cmd = ["gh", "release", "create", f"v{version}", "--target", git("rev-parse", "HEAD").strip(),
               "--title", f"T.R.A.N.S. {version}"]
        cmd += ["--notes-file", args.notes_file] if args.notes_file else ["--notes", f"T.R.A.N.S. {version}"]
        subprocess.run(cmd + [str(a) for a in assets], cwd=ROOT, check=True)
    else:
        print("\npublish with:  python3 packaging/make_release.py" + (" --app" if args.app else "") + " --publish")


if __name__ == "__main__":
    main()
