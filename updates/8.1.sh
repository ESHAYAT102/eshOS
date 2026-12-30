#!/usr/bin/bash
# eshOS 8.1
# - SSH and Mosh between eshOS desktops ask for the remote sudo password in your local Dynamic Island.
# - The updater skips its initial password prompt when passwordless sudo is enabled.
# - Only answer remote prompts you initiated on a trusted host.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() {
  case "$2" in
    /usr/local/bin/ssh|/usr/local/bin/mosh|/usr/lib/eshos/ssh-island|/etc/ssh/sshd_config.d/91-eshos-island.conf)
      if [[ -e $2 || -L $2 ]]; then
        cat >/dev/null
        return
      fi ;;
  esac
  install -Dm"$1" /dev/stdin "$2"
}

# source: desktop/bin/eshos-update
put 755 /usr/share/eshos/bin/eshos-update <<'ESHOS_FILE'
#!/bin/bash

# eshos:summary=Update everything: Arch packages, AUR packages and flatpaks
# eshos:args=[-y]

set -u

case ${1:-apply} in
  check) exec /usr/lib/eshos/releases check ;;
  apply|-y) ;;
  *) echo "Usage: eshos-update [check|apply|-y]" >&2; exit 2 ;;
esac

step() { printf '\n=== %s ===\n' "$1"; }

# One package job at a time: eshos-apps-install takes the same lock.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/eshos-packages.lock"
flock -n 9 || { echo "Waiting for apps to finish installing..."; flock 9; }

# With both the wheel and passwordless rules, sudo -v can still ask even
# though the update commands need no password. Ignore cached tickets for
# this probe. Each privileged operation still checks its own sudo policy.
if ! /usr/bin/sudo -kn /usr/bin/true 2>/dev/null; then
  sudo -v || exit
  while kill -0 $$ 2>/dev/null && /usr/bin/sudo -n -v 2>/dev/null; do
    sleep 30 </dev/null >/dev/null 2>&1
  done 9>&- &
  trap 'kill $! 2>/dev/null' EXIT
fi

if [[ -f /etc/snapper/configs/root ]]; then
  step "Snapshot"
  sudo snapper -c root create -c number -d "Before update" || exit
fi

step "eshOS releases"
# A shell restart during a migration must not terminate the release worker.
release_status=0
sudo systemd-run --wait --collect --unit=eshos-release-update /usr/lib/eshos/releases apply || release_status=$?
if (( release_status )); then
  echo "Could not complete the eshOS release check or update. See journalctl -u eshos-release-update." >&2
fi

step "System packages"
sudo pacman -Syu --noconfirm || exit

