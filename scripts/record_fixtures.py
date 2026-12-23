#!/usr/bin/env python3
"""Seed a local Audiobookshelf and record the responses Unfold's tests read.

Run against a throwaway server on 127.0.0.1 (never a real one): it creates the root user, a
"demo" user and an "Audiobooks" library over FOLDER, scans it, starts playback on the multi-file
book, then writes each response to UnfoldKit's test fixtures with tokens and paths replaced.

    scripts/make_test_audio.sh build/abs-books
    python3 scripts/record_fixtures.py http://127.0.0.1:13378 /abs/path/to/build/abs-books

Stdlib only. Passwords are made per run and not kept.
"""
import json
import pathlib
import re
import secrets
import sys
import time
import urllib.request

OUT = pathlib.Path(__file__).resolve().parent.parent / "UnfoldKit/Tests/UnfoldKitTests/Fixtures"
ACCESS, REFRESH = "test-access-token", "test-refresh-token"


def call(base, method, path, body=None, token=None, headers=None):
    req = urllib.request.Request(base + path, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    data = json.dumps(body).encode() if body is not None else None
    with urllib.request.urlopen(req, data, timeout=30) as resp:
        raw = resp.read()
        return json.loads(raw) if raw.strip().startswith((b"{", b"[")) else raw.decode()


def scrub(obj, secrets_seen, folder):
    text = json.dumps(obj, indent=2, sort_keys=True)
    for value, name in secrets_seen:
        text = text.replace(value, name)
    text = text.replace(folder, "/audiobooks")
    text = re.sub(r'"/(home|Users|root|tmp)/[^"]*"', '"/data/path"', text)
    text = re.sub(r"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+", ACCESS, text)
    return text + "\n"


def main():
    base, folder = sys.argv[1].rstrip("/"), str(pathlib.Path(sys.argv[2]).resolve())
    if not re.match(r"^http://(127\.0\.0\.1|localhost):\d+$", base):
        sys.exit("record_fixtures: refusing anything but a local server on 127.0.0.1 or localhost")
    root_pw, demo_pw = secrets.token_urlsafe(12), secrets.token_urlsafe(12)
    call(base, "POST", "/init", {"newRoot": {"username": "root", "password": root_pw}})
    root = call(base, "POST", "/login", {"username": "root", "password": root_pw}, headers={"x-return-tokens": "true"})
    rt = root["user"]["accessToken"]
    lib = call(base, "POST", "/api/libraries", {"name": "Audiobooks", "folders": [{"fullPath": folder}], "mediaType": "book"}, rt)
    call(base, "POST", "/api/users", {"username": "demo", "password": demo_pw, "type": "user", "isActive": True,
                                      "permissions": {"accessAllLibraries": True, "accessAllTags": True}}, rt)
    call(base, "POST", f"/api/libraries/{lib['id']}/scan", None, rt)
    time.sleep(5)

    seen = [(rt, ACCESS), (root['user']['refreshToken'], REFRESH + "-root")]
    files = {}
    files["status.json"] = call(base, "GET", "/status")
    login = call(base, "POST", "/login", {"username": "demo", "password": demo_pw}, headers={"x-return-tokens": "true"})
    seen += [(login["user"]["accessToken"], ACCESS), (login["user"]["refreshToken"], REFRESH)]
    files["login.json"] = login
    tok = login["user"]["accessToken"]
    refreshed = call(base, "POST", "/auth/refresh", None, headers={"x-refresh-token": login["user"]["refreshToken"]})
    seen += [(refreshed["user"]["accessToken"], ACCESS), (refreshed["user"]["refreshToken"], REFRESH + "-2")]
    files["refresh.json"] = refreshed
    tok = refreshed["user"]["accessToken"]
    files["libraries.json"] = call(base, "GET", "/api/libraries", None, tok)
    q = "sort=media.metadata.title&minified=1&limit=1"
    files["items-page-0.json"] = call(base, "GET", f"/api/libraries/{lib['id']}/items?{q}&page=0", None, tok)
    files["items-page-1.json"] = call(base, "GET", f"/api/libraries/{lib['id']}/items?{q}&page=1", None, tok)
    multi = next(i for p in ("items-page-0.json", "items-page-1.json") for i in files[p]["results"]
                 if i["media"]["metadata"]["title"] == "Three Parts")
    device = {"deviceId": "test-device", "clientName": "Unfold", "clientVersion": "0.1.0",
              "manufacturer": "Apple", "model": "iPhone"}
    play = call(base, "POST", f"/api/items/{multi['id']}/play",
                {"deviceInfo": device, "forceDirectPlay": True, "mediaPlayer": "AVPlayer",
                 "supportedMimeTypes": ["audio/mpeg", "audio/mp4", "audio/x-m4b", "audio/aac", "audio/flac"]}, tok)
    files["play.json"] = play
    call(base, "POST", f"/api/session/{play['id']}/sync", {"currentTime": 61.5, "timeListened": 61.5, "duration": play["duration"]}, tok)
    call(base, "POST", f"/api/session/{play['id']}/close", {"currentTime": 61.5, "timeListened": 0, "duration": play["duration"]}, tok)
    files["items-in-progress.json"] = call(base, "GET", "/api/me/items-in-progress", None, tok)
    files["bookmark-create.json"] = call(base, "POST", f"/api/me/item/{multi['id']}/bookmark",
                                         {"time": 61.5, "title": "Where the bell rings"}, tok)
    files["listening-stats.json"] = call(base, "GET", "/api/me/listening-stats", None, tok)
    single = next(i for p in ("items-page-0.json", "items-page-1.json") for i in files[p]["results"]
                  if i["media"]["metadata"]["title"] == "A Short Tone")
    now_ms = int(time.time() * 1000)
    files["session-local.json"] = call(base, "POST", "/api/session/local", {
        "id": "play_local_test-offline-session", "libraryItemId": single["id"], "mediaType": "book",
        "displayTitle": "A Short Tone", "displayAuthor": "Ada Example", "duration": single["media"]["duration"],
        "playMethod": 3, "mediaPlayer": "AVPlayer", "deviceInfo": device, "startTime": 0, "currentTime": 30,
        "timeListening": 30, "startedAt": now_ms - 30000, "updatedAt": now_ms}, tok)
    files["me.json"] = call(base, "GET", "/api/me", None, tok)
    files["users.json"] = call(base, "GET", "/api/users", None, rt)
    files["users-online.json"] = call(base, "GET", "/api/users/online", None, rt)
    created = call(base, "POST", "/api/users", {"username": "reader", "password": secrets.token_urlsafe(12),
                                               "type": "user", "isActive": True,
                                               "permissions": {"accessAllLibraries": True, "accessAllTags": True}}, rt)
    files["user-create.json"] = created
    files["user-update.json"] = call(base, "PATCH", f"/api/users/{created['user']['id']}",
                                     {"isActive": False, "permissions": {"download": False}}, rt)
    files["item-expanded.json"] = call(base, "GET", f"/api/items/{multi['id']}?expanded=1&include=progress", None, tok)

    OUT.mkdir(parents=True, exist_ok=True)
    for name, obj in files.items():
        (OUT / name).write_text(scrub(obj, seen, folder))
        print("wrote", name)


if __name__ == "__main__":
    main()
