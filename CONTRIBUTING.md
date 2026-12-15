# Contributing to Elite

Start with the [contributor backlog](elite/CONTRIBUTOR_TASKS.md) or report a reproducible Elite issue. If you can check with a test account, say whether the official client reproduces it. File pull requests against `elite` and describe the problem, scope, and checks you ran. For interface changes, include a screenshot or recording from a test account.

## Local checks

Use a [recursive checkout](README.md#build-and-test) with Git LFS. The GitHub **Elite checks** workflow uses Python 3.13 and runs these checks without credentials:

```sh
python -m pip install -r ci/requirements-cache.txt PyYAML==6.0.3
python ci/elite.py validate
python -m unittest discover -s ci/tests -v
python -m unittest discover -s build-system/Make/tests -v
python build-system/Make/PostboxImportCheck.py
```

On Windows use `py -3.13` in place of `python` if necessary. With Swift installed, run:

```sh
swift test --package-path submodules/EliteAutomation
python ci/test_elite_swift.py --check-sources
```

The source check needs the pinned upstream commit in your checkout. On macOS with the pinned Xcode, `python3 ci/test_elite_swift.py` also runs the native host checks. For UIKit, sending, notifications, and compatibility work, record simulator or device scenarios separately. See [Building Elite](elite/BUILDING.md).

Use synthetic workflows and sanitized logs. Keep account IDs, phone numbers, message contents, push tokens, and signing material out of Issues and PRs. If the repository has private vulnerability reporting enabled, use **Security → Report a vulnerability** for sensitive findings.
