# EliteAutomation

This module is Foundation-only. UIKit, TelegramCore, Postbox, networking, account sessions and
message media codings belong to adapters in their existing modules. Do not introduce another
interpreter for buttons, personalization or message templates.

- Register implementation and typed metadata together. Unsupported actions must not be advertised.
- All stores are account-scoped; never infer an account from the currently selected UI account.
- Dry runs and unsaved previews must never invoke the host or replace persisted workflows.
- Persist event receipts, network reservations and effect claims before invoking external actions.
  Interrupted effects are not replayed. A returned queued message is not confirmed delivery.
- Propagate causation through local events, queued outgoing IDs and nested workflow calls.
- Saved definitions have no count cap. Execution budgets, recursion depth, generated-value size,
  deadlines and network quotas bound individual runs.
- Imported packages remain disabled; review transitive permissions and reject missing local assets.
- Keep button base appearance separate from runtime overrides. Both rendering and state reads use
  `EAButton.resolvingAppearance`. One-shot animation tokens are consumed by presentation.
- Setting leases must restore only while their last applied value still owns the setting; explicit
  user changes invalidate the leases. Account and chat lifecycle release must remain idempotent.

Run `python ci/test_elite_automations.py` from the repository root with Swift on PATH. The production
sources and XCTest suite also have Bazel host targets. Passing this suite is not Telegram/iOS
typechecking or visual acceptance; follow the root guides for the full build and recorded frames.

The integration map and current delivery limits are in `elite/AUTOMATIONS.md`.
