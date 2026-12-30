import runpy
import unittest
from pathlib import Path

recall = runpy.run_path(str(Path(__file__).resolve().parents[1] / "desktop/bin/eshos-desktop-recall"))


def window(name, workspace, **more):
    return dict({"class": name, "workspace": {"id": workspace}, "title": "secret title", "pid": 5}, **more)


class Recall(unittest.TestCase):
    def test_snapshot_keeps_no_titles_and_skips_helpers(self):
        saved = recall["snapshot"]([window("firefox", 3), window("org.eshos.btop", 1),
                                    window("com.mitchellh.ghostty", 11)], lambda pid: ["/srv/work"])
        self.assertEqual(saved, [{"class": "firefox", "workspace": "3"},
                                 {"class": "com.mitchellh.ghostty", "workspace": "11", "folder": "/srv/work"}])

    def test_launches_only_what_is_missing(self):
        apps = [("firefox", "", "firefox %u"), ("chat", "", "eshos-launch-webapp https://chat.example.com/x")]
        saved = [{"class": "firefox", "workspace": "1"}, {"class": "firefox", "workspace": "2"},
                 {"class": "chrome-chat.example.com__x-Default", "workspace": "4"},
                 {"class": "unknown", "workspace": "1"}]
        commands, waiting = recall["launches"](saved, [], apps)
        self.assertEqual(commands, [["uwsm-app", "--", "firefox.desktop"], ["uwsm-app", "--", "chat.desktop"]])
        self.assertEqual([w["workspace"] for w in waiting], ["1", "2", "4"])
        commands, waiting = recall["launches"](saved[:1], [{"class": "firefox"}], apps)
        self.assertEqual((commands, waiting), ([], []))


if __name__ == "__main__":
    unittest.main()
