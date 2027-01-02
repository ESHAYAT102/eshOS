import datetime as dt
from pathlib import Path
import runpy
import unittest


alarm = runpy.run_path(str(Path(__file__).resolve().parents[1]/"desktop/bin/eshos-alarm"))


class Alarms(unittest.TestCase):
    def setUp(self):
        self.state = dict(alarms=[], ringing=0)
        self.now = int(dt.datetime(2027, 1, 1, 6, 59).timestamp())  # Friday

    def send(self, *args):
        return alarm["update"](self.state, list(args), self.now)

    def test_weekend_and_snooze(self):
        self.send("set", "07:00", "weekdays")
        self.now += 60
        self.send()
        self.assertTrue(self.state["ringing"])
        self.assertEqual(dt.datetime.fromtimestamp(self.state["alarms"][0]["due"]),
                         dt.datetime(2027, 1, 4, 7))
        self.send("snooze")
        self.assertFalse(self.state["ringing"])
        self.now += 540
        self.send()
        self.assertTrue(self.state["ringing"])
        self.send("dismiss")
        self.assertEqual(len(self.state["alarms"]), 1)

    def test_skip_keeps_repeat(self):
        self.send("set", "06:00", "daily")
        self.send("skip-tomorrow")
        self.assertEqual(dt.datetime.fromtimestamp(self.state["alarms"][0]["due"]),
                         dt.datetime(2027, 1, 3, 6))

    def test_custom_days(self):
        self.send("set", "07:00", "Sun,Fri,Tue")
        self.send("set", "07:00", "Tue,Fri,Sun")
        self.assertEqual(len(self.state["alarms"]), 1)
        row = self.state["alarms"][0]
        for day in (1, 3, 5, 8):
            self.assertEqual(dt.datetime.fromtimestamp(row["due"]), dt.datetime(2027, 1, day, 7))
            self.now = row["due"]
            self.send()
            self.send("dismiss")

    def test_single_day_skip(self):
        self.send("set", "07:00", "Fri")
        self.send("skip")
        self.assertEqual(dt.datetime.fromtimestamp(self.state["alarms"][0]["due"]),
                         dt.datetime(2027, 1, 8, 7))
        for days in ("", "Mon,", "Tue,Unknown"):
            with self.assertRaises(ValueError):
                self.send("set", "07:00", days)

    def test_no_duplicate_or_stale_ring(self):
        for _ in range(2):
            self.send("in", "10")
        self.assertEqual(len(self.state["alarms"]), 1)
        self.now += 7200
        self.assertEqual(self.send("show"), "No alarms")

    def test_ambiguous_skip(self):
        for t in ["07:00", "08:00"]:
            self.send("set", t, "tomorrow")
        with self.assertRaises(ValueError):
            self.send("skip-tomorrow")
        self.assertEqual(len(self.state["alarms"]), 2)

    def test_clear_scheduled_alarms(self):
        self.send("set", "07:00", "daily")
        self.send("set", "08:00", "Tue,Fri")
        self.send("in", "30")
        self.send("clear")
        self.assertEqual(self.send("show"), "No alarms")
        self.send("clear")
        self.assertFalse(self.state["alarms"])

    def test_invalid(self):
        for args in [("in", "-1"), ("set", "24:00", "daily"), ("volume", "70"), ("snooze",)]:
            with self.assertRaises(ValueError):
                self.send(*args)
