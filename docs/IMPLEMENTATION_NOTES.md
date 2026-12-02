# Iris v2 — implementation notes (Phases 0–6)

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
| 1 | strict concurrency + warnings as errors | same, plus `SWIFT_UPCOMING_FEATURE_INFER_SENDABLE_FROM_CAPTURES` (SE-0418) | Xcode 16.2 flags every SwiftData `#Predicate` key path as non-`Sendable` otherwise. All fetch descriptors live in `Iris/Models/Queries.swift`. |
| 5 | vendor `scripts/emoji-test-13.0.txt` | not vendored; `scripts/make_alphabet.swift` documents the source URL and its SHA-256 (`dbd8a566…`) | unicode.org was unreachable from the build container; CI generated the JSON with the same script. `SafetyCodeAlphabet.json` is committed and its SHA-256 is pinned in `SafetyCodeTests`. |
| 5 | `BundleToken.swift` | `BundleToken` is in `SafetyCode.swift` | one less file. |
| 7, 9, 12 | `Sealer`, `PeerConnection`, `FileStreamer`, `FileAssembler` not `Sendable` | `PeerConnection`, `FileStreamer`, `FileAssembler` are `@unchecked Sendable` (still queue-confined) | Network's callbacks are `@Sendable`. |
| 6 | `SessionKeys: Sendable` | `@unchecked Sendable` | CryptoKit's `SymmetricKey` isn't marked `Sendable`. |
| 11a | `MessageRouter.init(…)` starts consuming events | `router.start()` is called by `AppModel` after wiring | tests drive `router.handle(_:)` directly. |
| 13 | attachments in `Iris/Attachments` | `Iris/Attachments-v2` | so v1's `Attachments/` folder can be moved to the v1 backup untouched. |
| 19 | `UIEventSink.nudgeReceived(from:)`, `typingChanged(deviceID:isTyping:)` | both also take the conversation ID | group nudges and typing (item 38). |
| 23 | `scripts/make_icon.swift` | `scripts/make_icon.py` (Pillow) | the icon was drawn in the Linux build container; the PNGs are committed. |
| 30 | tag check reads `.targets.Iris.settings.base.MARKETING_VERSION` | reads `.settings.base.MARKETING_VERSION` | the version moved to project-level settings so both targets share it. |
| 38 | `leave` for every member | the admin can't leave (`GroupError.adminCannotLeave`) | the design doesn't say who becomes admin. |
| 43 | `Command.isAvailable` | `unavailableReason` (nil = available) | the palette shows why a command is greyed out. |
| 43 | `TrustActions.startVerify`; `CommandContext` with 4 fields | no `startVerify` (`/verify` opens the sheet); the context also carries the open room, the live session's peer ID, verify state and whether requests exist | needed to decide `/room end`, `/verify`, `/key` and `/requests` availability. The real actions are `LiveActions` in `Iris/Commands/AppServices.swift`. |
| 46 | `createRoom(...) -> UUID` | `async -> RoomCreation?` (ID plus who "needs update") | the roster is sent live before returning. |
| 46 | Room option in the group composer | `/room` and the ⌘K palette only | one way in is enough for now. |

## Interface redesign (after Phase 6)

The interface was redone on Apple's Liquid Glass guidance:

* Glass is used only for controls floating over content: the composer,
  toasts, the ⌘K palette, banners. Messages and lists are never glass.
  `glassSurface(in:)` and `GlassGroup` in `Iris/Theme/Theme.swift` use
  the real `glassEffect` / `GlassEffectContainer` on macOS 26 (behind
  `#if compiler(>=6.2)`, so Xcode 16 still builds) and a translucent
  material on macOS 14–15. Reduce Transparency gives solid controls, so
  the "Liquid Glass surfaces" toggle is gone.
* The radar (item 47, Technical Plan §11) is replaced by a **Nearby
  shelf** of avatars at the top of the sidebar: click to chat, drop files
  on a contact to send, and the avatar ripples when that Mac sends
  something (still driven by `router.pulses`). `/radar`, `SidebarMode` and
  `RadarLayout` are removed; `PeerAppearance` (initials, avatar hue) and
  `ChatLayout` (day headers, message runs) replace them, with tests.
* Bubble themes became one accent colour (System by default); old choices
  carry over. Wallpapers stay, off by default.

## Renamed: LanLink → Iris

Everything was renamed, internals included: the Xcode project, target,
scheme and folders (`Iris/`, `IrisTests/`), the bundle ID
(`com.iris.app`), the Keychain item (`com.iris.identity`), the data
folder (`~/Library/Application Support/Iris`, store `Iris-v2.store`),
the Bonjour type (`_iris._tcp`), the handshake HKDF label
(`Iris-v2 session`) and the device-ID salt (`Iris-device|`). Builds
called LanLink and builds called Iris therefore can't see each other, and
the first Iris launch starts with a new identity and no history. The
GitHub repository keeps its name, so the Sparkle feed URL is unchanged.
The design documents under `docs/designs/` keep the old name; they
record the design as it was written.

## The Iris design system

