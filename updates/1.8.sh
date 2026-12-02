#!/usr/bin/bash
# eshOS 1.8
# - SSH is enabled using your existing account password. Mosh connections are supported, and existing SSH authentication rules are preserved.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# Honor an explicit opt-out and any existing SSH authentication policy.
case $(systemctl is-enabled sshd.service 2>/dev/null || true) in
  masked|masked-runtime) exit 0 ;;
esac

config=/etc/ssh/sshd_config.d/90-eshos-login.conf
ssh-keygen -A
sshd -t
if [[ ! -e $config && ! -L $config ]] &&
   sshd -T | grep -ixF 'passwordauthentication yes' >/dev/null; then
# source: image/overlay/etc/ssh/sshd_config.d/90-eshos-login.conf
put 644 /etc/ssh/sshd_config.d/90-eshos-login.conf <<'ESHOS_FILE'
# Use the existing login password through PAM. Earlier local drop-ins may
# disable password login, including the eshOS key-only setup.
PasswordAuthentication yes
PermitEmptyPasswords no
PermitRootLogin prohibit-password
ESHOS_FILE
fi

sshd -t
ufw limit 22/tcp comment eshos-sshd
ufw allow 60000:61000/udp comment eshos-mosh
systemctl enable sshd.service
systemctl reload-or-restart sshd.service
