"""Read-only HTTPS acceptance. No authentication, redirects or write requests."""
import argparse
import json
import re
from http.client import HTTPSConnection, HTTPException


def get(path, media):
    connection = HTTPSConnection("www.laylight.asia", timeout=10)
    try:
        connection.request("GET", path, headers={"Cache-Control": "no-cache"})
        response = connection.getresponse()
        actual = response.getheader("Content-Type", "").split(";")[0]
        if response.status != 200 or actual != media:
            raise ValueError(f"{path}: expected 200 {media}, got {response.status} {actual}")
        return response.read(1_048_576).decode()
    finally:
        connection.close()


def validate(path, media, condition):
    try:
        body = get(path, media)
        if not condition(body):
            raise ValueError("response does not satisfy the release contract")
    except (HTTPException, OSError, ValueError, TypeError, AttributeError) as error:
        print(f"FAIL {path} - {error}")
        return False
    print(f"PASS {path}")
    return True


def ready(body):
    payload = json.loads(body)
    checks = payload.get("checks", {})
    for name in ("database", "redis"):
        if checks.get(name) != "up":
            raise ValueError(f"{name} is missing or not up")
    return payload.get("status") == "ready"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--revision", help="Expected full commit SHA after rollout")
    args = parser.parse_args()
    if args.revision and not re.fullmatch("[0-9a-f]{40}", args.revision):
        parser.error("Expected a full lowercase commit SHA")
    results = [
        validate("/", "text/html", lambda text: 'id="app"' in text),
        validate("/health", "application/json", lambda text: json.loads(text).get("status") == "ok"),
        validate("/health/ready", "application/json", ready),
        validate("/release.json", "application/json",
                 lambda text: re.fullmatch(r"marker-[0-9]+", json.loads(text).get("release", ""))),
    ]
    if args.revision:
        results.append(validate("/revision.txt?" + args.revision, "text/plain",
                                lambda text: text.strip() == args.revision))
    return 0 if all(results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
