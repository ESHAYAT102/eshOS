#!/usr/bin/python3 -I
# Passes messages between the browser and the desktop's shell: small ones, one JSON object a line,
# in plain ASCII. The first line names the browser that started this, so the shell can see that a
# window is that browser's. Whatever is larger or not JSON ends it.
import json, os, socket, struct, sys, threading
MOST = 2048
def line(data):
    message = json.loads(data)
    if not isinstance(message, dict) or "browser" in message: raise ValueError
    return json.dumps(message, allow_nan=False).encode()
def back(shell):
    try:
        lines = shell.makefile("rb")
        while (data := lines.readline(MOST + 1)) and len(data) <= MOST:
            data = line(data); sys.stdout.buffer.write(struct.pack("=I", len(data)) + data); sys.stdout.buffer.flush()
    finally: os._exit(0)
def main():
    shell = socket.socket(socket.AF_UNIX); shell.connect(os.environ["XDG_RUNTIME_DIR"] + "/smooth-fullscreen.sock")
    shell.sendall(b'{"browser": %d}\n' % os.getppid())
    threading.Thread(target=back, args=(shell,), daemon=True).start()
    while len(head := sys.stdin.buffer.read(4)) == 4:
        size = struct.unpack("=I", head)[0]
        if size > MOST: sys.exit("smooth fullscreen: a message was too long")
        data = line(sys.stdin.buffer.read(size))
        if len(data) >= MOST: sys.exit("smooth fullscreen: a message was too long")
        shell.sendall(data + b"\n")
try: main()
except (OSError, ValueError) as error: sys.exit("smooth fullscreen: %s" % type(error).__name__)
