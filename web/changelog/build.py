"""Build the changelog module and insert its route into a Worker export."""
import json
from pathlib import Path
import subprocess
import sys

here = Path(__file__).resolve().parent
root = here.parents[1]
updates = root / "updates"
dates = {}
log = subprocess.check_output(
    ["git", "log", "--format=@@%as", "--no-renames", "--diff-filter=A", "--name-only", "--", "updates"],
    cwd=root, text=True)
for line in log.splitlines():
    if line.startswith("@@"):
        day = line[2:]
    elif line.endswith(".sh"):
        dates[Path(line).stem] = day

history = [["1.0", "2026-12-01", ["First release of eshOS, an Arch Linux desktop built around Hyprland."]]]
for version in (updates / "releases").read_text().splitlines():
    if not version or version.startswith("#"):
        continue
    notes = []
    for line in (updates / (version + ".sh")).read_text().splitlines():
        if not line.startswith("#"):
            break
        if line.startswith("# - "):
            notes.append(line[4:])
    if not notes:
        raise ValueError(f"No notes for {version}")
    history.append([version, dates[version], notes])

page = (here / "page.html").read_text()
module = (here / "changelog.js").read_text().replace("/*history*/[]", json.dumps(history[::-1]))
module = module.replace('/*page*/""', json.dumps(page))
if len(sys.argv) == 1:
    print(module + "\nexport default changelog;")
else:
    original = Path(sys.argv[1]).read_text()
    route = '    if (file === "eshos.eshayat.com/count") return countPage(env);'
    if original.count(route) != 1:
        raise ValueError("Check the Worker's routing before rebuilding")
    original = original.split("// BEGIN eshOS changelog")[0].replace(
        '    if (/^eshos\\.eshayat\\.com\\/changelog\\/?$/.test(file)) return changelog(source, named("eshos"));\n', '')
    print(original.replace(route, route + '\n    if (/^eshos\\.eshayat\\.com\\/changelog\\/?$/.test(file)) return changelog(source, named("eshos"));'))
    print("// BEGIN eshOS changelog\n" + module)
