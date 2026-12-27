#!/usr/bin/env python3
"""Write and check eshOS release scripts.

  release.py new VERSION --note TEXT [--note TEXT] --file SOURCE [--file SOURCE]
  release.py sync VERSION    copy changed source files into the script again
  release.py check           validate the release list, scripts and version

A release script carries its files inside it, so a machine needs only that one
download. Each embedded file is marked with the source it came from.
"""
import argparse
import base64
import hashlib
import importlib.machinery
import importlib.util
from pathlib import Path
import re
import subprocess
import sys

REPO = Path(__file__).resolve().parents[4]
UPDATES = REPO / "updates"
LIST = UPDATES / "releases"
VERSION = REPO / "image/overlay/var/lib/eshos/version"
RUNNER = REPO / "image/overlay/usr/lib/eshos/releases"
README = REPO / "README.md"
# The version under the download button: always the latest release.
SHOWN = re.compile(r"^Version (\S+) ·", re.M)
END = "ESHOS_FILE"
# What image/build-image.sh copies into /usr/share/eshos.
SHARED = ("applications", "bin", "default", "shell", "themes", "config",
          "install", "version", "logo.svg", "icon.txt")
BLOCK = re.compile(r"^# source: (?P<source>[^\n]+)\n.*?<<'" + END + r"'[^\n]*\n.*?^" + END + r"\n",
                   re.M | re.S)


def runner():
    """The code installed machines run, so the rules here cannot drift from it."""
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("eshos_releases", str(RUNNER))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
    loader.exec_module(module)
    return module


def installed_at(source):
    """Where a file of the repository lives on an installed machine."""
    parts = Path(source).parts
    if parts[:2] in (("desktop", "root"), ("image", "overlay")):
        return "/" + "/".join(parts[2:])
    if parts[:2] == ("desktop", "skel"):
        return "/etc/skel/" + "/".join(parts[2:])
    if len(parts) > 1 and parts[0] == "desktop" and parts[1] in SHARED:
        return "/usr/share/eshos/" + "/".join(parts[1:])
    raise SystemExit(f"{source}: no installed location. Write this step into the script by hand.")


def quote(text):
    return text if re.fullmatch(r"[A-Za-z0-9_./+-]+", text) else "'" + text.replace("'", "'\\''") + "'"


def block(source):
    path = REPO / source
    if path.is_symlink() or not path.is_file():
        raise SystemExit(f"{source}: not a regular file. Write this step into the script by hand.")
    target = installed_at(source)
    mode = "440" if target.startswith("/etc/sudoers.d/") else "755" if path.stat().st_mode & 0o111 else "644"
    data = path.read_bytes()
    try:
        text = data.decode()
    except UnicodeDecodeError:
        text = None
    # A here-document only holds text that ends with a newline.
    if text is not None and "\0" not in text and text.endswith("\n") and f"\n{END}\n" not in "\n" + text:
        return f"# source: {source}\nput {mode} {quote(target)} <<'{END}'\n{text}{END}\n"
    encoded = base64.encodebytes(data).decode()
    return f"# source: {source}\nbase64 -d <<'{END}' | put {mode} {quote(target)}\n{encoded}{END}\n"


def published(version):
    """Whether the script has been pushed, so machines may already have run it."""
    return subprocess.run(["git", "-C", str(REPO), "cat-file", "-e", f"origin/main:updates/{version}.sh"],
                          capture_output=True).returncode == 0


def one_digit(version):
    return re.fullmatch(r"[0-9]+\.[0-9]", version) is not None


def listed():
    return [line.strip() for line in LIST.read_text().splitlines()
            if line.strip() and not line.startswith("#")]


