"""Exercise first login and the 8.6 migration without running a release as root."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
RELEASE = (ROOT / "updates/8.6.sh").read_text()
SETUP = ROOT / "desktop/bin/eshos-hex-setup"
STOCK = 'bind("SUPER + X", "Dictation", "eshos-app-or-choose voxtype voxtype record toggle")\n'


class HexTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.env = {"HOME": tmp.name, "PATH": os.defpath}
        self.path = self.home / ".config/hypr/bindings.lua"
        self.path.parent.mkdir(parents=True)

    def migrate(self, text):
        self.path.write_text(text)
        code = RELEASE.split("<<'PY' || echo", 1)[1].split("\n", 1)[1].split("\nPY\n", 1)[0]
        for _ in range(2):
            subprocess.run(["python3", "-I", "-c", code], env=self.env, check=True)
        return self.path.read_text()

    def test_native_shortcuts(self):
        expected = (ROOT / "desktop/skel/.config/hypr/bindings.lua").read_text()
        self.assertEqual(self.migrate(STOCK), "".join(
            line for line in expected.splitlines(True) if "anomaly.hex:" in line))

    def test_preserve_custom_shortcuts(self):
        custom = 'bind("ALT + CTRL + V", "Custom", "other")\n'
        self.assertEqual(self.migrate(custom), custom)
        result = self.migrate(STOCK + custom)
        self.assertIn(custom, result)
        self.assertNotIn("anomaly.hex:paste-last", result)

    def test_settings_are_defaults(self):
        subprocess.run([SETUP], env=self.env, check=True)
        path = self.home / ".local/share/hex/settings.json"
        settings = json.loads(path.read_text())
        self.assertEqual(settings["transcription"]["model"], "parakeet_unified_en")
        self.assertEqual(settings["recording_audio_behavior"], "do_nothing")
        self.assertFalse(settings["labs"]["keep_on_clipboard"])
        path.write_text('{"custom":true}')
        subprocess.run([SETUP], env=self.env, check=True)
        self.assertEqual(path.read_text(), '{"custom":true}')
