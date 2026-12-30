#!/usr/bin/env bash
# eshOS release script — creates a release, runs checks, pushes to both remotes.
# Usage: ./release.sh <version> "Note 1" ["Note 2" ...]
# Example: ./release.sh 8.6 "Fixed the Dynamic Island glitch" "Updated Pilot binary"

set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <version> \"Note 1\" [\"Note 2\" ...]"
  exit 1
fi

version="$1"
shift
notes=("$@")

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

# Collect changed files under desktop/ and image/overlay/
mapfile -t files < <(git diff --name-only --relative=desktop -- desktop 2>/dev/null; git ls-files --others --exclude-standard -- desktop 2>/dev/null)
if [[ ${#files[@]} -eq 0 ]]; then
  echo "No changes under desktop/ to release"
  exit 1
fi

echo "=== Creating release $version ==="
python3 .agents/skills/eshos-release/scripts/release.py new "$version" \
  "${notes[@]/#/--note }" \
  "${files[@]/#/--file }"

echo "=== Running release checks ==="
python3 .agents/skills/eshos-release/scripts/release.py check
python3 -B -m unittest tests/releases_test.py

echo "=== Staging and committing ==="
git add README.md updates/"$version".sh updates/releases image/overlay/var/lib/eshos/version
git add "${files[@]/#/desktop/}"
git diff --cached --check
git commit -m "Release eshOS $version: ${notes[0]}"

echo "=== Pushing to GitHub ==="
git push origin main

echo "=== Pushing to GitLab ==="
git push gitlab main

echo "=== Verifying both remotes match ==="
git fetch --all -q
main_sha=$(git rev-parse main)
origin_sha=$(git rev-parse origin/main)
gitlab_sha=$(git rev-parse gitlab/main)

if [[ $main_sha == "$origin_sha" && $main_sha == "$gitlab_sha" ]]; then
  echo "✓ All three remotes at $main_sha"
else
  echo "✗ Mismatch: main=$main_sha origin=$origin_sha gitlab=$gitlab_sha"
  exit 1
fi

echo "=== Verifying live releases endpoint ==="
sleep 3
live=$(curl -fsS "$(cat image/overlay/etc/eshos/update-url)/releases" | tail -1)
if [[ $live == "$version" ]]; then
  echo "✓ Live releases list shows $version"
else
  echo "✗ Live list shows $live (expected $version)"
  exit 1
fi

echo "=== Done. Release $version published ==="