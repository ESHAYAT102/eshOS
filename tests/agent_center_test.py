import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "desktop/shell/addons/guilhermerisu.island/addons/agents"))
import agent_center  # noqa: E402
import opencode_live  # noqa: E402


class Questions(unittest.TestCase):
    def test_long_requests_cannot_be_allowed_unread(self):
        short = opencode_live.question([], [{"id": "p", "action": "shell", "resources": ["ls"]}])
        self.assertEqual([o["value"] for o in short["options"]], ["once", "reject"])
        long = opencode_live.question([], [{"id": "p", "action": "shell", "resources": ["x" * 200]}])
        self.assertEqual([o["value"] for o in long["options"]], ["reject"])

    def test_only_offered_open_answers_are_sent(self):
        posts = []
        form = {"id": "f", "fields": [{"key": "go", "type": "boolean"}]}

        def call(path, body=None):
            if body is not None:
                posts.append((path, body))
                return None
            return [form] if path.endswith("/form") else []

        opencode_live.client, old = lambda: call, opencode_live.client
        try:
            for bad in [("ses_1", "other", True), ("ses_1", "f", "yes"), ("ses_1", "f", 1), ("../x", "f", True)]:
                self.assertRaises(ValueError, opencode_live.reply, *bad)
            opencode_live.reply("ses_1", "f", True)
        finally:
            opencode_live.client = old
        self.assertEqual(posts, [("/api/session/ses_1/form/f/reply", {"answer": {"go": True}})])


class Windows(unittest.TestCase):
    def test_parent_window_and_title(self):
        windows = [{"pid": 10, "title": "web", "address": "0x1"}, {"pid": 10, "title": "eshos", "address": "0x2"}]
        parents = {30: 20, 20: 10}
        self.assertEqual(agent_center.pick(windows, "claude", 30, "eshos", parents.get)["address"], "0x2")
        self.assertIsNone(agent_center.pick(windows, "claude", None, "eshos", parents.get))
