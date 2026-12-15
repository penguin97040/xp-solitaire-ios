#!/usr/bin/env python3
"""Build the iOS app's card images and app icon from your own copies of sol.exe and cards.dll.

The card art and icon belong to the original game, so they are never stored in this
repository. This script reads them from the Windows files you supply and writes them to
XPSolitaire/Generated/, which Git ignores.

Usage:
    tools/build_assets.py [--sol PATH] [--cards PATH]

By default it looks for sol.exe and cards.dll in the folder above this repository.
"""
import argparse
import hashlib
import json
import shutil
import struct
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
from extract_pe_resources import decode_dib, extract, write_png  # noqa: E402

GENERATED = REPO / "XPSolitaire" / "Generated"
FACES_DIR = GENERATED / "CardFaces"
BACKS_DIR = GENERATED / "CardBacks"
APPICON_DIR = GENERATED / "Assets.xcassets" / "AppIcon.appiconset"

# The Windows XP SP2/SP3 builds the layout and resource order were recovered from.
# Other builds may work, but the resource order has only been checked against these.
KNOWN_HASHES = {
    "sol.exe": "a6fc95a5b288593c9559bd177ec43bf9b30d8a98cf19e82bf5a1ba5600857f04",
    "cards.dll": "0fb81e48d8b45e9995ae1e05fd28c1631dbbcdc71180904c1356bfa2c1ead506",
}

BOARD_GREEN = (0, 128, 0)
ICON_SIZE = 1024


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_input(path, label):
    if not path.is_file():
        sys.exit(f"build_assets.py: {label} not found at {path}. Pass --{label.split('.')[0]} PATH.")
    if sha256(path) != KNOWN_HASHES[label]:
        print(f"warning: {label} is not the known Windows XP build; the card order may differ",
              file=sys.stderr)


def decode_card_rgba(cards_raw, resource_id, transparent_corners=True):
    payload = (cards_raw / f"id_2__id_{resource_id}__id_1033.bin").read_bytes()
    width, height, bpp, palette, rows = decode_dib(payload)
    rgb_rows = [[palette[px] if bpp <= 8 else px[:3] for px in row] for row in rows]
    alpha = [[255] * width for _ in range(height)]
    if transparent_corners:
        # The original draws cards with three clipped pixels in each corner.
        corners = [
            (0, 0), (1, 0), (0, 1),
            (width - 1, 0), (width - 2, 0), (width - 1, 1),
            (width - 1, height - 1), (width - 1, height - 2), (width - 2, height - 1),
            (0, height - 1), (1, height - 1), (0, height - 2),
        ]
        for x, y in corners:
            alpha[y][x] = 0
    return width, height, rgb_rows, alpha


def build_cards(cards_raw):
    FACES_DIR.mkdir(parents=True)
    BACKS_DIR.mkdir(parents=True)
    # Resource IDs 1...52 are faces in suit groups of thirteen: clubs, diamonds,
    # hearts, spades, each ace to king. Game card IDs are rank * 4 + suit.
    for resource_id in range(1, 53):
        suit = (resource_id - 1) // 13
        rank = (resource_id - 1) % 13
        width, height, rgb, alpha = decode_card_rgba(cards_raw, resource_id)
        write_png(FACES_DIR / f"face_{rank * 4 + suit:02d}.png", width, height, rgb, alpha=alpha)
    # Resource IDs 54...65 are the twelve card backs.
    for resource_id in range(54, 66):
        width, height, rgb, alpha = decode_card_rgba(cards_raw, resource_id)
        write_png(BACKS_DIR / f"back_{resource_id}.png", width, height, rgb, alpha=alpha)
    # Resources 67 and 68 mark an empty stock as blocked (X) or recyclable (O).
    for resource_id, name in [(67, "stock_empty_blocked"), (68, "stock_empty_recycle")]:
        width, height, rgb, alpha = decode_card_rgba(cards_raw, resource_id)
        write_png(GENERATED / f"{name}.png", width, height, rgb, alpha=alpha)
    # Resource 53 is the stippled empty-card mask, drawn with SRCAND over the green board:
    # white pixels let the board show through, black pixels stay black.
    width, height, bpp, palette, rows = decode_dib(
        (cards_raw / "id_2__id_53__id_1033.bin").read_bytes())
    rgb, alpha = [], []
    for row in rows:
        colours = [palette[px] if bpp <= 8 else px[:3] for px in row]
        rgb.append([BOARD_GREEN if c == (255, 255, 255) else (0, 0, 0) for c in colours])
        alpha.append([0 if c == (255, 255, 255) else 255 for c in colours])
    write_png(GENERATED / "empty_card.png", width, height, rgb, alpha=alpha)