if command -v yay >/dev/null; then
  step "AUR packages"
  yay -Sua --noconfirm --answerclean None --answerdiff None \
    --answeredit None --answerupgrade None || exit
  # Drop the downloads and built packages, over a gigabyte for some apps, and
  # keep the recipes. (yay's --cleanafter leaves most of it.)
  for recipe in "${XDG_CACHE_HOME:-$HOME/.cache}"/yay/*/; do
    [[ ! -d $recipe.git ]] || git -C "$recipe" clean -qffdx
  done
fi

if command -v flatpak >/dev/null; then
  step "Flatpaks"
  flatpak update -y || exit
fi

eshos-hook post-update

# New shell files only take effect in a fresh shell. Detached, because the
# terminal this runs in may be a child of the shell being restarted.
restart_shell() {
  printf '\nRestarting the shell...\n'
  setsid -f eshos-restart-shell >/dev/null 2>&1 </dev/null || true
}

if (( release_status )); then
  restart_shell
  exit "$release_status"
fi

printf '\nAll updates finished.\n'
restart_shell
ESHOS_FILE

# source: desktop/root/usr/local/bin/mosh
put 755 /usr/local/bin/mosh <<'ESHOS_FILE'
#!/bin/bash
# A plain Mosh login, including "mosh -- host command ...".
# Leave custom transports, server options and non-desktop sessions alone.
plain() { exec /usr/bin/mosh "$@"; }
bridge=/usr/lib/eshos/ssh-island
[[ -t 0 && -t 1 && -n ${WAYLAND_DISPLAY:-} && -d ${XDG_RUNTIME_DIR:-} &&
   -z ${SSH_CONNECTION:-} && -x $bridge ]] || plain "$@"
host=${1:-}
[[ $host != -- ]] || host=${2:-}
[[ $host =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]] || plain "$@"
exec "$bridge" --mosh "$host" "$@"
ESHOS_FILE

# source: desktop/root/usr/lib/eshos/ssh-island
put 755 /usr/lib/eshos/ssh-island <<'ESHOS_FILE'
#!/usr/bin/python3 -I
"""One private OpenSSH stream-local forward per interactive desktop login."""
import getpass
from contextlib import contextmanager
import os
import re
import secrets
import select
import socket
import subprocess
import sys
import tempfile
import warnings


def ask():
    # Invoked by sudo as the calling user. A missing bridge can fall back
    # to this login's tty. Cancellation must never produce a second prompt.
    key = os.environ.get("ESHOS_ISLAND_ID", "")
    if not re.fullmatch("[0-9a-f]{32}", key):
        return 1
    with socket.socket(socket.AF_UNIX) as channel:
        try:
            channel.settimeout(6)
            channel.connect("/tmp/eshos-" + key)
            channel.sendall(b"sudo\n")
            status = channel.recv(1)
        except OSError:
            status = b""
        if status == b"P":
            channel.settimeout(620)
            stream = channel.makefile("rb")
            status = stream.read(1)
            if status == b"A":
                line = stream.readline(4096)
                if not line.endswith(b"\n"):
                    return 1
                sys.stdout.buffer.write(line)
                return 0
            if status != b"T":
                return 1
        if status not in (b"", b"T"):
            return 1
    # Never allow getpass to fall back to echoing the input.
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        print(getpass.getpass("Remote sudo password: "))
    return 0


def respond(channel, host, session, transport):
    channel.settimeout(2)
    if channel.makefile("rb").readline(6) != b"sudo\n":
        return
    if os.tcgetpgrp(0) != os.getpgrp():
        channel.sendall(b"T")
        return
    channel.sendall(b"P")
    with subprocess.Popen(["/usr/bin/eshos-askpass", "--ssh-island", host, transport],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE) as prompt:
        while prompt.poll() is None:
            if session.poll() is not None or select.select([channel], [], [], .1)[0]:
                prompt.terminate()
                return
        if prompt.returncode == 0:
            channel.sendall(b"A" + prompt.stdout.readline(4096))
        elif prompt.returncode == 75:
            channel.sendall(b"T")


@contextmanager
def connection(args, host, key, forward, mosh):
    env = "SetEnv=ESHOS_ISLAND_ID=" + key
    if not mosh:
        with subprocess.Popen(["/usr/bin/ssh", "-o", env, "-R", forward, *args]) as ssh:
            yield ssh
        return

    # Mosh closes its bootstrap SSH session before starting the UDP client.
    # Pass only the session ID through bootstrap. Keep the forward on a
    # separate non-interactive connection, never a second password prompt.
    tunnel = ["/usr/bin/ssh", "-NT", "-S", "none", "-oBatchMode=yes",
              "-oConnectTimeout=8", "-oServerAliveInterval=10",
              "-oServerAliveCountMax=2", "-oExitOnForwardFailure=yes",
              "-R", forward, host]
    with subprocess.Popen(tunnel, stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as ssh:
        try:
            cmd = ["/usr/bin/mosh", "--ssh=/usr/bin/ssh -o " + env, *args]
            with subprocess.Popen(cmd) as client:
                yield client
        finally:
            if ssh.poll() is None:
                ssh.terminate()


def login(args, mosh=False):
    host = args[0] if mosh else args[-1]
    if mosh:
        args = args[1:]
    key = secrets.token_hex(16)
    with tempfile.TemporaryDirectory(dir=os.environ["XDG_RUNTIME_DIR"]) as folder:
        path = folder + "/ask"
        with socket.socket(socket.AF_UNIX) as listener:
            listener.bind(path)
            listener.listen(1)
            listener.settimeout(.3)
            forward = f"/tmp/eshos-{key}:{path}"
            with connection(args, host, key, forward, mosh) as session:
                while session.poll() is None:
                    try:
                        channel, _ = listener.accept()
                        with channel:
                            respond(channel, host, session, "Mosh" if mosh else "SSH")
                    except OSError:
                        continue
                return session.returncode


if __name__ == "__main__":
    try:
        if sys.argv[1:2] == ["--mosh"]:
            sys.exit(login(sys.argv[2:], mosh=True))
        sys.exit(login(sys.argv[2:]) if sys.argv[1:2] == ["--login"] else ask())
    except (OSError, EOFError, KeyboardInterrupt, getpass.GetPassWarning):
        sys.exit(1)
ESHOS_FILE

# source: desktop/root/usr/local/bin/ssh
put 755 /usr/local/bin/ssh <<'ESHOS_FILE'
#!/bin/bash
# Only interactive desktop logins. Leave transports (git, scp, rsync),
# commands, forwarding and custom SSH options entirely to OpenSSH.
plain() { exec /usr/bin/ssh "$@"; }
bridge=/usr/lib/eshos/ssh-island
[[ -t 0 && -t 1 && -n ${WAYLAND_DISPLAY:-} && -d ${XDG_RUNTIME_DIR:-} &&
   -z ${SSH_CONNECTION:-} && -x $bridge ]] || plain "$@"
login() {
  while (( $# > 1 )); do
    case $1 in
      -p|-i|-l|-J) shift 2 ;;
      -t|-4|-6|-A|-a|-X|-x|-Y|-C|-p?*|-i?*|-l?*|-J?*) shift ;;
      *) return 1 ;;
    esac
  done
  [[ $# == 1 && $1 =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@:-]*$ ]]
}
login "$@" || plain "$@"
exec "$bridge" --login "$@"
ESHOS_FILE

# source: desktop/root/usr/local/bin/sudo
put 755 /usr/local/bin/sudo <<'ESHOS_FILE'
#!/bin/bash
# sudo, asking for its password in the notch: from any terminal, script or tool.
# The terminal prompt is used only when the notch cannot be reached. A call that
# already says how to ask, or not to ask, is passed on as it is.

real=/usr/bin/sudo
askpass=/usr/bin/eshos-askpass

notch() {
  [[ -n ${WAYLAND_DISPLAY:-} && -x $askpass ]] &&
    pgrep -u "$UID" -f '^quickshell .*-p /usr/share/eshos/shell$' >/dev/null
}

# Look at sudo's own options only: everything from the command on is its business.
value=false
for argument in "$@"; do
  if $value; then
    value=false
    continue
  fi
  case $argument in
    --) break ;;
    --stdin | --askpass | --non-interactive | --help | --version | --list | --reset-timestamp | --remove-timestamp)
      exec "$real" "$@"
      ;;
    --chdir | --chroot | --close-from | --command-timeout | --group | --host | --other-user | --prompt | --role | --type | --user)
      value=true
      ;;
    --*) ;;
    -h) exec "$real" "$@" ;;
    -?*)
      flags=${argument#-}
      for (( i = 0; i < ${#flags}; i++ )); do
        case ${flags:i:1} in
          S | A | n | V | l | k | K) exec "$real" "$@" ;;
          C | D | R | T | U | g | h | p | r | t | u)
            # Takes a value: the rest of this word, or else the next one.
            (( i + 1 < ${#flags} )) || value=true
            break
            ;;
        esac
      done
      ;;
    *=*) ;;
    *) break ;;
  esac
done

if [[ -n ${SSH_CONNECTION:-} ]]; then
  bridge=/usr/lib/eshos/ssh-island
  if [[ -n ${SSH_TTY:-} && -x $bridge && ${ESHOS_ISLAND_ID:-} =~ ^[a-f0-9]{32}$ &&
        -S /tmp/eshos-$ESHOS_ISLAND_ID && -O /tmp/eshos-$ESHOS_ISLAND_ID ]]; then
    SUDO_ASKPASS=$bridge exec "$real" -A "$@"
  fi
elif notch; then
  SUDO_ASKPASS=$askpass exec "$real" -A "$@"
fi
exec "$real" "$@"
ESHOS_FILE

# source: desktop/bin/eshos-askpass
put 755 /usr/share/eshos/bin/eshos-askpass <<'ESHOS_FILE'
#!/usr/bin/env bash
# sudo's askpass helper: shows the password prompt in the
# island (see the Password Prompt addon) and prints what's typed. Used as
# SUDO_ASKPASS by the `sudo` wrapper (/usr/local/bin/sudo). Without
# the island answering within a moment it asks on the terminal instead.
prompt="${1:-Password:}"
dir="${XDG_RUNTIME_DIR:-/tmp}/eshos-polkit"
state="$dir/askpass-state.json" reply="$dir/askpass-reply.json" memo="$dir/askpass-last"

ask_terminal() {
  [[ -r /dev/tty ]] || exit 1
  printf '%s ' "$prompt" >/dev/tty
  IFS= read -rs pw </dev/tty || exit 1
  printf '\n' >/dev/tty
  printf '%s\n' "$pw"
  exit 0
}

[[ -d $dir ]] || { umask 077; mkdir -p "$dir"; }
umask 077
parent=$PPID
# What sudo is running, as the label.
cmdline=$(tr '\0' ' ' < "/proc/$parent/cmdline" 2>/dev/null | sed -E 's/^(\S*\/)?sudo( +-[A-Za-z-]+)* +//; s/ +$//')
label="sudo ${cmdline:-}"
remote=false
if [[ $prompt == --ssh-island && ${2:-} =~ ^[a-zA-Z0-9_.@:-]+$ ]]; then
  remote=true
  transport=SSH
  [[ ${3:-} == Mosh ]] && transport=Mosh
  label="$transport · $2 · remote sudo password"
fi
# Local and SSH requests share one island field.
exec 8>"$dir/askpass.lock"
if ! flock -n 8; then
  $remote && exit 75
  ask_terminal
fi
seq=$(( $(date +%s%N) / 1000000 % 2000000000 ))

publish() {  # publish <active> <error>
  printf '{"seq":%s,"active":%s,"label":%s,"fingerprint":false,"submitted":false,"error":%s,"responseRequired":true,"responseVisible":false}\n' \
    "$seq" "$1" "$(jq -Rn --arg l "$label" '$l')" "$2" > "$state"
}
finish() { publish false false; : > "$reply"; }
trap finish EXIT

: > "$reply"
# Asked again for the same sudo: the last password was wrong.
failed=false
[[ -r $memo && "$(cat "$memo")" == "$parent" ]] && failed=true
printf '%s' "$parent" > "$memo"
if $failed; then
  publish true true
  sleep 1.3
fi
# A face scan runs ahead of this prompt (Glance). If one has just failed, let
# the island finish shaking its head before the prompt takes its place.
if journalctl --user -u glanced --since "-2s" -o cat 2>/dev/null \
   | grep -Eq 'scan: (no_match|spoof_denied|timed_out|no_face|error)'; then
  sleep 0.8
fi
publish true false

# The island acknowledges within a moment, or the terminal is used.
deadline=$(( $(date +%s) + 1 ))
answered=false
for _ in $(seq 1 20); do
  if jq -e --argjson s "$seq" '.seq == $s and .action == "ack"' "$reply" >/dev/null 2>&1; then answered=true; break; fi
  sleep 0.05
done
$answered || { trap - EXIT; publish false false; $remote && exit 75; ask_terminal; }

# Wait for the answer (10 minutes at most).
for _ in $(seq 1 6000); do
  action=$(jq -r --argjson s "$seq" 'select(.seq == $s) | .action // empty' "$reply" 2>/dev/null)
  case "$action" in
    submit)
      jq -r '.password' "$reply"
      exit 0 ;;
    cancel)
      rm -f "$memo"
      exit 1 ;;
  esac
  sleep 0.1
done
exit 1
ESHOS_FILE

# source: image/overlay/etc/ssh/sshd_config.d/91-eshos-island.conf
put 644 /etc/ssh/sshd_config.d/91-eshos-island.conf <<'ESHOS_FILE'
# A random socket name for this login only. Never accept SUDO_ASKPASS.
AcceptEnv ESHOS_ISLAND_ID
ESHOS_FILE

# Every command is also in /usr/bin.
ln -sfn ../share/eshos/bin/eshos-update /usr/bin/eshos-update
ln -sfn ../share/eshos/bin/eshos-askpass /usr/bin/eshos-askpass

if systemctl is-active --quiet sshd.service; then
  sshd -t && systemctl reload sshd.service
fi
