import copy
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import app_store_checks as checks
from generate_icons import chunk, png


class AppStoreChecksTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.info, cls.folders = checks.source_contract()
        cls.pngs = [p for folder in cls.folders for p in folder.glob("*.png")]
        cls.names = [p.stem for p in cls.folders]

    def test_actual_source_resources_and_upstream_generated_icon_references(self):
        checks.validate_source()
        self.assertEqual(len(self.names), 12)

    def test_location_key_must_exist_in_base_plist_even_if_localized(self):
        info = copy.deepcopy(self.info)
        del info["NSLocationAlwaysAndWhenInUseUsageDescription"]
        with self.assertRaisesRegex(ValueError, "ITMS-90683"):
            checks.check_purpose_strings(info)

    def test_all_required_purpose_strings_must_be_nonempty(self):
        for key in checks.PURPOSE_KEYS:
            with self.subTest(key=key), self.assertRaises(ValueError):
                checks.check_purpose_strings(dict(self.info, **{key: "  "}))

    def test_old_incomplete_ipad_variants_are_rejected(self):
        for name in ("WhiteFilledIcon", "Premium", "PremiumBlack", "PremiumTurbo"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                incomplete = [p for p in self.pngs if not (p.parent.stem == name and checks.png_size(p)[0] in (152, 167))]
                checks.check_alternate_icons(self.info, incomplete, self.names)

    def test_correct_pixels_without_plist_reference_are_rejected(self):
        info = copy.deepcopy(self.info)
        info["CFBundleIcons~ipad"]["CFBundleAlternateIcons"]["Premium"]["CFBundleIconFiles"] = ["Premium"]
        with self.assertRaisesRegex(ValueError, "ITMS-90892"):
            checks.check_alternate_icons(info, self.pngs, self.names)

    def test_disallowed_apple_font_is_detected_even_after_renaming(self):
        for name in ("AremacFS-Regular.otf", "AremacFS-Semibold.otf"):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as tmp:
                source = checks.ROOT / "submodules/TelegramUI/Resources/Fonts" / name
                renamed = Path(tmp) / "MyCustomFont.otf"
                renamed.write_bytes(source.read_bytes())
                with self.assertRaisesRegex(ValueError, "ITMS-91198"):
                    checks.check_fonts([renamed], {})

    def test_math_font_remains_available(self):
        font = checks.ROOT / "submodules/TelegramUI/Resources/Fonts/latinmodern-math.otf"
        self.assertIn(font, checks.source_resources())
        checks.check_fonts([font], {"UIAppFonts": [font.name]})

    def test_absent_registered_font_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "absent font"):
            checks.check_fonts([], {"UIAppFonts": ["RemovedFont.otf"]})

    def test_png_size_handles_cgbi_and_rejects_malformed_data(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "icon.png"
            data = png(167, 167, "Premium")
            path.write_bytes(data[:8] + chunk(b"CgBI", b"test") + data[8:])
            self.assertEqual(checks.png_size(path), (167, 167))
            for invalid in (b"not a png", data[:20]):
                path.write_bytes(invalid)
                with self.assertRaises(ValueError):
                    checks.png_size(path)


if __name__ == "__main__":
    unittest.main()
