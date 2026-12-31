"""Run the real read-only acceptance logic against offline HTTP fixtures."""
import io
import runpy
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("check-live.py")
REVISION = "a" * 40


class LiveChecks(unittest.TestCase):
    def setUp(self):
        self.routes = {
            "/": ("text/html", '<div id="app"></div>'),
            "/health": ("application/json", '{"status":"ok"}'),
            "/health/ready": (
                "application/json",
                '{"status":"ready","checks":{"database":"up","redis":"up"}}',
            ),
            "/release.json": ("application/json", '{"release":"marker-001"}'),
            f"/revision.txt?{REVISION}": ("text/plain", REVISION),
        }

    def run_checks(self):
        with (
            patch("http.client.HTTPSConnection") as https,
            patch.object(sys, "argv", [str(SCRIPT), "--revision", REVISION]),
            redirect_stdout(io.StringIO()),
            self.assertRaises(SystemExit) as result,
        ):
            def respond(method, path, headers):
                self.assertEqual(method, "GET")
                media, body = self.routes[path]
                response = https.return_value.getresponse.return_value
                response.status = 200
                response.getheader.return_value = media
                response.read.return_value = body.encode()

            https.return_value.request.side_effect = respond
            runpy.run_path(str(SCRIPT), run_name="__main__")
        return result.exception.code

    def test_valid_release(self):
        self.assertEqual(self.run_checks(), 0)

    def test_empty_or_failed_dependency(self):
        for checks in ('{}', '{"database":"up","redis":"down"}'):
            self.routes["/health/ready"] = (
                "application/json", '{"status":"ready","checks":' + checks + '}'
            )
            self.assertEqual(self.run_checks(), 1)

    def test_wrong_revision(self):
        self.routes[f"/revision.txt?{REVISION}"] = ("text/plain", "b" * 40)
        self.assertEqual(self.run_checks(), 1)

    def test_spa_fallback(self):
        self.routes["/release.json"] = self.routes["/"]
        self.assertEqual(self.run_checks(), 1)


if __name__ == "__main__":
    unittest.main()
