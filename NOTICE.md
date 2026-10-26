# Copyright, licensing and modifications

Elite is a modified distribution of official TelegramMessenger/Telegram-iOS release-13.1.1, commit fb0e62ba8a147f0821da6aa63c09da7d79a10111.

Telegram and its contributors retain copyright in their code and artwork. Existing copyright notices, vendored licenses and Git history are retained. Elite does not claim ownership of Telegram trademarks or endorsement by Telegram.

Telegram identifies its iOS source as **GNU GPL version 2 or later** at https://telegram.org/apps. `LICENSE` contains the unmodified GPL version 2 text, copied from the already-vendored FFmpeg GPL text. Individual libraries retain their own licenses; consult their LICENSE, COPYING and source notices. The top-level GPL statement does not replace those terms.

Elite modifications, 2026-10-26: display names and permission text; app icons; first intro title and API disclosure; additional unique URL scheme; absolute URLs for two submodules; protected build/signing configuration; Codemagic build-only workflow; tests and documentation; Windows read-only Git-object cleanup in the upstream Python test fixture. New Elite-specific code and E artwork are under GPL-2.0-or-later. No backend or substitute implementation of Telegram functionality was added.

Provide the corresponding modified source, build scripts and dependency revisions alongside distributed binaries as required by the GPL. Publish the exact release source revision. Do not include passwords, private keys, signing archives or private runtime configuration. Real CI builds record source provenance in `artifacts/build-metadata.json`.

Third-party requirements: use your own API ID, distinct name/logo; disclose Telegram API use in the store description and intro; preserve privacy, basic functionality and sponsored messages. Sources: https://core.telegram.org/api/terms and https://core.telegram.org/api/obtaining_api_id .

Original build guide: `README.upstream.md`. Historical sample credentials/profiles remain for provenance; Elite CI never selects them.

The original GitHub/GitLab deployment workflows are preserved, disabled, under `elite/upstream-ci/` so pushing the fork cannot trigger upstream automatic releases.
