#!/usr/bin/env python3
"""Which tests a change needs, by the table scripts/tests_for.txt. Used by scripts/test_changed.sh.

pick_tests.py pick BASE [HEAD]    what changed between two commits and which tests that needs, for the reader on
                                  stderr; on stdout a line of app suites and one of package suites, or "all".
                                  Nothing on stdout when no test sees a difference
pick_tests.py check               every source file and every test file is in the table, and every name in it exists
pick_tests.py ran LOG SUITE...    whether each of these suites ran, by this log. (That it passed says the exit code.)

What is not in the table, and what tests share, means everything: too many tests cost minutes, too few a fault.
Stdlib only.
"""

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TABLE = ROOT / "scripts/tests_for.txt"
FOLDERS = {
    "app": ROOT / "UnfoldTests",
    "package": ROOT / "UnfoldKit/Tests/UnfoldKitTests",
}
SOURCES = ["Unfold", "UnfoldWidgets", "UnfoldKit/Sources"]
# What no test sees: test_all.sh leaves the same out of its note.
UNSEEN = re.compile(r"^(docs/|\.github/)|\.md$|^scripts/(test_all|testflight)\.sh$")
SUITE = re.compile(
    r"^(?:@\w+(?:\([^\n]*\))? )*(?:final class|struct) (\w+Tests)\b", re.MULTILINE
)


def test_files(side):
    """Each test file by its name in the table, with its suites."""
    found = {}
    for path in sorted(FOLDERS[side].glob("*.swift")):
        found[path.stem.removesuffix("Tests")] = SUITE.findall(path.read_text())
    return found


def read_table():
    """The rows and the core: what is left of the colon, and the app's and the package's names or None for all."""
    lines = [line.split("#")[0].strip() for line in TABLE.read_text().splitlines()]
    pairs = [[part.strip() for part in line.split(" : ")] for line in lines if line]
    sets = {name: wanted.split() for name, wanted in pairs if name.startswith("@")}
    sets["quick"] = [
        name
        for name, suites in test_files("package").items()
        if suites and name not in sets["@slow"]
    ]
    rows = {}
    for name, wanted in pairs:
        if name in sets:
            continue
        assert name not in rows, f"{name} is there twice"
        app, package = (part.split() for part in wanted.split("|"))
        rows[name] = [
            None
            if "all" in words
            else {n for word in words for n in sets.get(word, [word]) if n != "-"}
            for words in (app, package)
        ]
    return rows, rows.pop("core")


def row_for(path, rows):
    """The file's own row, or that of the nearest folder."""
    if path in rows:
        return rows[path]
    folders = [name for name in rows if name.endswith("/") and path.startswith(name)]
    return rows[max(folders, key=len)] if folders else None


def shared_names(text):
    """What other test files can use out of this one: all at the left edge that isn't private, and what extensions add."""
    names = re.findall(
        r"^(?:@\w+(?:\([^\n]*\))? )*(?:final )?(?:class|struct|enum|actor|protocol|typealias|func|let|var) (\w+)",
        text,
        re.MULTILINE,
    )
    for body in re.findall(
        r"^extension [^\n]*\{\n(.*?)^\}", text, re.MULTILINE | re.DOTALL
    ):
        names += re.findall(
            r"^    (?:static |@\w+ )*(?:func|var|let) (\w+)", body, re.MULTILINE
        )
    return set(names)


def users(names, side):
    """The test files with one of these names in them."""
    use = re.compile(r"\b(" + "|".join(map(re.escape, names)) + r")\b")
    return {
        p.stem.removesuffix("Tests")
        for p in FOLDERS[side].glob("*.swift")
        if names and use.search(p.read_text())
    }


def needed_by_test(path, side):
    """A changed test file needs itself and those that use something out of it. A helper with no tests: all of them."""
    file = ROOT / path
    if file.suffix != ".swift":
        return None
    if not file.exists():
        return set()
    text, own = file.read_text(), file.stem.removesuffix("Tests")
    if not SUITE.search(text):
        return None
    return {own} | users(shared_names(text), side)