def new(version, notes, sources):
    rules = runner()
    rules.number(version)
    if not one_digit(version):
        raise SystemExit(f"{version}: only one digit after the dot. After x.9 comes the next whole number.")
    versions = listed()
    # Machines skip anything not newer than what they have.
    newest = max([VERSION.read_text().strip(), *versions[-1:]], key=rules.number)
    if rules.number(version) <= rules.number(newest):
        raise SystemExit(f"{version} is not newer than {newest}.")
    script = UPDATES / f"{version}.sh"
    if script.exists():
        raise SystemExit(f"{script.relative_to(REPO)} already exists.")
    sources = [str(Path(source)) for source in sources]
    targets = [installed_at(source) for source in sources]
    parts = ["#!/usr/bin/bash\n"
             f"# eshOS {version}\n" + "".join(f"# - {note}\n" for note in notes) +
             "set -euo pipefail\n\n"
             "# put <mode> <file>: replaces it with what is on stdin.\n"
             'put() { install -Dm"$1" /dev/stdin "$2"; }\n']
    parts += [block(source) for source in sources]
    steps = []
    for target in targets:
        if target.startswith("/usr/share/eshos/bin/"):
            name = quote(Path(target).name)
            steps.append(f"ln -sfn ../share/eshos/bin/{name} /usr/bin/{name}\n")
    if steps:
        parts.append("# Every command is also in /usr/bin.\n" + "".join(steps))
    if any("/default/splash/" in t or "/initcpio" in t or "/mkinitcpio" in t for t in targets):
        parts.append("# The startup screen and drivers are in the boot image: rebuild it.\n"
                     "eshos-update-boot-splash\n")
    script.write_text("\n".join(parts))
    script.chmod(0o755)
    LIST.write_text(LIST.read_text().rstrip("\n") + f"\n{version}\n")
    VERSION.write_text(version + "\n")
    README.write_text(SHOWN.sub(f"Version {version} ·", README.read_text(), count=1))
    print(f"Wrote updates/{version}.sh, listed {version}, and put it in the README.")
    for source, target in zip(sources, targets):
        if target.startswith("/etc/skel/"):
            print(f"{source} reaches only new accounts. Do not change existing homes unless the owner says so.")
        if "/systemd/" in target:
            print(f"Add a step if needed: reload or enable the unit for {target}.")
    if not sources:
        print("Add the release's commands to the script.")


def sync(version):
    script = UPDATES / f"{version}.sh"
    if published(version):
        raise SystemExit(f"{version} is already published. Make a new release instead.")
    text, count = BLOCK.subn(lambda found: block(found["source"]), script.read_text())
    script.write_text(text)
    print(f"Copied {count} source file(s) into updates/{version}.sh.")


def check():
    problems = []
    versions = listed()
    rules = runner()
    try:
        rules.pending(LIST.read_text(), "1.0")
    except ValueError as error:
        problems.append(str(error))
    for version in versions:
        if not one_digit(version):
            problems.append(f"{version} has two digits after the dot")
        script = UPDATES / f"{version}.sh"
        if not script.is_file():
            problems.append(f"updates/{version}.sh is missing")
        elif subprocess.run(["bash", "-n", str(script)]).returncode:
            problems.append(f"updates/{version}.sh has a syntax error")
    for script in UPDATES.glob("*.sh"):
        if script.stem not in versions:
            problems.append(f"updates/{script.name} is not in the release list")
    if versions:
        latest = versions[-1]
        if VERSION.read_text().strip() != latest:
            problems.append(f"{VERSION.relative_to(REPO)} says {VERSION.read_text().strip()}, not {latest}")
        shown = SHOWN.search(README.read_text())
        if not shown or shown[1] != latest:
            problems.append(f"the README must show Version {latest} under the download button")
        script = UPDATES / f"{latest}.sh"
        # A published release is history: its sources may have moved on since.
        if script.is_file() and not published(latest):
            for found in BLOCK.finditer(script.read_text()):
                if found[0] != block(found["source"]):
                    problems.append(f"{found['source']} differs from the copy in {latest}.sh (run sync {latest})")
    # Pilot is a built program a release fetches: a rebuilt one reaches nobody
    # until a release pins it.
    built = REPO / "pilot/bin/eshos-pilot.zst"
    pinned = [found[1] for version in versions if (script := UPDATES / f"{version}.sh").is_file()
              for found in [re.search(r"^sum=([0-9a-f]{64})$", script.read_text(), re.M)] if found]
    if built.is_file() and pinned and hashlib.sha256(built.read_bytes()).hexdigest() != pinned[-1]:
        problems.append("pilot/bin/eshos-pilot.zst has no release: add one that installs it")
    if problems:
        raise SystemExit("\n".join(problems))
    print(f"Releases are consistent. Latest: {versions[-1] if versions else 'none listed'}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    make = commands.add_parser("new")
    make.add_argument("version")
    make.add_argument("--note", action="append", required=True, help="one change, in the user's words")
    make.add_argument("--file", action="append", default=[], help="a changed file, relative to the repository")
    again = commands.add_parser("sync")
    again.add_argument("version")
    commands.add_parser("check")
    args = parser.parse_args()
    try:
        if args.command == "new":
            new(args.version, args.note, args.file)
        elif args.command == "sync":
            sync(args.version)
        else:
            check()
    except ValueError as error:
        raise SystemExit(str(error))


if __name__ == "__main__":
    main()
