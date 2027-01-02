import io
import runpy
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import patch


link = runpy.run_path(str(Path(__file__).resolve().parents[1] / "desktop/bin/eshos-calendar-link"))


class CalendarLink(unittest.TestCase):
    @patch("urllib.request.build_opener")
    def test_read_and_refresh(self, build):
        feed = b"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nEND:VCALENDAR\r\n"
        response = io.BytesIO(feed)
        response.headers = {"ETag": '"v1"'}
        client = build.return_value
        client.open.return_value = response
        fetch = link["fetch"]
        origin = "https://calendar.example"
        token = "a" * 64
        result = fetch(origin, token, "")
        self.assertEqual(result["ics"], feed.decode())
        self.assertEqual(client.open.call_args.args[0].full_url, f"{origin}/api/eshos/{token}.ics")
        for code, expected in [(304, "ready"), (404, "pending"), (410, "revoked"), (503, "offline")]:
            client.open.side_effect = urllib.error.HTTPError(origin, code, "", {}, None)
            self.assertEqual(fetch(origin, token, result["etag"]), {"status": expected})
            self.assertEqual(client.open.call_args.args[0].get_header("If-none-match"), '"v1"')

    @patch("urllib.request.build_opener")
    def test_html_is_not_an_empty_calendar(self, build):
        build.return_value.open.return_value = io.BytesIO(b"<html>Sign in</html>")
        self.assertEqual(link["fetch"]("https://calendar.example", "a" * 64, ""), {"status": "offline"})

    def test_no_redirects(self):
        self.assertIsNone(link["NoRedirect"]().redirect_request(None, None, 302, "", {}, "https://other.example"))
