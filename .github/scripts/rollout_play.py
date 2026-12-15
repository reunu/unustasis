#!/usr/bin/env python3
"""Start the full production rollout of the staged production draft with the given name."""
import argparse
import json
import os

from publish_play import BASE, request


def promote(track, name):
    releases = track.get("releases", [])
    drafts = [r for r in releases if r.get("status") == "draft"]
    if len(drafts) != 1 or drafts[0].get("name") != name:
        found = [(r.get("name"), r.get("status")) for r in releases]
        raise RuntimeError(f"Expected one production draft named {name}; found {found}")
    return {"track": "production", "releases": [{**drafts[0], "status": "completed"}]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name", required=True)
    args = parser.parse_args()
    token = os.environ["GOOGLE_OAUTH_ACCESS_TOKEN"]
    edit = request(token, "POST", f"{BASE}/edits", b"{}")["id"]
    track = request(token, "GET", f"{BASE}/edits/{edit}/tracks/production")
    body = promote(track, args.name)
    request(token, "PUT", f"{BASE}/edits/{edit}/tracks/production", json.dumps(body).encode())
    request(token, "POST", f"{BASE}/edits/{edit}:commit")
    verify = request(token, "POST", f"{BASE}/edits", b"{}")["id"]
    after = request(token, "GET", f"{BASE}/edits/{verify}/tracks/production").get("releases", [])
    if [(r.get("name"), r.get("status")) for r in after] != [(args.name, "completed")]:
        raise RuntimeError(f"Production track after commit: {after}")
    print(f"Production rollout of {args.name} started: versionCodes {after[0].get('versionCodes')}")


if __name__ == "__main__":
    main()
