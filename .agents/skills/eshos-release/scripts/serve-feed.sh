#!/usr/bin/env bash
# Run as root INSIDE a test virtual machine, never on a real one. Serves the
# release folder in /root/feed over HTTPS and points this machine's updates at
# it, so releases can be tried before they are pushed.
set -euo pipefail
[[ $(systemd-detect-virt) != none ]] || { echo "This is not a virtual machine." >&2; exit 1; }
cd /root
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost \
  -keyout key.pem -out cert.pem 2>/dev/null
trust anchor --store cert.pem
update-ca-trust
cat >serve.py <<'PY'
import functools, http.server, ssl
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory="/root/feed")
server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain("/root/cert.pem", "/root/key.pem")
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
PY
systemd-run --quiet --unit=eshos-test-feed python3 /root/serve.py
echo https://localhost:8443 >/etc/eshos/update-url
sleep 2
/usr/lib/eshos/releases check
