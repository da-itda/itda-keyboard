#!/usr/bin/env python3
"""Draw the keyboard-itda icon (a white key with "잇" on blue, seen from above) and write
the Mac app icon and the Windows icons. The glyph is drawn from strokes, not a font, so it
stays crisp and carries no font licence.

  Assets/AppIcon.icns                                  Mac app icon (build_app.py copies it)
  windows/src/KeyboardItda.App/Icons/keyboard-itda.ico         Windows program icon
  windows/src/KeyboardItda.App/Icons/tray-<glyph>[-paused].ico tray icons by input mode
"""
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
ON = dict(bg="#3B82F6", shadow="#1E4FB0", side="#E3E8EF", top="#FFFFFF", ink="#1F2937")
PAUSED = dict(bg="#9CA3AF", shadow="#6B7280", side="#E5E7EB", top="#FFFFFF", ink="#4B5563")

# Glyphs in units of the key's top face (its centre at 0,0, the face 474 wide), as rings
# (centre, radius) and straight strokes. The menu bar icon (StatusItemController) repeats them.
# The app icon is "잇"; the menu bar and the tray show the input mode: 키 Korean, K English.
# Later language packs: the first letter of "keyboard" in the language, unless it looks like
# a Latin letter (Russian Ы, Ukrainian Ї) — docs/PLAN.md.
GLYPHS = {
    "itda": ([(-62, -78, 64)],
             [((112, -168), (112, 30)), ((8, 52), (-110, 158)), ((-28, 96), (112, 158))]),
    "ko": ([],
           [((-150, -140), (30, -140)), ((30, -140), (-50, 150)), ((-150, 10), (-6, 10)),
            ((115, -170), (115, 170))]),
    "en": ([],
           [((-95, -160), (-95, 160)), ((110, -160), (-85, 15)), ((-20, -40), (120, 160))]),
}
STROKE = 56


def draw(size, colors, small, glyph="itda"):
    """One square image. Small sizes fill the whole square and enlarge the key."""
    S = 1024 * 4
    k = S / 1024
    image = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(image)
    box = lambda x0, y0, x1, y1: [x0 * k, y0 * k, x1 * k, y1 * k]
    if small:
        d.rounded_rectangle(box(0, 0, 1024, 1024), 220 * k, fill=colors["bg"])
        d.rounded_rectangle(box(130, 190, 894, 954), 150 * k, fill=colors["shadow"])
        d.rounded_rectangle(box(130, 130, 894, 894), 150 * k, fill=colors["side"])
        d.rounded_rectangle(box(205, 165, 819, 779), 115 * k, fill=colors["top"])
        cx, cy, g = 512, 472, 1.30
    else:
        d.rounded_rectangle(box(100, 100, 924, 924), 185 * k, fill=colors["bg"])
        d.rounded_rectangle(box(215, 250, 809, 844), 120 * k, fill=colors["shadow"])
        d.rounded_rectangle(box(215, 215, 809, 809), 120 * k, fill=colors["side"])
        d.rounded_rectangle(box(275, 245, 749, 719), 90 * k, fill=colors["top"])
        cx, cy, g = 512, 482, 1.0
    P = lambda x, y: ((cx + x * g) * k, (cy + y * g) * k)
    w = STROKE * g * k
    ink = colors["ink"]

    def line(a, b):
        (x0, y0), (x1, y1) = P(*a), P(*b)
        d.line([x0, y0, x1, y1], fill=ink, width=round(w))
        for x, y in ((x0, y0), (x1, y1)):
            d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=ink)

    rings, strokes = GLYPHS[glyph]
    for x, y, radius in rings:
        rx, ry = P(x, y)
        r = radius * g * k
        d.ellipse([rx - r - w / 2, ry - r - w / 2, rx + r + w / 2, ry + r + w / 2], fill=ink)
        d.ellipse([rx - r + w / 2, ry - r + w / 2, rx + r - w / 2, ry + r - w / 2], fill=colors["top"])
    for stroke in strokes:
        line(*stroke)
    return image.resize((size, size), Image.LANCZOS)


def mac_icon():
    with tempfile.TemporaryDirectory() as folder:
        iconset = Path(folder) / "AppIcon.iconset"
        iconset.mkdir()
        for points in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                pixels = points * scale
                name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
                draw(pixels, ON, small=pixels <= 32).save(iconset / name)
        out = ROOT / "Assets/AppIcon.icns"
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out)], check=True)
        return out


def windows_icons():
    folder = ROOT / "windows/src/KeyboardItda.App/Icons"
    folder.mkdir(parents=True, exist_ok=True)
    outs = []
    sets = [("keyboard-itda.ico", ON, "itda")]
    for glyph in GLYPHS:
        sets += [(f"tray-{glyph}.ico", ON, glyph), (f"tray-{glyph}-paused.ico", PAUSED, glyph)]
    for old in folder.glob("*.ico"):
        old.unlink()
    for name, colors, glyph in sets:
        sizes = (16, 20, 24, 32, 40, 48, 64, 256)
        images = [draw(s, colors, s <= 40, glyph) for s in sizes]
        out = folder / name
        images[-1].save(out, format="ICO", sizes=[(s, s) for s in sizes], append_images=images[:-1])
        outs.append(out)
    return outs


def preview():
    """A sheet of every size for checking by eye."""
    sizes = (16, 32, 64, 128, 256)
    width = sum(sizes) + 20 * len(sizes) + 20
    sheet = Image.new("RGBA", (width * len(GLYPHS), 256 * 2 + 60), (236, 238, 242, 255))
    for n, glyph in enumerate(GLYPHS):
        x = 20 + n * width
        for s in sizes:
            sheet.alpha_composite(draw(s, ON, s <= 40, glyph), (x, 20))
            sheet.alpha_composite(draw(s, PAUSED, s <= 40, glyph), (x, 300))
            x += s + 20
    return sheet


if __name__ == "__main__":
    import sys
    if "--preview" in sys.argv:
        out = Path(sys.argv[-1])
        preview().save(out)
        print(out)
    else:
        print(mac_icon())
        for path in windows_icons():
            print(path)
