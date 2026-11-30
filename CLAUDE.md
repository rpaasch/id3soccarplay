# CLAUDE.md

Private iOS app (ID3Maps) that gives Apple Maps / CarPlay the VW ID.3's live battery level and a
learned consumption model. Swift 6, SwiftUI, iOS 17+, XcodeGen (`project.yml`). Built and signed
by GitHub Actions (`.github/workflows/ios.yml`, workflow_dispatch with `sign=true`).

## UI rules (the owner's wishes)

- **Light and clear screens. No explanatory text on the screens.** A card shows numbers, charts
  and at most one short line. Any explanation goes behind the ⓘ button: `Card(title:symbol:info:)`
  or `InfoButton(text:)`. Before adding a `Text` of more than one short line, put it in `info`.
- No status lines about the backend on the front page ("Hentet fra Workeren" etc.). Show a line
  only when something is wrong, and keep it short.
- Danish UI text; code, comments and commits in English.
- Fonts go through `Font.fig(...)` (system font, Sources/Shared/AppFont.swift).

## Safety rules for the OBD dongle (do not relax)

- Only `AT…` dongle settings and UDS ReadDataByIdentifier (`22` + 4 hex) are ever sent
  (`OBDManager.isAllowed`).
- Only during a CarPlay drive, with the car on (12 V ≥ 13 V) and moving.
- GPS positions leave the phone only inside the log upload, encrypted on the phone (AES-GCM, key
  from the status token; `LogUploader.swift`, read with `tools/readlog.mjs`). The Worker stores
  ciphertext only. Everything else sent to the Worker is aggregates.

## Secrets

The repository is public: no keys, tokens or passwords in git.
