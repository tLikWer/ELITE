"""Evaluate upstream plist/rule templates for portable preflight, not Bazel analysis."""
import ast
import json
from pathlib import Path
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]


def evaluate_rule_arguments():
    settings = json.loads((ROOT / "elite/project.json").read_text(encoding="utf-8"))
    rules = {}
    source = (ROOT / "Telegram/BUILD").read_text(encoding="utf-8")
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
    namespace.update(telegram_bundle_id=settings["bundle_id"],
                     telegram_app_specific_url_scheme=settings["url_scheme"],
                     telegram_team_id="TESTTEAM01", telegram_aps_environment="production",
                     telegram_enable_icloud=True, telegram_enable_siri=True,
                     telegram_has_widget_runtime_extension=False,
                     telegram_use_xcode_managed_codesigning=False, telegram_bazel_path="/test/bazel")
    exec(compile(tree, "Telegram/BUILD (portable template check)", "exec"), namespace)
    return rules
