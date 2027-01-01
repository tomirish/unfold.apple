#!/usr/bin/env python3
"""The rough run's second layer: Unfold in a simulator, against a made-up Audiobookshelf with 600 books.

Runs the stand-in server on 127.0.0.1, the UI test that uses the app roughly, and the measuring, then
judges it. scripts/rough_run.sh starts it, with a build of Rough/project.yml ready.

    rough_sim.py --xctestrun <file> --simulator <name or UDID> [--seconds 600] [--seed 1]

Measured with Apple's own tools: the kernel's counters for the process (proc_pid_rusage: the memory
and processor figures Activity Monitor and Xcode's gauges show), `sample` for the stack of a
main thread that is stuck, and the crash reports the system writes. How long the main thread kept
anyone waiting comes from the watchdog in Simulator/Local.swift. Exit code 1 when anything is wrong.
"""

import argparse
import ctypes
import json
import os
import random
import re
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

PROCESS = "UnfoldRough"

# What counts as a fault. The reasons are in docs/rough-run.md.
HANG = 500  # ms the main thread kept a tap waiting
LATE = 100  # ms the watchdog itself ran late: the Mac was busy, and the figure says nothing
GROWTH = 30  # MB more at the end of the last lap than at the end of the second
PAUSED_ON_SCREEN = 3.0  # % of one core, and as much again for drawing it
PAUSED_IN_BACKGROUND = 0.5
WAKES_IN_BACKGROUND = 5  # a second, while paused
PLAYING_IN_BACKGROUND = 5.0
SILENCE = 40  # seconds between two reports of the place, while playing in peace

# ---------------------------------------------------------------- the made-up library

RATE = 44100 / 1152  # MP3 frames in a second
FRAME = bytes([0xFF, 0xFB, 0x10, 0xC4]) + bytes(100)


class Book:
    def __init__(self, n):
        dice = random.Random(n)
        hours = dice.uniform(3, 30)
        files, marks = 1, dice.randint(5, 45)
        if n % 20 in (0, 1):
            marks = dice.randint(100, 140)
        elif n % 20 in (2, 3, 4):
            files = dice.randint(20, 80)
        elif n % 40 == 5:
            files = 300
        self.id, self.title, self.author = (
            f"book-{n}",
            f"Made-up Book {n}",
            f"Author {n % 87}",
        )
        self.tracks = [
            round(hours * 3600 / files * dice.uniform(0.6, 1.4), 3)
            for _ in range(files)
        ]
        if n == 45:  # the two that Local.swift puts on the phone
            self.tracks = [30.0] * 300
        if n == 46:
            self.tracks = [1800.0] * 3
        self.duration = sum(self.tracks)
        self.chapters, at = [], 0.0
        lengths = (
            self.tracks if len(self.tracks) > 1 else [self.duration / marks] * marks
        )
        for i, length in enumerate(lengths):
            self.chapters.append(
                dict(id=i, start=at, end=at + length, title=f"Chapter {i + 1}")
            )
            at += length
        self.added = 1_790_000_000_000 + n * 1000

    def item(self, whole=False):
        media = dict(
            duration=self.duration,
            metadata=dict(
                title=self.title,
                authorName=self.author,
                narratorName="A Reader",
                description="<p>Made up.</p>" * 20,
            ),
        )
        item = dict(id=self.id, media=media, addedAt=self.added)
        if whole:
            media["tracks"], media["chapters"] = self.audio(), self.chapters
            if self.id in state.places:
                item["userMediaProgress"] = state.progress(self.id)
        return item

    def audio(self):
        return [
            dict(
                index=i + 1,
                duration=d,
                mimeType="audio/mpeg",
                contentUrl=f"/api/items/{self.id}/file/{i + 1}",
            )
            for i, d in enumerate(self.tracks)
        ]


