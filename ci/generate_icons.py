#!/usr/bin/env python3
"""Rasterize the simple Elite E mark at each required size, without external packages.

The shape matches elite/mark.svg. All original app-icon slots and filenames stay intact;
the app's existing icon picker therefore keeps working. No Telegram artwork is reused.
"""
import hashlib
import json
from pathlib import Path
import struct
import zlib

ROOT = Path(__file__).resolve().parents[1]
PALETTES = {
    "BlackIcon": ((34, 38, 46), (10, 13, 19)),
    "BlackClassicIcon": ((64, 67, 75), (22, 25, 32)),
    "BlackFilledIcon": ((20, 24, 31), (8, 10, 15)),
    "BlueIcon": ((39, 159, 216), (24, 105, 190)),
    "BlueClassicIcon": ((75, 175, 227), (36, 124, 192)),
    "BlueFilledIcon": ((38, 116, 213), (26, 67, 160)),
    "WhiteFilledIcon": ((243, 246, 250), (205, 218, 235)),
    "New1": ((56, 183, 151), (30, 112, 128)),
    "New2": ((237, 146, 80), (190, 72, 105)),
    "Premium": ((153, 100, 233), (89, 63, 194)),
    "PremiumBlack": ((65, 54, 84), (19, 15, 35)),
    "PremiumTurbo": ((219, 89, 178), (107, 61, 201)),
}


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)


def mark(x, y):
    return (300 <= x < 412 and 264 <= y < 760) or (300 <= x < 724 and (264 <= y < 368 or 656 <= y < 760)) or (300 <= x < 660 and 460 <= y < 564)


def png(width, height, variant):
    top, bottom = PALETTES.get(variant, PALETTES["BlueIcon"])
    foreground = (30, 101, 174) if variant == "WhiteFilledIcon" else (255, 255, 255)
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        background = tuple(round(a + (b - a) * y / max(1, height - 1)) for a, b in zip(top, bottom))
        for x in range(width):
            # 2x2 analytic coverage: each size is drawn directly from the vector coordinates.
            coverage = sum(mark((x + dx) * 1024 / width, (y + dy) * 1024 / height) for dx in (.25, .75) for dy in (.25, .75)) / 4
            raw.extend(round(a * (1 - coverage) + b * coverage) for a, b in zip(background, foreground))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def main():
    resources = ROOT / "Telegram/Telegram-iOS"
    # Every alternate icon must also support iPad, including premium variants.
    # Loose PNGs are consumed by rules_apple's alticonstool and bundled directly.
    for variant in PALETTES:
        folder = resources / (variant + ".alticon")
        sizes = {struct.unpack(">II", path.read_bytes()[16:24]) for path in folder.glob("*.png")}
        for size, suffix in ((76, "Ipad"), (152, "Ipad@2x"), (167, "LargeIpad@2x")):
            if (size, size) not in sizes:
                (folder / (variant + suffix + ".png")).write_bytes(png(size, size, variant))
    paths = set(resources.glob("*.alticon/*.png"))
    for folder in ("AppIcons.xcassets", "DefaultAppIcon.xcassets"):
        paths.update((resources / folder).rglob("*.png"))
    # The icon picker loads the existing .alticon PNGs from the app bundle.
    # Do not touch similarly named premium illustrations in TelegramUI.
    paths.update((ROOT / "Telegram/WatchApp").rglob("AppIcon.appiconset/*.png"))
    manifest = []
    for path in sorted(paths):
        original = path.read_bytes()
        if not original.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"Not a PNG: {path}")
        width, height = struct.unpack(">II", original[16:24])
        variant = next((part.split(".")[0] for part in path.parts if part.split(".")[0] in PALETTES), "BlueIcon")
        content = png(width, height, variant)
        if original != content:
            path.write_bytes(content)
        manifest.append({"path": path.relative_to(ROOT).as_posix(), "width": width, "height": height, "sha256": hashlib.sha256(content).hexdigest()})
    # Icon Composer uses the original schema and filenames, now with the Elite vector mark.
    (resources / "Telegram.icon/Assets/Plane.svg").write_bytes((ROOT / "elite/mark.svg").read_bytes())
    preview = ROOT / "elite/icon-preview.png"
    preview.write_bytes(png(512, 512, "BlueIcon"))
    (ROOT / "elite/icon-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {len(paths)} Elite icon assets, keeping all original pixel sizes")


if __name__ == "__main__":
    main()
