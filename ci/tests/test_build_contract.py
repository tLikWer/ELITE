"""Portable evaluation of plist templates and rule arguments, NOT a Bazel compile."""
import ast
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import sys
from types import SimpleNamespace
import unittest
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import elite


def evaluate_rule_arguments():
    rules = {}
    source = (elite.ROOT / "Telegram/BUILD").read_text(encoding="utf-8")
    tree = ast.parse(source)

    def record(*args, **kwargs):
        if "name" in kwargs:
            rules[kwargs["name"]] = kwargs
        return kwargs

    namespace = {"load": lambda *a, **k: None, "glob": lambda *a, **k: [],
                 "select": lambda d: d["//conditions:default"],
                 "selects": SimpleNamespace(config_setting_group=record), "genrule": record,
                 "config_setting": record, "filegroup": record}
    for node in tree.body:
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Call) and isinstance(node.value.func, ast.Name) and node.value.func.id == "load":
            for arg in node.value.args[1:]:
                namespace[arg.value] = record
    namespace["selects"] = SimpleNamespace(config_setting_group=record)
    namespace.update(telegram_bundle_id=elite.project()["bundle_id"],
                     telegram_app_specific_url_scheme=elite.project()["url_scheme"],
                     telegram_team_id="TESTTEAM01", telegram_aps_environment="production",
                     telegram_enable_icloud=True, telegram_enable_siri=True,
                     telegram_use_xcode_managed_codesigning=False, telegram_bazel_path="/test/bazel")
    exec(compile(tree, "Telegram/BUILD (portable template check)", "exec"), namespace)
    return rules


class BuildContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rules = evaluate_rule_arguments()

    def plist(self, name):
        rule = self.rules[name]
        template = rule["template"].format(**rule.get("defaults", {}))
        return plistlib.loads(("<plist version='1.0'><dict>" + template + "</dict></plist>").encode())

    def test_all_generated_plist_fragments_parse(self):
        for name, rule in self.rules.items():
            if "template" in rule:
                with self.subTest(name=name):
                    self.plist(name)

    def test_display_name_and_url_scheme(self):
        self.assertEqual(self.plist("TelegramInfoPlist")["CFBundleDisplayName"], "Elite")
        self.assertEqual(self.plist("TelegramInfoPlist")["CFBundleName"], "Elite")
        self.assertEqual(self.plist("AppNameInfoPlist")["CFBundleDisplayName"], "Elite")
        urls = self.plist("UrlTypesInfoPlist")["CFBundleURLTypes"]
        self.assertIn(elite.project()["url_scheme"], urls[0]["CFBundleURLSchemes"])
        self.assertIn("tg", urls[1]["CFBundleURLSchemes"])

    def test_all_six_extensions_are_embedded(self):
        self.assertEqual(set(self.rules["Telegram"]["extensions"]), {":ShareExtension", ":NotificationContentExtension", ":NotificationServiceExtensionv1", ":IntentsExtension", ":WidgetExtension", ":BroadcastUploadExtension"})
        self.assertEqual(self.rules["Telegram"]["minimum_os_version"], "15.0")

    def test_no_official_only_entitlements_for_elite(self):
        ent = self.plist("TelegramEntitlements")
        self.assertEqual(ent["aps-environment"], "production")
        self.assertEqual(ent["com.apple.security.application-groups"], ["group." + elite.project()["bundle_id"]])
        self.assertTrue(ent["com.apple.developer.siri"])
        self.assertEqual(ent["com.apple.developer.icloud-container-environment"], "Production")
        for key in ("com.apple.developer.associated-domains", "com.apple.developer.pushkit.unrestricted-voip", "com.apple.developer.in-app-payments", "com.apple.developer.carplay-messaging"):
            self.assertNotIn(key, ent)

    def test_branding_does_not_change_chat_or_auth_logic(self):
        text = (elite.ROOT / "Telegram/Telegram-iOS/en.lproj/Localizable.strings").read_text(encoding="utf-8")
        self.assertIn('"Tour.Title1" = "Elite";', text)
        self.assertIn("Unofficial client using the **Telegram API**", text)
        self.assertIn('"Login.CodeSentInternal"', text)

    def test_icon_manifest_files_dimensions_hashes_and_no_alpha(self):
        manifest = elite.read_json(elite.ROOT / "elite/icon-manifest.json")
        self.assertGreater(len(manifest), 100)
        for item in manifest:
            with self.subTest(path=item["path"]):
                data = (elite.ROOT / item["path"]).read_bytes()
                self.assertEqual(struct.unpack(">II", data[16:24]), (item["width"], item["height"]))
                self.assertEqual(data[25], 2)  # PNG RGB: opaque App Store icon
                self.assertEqual(hashlib.sha256(data).hexdigest(), item["sha256"])
        mark = elite.ROOT / "Telegram/Telegram-iOS/Telegram.icon/Assets/Plane.svg"
        ET.fromstring(mark.read_bytes())
        self.assertEqual(mark.read_bytes(), (elite.ROOT / "elite/mark.svg").read_bytes())


if __name__ == "__main__":
    unittest.main()