def decode_icon_32bit(sol_raw, resource_id):
    """Decode a 32-bit BGRA icon image (XOR bitmap followed by an AND mask)."""
    data = (sol_raw / f"id_3__id_{resource_id}__id_1033.bin").read_bytes()
    width, double_height, _planes, bpp = struct.unpack_from("<iiHH", data, 4)
    if bpp != 32:
        sys.exit(f"build_assets.py: icon {resource_id} is {bpp}-bit, expected 32-bit")
    height = double_height // 2
    pixel_start = struct.unpack_from("<I", data, 0)[0]  # header size, normally 40
    stride = width * 4
    pixels = []
    for y in range(height):
        src = pixel_start + (height - 1 - y) * stride  # bottom-up rows
        row = []
        for x in range(width):
            b, g, r, a = data[src + x * 4:src + x * 4 + 4]
            row.append((r, g, b, a))
        pixels.append(row)
    return width, height, pixels


def build_icon(sol_raw):
    """Make an opaque 1024 x 1024 iOS icon: the 48 x 48 Solitaire icon enlarged with
    hard pixel edges, centred on the board green."""
    width, height, pixels = decode_icon_32bit(sol_raw, 6)
    # Fill about three quarters of the canvas, so the rounded icon mask never clips it.
    scale = (ICON_SIZE * 3 // 4) // max(width, height)  # 16 for a 48 px icon
    offset_x = (ICON_SIZE - width * scale) // 2
    offset_y = (ICON_SIZE - height * scale) // 2
    canvas = [[BOARD_GREEN] * ICON_SIZE for _ in range(ICON_SIZE)]
    for y in range(height):
        for x in range(width):
            r, g, b, a = pixels[y][x]
            if a == 0:
                continue
            bg = BOARD_GREEN
            colour = tuple((c * a + bc * (255 - a)) // 255 for c, bc in zip((r, g, b), bg))
            for dy in range(scale):
                row = canvas[offset_y + y * scale + dy]
                start = offset_x + x * scale
                row[start:start + scale] = [colour] * scale
    APPICON_DIR.mkdir(parents=True)
    write_png(APPICON_DIR / "AppIcon.png", ICON_SIZE, ICON_SIZE, canvas)
    (APPICON_DIR / "Contents.json").write_text(json.dumps({
        "images": [{"filename": "AppIcon.png", "idiom": "universal",
                    "platform": "ios", "size": "1024x1024"}],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n")
    (APPICON_DIR.parent / "Contents.json").write_text(json.dumps(
        {"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--sol", type=Path, default=REPO.parent / "sol.exe")
    parser.add_argument("--cards", type=Path, default=REPO.parent / "cards.dll")
    args = parser.parse_args()
    check_input(args.sol, "sol.exe")
    check_input(args.cards, "cards.dll")

    if GENERATED.exists():
        shutil.rmtree(GENERATED)
    GENERATED.mkdir(parents=True)
    with tempfile.TemporaryDirectory() as tmp:
        sol_raw = Path(tmp) / "sol"
        cards_raw = Path(tmp) / "cards"
        extract(args.sol.read_bytes(), sol_raw)
        extract(args.cards.read_bytes(), cards_raw)
        build_cards(cards_raw)
        build_icon(sol_raw)
    print(f"wrote 52 faces, 12 backs, 3 pile images and the app icon to {GENERATED}")


if __name__ == "__main__":
    main()
