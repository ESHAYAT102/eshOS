#!/usr/bin/bash
# eshOS 7.7
# - OpenCode Desktop now comes with two plugins: Stash and Archive Session. Quit OpenCode, open it again and allow them when asked.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# The plugins' own installers, run as each account and never as root. A plugin
# that is already there is the person's own: it stays as it is.
cat >plugins.sh <<'ESHOS_PLUGINS'
set -o pipefail
config=${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}
failed=0
for plugin in stash:opencode-stash archive:opencode-archive-session; do
  [[ -e $config/plugins/${plugin%%:*} ]] && continue
  curl -fsSL --max-time 30 "https://get.eshayat.com/${plugin#*:}/scripts/install.sh" | sh || failed=1
done
exit "$failed"
ESHOS_PLUGINS
plugins=$(<plugins.sh)

while IFS=: read -r user _ uid _ _ home shell; do
  (( uid >= 1000 && uid < 60000 )) && [[ -d $home && $shell != */nologin && $shell != */false ]] || continue
  runuser -u "$user" -- env HOME="$home" bash -c "$plugins" ||
    echo "The OpenCode plugins could not be installed for $user."
done < <(getent passwd)

# For accounts made later. Fetched as nobody, then copied, so that nothing
# downloaded runs as root.
skel=$(mktemp -d)
chown nobody: "$skel"
if runuser -u nobody -- env HOME="$skel" OPENCODE_CONFIG_DIR="$skel/opencode" bash -c "$plugins"; then
  for plugin in stash archive; do
    [[ -e /etc/skel/.config/opencode/plugins/$plugin ]] && continue
    for file in plugin.toml init.js; do
      install -Dm644 "$skel/opencode/plugins/$plugin/$file" "/etc/skel/.config/opencode/plugins/$plugin/$file"
    done
  done
else
  echo "The OpenCode plugins could not be fetched for new accounts."
fi
rm -rf "${skel:?}"
