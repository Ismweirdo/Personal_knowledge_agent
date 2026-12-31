"""Exercise only the disposable local gateway. Never send test writes to a URL."""
import json
import os
import re
import sys
import time
from http.client import HTTPConnection
from pathlib import Path

port, phase = sys.argv[1:]
if os.environ.get("GITHUB_ACTIONS") != "true":
    raise SystemExit("Requires a disposable CI runner")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def request(path, status=200, data=None, token=None, kind="application/json"):
    # No redirects, inherited proxy or remote target. Never log response bodies or tokens.
    conn = HTTPConnection("127.0.0.1", int(port), timeout=7)
    headers = {}
    if token:
        headers["Authorization"] = "Bearer " + token
    if data is not None:
        headers["Content-Type"] = "application/json"
    try:
        conn.request("POST" if data is not None else "GET", path,
                     json.dumps(data) if data is not None else None, headers)
        response = conn.getresponse()
        require(response.status == status, f"{path} got {response.status}, expected {status}")
        media = response.getheader("Content-Type", "").split(";")[0]
        require(not kind or media == kind, f"{path} unexpected media type: {media}")
        body = response.read().decode()
        return json.loads(body) if kind == "application/json" else body
    finally:
        conn.close()


def probe(failed=None):
    checks = {"database": "up", "redis": "up"}
    if failed:
        checks[failed] = "down"
    actual = request("/health/ready", 503 if failed else 200)
    require(actual["status"] == ("not_ready" if failed else "ready"), "Incorrect ready status")
    require(actual["checks"] == checks, f"Expected {checks}, got {actual.get('checks')}")
    require(request("/health")["status"] == "ok", "Liveness failed")


def wait_ready():
    for attempt in range(10):
        try:
            probe()
            return
        except (OSError, RuntimeError):
            if attempt == 9:
                raise
            time.sleep(1)


def business(create):
    base = "/api/v1/knowledge-bases"
    require(request(base, 401)["code"] == "AUTH_REQUIRED", "Expected unauthenticated request")
    session = request("/api/v1/auth/admin/login", data={
        "username": "rehearsal", "password": os.environ["CI_ADMIN_PASSWORD"]
    })
    token = session["access_token"]
    require(request("/api/v1/auth/me", token=token)["role"] == "ADMIN", "Unexpected role")
    name = "ci-" + os.environ["GITHUB_SHA"]
    if create:
        row = request(base, 201, data={"name": name}, token=token)
        require(row["name"] == name and not row["is_published"], "Incorrect create result")
    rows = request(base, token=token)
    require([row["name"] for row in rows] == [name], "Knowledge base did not persist")


if phase == "baseline":
    wait_ready()
    html = request("/", kind="text/html")
    require('id="app"' in html, "Missing app mount")
    asset = re.search(r'src="(/assets/[^"]+\.js)"', html)
    require(asset and request(asset[1], kind="application/javascript").strip(), "Missing JS")
    require(request("/revision.txt", kind="text/plain").strip() == os.environ["GITHUB_SHA"],
            "Wrong image revision")
    marker = json.loads(Path("../frontend/public/release.json").read_text())
    require(request("/release.json") == marker, "Release marker mismatch")
    request("/metrics", 404, kind=None)
elif phase in ("business", "persisted"):
    business(phase == "business")
elif phase in ("redis-down", "postgres-down"):
    probe("redis" if phase == "redis-down" else "database")
elif phase in ("redis-restored", "postgres-restored"):
    wait_ready()
else:
    raise SystemExit("Unknown phase")
print(f"PASS {phase}")
