# LanLink v2 — implementation notes (Phases 0–6)

How the code differs from `docs/designs/lanlink-v2.md`, and what is left
for the author. Items are numbered as in the design's Detailed
Implementation Plan.

## Built in one pass, so Phase 2 replaces Phase 0 directly

Phases 0–3 were implemented together, so the Phase 0–1 in-memory pending
list (item 11a, "10 s to send, 30 s for the ack") was never written: the
durable outbox of item 35 is there from the start. Consequences:

* `MessageRouter.send` writes `OutboxItem` rows and returns `true`; a
  message stays `queued` until a pinned session appears and fails only
  after 7 days (not 10 s).
* `epochSync`, `needsUpdate` and `blocked` rows (items 35–36) work from the
  first build.

## Deviations

| Item | Plan | Code | Why |
| :--- | :--- | :--- | :--- |
| 1 | strict concurrency + warnings as errors | same, plus `SWIFT_UPCOMING_FEATURE_INFER_SENDABLE_FROM_CAPTURES` (SE-0418) | Xcode 16.2 flags every SwiftData `#Predicate` key path as non-`Sendable` otherwise. All fetch descriptors live in `LanLink/Models/Queries.swift`. |
| 5 | vendor `scripts/emoji-test-13.0.txt` | not vendored; `scripts/make_alphabet.swift` documents the source URL and its SHA-256 (`dbd8a566…`) | unicode.org was unreachable from the build container; CI generated the JSON with the same script. `SafetyCodeAlphabet.json` is committed and its SHA-256 is pinned in `SafetyCodeTests`. |
| 5 | `BundleToken.swift` | `BundleToken` is in `SafetyCode.swift` | one less file. |
| 7, 9, 12 | `Sealer`, `PeerConnection`, `FileStreamer`, `FileAssembler` not `Sendable` | `PeerConnection`, `FileStreamer`, `FileAssembler` are `@unchecked Sendable` (still queue-confined) | Network's callbacks are `@Sendable`. |
| 6 | `SessionKeys: Sendable` | `@unchecked Sendable` | CryptoKit's `SymmetricKey` isn't marked `Sendable`. |
| 11a | `MessageRouter.init(…)` starts consuming events | `router.start()` is called by `AppModel` after wiring | tests drive `router.handle(_:)` directly. |
| 13 | attachments in `LanLink/Attachments` | `LanLink/Attachments-v2` | so v1's `Attachments/` folder can be moved to the v1 backup untouched. |
| 19 | `UIEventSink.nudgeReceived(from:)`, `typingChanged(deviceID:isTyping:)` | both also take the conversation ID | group nudges and typing (item 38). |
| 23 | `scripts/make_icon.swift` | `scripts/make_icon.py` (Pillow) | the icon was drawn in the Linux build container; the PNGs are committed. |
| 30 | tag check reads `.targets.LanLink.settings.base.MARKETING_VERSION` | reads `.settings.base.MARKETING_VERSION` | the version moved to project-level settings so both targets share it. |
| 38 | `leave` for every member | the admin can't leave (`GroupError.adminCannotLeave`) | the design doesn't say who becomes admin. |
| 43 | `Command.isAvailable` | `unavailableReason` (nil = available) | the palette shows why a command is greyed out. |
| 43 | `TrustActions.startVerify`; `CommandContext` with 4 fields | no `startVerify` (`/verify` opens the sheet); the context also carries the open room, the live session's peer ID, verify state and whether requests exist | needed to decide `/room end`, `/verify`, `/key` and `/requests` availability. The real actions are `LiveActions` in `LanLink/Commands/AppServices.swift`. |
| 46 | `createRoom(...) -> UUID` | `async -> RoomCreation?` (ID plus who "needs update") | the roster is sent live before returning. |
| 46 | Room option in the group composer | `/room` and the ⌘K palette only | one way in is enough for now. |

## Left for the author

These need your Mac, your accounts or your secrets (see `docs/RELEASING.md`):

1. **Spike (item 28)** on macOS 14, 15 and 26: install from a DMG, update
   through Sparkle, and record Q1–Q3 in the design's Open Questions.
2. **Self-signed certificate** `LanLink Self-Signed`, exported as `.p12`.
3. **Sparkle keys**: run `generate_keys`, put the public key in
   `Info.plist` (`SUPublicEDKey`, empty until then — the updater stays off).
4. **GitHub**: create the `release` environment (you as required reviewer)
   with secrets `SIGNING_CERT_P12`, `SIGNING_CERT_PASSWORD`,
   `SPARKLE_ED_PRIVATE_KEY`.
5. **Screenshots (item 33)** of the "Open Anyway" steps for the README.
6. **Manual CUJ checks on two Macs** (CUJ 1–5): CI runs unit and loopback
   tests only; it cannot check Bonjour across two machines, the Local
   Network prompt, Gatekeeper or the UI.
7. After the first `v2.0.0` release, run the exported app once with
   `--lanlink-write-fixture-store <dir>` and commit the result to
   `LanLinkTests/Fixtures/store-v2.0.0/` (item 30 step 11).
