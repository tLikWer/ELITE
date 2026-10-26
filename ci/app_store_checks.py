"""Portable checks for concrete App Store warnings seen in Elite build 100006.

Run on source resources before compilation, and again on the real extracted IPA.
This is not a replacement for Apple's server-side validation.
"""
import ast
import hashlib
from pathlib import Path
import plistlib
import runpy
import struct

from build_contract import ROOT, evaluate_rule_arguments

PURPOSE_KEYS = (
    "NSCameraUsageDescription", "NSContactsUsageDescription", "NSFaceIDUsageDescription",
    "NSLocationAlwaysAndWhenInUseUsageDescription", "NSLocationWhenInUseUsageDescription",
    "NSMicrophoneUsageDescription", "NSMotionUsageDescription",
    "NSPhotoLibraryAddUsageDescription", "NSPhotoLibraryUsageDescription",
    "NSSiriUsageDescription", "NSSpeechRecognitionUsageDescription",
)
FONT_SUFFIXES = {".otf", ".ttf", ".ttc", ".otc", ".dfont", ".woff", ".woff2"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def png_size(path):
    # Xcode may prepend CgBI to optimized PNGs, so IHDR is not at a fixed offset.
    data = path.read_bytes()
    require(data.startswith(b"\x89PNG\r\n\x1a\n"), f"Invalid PNG: {path.name}")
    offset = 8
    while offset + 12 <= len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        require(offset + 12 + length <= len(data), f"Truncated PNG: {path.name}")
        if data[offset + 4:offset + 8] == b"IHDR":
            require(length == 13, f"Invalid IHDR: {path.name}")
            return struct.unpack_from(">II", data, offset + 8)
        offset += length + 12
    raise ValueError(f"PNG has no IHDR: {path.name}")


def check_purpose_strings(info):
    for key in PURPOSE_KEYS:
        require(isinstance(info.get(key), str) and info[key].strip(),
                f"ITMS-90683: missing {key} in main Info.plist (localization alone is insufficient)")


def check_alternate_icons(info, pngs, expected_icons):
    for family, sizes in (("CFBundleIcons", {120, 180}), ("CFBundleIcons~ipad", {152, 167})):
        icons = info.get(family, {}).get("CFBundleAlternateIcons", {})
        require(set(icons) == set(expected_icons), f"Missing/extra alternate icons in {family}")
        for name, icon in icons.items():
            references = icon.get("CFBundleIconFiles", [])
            require(isinstance(references, list) and references, f"No CFBundleIconFiles for {name}")
            found = set()
            for reference in references:
                # Apple's loose-file convention omits the extension and scale.
                base = Path(reference).stem if reference.endswith(".png") else reference
                matches = [p for p in pngs if p.stem.split("@")[0] == base or p.name == reference]
                require(matches, f"Icon reference {reference} has no loose PNG in the bundle")
                for path in matches:
                    width, height = png_size(path)
                    if width == height:
                        found.add(width)
            missing = sizes - found
            require(not missing, f"ITMS-90892: {family}/{name} missing referenced PNG sizes {sorted(missing)}")


def check_fonts(paths, info):
    # Only this independently licensed math font is currently shipped. Review any
    # new font explicitly; names alone cannot detect renamed Apple font binaries.
    math_font = ROOT / "submodules/TelegramUI/Resources/Fonts/latinmodern-math.otf"
    allowed_hashes = {hashlib.sha256(math_font.read_bytes()).hexdigest()}
    fonts = [p for p in paths if p.suffix.lower() in FONT_SUFFIXES]
    for font in fonts:
        require(hashlib.sha256(font.read_bytes()).hexdigest() in allowed_hashes,
                f"ITMS-91198: unapproved embedded font {font.name}; use system fonts or review its license")
    for name in info.get("UIAppFonts", []):
        require(any(p.name == name for p in fonts), f"UIAppFonts references an absent font: {name}")


def source_resources():
    """Read the actual resource glob/excludes, without changing vendored sources."""
    base = ROOT / "submodules/TelegramUI"
    tree = ast.parse((base / "BUILD").read_text(encoding="utf-8"))
    for node in tree.body:
        if not isinstance(node, ast.Expr) or not isinstance(node.value, ast.Call):
            continue
        call = node.value
        kwargs = {k.arg: k.value for k in call.keywords}
        if isinstance(kwargs.get("name"), ast.Constant) and kwargs["name"].value == "TelegramUIResources":
            glob = kwargs["srcs"]
            patterns = ast.literal_eval(glob.args[0])
            excludes = next(ast.literal_eval(k.value) for k in glob.keywords if k.arg == "exclude")
            files = {p for pattern in patterns for p in base.glob(pattern) if p.is_file()}
            excluded = {p for pattern in excludes for p in base.glob(pattern)}
            return files - excluded
    raise ValueError("TelegramUIResources rule is missing")


def source_contract():
    rules = evaluate_rule_arguments()
    rule = rules["TelegramInfoPlist"]
    template = rule["template"].format(**rule.get("defaults", {}))
    info = plistlib.loads(("<plist><dict>" + template + "</dict></plist>").encode())
    folders = [ROOT / "Telegram/Telegram-iOS" / (name.removeprefix(":") + ".alticon")
               for name in rules["Telegram"]["alternate_icons"]]
    # Use the exact pinned Bazel tool to produce CFBundleIconFiles, rather than
    # testing a second hand-written approximation of its plist generation.
    path = ROOT / "build-system/bazel-rules/rules_apple/tools/alticonstool/alticonstool.py"
    tool = runpy.run_path(str(path), run_name="elite_alticonstool")
    info.update({"CFBundleIcons": {}, "CFBundleIcons~ipad": {}})
    tool["insert_alticons"](info, [str(p) for p in folders], ["iphone", "ipad"])
    return info, folders


def validate_source():
    info, folders = source_contract()
    check_purpose_strings(info)
    check_alternate_icons(info, [p for folder in folders for p in folder.glob("*.png")],
                          [p.stem for p in folders])
    check_fonts(source_resources(), info)
    print(f"PASS: App Store source preflight: {len(folders)} iPhone/iPad alternate icons, purpose strings, font resources")


def validate_bundle(app, info):
    check_purpose_strings(info)
    _, folders = source_contract()
    check_alternate_icons(info, list(app.glob("*.png")), [p.stem for p in folders])
    check_fonts((p for p in app.rglob("*") if p.is_file()), info)


if __name__ == "__main__":
    validate_source()
