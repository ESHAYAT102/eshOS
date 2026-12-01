"""Release scripts run as root in production. Exercise the updater as a user."""
import json
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch


WORKER = Path(__file__).resolve().parents[1] / "image/overlay/usr/lib/eshos/releases"


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.version = self.root / "version"
        self.version.write_text("1.0\n")
        (self.root / "update-url").write_text("https://example.test")
        self.marker = self.root / "first"
        self.ready = self.root / "ready"
        (self.root / "1.1.sh").write_text(f"echo applied >> '{self.marker}'")
        (self.root / "1.2.sh").write_text(f"test -e '{self.ready}'")
        self.publish("# eshOS updates\n1.1\n1.2\n")
        self.update = runpy.run_path(str(WORKER))["update"]
        env = patch.dict(self.update.__globals__, STATE=self.root, CONFIG=self.root,
                         download=self.download)
        env.start()
        self.addCleanup(env.stop)

    def publish(self, listing):
        (self.root / "releases").write_text(listing)

    def download(self, url, dest):
        source = self.root / url.rsplit("/", 1)[1]
        if not source.exists():
            return False
        shutil.copyfile(source, dest)
        return True

    def run_update(self, mode):
        output = StringIO()
        with redirect_stdout(output):
            self.update(mode)
        return output.getvalue()

    def installed(self):
        return self.version.read_text().strip()

    def test_check_apply_retry(self):
        rows = json.loads(self.run_update("check"))
        self.assertEqual([(r["old"], r["new"]) for r in rows], [("1.0", "1.1"), ("1.1", "1.2")])
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_update("apply")
        self.assertEqual(self.installed(), "1.1")
        self.ready.touch()
        self.run_update("apply")
        self.run_update("apply")
        self.assertEqual(self.installed(), "1.2")
        self.assertEqual(self.marker.read_text(), "applied\n")
        self.assertEqual(json.loads(self.run_update("check")), [])

    def test_important_mark(self):
        self.publish("# eshOS updates\n# important: 1.2\n1.1\n1.2\n")
        rows = json.loads(self.run_update("check"))
        self.assertEqual([(r["new"], r["important"]) for r in rows], [("1.1", False), ("1.2", True)])

    def test_nothing_published(self):
        (self.root / "releases").unlink()
        self.assertEqual(json.loads(self.run_update("check")), [])
        self.assertIn("No eshOS releases", self.run_update("apply"))
        self.assertEqual(self.installed(), "1.0")

    def test_empty_list(self):
        self.publish("# eshOS updates\n")
        self.assertEqual(json.loads(self.run_update("check")), [])

    def test_bad_list_runs_nothing(self):
        for listing in ["<html>Sign in</html>\n", "1.2\n1.1\n", "1.1\n1.1\n"]:
            self.publish(listing)
            with self.assertRaises(ValueError):
                self.run_update("apply")
        self.assertFalse(self.marker.exists())

    def test_missing_script(self):
        (self.root / "1.1.sh").unlink()
        with self.assertRaisesRegex(ValueError, "1.1.sh is missing"):
            self.run_update("apply")
        self.assertEqual(self.installed(), "1.0")


if __name__ == "__main__":
    unittest.main()
