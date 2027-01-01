#!/usr/bin/env python3
"""Draws the app's icons, their small pictures for the app's own pages, and the Apple TV's layered icon and
Top Shelf pictures, from the drawings in docs/icon and the colors in UnfoldKit's table. Run it after a color there has changed; a test says so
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
TV = ROOT / "TV/Icons.xcassets"
INFO = {"author": "xcode", "version": 1}
# How much of the drawing's 1024 an Apple TV picture is high: room around the book, as a focused icon moves and its
# edges are cut off.
TV_HEIGHT = 1120
# Orange has Unfold's own icon.
WITHOUT = {"unfold", "orange"}


def mixed(color, other, share):
    """The color with this share of another in it."""
    return "#" + "".join(f"{round(int(color[i:i + 2], 16) * (1 - share) + other * share):02x}" for i in (0, 2, 4))


def draw(svg, png, width, height=None):
    subprocess.run(["cairosvg", "-", "-o", str(png), "--output-width", str(width), "--output-height", str(height or width)],
                   input=svg.encode(), check=True)


def folder(name, contents, catalog=CATALOG):
    path = catalog / name
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps({**contents, "info": INFO}, indent=2) + "\n")
    return path


def parts(drawing):
    """The drawing's definitions, and its three layers, back to front: the ground with the book's shadow, the open book, the sound bars."""
    found = re.fullmatch(r'<svg[^>]*>\s*(<defs>.*</defs>)\s*<rect[^>]*/>\s*(<circle[^>]*/>)\s*(<g transform[^>]*>)\s*(<ellipse[^>]*/>)'
                         r'\s*(<g stroke.*?</g>)\s*(<g fill.*?</g>)\s*</g>\s*</svg>\s*', drawing, re.DOTALL)
    if not found:
        raise SystemExit("the drawing is not a ground, a book and its bars any more")
    defs, glow, group, shadow, book, bars = found.groups()
    ground = f'<rect x="-5000" y="{512 - TV_HEIGHT / 2}" width="11024" height="{TV_HEIGHT}" fill="url(#bg)"/>'
    return defs, [ground + glow + group + shadow + "</g>", group + book + "</g>", group + bars + "</g>"]


def wide(defs, layers, width, height):
    """These parts on a canvas of this shape, the book in its middle."""
    across = TV_HEIGHT * width / height
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{512 - across / 2} {512 - TV_HEIGHT / 2} {across} {TV_HEIGHT}">'
            f'{defs}{"".join(layers)}</svg>')


def draw_tv(drawing):
    defs, layers = parts(drawing)

    def images(name, layers, width, height, scales):
        path = folder(name, {"images": [{"idiom": "tv", "scale": f"{scale}x", "filename": f"{scale}x.png"} for scale in scales]}, TV)
        for scale in scales:
            draw(wide(defs, layers, width, height), path / f"{scale}x.png", width * scale, height * scale)

    brand = "AppIcon-TV.brandassets"
    folder("", {}, TV)
    folder(brand, {"assets": [
        {"idiom": "tv", "role": "primary-app-icon", "size": "1280x768", "filename": "Large.imagestack"},
        {"idiom": "tv", "role": "primary-app-icon", "size": "400x240", "filename": "Small.imagestack"},
        {"idiom": "tv", "role": "top-shelf-image", "size": "1920x720", "filename": "TopShelf.imageset"},
        {"idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720", "filename": "TopShelfWide.imageset"},
    ]}, TV)
    for stack, width, height, scales in (("Large", 1280, 768, [1]), ("Small", 400, 240, [1, 2])):
        names = ["Back", "Middle", "Front"]
        folder(f"{brand}/{stack}.imagestack", {"layers": [{"filename": f"{name}.imagestacklayer"} for name in reversed(names)]}, TV)
        for name, layer in zip(names, layers):
            folder(f"{brand}/{stack}.imagestack/{name}.imagestacklayer", {}, TV)
            images(f"{brand}/{stack}.imagestack/{name}.imagestacklayer/Content.imageset", [layer], width, height, scales)
    images(f"{brand}/TopShelf.imageset", layers, 1920, 720, [1, 2])
    images(f"{brand}/TopShelfWide.imageset", layers, 2320, 720, [1, 2])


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
    draw_tv(drawing)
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