The interface was rebuilt on the Iris design system (tokens, brand book
and components kept outside the repository). In code:

* `Iris/Theme/Theme.swift` holds the tokens. `Palette` colours each have
  Light, Dark and Increased-contrast values (dynamic `NSColor`s matched
  on the four aqua appearances); text uses the system label colours, and
  the accent is the `AccentColor` asset (`ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME`),
  so a person's own accent choice wins. `Space`, `Radius`, the `Font.iris*`
  styles, `serif(_:)` for Cormorant Garamond (stepping up a weight with
  Bold Text), `Motion`, `glassSurface`, `prismRim` and `surfaceBackground`
  (which uses `backgroundExtensionEffect` on macOS 26) live there too.
* `Iris/Views/Components.swift`: the mark, `PresenceDot`, `UnreadBadge`,
  `SignalBars` (three bars replacing the Wi-Fi glyph), `NoticeCapsule`,
  `IconButtonStyle`, `SheetScaffold`, `DayHeader` ("Today 9:41").
* The sidebar is Devices, Groups, Rooms and Nearby as rows with presence
  dots, IDs and latency; avatars and the Nearby shelf are gone.
  `PeerAppearance.initials`/`hue` are no longer drawn but stay, with their
  tests, for now.
* Bubbles tighten the sender-side corner inside a run, cap at 72% of the
  thread or 440 pt, and only a message that just arrived animates (rise
  4 pt, 180 ms). Your bubbles have the prism rim.
* The composer is one glass capsule: Nudge, Attach, the field, Whisper
  Mode and Send. Whisper Mode is now per conversation in the view model,
  so the Conversation menu (⌃⌘W) and the composer share it.
* Every toolbar and composer action is a menu command with a shortcut
  (File › Add Device… ⌘N, the Conversation menu, View › Text Size).
* The in-app Light/Dark switch, accent swatches and chat wallpapers are
  removed: the design system follows the system appearance and keeps the
  conversation on `surface`. Old wallpaper files in
  `~/Library/Application Support/Iris/Backgrounds` are left in place.
* Settings › Messages has the Text Size slider (85%–200%).
* Later, at the author's request, Settings › Appearance came back:
  themes from the spectrum (`IrisTheme`, `IrisHue`; deep bubble tones
  keep white text at 5:1 or better; Spectrum fills bubbles with a
  gradient). A theme colours everything: bubbles, accent, selection, the
  glass (`Glass.tint`), a faint wash on the sidebar, surface and received
  bubbles. The separate bubble-colour picker and the prism rim on sent
  bubbles were removed at the author's request. Light/Dark/System,
  Clear Liquid Glass (`Glass.clear` on macOS 26, an ultra-thin material
  before, both under `ChromeSheen`: a reflected-sky band, a dark horizon
  line and a bevelled rim, for a polished chrome look) and a see-through window (a behind-window `NSVisualEffectView`
  under a light surface tint). `IrisStyle` carries them through the
  environment; `irisTheme(_:)` applies them to each scene.
* Iris runs from any folder. `AppLocation` reports where it runs from and
  whether macOS translocated a downloaded copy; Open at login is disabled
  in that case with an explanation. `install.sh` takes `IRIS_DIR`, and
  the package workflow launch-tests the app from `/Applications` and
  from `~/Downloads`.

The icon is built from the design system's three layers in
`design/icon/icon-layer-*.svg` (a pale field, three spectrum bands, the
accent disc at their foot). `scripts/make_icon.py` renders them onto the
macOS icon grid for the asset catalog; for an Icon Composer `.icon`
(macOS 26), import the three SVGs as layers and let Icon Composer add the
glass. `design/icon/iris-mark.svg` is the mark used in the app.

## Editing messages

- `edit` payloads (capability `edit`) carry `editOf` (the message) and the
  new `text`; they go through the outbox like messages, so an offline
  peer gets the edit later. Only the sender can edit, only text, and only
  while they're still in the chat. A receiver ignores an edit older than
  one it already applied (`sentAt`), and doesn't ack an edit whose
  message hasn't arrived yet, so it comes again. Outbox rows for the
  original that haven't gone out are rewritten with the new text.
- Which messages were edited lives in `Iris/edits.json` (`MessageEdits`),
  not in SwiftData: the store's schema is unversioned beyond v2, and a
  new attribute would need a staged migration. Fold it into the schema
  with the next migration.
- Room posts: `placeEdit` re-sends the post with the same ID and
  `editedAt`; only its sender, rate-limited like posts. Private rooms
  (invite-only, never saved) can't be edited.

## Left for the author

These need your Mac, your accounts or your secrets (see `docs/RELEASING.md`):

1. **Spike (item 28)** on macOS 14, 15 and 26: install from a DMG, update
   through Sparkle, and record Q1–Q3 in the design's Open Questions.
2. **Self-signed certificate** `Iris Self-Signed`, exported as `.p12`.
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
   `--iris-write-fixture-store <dir>` and commit the result to
   `IrisTests/Fixtures/store-v2.0.0/` (item 30 step 11).