def needed_by(path, rows):
    """The app's and the package's test files that a changed file needs, None for all."""
    folder = next(
        (
            side
            for side, place in FOLDERS.items()
            if path.startswith(str(place.relative_to(ROOT)) + "/")
        ),
        None,
    )
    if not folder:
        return row_for(path, rows) or [None, None]
    wants = [set(), set()]
    wants[folder == "package"] = needed_by_test(path, folder)
    # A file of the package's tests that the app's are built with too.
    if folder == "package" and path in (ROOT / "project.yml").read_text():
        wants[0] = users(shared_names((ROOT / path).read_text()), "app")
    return wants


def pick(base, head):
    changed = subprocess.run(
        ["git", "diff", "--name-only", "--no-renames", "-z", base, head],
        cwd=ROOT,
        check=True,
        capture_output=True,
        text=True,
    )
    paths = [p for p in changed.stdout.split("\0") if p and not UNSEEN.search(p)]
    rows, core = read_table()
    files = {side: test_files(side) for side in FOLDERS}
    needed = [set(core[0]), set(core[1])]
    say = lambda text: print(text, file=sys.stderr)
    if not paths:
        return say(f"Nothing a test sees has changed since {base[:7]}, which passed.")
    say(f"Changed since {base[:7]}, which passed:")
    for path in paths:
        wants = needed_by(path, rows)
        for i in range(2):
            needed[i] = (
                None if needed[i] is None or wants[i] is None else needed[i] | wants[i]
            )
        words = [
            "everything" if w is None else " ".join(sorted(w)) or "the core"
            for w in wants
        ]
        say(f"  {path}\n    app: {words[0]}; package: {words[1]}")
    for i, side in enumerate(FOLDERS):
        with_suites = {name for name, suites in files[side].items() if suites}
        runs = with_suites if needed[i] is None else needed[i] & with_suites
        left_out = sorted(with_suites - runs)
        say(
            f"The {side} runs {len(runs)} of {len(with_suites)} test files"
            + (f": {' '.join(sorted(runs))}" if len(runs) <= len(left_out) * 2 else "")
        )
        if left_out:
            say(f"  left out, as nothing they cover has changed: {' '.join(left_out)}")
        print(
            "all"
            if not left_out
            else " ".join(s for name in sorted(runs) for s in files[side][name])
        )


def check():
    problems = []
    rows, core = read_table()
    named = [set(), set()]
    for name, sides in [("core", core), *rows.items()]:
        if name != "core" and not (ROOT / name).exists():
            problems.append(f"{name} is in the table and not in the project")
        for i, side in enumerate(FOLDERS):
            named[i] |= sides[i] or set()
    for i, side in enumerate(FOLDERS):
        files = test_files(side)
        problems += [
            f"{name}: the table names it, and the {side} has no such test file"
            for name in sorted(named[i] - set(files))
        ]
        problems += [
            f"{name}: no row of the table names this test file of the {side}"
            for name, suites in files.items()
            if suites and name not in named[i]
        ]
        for path in FOLDERS[side].glob("*.swift"):
            lost = re.findall(
                r"^(?:final class|struct|class|enum|actor|extension) (\w+)[^\n]*\{\n(?:(?!^\}).*\n)*?    @Test\b",
                path.read_text(),
                re.MULTILINE,
            )
            problems += [
                f"{path.name}: {name} has tests and is not found as a suite"
                for name in lost
                if name not in files[path.stem.removesuffix("Tests")]
            ]
    for folder in SOURCES:
        for path in sorted((ROOT / folder).rglob("*.swift")):
            name = str(path.relative_to(ROOT))
            if row_for(name, rows) is None:
                problems.append(f"{name} is not in the table")
    print("\n".join(problems))
    return 1 if problems else 0


def ran(log, suites):
    text = Path(log).read_text(errors="replace")
    missing = [
        s for s in suites if not re.search(rf"Suite {s} (started|passed|skipped)", text)
    ]
    if missing:
        print(
            f"these suites did not run: {' '.join(missing)}",
            file=sys.stderr,
        )
    return 1 if missing else 0


if __name__ == "__main__":
    command, *rest = sys.argv[1:] or [""]
    if command == "pick" and len(rest) in (1, 2):
        pick(rest[0], rest[1] if len(rest) == 2 else "HEAD")
    elif command == "check" and not rest:
        sys.exit(check())
    elif command == "ran" and len(rest) > 1:
        sys.exit(ran(rest[0], rest[1:]))
    else:
        sys.exit(__doc__)
