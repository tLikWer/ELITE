# Copyright, licensing and modifications

Elite is a modified distribution of official TelegramMessenger/Telegram-iOS [release-13.5](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f), commit `4334a025cfdfcbf10ed5d98d5f07914797e7c19f`. The initial fork was based on 13.1.1. See the [13.5 upgrade notes](elite/UPGRADE_13_5.md) and [changelog](CHANGELOG.md).

Telegram and its contributors retain copyright in their code and artwork. Existing copyright notices, vendored licenses and Git history are retained. Elite does not claim ownership of Telegram trademarks or endorsement by Telegram.

Telegram identifies its iOS source as **GNU GPL version 2 or later** at https://telegram.org/apps. `LICENSE` contains the unmodified GPL version 2 text, copied from the already-vendored FFmpeg GPL text. Individual libraries retain their own licenses; consult their LICENSE, COPYING and source notices. The top-level GPL statement does not replace those terms.

Elite modifications began on 2026-10-26 and include branding, account and chat tools, automation, local presentation, and build and verification tooling. Elite-specific code and E artwork are under GPL-2.0-or-later.

The pinned [TinyASR](https://github.com/dkaraush/tinyasr/blob/58acbfdfd73e31523f4d9ec80b9aae3c0e582f49/LICENSE) and [TinyLID](https://github.com/dkaraush/tinylid/blob/64739ceb84a49d2b57bf2b017ac5a70cb6659a4f/LICENSE) libraries are GPL-3.0-or-later. The “or later” terms on Telegram-iOS and Elite code allow selection of GPLv3 for a combined build. Distribution of a binary linking those libraries must comply with GPLv3 or later, including corresponding source obligations and the notices of other bundled dependencies.

Provide the corresponding modified source, build scripts and dependency revisions alongside distributed binaries as required by the GPL. Publish the exact release source revision. Do not include passwords, private keys, signing archives or private runtime configuration. Real CI builds record source provenance in `artifacts/build-metadata.json`.

Third-party requirements: use your own API ID, distinct name/logo; disclose Telegram API use in the store description and intro; preserve privacy, basic functionality and sponsored messages. Sources: https://core.telegram.org/api/terms and https://core.telegram.org/api/obtaining_api_id .

Original build guide: `README.upstream.md`. Historical sample credentials/profiles remain for provenance; Elite CI never selects them.

The original GitHub/GitLab deployment workflows are preserved, disabled, under `elite/upstream-ci/` so pushing the fork cannot trigger upstream automatic releases.