def cover(n, width):
    """A PNG of coloured blocks, about as heavy to decode as a real cover."""
    dice, block = random.Random(n), 12
    rows = []
    for _ in range(width // block + 1):
        row = b"".join(
            bytes(dice.randrange(40, 220) for _ in range(3)) * block
            for _ in range(width // block + 1)
        )
        rows += [b"\0" + row[: width * 3]] * block

    def chunk(kind, data):
        return (
            struct.pack(">I", len(data))
            + kind
            + data
            + struct.pack(">I", zlib.crc32(kind + data))
        )

    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, width, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(b"".join(rows[:width]), 1))
        + chunk(b"IEND", b"")
    )


class State:
    def __init__(self):
        self.books = [Book(n) for n in range(600)]
        self.by_id = {b.id: b for b in self.books}
        self.lock = threading.RLock()
        self.places = {}  # book: (time, isFinished, lastUpdate)
        self.sessions = {}  # id: dict(book, device, opened)
        self.marks = []  # bookmarks
        self.covers = {}
        self.weather = "good"
        self.dice = random.Random(1)
        self.began = time.time()
        self.parts = []  # (seconds, name): what the test was doing
        self.hangs = []  # (seconds, part, ms, worked, late, began on Unfold's clock)
        self.notes = []
        # (seconds, "leaving", "left", "back" or "active", when on Unfold's clock), told by Unfold itself
        self.screen = []
        self.reports = []  # (seconds, session, place)
        self.stuck = threading.Event()

    def now(self):
        return time.time() - self.began

    def part(self):
        return self.parts[-1][1] if self.parts else "start"

    def progress(self, book):
        t, done, at = self.places[book]
        return dict(
            id="p-" + book,
            libraryItemId=book,
            currentTime=t,
            duration=self.by_id[book].duration,
            isFinished=done,
            lastUpdate=at,
        )

    def put(self, book, t, at=None):
        self.places[book] = (
            t,
            self.by_id[book].duration - t <= 10,
            at or int(time.time() * 1000),
        )


