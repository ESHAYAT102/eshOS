import runpy
import unittest
from pathlib import Path

clip = runpy.run_path(str(Path(__file__).resolve().parents[1] / "desktop/bin/eshos-universal-clipboard"))


class Clipboard(unittest.TestCase):
    def test_exact_data(self):
        for data in [b"text/plain;charset=utf-8\nhello\n\n", b"image/png\n\x89PNG\r\n\x1a\n\0"]:
            self.assertEqual(b"\n".join(clip["validate"](data)), data)
        for bad in [b"image/png\nbad", b"text/plain;charset=utf-8\n\0", b"bad", b"text/plain;charset=utf-8\n\xff"]:
            self.assertRaises(ValueError, clip["validate"], bad)

    def test_destination(self):
        peer = dict(HostName="desk", TailscaleIPs=["100.72.3.4"], Online=True)
        status = dict(BackendState="Running", Peer={"one": peer})
        self.assertEqual(clip["destination"]("me@desk", status), "me@100.72.3.4")
        for name in ["unknown", "-o@desk", "127.0.0.1"]:
            self.assertRaises(ValueError, clip["destination"], name, status)
        status["Peer"]["two"] = peer
        self.assertRaises(ValueError, clip["destination"], "desk", status)
