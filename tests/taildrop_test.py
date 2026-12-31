import os
from pathlib import Path
import subprocess
import tempfile
import unittest


HELPER = Path(__file__).resolve().parents[1] / "desktop/default/taildrop.sh"


class TaildropTest(unittest.TestCase):
    def run_transfer(self, action, failure="", cancel=False, persistent=False):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, script in {
                "tailscale": """
printf '%q ' "$@" >>calls
echo >>calls
if [[ $failure && ( ! -e approved || $persistent == yes ) ]]; then
  [[ $2 == get ]] && echo 'moved 0/0 files'
  echo "$failure" >&2
  exit 1
fi
echo 'moved 1/1 files'
""",
                "sudo": """
echo "$*" >>prompts
[[ $cancel == no ]] || exit 1
touch approved
""",
            }.items():
                tool = root / name
                tool.write_text("#!/bin/bash\n" + script)
                tool.chmod(0o755)
            env = dict(os.environ, PATH=tmp + ":/usr/bin", failure=failure,
                       cancel="yes" if cancel else "no", persistent="yes" if persistent else "no")
            result = subprocess.run(["bash", HELPER, action, "--", "two words", "peer:"],
                                    env=env, cwd=root, text=True, capture_output=True)
            calls = (root / "calls").read_text().splitlines()
            self.assertEqual(len(set(calls)), 1)
            prompts = root / "prompts"
            if prompts.exists():
                user = subprocess.check_output(["id", "-un"], text=True).strip()
                self.assertEqual(prompts.read_text(), f"/usr/bin/tailscale set --operator={user}\n")
            return result, len(calls), prompts.exists()

    def test_retry(self):
        for action, prefix in [("cp", ""), ("get", "getting WaitingFiles: ")]:
            result, calls, prompted = self.run_transfer(action, prefix + "Access denied: file access denied")
            self.assertEqual((result.returncode, calls, prompted), (0, 2, True))
            self.assertEqual(result.stdout.strip(), "moved 1/1 files")

    def test_limits(self):
        denied = "Access denied: file access denied"
        for failure, cancel, persistent, expected in [
            ("", False, False, (0, 1, False)),
            ("open file: permission denied", False, False, (1, 1, False)),
            (denied, True, False, (1, 1, True)),
            (denied, False, True, (1, 2, True)),
        ]:
            result, calls, prompted = self.run_transfer("cp", failure, cancel, persistent)
            self.assertEqual((result.returncode, calls, prompted), expected)