state = State()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, status, body=b"", kind="application/json"):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def drop(self):
        self.close_connection = True
        self.connection.close()

    def stream(self, seconds):
        frames = int(seconds * RATE)
        size = (frames + 1) * len(FRAME)
        first = FRAME[:21] + b"Info" + struct.pack(">III", 3, frames, size) + FRAME[37:]
        start, stop, status = 0, size - 1, 200
        asked = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if asked:
            start, status = int(asked[1]), 206
            stop = min(stop, int(asked[2])) if asked[2] else stop
        self.send_response(status)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(stop - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{stop}/{size}")
        self.end_headers()
        at = start
        while at <= stop:
            weather = state.weather
            if weather in ("gone", "broken") or (
                weather == "lossy" and state.dice.random() < 0.02
            ):
                return self.drop()
            length = min(65536, stop - at + 1)
            skip = at % len(FRAME)
            piece = (FRAME * (length // len(FRAME) + 2))[skip : skip + length]
            if at < len(FRAME):
                piece = (first[at:] + FRAME * (length // len(FRAME) + 1))[:length]
            self.wfile.write(piece)
            at += length
            if weather == "slow":
                time.sleep(8)  # 8 kB/s: twice as fast as it plays

    def control(self, query):
        with state.lock:
            for name, values in query.items():
                value = values[0]
                if name == "mark":
                    state.parts.append((state.now(), value))
                elif name == "weather":
                    state.weather = value
                elif name == "hang":
                    state.hangs.append(
                        (
                            state.now(),
                            state.part(),
                            int(value),
                            int(query["worked"][0]),
                            int(query["late"][0]),
                            float(query["began"][0]),
                        )
                    )
                elif name == "stuck":
                    state.stuck.set()
                elif name == "screen":
                    state.screen.append((state.now(), value, float(query["at"][0])))
                elif name in ("stopped", "missed", "skipped", "lost"):
                    state.notes.append((state.now(), state.part(), name, value))
        self.answer(200, {})

    def handle_any(self):
        url = urlparse(self.path)
        path, query = url.path, parse_qs(url.query)
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        if path == "/__ctl":
            return self.control(query)
        weather = state.weather
        if weather == "gone":
            return self.drop()
        if weather == "slow":
            time.sleep(state.dice.uniform(1, 14))
        if weather == "lossy" and state.dice.random() < 0.15:
            return self.drop()
        if weather == "broken":
            return self.answer(502, b"Bad Gateway", "text/plain")
        body = json.loads(raw) if raw else {}
        found = re.fullmatch(r"/public/session/([^/]+)/track/(\d+)", path)
        if found:
            session = state.sessions.get(found[1])
            if not session:
                return self.answer(404, b"Not Found", "text/plain")
            return self.stream(state.by_id[session["book"]].tracks[int(found[2]) - 1])
        with state.lock:
            status, answer, kind = self.route(self.command, path, query, body)
        if weather == "lossy" and state.dice.random() < 0.15:
            return self.drop()  # the work is done, and nobody hears of it
        self.answer(status, answer, kind)

    do_GET = do_POST = do_PATCH = do_DELETE = handle_any

    def route(self, method, path, query, body):
        ok, text = (200, b"OK", "text/plain"), "application/json"
        if path == "/status":
            return (
                200,
                dict(
                    app="audiobookshelf",
                    serverVersion="3.0.0",
                    isInit=True,
                    authMethods=["local"],
                ),
                text,
            )
        if path in ("/login", "/auth/refresh"):
            token = uuid.uuid4().hex
            return (
                200,
                dict(
                    user=dict(
                        id="u1",
                        username="reader",
                        type="user",
                        accessToken="a-" + token,
                        refreshToken="r-" + token,
                    )
                ),
                text,
            )
        if path == "/api/libraries":
            return (
                200,
                dict(libraries=[dict(id="all", name="Audiobooks", mediaType="book")]),
                text,
            )
        if path == "/api/libraries/all/items" and "filter" in query:
            return 200, dict(results=[], total=0), text  # no book here has an ebook
        if path == "/api/libraries/all/items":
            page, limit = int(query["page"][0]), int(query["limit"][0])
            return (
                200,
                dict(
                    results=[
                        b.item() for b in state.books[page * limit : (page + 1) * limit]
                    ],
                    total=len(state.books),
                ),
                text,
            )
        if path == "/api/me/items-in-progress":
            begun = sorted(
                (b for b, p in state.places.items() if p[0] > 0 and not p[1]),
                key=lambda b: -state.places[b][2],
            )
            return (
                200,
                dict(libraryItems=[state.by_id[b].item() for b in begun[:25]]),
                text,
            )
        if path == "/api/me":
            return (
                200,
                dict(
                    id="u1",
                    mediaProgress=[state.progress(b) for b in state.places],
                    bookmarks=state.marks,
                ),
                text,
            )
        found = re.fullmatch(r"/api/me/item/([\w-]+)/bookmark(/.*)?", path)
        if found and method == "POST":
            mark = dict(
                libraryItemId=found[1],
                time=body["time"],
                title=body["title"],
                createdAt=int(time.time() * 1000),
            )
            state.marks.append(mark)
            return 200, mark, text
        found = re.fullmatch(r"/api/me/progress/([\w-]+)", path)
        if found and method == "PATCH":
            if found[1] in state.places:
                t, _, _ = state.places[found[1]]
                state.places[found[1]] = (
                    t,
                    body.get("isFinished", False),
                    int(time.time() * 1000),
                )
            return ok
        found = re.fullmatch(r"/api/items/([\w-]+)(?:/(cover|play))?", path)
        if found and found[1] in state.by_id:
            book = state.by_id[found[1]]
            if found[2] == "cover":
                key = (int(book.id[5:]) % 40, int(query.get("width", ["600"])[0]))
                if key not in state.covers:
                    state.covers[key] = cover(*key)
                return 200, state.covers[key], "image/png"
            if found[2] == "play":
                device = body.get("deviceInfo", {}).get("deviceId")
                state.sessions = {
                    i: s for i, s in state.sessions.items() if s["device"] != device
                }
                session = str(uuid.uuid4())
                state.sessions[session] = dict(book=book.id, device=device)
                t, done, _ = state.places.get(book.id, (0, False, 0))
                return (
                    200,
                    dict(
                        id=session,
                        libraryItemId=book.id,
                        displayTitle=book.title,
                        displayAuthor=book.author,
                        currentTime=0 if done else t,
                        duration=book.duration,
                        audioTracks=book.audio(),
                        chapters=book.chapters,
                    ),
                    text,
                )
            return 200, book.item(True), text
        if path == "/api/session/local":
            book, at = body["libraryItemId"], body["updatedAt"]
            if book not in state.places:
                state.put(book, body["currentTime"])
            elif state.places[book][2] <= at:
                state.put(book, body["currentTime"], at)
            state.reports.append((state.now(), body["id"], body["currentTime"]))
            return ok
        found = re.fullmatch(r"/api/session/([^/]+)/(sync|close)", path)
        if found:
            session = state.sessions.get(found[1])
            if not session:
                return 404, b"Not Found", "text/plain"
            if "currentTime" in body:
                state.put(session["book"], body["currentTime"])
                state.reports.append((state.now(), found[1], body["currentTime"]))
            if found[2] == "close":
                state.sessions.pop(found[1], None)
            return ok
        return 404, b"Not Found", "text/plain"


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, *args):
        pass  # the app hung up, or the weather did


# ---------------------------------------------------------------- measuring

libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
timebase = (ctypes.c_uint32 * 2)()
ctypes.CDLL(None).mach_timebase_info(ctypes.byref(timebase))


def usage(pid):
    """(processor seconds, memory in MB, wake-ups) of a process so far, or None once it is gone."""
    info = (ctypes.c_uint64 * 64)()
    if libproc.proc_pid_rusage(pid, 4, ctypes.byref(info)) != 0:
        return None
    # rusage_info_v4: a UUID of 16 bytes, then 64-bit counters.
    user, system, idle, interrupt, _, _, _, footprint = info[2:10]
    return (
        (user + system) * timebase[0] / timebase[1] / 1e9,
        footprint / 1048576,
        idle + interrupt,
    )


def audio_seconds(pid):
    """What the simulator's own audio thread used. A bare app with Apple's player keeps it running after a
    pause just the same, with its queue emptied and its audio session off too."""
    ids = (ctypes.c_uint64 * 512)()
    size = libproc.proc_pidinfo(pid, 6, ctypes.c_uint64(0), ids, ctypes.sizeof(ids))
    used = 0
    for thread in ids[: max(size, 0) // 8]:
        # proc_threadinfo: user and system nanoseconds first, the name from byte 48.
        info = ctypes.create_string_buffer(112)
        if libproc.proc_pidinfo(pid, 5, ctypes.c_uint64(thread), info, 112) != 112:
            continue
        if info.raw[48:].startswith(b"com.apple.audio.IOThread"):
            used += sum(
                int.from_bytes(info.raw[at : at + 8], "little") for at in (0, 8)
            )
    return used / 1e9


def drawer_of(pid):
    """The process that draws the simulator's screen. An animation the system runs costs there and nothing
    in the app: in a bare app one that never ends took 0.5% of a core in the app and 14% there."""
    parent = subprocess.run(
        ["ps", "-o", "ppid=", "-p", str(pid)], capture_output=True, text=True
    ).stdout.strip()
    found = subprocess.run(
        ["pgrep", "-P", parent, "-x", "backboardd"], capture_output=True, text=True
    ).stdout.split()
    return int(found[0]) if found else None


def is_off_screen(start, stop):
    """Unfold said that it left, and not that it came back meanwhile."""
    before = [what for at, what, _ in state.screen if at <= start + 8]
    during = [what for at, what, _ in state.screen if start + 8 < at < stop]
    return before[-1:] == ["left"] and not during


def is_leaving(began):
    """A wait that began once Unfold was on its way off the screen, or gone from it. Only being covered
    for a moment, with no leaving after it, is still being used."""
    steps = sorted((at, what) for _, what, at in state.screen)
    before = [what for at, what in steps if at <= began][-1:]
    after = [what for at, what in steps if at > began][:1]
    return before == ["left"] or before == ["leaving"] and after == ["left"]


def find_app():
    found = subprocess.run(
        ["pgrep", "-nx", PROCESS], capture_output=True, text=True
    ).stdout.split()
    return int(found[0]) if found else None


class Meter(threading.Thread):
    def __init__(self, folder):
        super().__init__(daemon=True)
        self.folder, self.samples, self.pids, self.stacks = folder, [], [], []
        self.left_over = find_app()  # from a run that was stopped
        self.drawer = None

    def run(self):
        due = 0
        while True:
            if state.stuck.wait(0.2):
                state.stuck.clear()
                if self.pids:
                    file = self.folder / f"stuck-{len(self.stacks) + 1}.txt"
                    at = state.now()
                    subprocess.run(
                        ["sample", str(self.pids[-1]), "1", "-file", str(file)],
                        capture_output=True,
                    )
                    self.stacks.append((at, file))
            if time.time() < due:
                continue
            due = time.time() + 2
            pid = find_app()
            if pid and pid != self.left_over:
                if not self.pids or self.pids[-1] != pid:
                    self.pids.append(pid)
                    self.drawer = drawer_of(pid)
                figures = usage(pid)
                drawn = usage(self.drawer) if self.drawer else None
                if figures:
                    self.samples.append(
                        (
                            state.now(),
                            pid,
                            *figures,
                            audio_seconds(pid),
                            drawn[0] if drawn else None,
                        )
                    )

    def within(self, start, stop):
        return [s for s in self.samples if start <= s[0] <= stop]


def someone_elses(file):
    """Whose wait it was when it was not Unfold's: XCUITest reads the screen on the app's main thread,
    and iOS starts its keyboard there. None when Unfold's own code is in the stack, or nothing is known."""
    try:
        main = file.read_text(errors="replace").split("Thread_", 2)[1]
    except (OSError, IndexError):
        return None
    if any(
        word in main
        for word in ("AXRuntime", "XCTAutomationSupport", "AccessibilityUtilities")
    ):
        return "the test's own look at the screen"
    ours = [
        line
        for line in main.splitlines()
        if f"(in {PROCESS})" in line and " main  " not in line
    ]
    return None if ours else "iOS's own work, with none of Unfold's code in it"


# ---------------------------------------------------------------- judging


def what_failed(log):
    """The test's own words for it, and nothing else of its log."""
    found = re.findall(
        r"RoughUITests\.swift:\d+: error: .*", log.read_text(errors="replace")
    )
    return "; ".join(line[:240] for line in dict.fromkeys(found)) or "see its log"


def judge(meter, reports, is_test_ok, is_late):
    faults, lines = [], []
    spans = {}
    for (start, name), (stop, _) in zip(
        state.parts, state.parts[1:] + [(state.now(), "")]
    ):
        spans.setdefault(name, []).append((start, stop))

    for report in reports:
        faults.append(f"crash: {report}")
    starts = 1 + len(spans.get("started-again", []))
    if len(meter.pids) > starts:
        faults.append(
            f"crash: Unfold ran {len(meter.pids)} times, and the test started it {starts} times"
        )
    if not meter.samples:
        faults.append("nothing measured: the app never ran")
    if is_late:
        faults.append("the time limit was reached and the run was stopped")
    if not is_test_ok:
        faults.append(f"the test failed: {what_failed(meter.folder / 'test.log')}")

    busy = [h for h in state.hangs if h[4] > LATE]
    real = [h for h in state.hangs if h[4] <= LATE]
    in_use = [h for h in real if not is_leaving(h[5])]
    for at, part, took, worked, _, began in real:
        stack = next(
            (f for t, f in meter.stacks if at - took / 1000 - 1 <= t <= at + 1), None
        )
        if is_leaving(began):
            over = began + took / 1000
            is_back = any(
                what == "back" and began < at < over for _, what, at in state.screen
            )
            lines.append(
                f"leaving the screen, not counted: {took} ms in {part} ({worked} ms of work"
                + (", over only after it was back" if is_back else "")
                + f"), {f'stack in {stack}' if stack else 'no stack taken'}"
            )
            continue
        if took < HANG:
            continue
        whose = someone_elses(stack) if stack else None
        if whose:
            lines.append(f"{took} ms in {part} not counted, {whose}: {stack}")
        else:
            faults.append(
                f"hang: {took} ms in {part} ({worked} ms of work), {f'stack in {stack}' if stack else 'no stack taken'}"
            )
    lines.append(
        f"main thread in use: {len(in_use)} waits over 250 ms, the longest {max((h[2] for h in in_use), default=0)} ms"
        + (f"; {len(busy)} more not counted, the Mac was busy" if busy else "")
    )

    laps = [
        (name, stop[0][0]) for name, stop in spans.items() if name.startswith("lap-")
    ]
    memory, runner = [], None
    for _, at in laps:
        near = meter.within(at - 6, at + 2)
        if near:
            # One that was started again begins from nothing.
            if near[-1][1] != runner:
                runner, memory = near[-1][1], []
            memory.append(near[-1][3])
    if memory:
        lines.append(
            "memory after each lap, MB: "
            + " ".join(f"{m:.0f}" for m in memory)
            + f"; the most {max(s[3] for s in meter.samples):.0f}"
        )
    if len(memory) >= 3 and memory[-1] - memory[1] > GROWTH:
        faults.append(
            f"memory grows: {memory[1]:.0f} MB after lap 2, {memory[-1]:.0f} MB after lap {len(memory)}"
        )

    for name, limit in (
        ("paused-on-screen", PAUSED_ON_SCREEN),
        ("never-idle", PAUSED_ON_SCREEN),
        ("paused-in-background", PAUSED_IN_BACKGROUND),
        ("playing-in-background", PLAYING_IN_BACKGROUND),
    ):
        for start, stop in spans.get(name, []):
            if "background" in name and not is_off_screen(start, stop):
                faults.append(
                    f"not tried: {name}. Unfold never left the screen, or came back too early"
                )
                continue
            seen = meter.within(start + 8, stop)  # the first seconds are the tap's
            if len(seen) < 3:
                if name == "never-idle":
                    faults.append(
                        "XCTest never saw Unfold idle, and nothing was measured"
                    )
                continue
            seconds = seen[-1][0] - seen[0][0]
            share = (seen[-1][2] - seen[0][2]) / seconds * 100
            wakes = (seen[-1][4] - seen[0][4]) / seconds
            audio = 0
            if name == "paused-in-background":
                audio = (seen[-1][5] - seen[0][5]) / seconds * 100
                share -= audio
            lines.append(
                f"{name.replace('-', ' ')}: {share:.2f}% of a core, {wakes:.0f} wake-ups a second"
                + (f"; the simulator's audio thread {audio:.2f}% more" if audio else "")
            )
            if name in ("paused-on-screen", "never-idle"):
                if None in (seen[0][6], seen[-1][6]):
                    faults.append(
                        f"not measured: what is drawn {name.replace('-', ' ')}"
                    )
                else:
                    drawn = (seen[-1][6] - seen[0][6]) / seconds * 100
                    lines[-1] += f"; {drawn:.2f}% more to draw it"
                    if drawn > limit:
                        faults.append(
                            f"battery: an animation that never ends, {drawn:.2f}% of a core to draw it {name.replace('-', ' ')}, the limit is {limit}%"
                        )
            if name == "never-idle":
                lines.append(
                    f"note: XCTest waited for the end of an animation at {start:.0f} s, and Unfold was started again. The figures above say whether there was one"
                )
            if name == "paused-in-background" and wakes > WAKES_IN_BACKGROUND:
                faults.append(
                    f"battery: {wakes:.0f} wake-ups a second paused in background, the limit is {WAKES_IN_BACKGROUND}"
                )
            if share > limit:
                faults.append(
                    f"battery: {share:.2f}% of a core {name.replace('-', ' ')}, the limit is {limit}%"
                )

    for start, stop in spans.get("calm", []):
        told = [r for r in state.reports if start <= r[0] <= stop]
        times = [start] + [r[0] for r in told] + [stop]
        if max(b - a for a, b in zip(times, times[1:])) > SILENCE or not told:
            faults.append(
                f"stopped: no place reported for {SILENCE} s of playing in peace, at {start:.0f} s"
            )
        if len({r[1] for r in told}) > 1:
            faults.append(
                f"two players: places of {len({r[1] for r in told})} sessions at once, at {start:.0f} s"
            )
        for (at, _, place), (then, _, next_place) in zip(told, told[1:]):
            if not -1 <= next_place - place <= (then - at) * 3 + 5:
                faults.append(
                    f"a place lost: {place:.0f} to {next_place:.0f} in {then - at:.0f} s with nobody touching it"
                )
    for at, part, kind, value in state.notes:
        if kind == "stopped" and value == "no-reason-shown":
            faults.append(f"stopped with no reason shown, at {at:.0f} s")
        elif kind == "lost":
            faults.append(
                f"a lost choice: {value.replace('-', ' ')} slow presses in the player's menu did nothing"
            )
        else:
            lines.append(f"note: {kind} {value} in {part} at {at:.0f} s")
    for name in (
        "calm",
        "slow-press",
        "paused-on-screen",
        "paused-in-background",
        "playing-in-background",
    ):
        if name not in spans:
            faults.append(
                f"not tried: {name}. The test did not get that far, so this run says nothing about it"
            )
    if state.part() != "end":
        faults.append(f"not finished: the run ended in {state.part()}")
    return faults, lines


def crash_reports(since):
    folder = Path.home() / "Library/Logs/DiagnosticReports"
    return [f for f in folder.glob(f"{PROCESS}*.ips") if f.stat().st_mtime >= since]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--xctestrun", required=True)
    parser.add_argument("--simulator", required=True)
    parser.add_argument(
        "--seconds",
        type=int,
        default=600,
        help="how long to use the app; the run is stopped a minute later",
    )
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--port", type=int, default=8770)
    options = parser.parse_args()
    state.dice = random.Random(options.seed)
    server = Server(("127.0.0.1", options.port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    folder = Path(tempfile.mkdtemp(prefix="unfold-rough-"))
    meter = Meter(folder)
    meter.start()

    began = time.time()
    where = "id" if re.fullmatch(r"[0-9A-F-]{36}", options.simulator) else "name"
    env = dict(
        os.environ,
        TEST_RUNNER_ROUGH_PORT=str(options.port),
        TEST_RUNNER_ROUGH_SEED=str(options.seed),
        TEST_RUNNER_ROUGH_SECONDS=str(options.seconds),
        TEST_RUNNER_ROUGH_FOLDER=str(folder),
    )
    log = folder / "test.log"
    is_late = False
    with log.open("w") as out:
        test = subprocess.Popen(
            [
                "xcodebuild",
                "test-without-building",
                "-xctestrun",
                options.xctestrun,
                "-destination",
                f"platform=iOS Simulator,arch=arm64,{where}={options.simulator}",
                "-parallel-testing-enabled",
                "NO",
            ],
            stdout=out,
            stderr=subprocess.STDOUT,
            env=env,
            start_new_session=True,
        )
        while test.poll() is None:
            # Waiting for an animation, measuring and starting again take up to seven minutes.
            again = sum(name == "waited" for _, name in state.parts)
            if time.time() - began > options.seconds + 60 + 420 * again:
                is_late = True
                os.killpg(test.pid, signal.SIGTERM)
                test.wait()
            time.sleep(1)
    time.sleep(5)  # a crash report takes a moment
    faults, lines = judge(
        meter, crash_reports(began), test.returncode == 0 or is_late, is_late
    )
    print(
        f"Simulator layer: seed {options.seed}, {time.time() - began:.0f} s, log in {folder}"
    )
    for line in lines:
        print("  " + line)
    if not faults:
        print("  no faults")
    for fault in faults:
        print("FAULT " + fault)
    sys.exit(1 if faults else 0)


if __name__ == "__main__":
    main()
