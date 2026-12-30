#!/usr/bin/env python3
"""Draws the app's icons, and their small pictures for the app's own pages, from the drawings in
docs/icon and the colors in UnfoldKit's table. Run it after a color there has changed; a test says so
when it was forgotten. Needs cairosvg (brew install cairosvg).

    python3 scripts/make_icons.py
"""
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TABLE = ROOT / "UnfoldKit/Sources/UnfoldKit/Appearance.swift"
CATALOG = ROOT / "Unfold/Icons.xcassets"
OWN = ROOT / "Unfold/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}
# Orange has Unfold's own icon.
WITHOUT = {"unfold", "orange"}


def mixed(color, other, share):
    """The color with this share of another in it."""
    return "#" + "".join(f"{round(int(color[i:i + 2], 16) * (1 - share) + other * share):02x}" for i in (0, 2, 4))


def draw(svg, png, side):
    subprocess.run(["cairosvg", "-", "-o", str(png), "--output-width", str(side), "--output-height", str(side)],
                   input=svg.encode(), check=True)


def folder(name, contents):
    path = CATALOG / name
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps({**contents, "info": INFO}, indent=2) + "\n")
    return path


def main():
    table = re.findall(r"case \.(\w+): Shades\(dark: 0x[0-9A-F]{6}, light: 0x([0-9A-F]{6})", TABLE.read_text())
    drawing = (ROOT / "docs/icon/unfold-icon.svg").read_text()
    tinted = (ROOT / "docs/icon/unfold-icon-tinted.svg").read_text()
    icon = OWN / "AppIcon.appiconset"
    draw(drawing, icon / "AppIcon.png", 1024)
    draw((ROOT / "docs/icon/unfold-icon-dark.svg").read_text(), icon / "AppIcon-dark.png", 1024)
    draw(tinted, icon / "AppIcon-tinted.png", 1024)
    for side in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            draw(drawing, icon / f"AppIcon-mac-{side}@{scale}x.png", side * scale)
    for scale in (1, 2, 3):
        draw(drawing, OWN / f"Logo.imageset/Logo@{scale}x.png", 96 * scale)
    folder("", {})
    for color, light in table:
        if color in WITHOUT:
            continue
        svg = drawing
        # The top of the wave, its foot, and the glow behind the book. The pages are light, so it is the light
        # mode's shade.
        for orange, own in {"#ff8a3a": mixed(light, 255, 0.15), "#ff5500": mixed(light, 0, 0), "#ff6d10": mixed(light, 0, 0)}.items():
            if orange not in svg:
                raise SystemExit(f"{orange} is not in the drawing any more")
            svg = svg.replace(orange, own)
        image = {"idiom": "universal", "platform": "ios", "size": "1024x1024"}
        icon = folder(f"AppIcon-{color.capitalize()}.appiconset", {"images": [
            {**image, "filename": "AppIcon.png"},
            {**image, "filename": "AppIcon-dark.png", "appearances": [{"appearance": "luminosity", "value": "dark"}]},
            {**image, "filename": "AppIcon-tinted.png", "appearances": [{"appearance": "luminosity", "value": "tinted"}]},
        ]})
        draw(svg, icon / "AppIcon.png", 1024)
        draw(svg, icon / "AppIcon-dark.png", 1024)
        draw(tinted, icon / "AppIcon-tinted.png", 1024)
        draw(svg, folder(f"Logo-{color.capitalize()}.imageset", {"images": [{"idiom": "universal", "filename": "Logo.png"}]}) / "Logo.png", 192)
        print(color)


if __name__ == "__main__":
    main()
