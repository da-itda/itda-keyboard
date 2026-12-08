#!/usr/bin/env python3
"""Draw the keyboard-itda icon (a white key with "잇" on blue, seen from above) and write
the Mac app icon and the Windows icons. The glyph is drawn from strokes, not a font, so it
stays crisp and carries no font licence.

  Assets/AppIcon.icns                                  Mac app icon (build_app.py copies it)
  windows/src/KeyboardItda.App/Icons/keyboard-itda.ico         Windows program and tray icon
  windows/src/KeyboardItda.App/Icons/keyboard-itda-paused.ico  tray icon while paused
"""
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
ON = dict(bg="#3B82F6", shadow="#1E4FB0", side="#E3E8EF", top="#FFFFFF", ink="#1F2937")
PAUSED = dict(bg="#9CA3AF", shadow="#6B7280", side="#E5E7EB", top="#FFFFFF", ink="#4B5563")

# "잇" in units of the key's top face (its centre at 0,0, the face 474 wide): ㅇ, ㅣ, ㅅ.
RING = (-62, -78, 64)               # centre and radius
BAR = ((112, -168), (112, 30))
SIOT = (((8, 52), (-110, 158)), ((-28, 96), (112, 158)))
STROKE = 56


def draw(size, colors, small):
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

    rx, ry = P(RING[0], RING[1])
    r = RING[2] * g * k
    d.ellipse([rx - r - w / 2, ry - r - w / 2, rx + r + w / 2, ry + r + w / 2], fill=ink)
    d.ellipse([rx - r + w / 2, ry - r + w / 2, rx + r - w / 2, ry + r - w / 2], fill=colors["top"])
    line(*BAR)
    for stroke in SIOT:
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
    for name, colors in (("keyboard-itda.ico", ON), ("keyboard-itda-paused.ico", PAUSED)):
        sizes = (16, 20, 24, 32, 40, 48, 64, 256)
        images = [draw(s, colors, small=s <= 40) for s in sizes]
        out = folder / name
        images[-1].save(out, format="ICO", sizes=[(s, s) for s in sizes], append_images=images[:-1])
        outs.append(out)
    return outs


def preview():
    """A sheet of every size for checking by eye."""
    sizes = (16, 32, 64, 128, 256)
    sheet = Image.new("RGBA", (sum(sizes) + 20 * len(sizes) + 20, 256 * 2 + 60), (236, 238, 242, 255))
    x = 20
    for s in sizes:
        sheet.alpha_composite(draw(s, ON, s <= 40), (x, 20))
        sheet.alpha_composite(draw(s, PAUSED, s <= 40), (x, 300))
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
