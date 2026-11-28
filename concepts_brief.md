# LanLink v2: shippable Mac app, groups and its own identity

* **Author:** Nabhyaraj-Sonagara
* **Date:** 2026-11-28

## Overview


LanLink is already a native macOS 14+ SwiftUI app (about 3,800 lines): 1:1 encrypted LAN chat over Bonjour + TCP 42424, files up to 100 MB, nudge, whisper, typing, themes. To use it today you have to build it yourself in Xcode. There's no app icon, no tests, no CI, no release build, messages to an offline peer just fail, and only 1:1 chat exists.

What you asked for:
1. **Shippable to friends**, on a **free path with no $99 Apple Developer ID**.
2. **Group chats.**
3. **A fresh, fun, techy identity** that avoids WhatsApp-style clutter. You chose a mix of three ideas:
   - a ⌘K command palette with slash commands;
   - a radar view of nearby Macs;
   - optional ephemeral rooms.

   The plain chat view stays the default.

Caveat on the review: the multi-lens review ran as one synthesizer pass, because it couldn't start the seven reviewers itself. Its findings were checked against the code, but they're one perspective, not seven independent ones. I can re-run the reviewers one by one if you want that cross-check.

## Analysis

### Foundations to fix before the first friend build


These points come first because they get much harder once friends have installed a build:

1. **The handshake can be replayed** (`Security/CryptoManager.swift:81-103`). Every A↔B session derives the same keys forever. Someone on the LAN can replay A's public `hello` and old sealed frames to B, and they will decrypt and be accepted.
   - Fix: add ephemeral X25519 keys to `hello`/`helloAck`, mix both into HKDF with a transcript hash, and add a per-session sequence counter. This only uses CryptoKit, and it's the same kind of crypto, just made safer.
2. **MAC address as identity is fragile.** `en0` is sometimes Ethernet, Wi-Fi addresses can be private or rotating, and the MAC is broadcast in plaintext. Groups would turn each change into a ghost member.
   - Fix: identity = a short fingerprint of the public key (first 16 bytes of SHA-256). The MAC becomes a display hint at most.
3. **There's no protocol version.** An unknown outer `PacketType` drops the connection, and an unknown payload is ignored without error while the sender still shows "sent".
   - Fix: add `proto` + `caps` to the TXT record and the hello, and add an encrypted `ack` payload for real delivered status.
4. **The database has no schema versioning, and failure ends in `fatalError`** (`App/LanLinkApp.swift:12-15`). An update that changes the schema would crash the app on launch for friends.
   - Fix: add a SwiftData `VersionedSchema` v1 → v2 migration plan, and replace the crash with a recovery screen.
5. **Keychain identity across updates on the free path.** An ad-hoc signature changes on every build, which is likely to cut access to the Keychain identity key. `CryptoManager.init` then quietly generates a new key, and every friend sees the red key-change shield.
   - Fix: sign every build with one **self-signed code-signing certificate**. You create it once for free in Keychain Access and store it as a CI secret, which gives a stable signing identity.
   - Also make key load/save failures explicit instead of silently replacing the key.
   - Fallback if the spike in Phase 1 shows Keychain access still breaks: store the key in a file in the app's sandbox container.
6. **Strangers can push messages and 100 MB files** to anyone with no gate. A radar showing every Mac on café Wi-Fi makes that worse.
   - Fix: add a "Requests" state. Files and group invites are accepted only from contacts.

### Ideal Final Result

A friend opens one DMG, and from then on LanLink updates itself. Any Mac in the room is one gesture away. Groups work with no server and no new cryptography. Nothing is kept that you did not mean to keep, and the window looks as simple as it does today.

### Key contradictions and how the plan resolves them

1. **Groups need an authority and offline delivery, but there is no server and no new crypto.** Each sender stores and forwards its own messages through a durable outbox, and the group creator owns the member list. The pairwise layer stays the only crypto.
2. **Identity must be stable, but the MAC address is not, and it leaks privacy.** The public key is already broadcast, so its fingerprint becomes the identity.
3. **More features, but less clutter.** New features exist but appear only on request: ⌘K is the only new entry point, radar is a sidebar mode, and a room is a group with a flag.
4. **Rooms should vanish, but recipients control their own machines.** The promise becomes "LanLink keeps nothing", stated plainly.
5. **Free distribution, but a stable signing identity.** A self-signed certificate gives a stable identity without the $99 account. It still needs a spike to confirm Keychain access and Sparkle updates survive across builds.

### Plan in phases


Each phase is shippable. Sparkle lands in Phase 1, so later phases reach friends automatically.

#### Phase 0: Foundations (breaking; must land before the first friend build)

Assumption: nobody but you runs LanLink yet, so breaking the wire format and data is acceptable now.

- Add a **test target** in `project.yml` (`LanLinkTests`).
- **Dependency injection:**
  - inject `LocalIdentity`, a `KeyStore` protocol, and the port into `NetworkManager` and `CryptoManager`;
  - two in-process instances must not look like a loopback connection (`PeerConnection.swift:236`).
- **Handshake v2** in `CryptoManager.swift`, `PeerConnection.swift` and `WireProtocol.swift`:
  - ephemeral keys and a transcript-bound HKDF;
  - a `seq` in every sealed payload; reject a seq that is duplicated or lower than the last one.
- **Fingerprint identity:**
  - `Security/MACAddress.swift` is replaced by an `Identity` built from the public key;
  - `Contact.mac` becomes `Contact.peerID`, and `Message.peerMAC` becomes `conversationID` + `senderID`;
  - update the TXT record and the dial tie-break (`NetworkManager.swift:270-274, 345`).
- **Versioning:**
  - add `proto` and `caps` fields;
  - `PacketType` decoding must tolerate unknown values (same pattern as `PayloadKind.init(from:)` in `WireProtocol.swift`).
- **SwiftData:**
  - `SchemaV1` (the current shape) → `SchemaV2` (adds `Conversation`, new IDs), with a `MigrationPlan`;
  - recovery UI instead of `fatalError`.
- **Info.plist:** use `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)` instead of the hardcoded `1.0` / `1`. Sparkle compares these numbers.
- **Persist TOFU warnings** (they're in memory today), and add an "accept new key" flow.
- **Emoji safety code** (on-brand): four emoji derived from both fingerprints, which two people compare in person to verify each other.
  - This replaces typing a MAC address in `AddDeviceView.swift` with that code plus the IP.

#### Phase 1: Ship 1:1 to friends

- `Assets.xcassets` with an AppIcon.
- An About panel via `CommandGroup(replacing: .appInfo)`.
- A launch-at-login toggle in `SettingsView.swift`.
- **Sparkle 2** via SPM in `project.yml`:
  - Info.plist keys: `SUFeedURL`, `SUPublicEDKey`, `SUEnableInstallerLauncherService`;
  - mach-lookup exception entitlements for the `-spks`/`-spki` services in `LanLink.entitlements`;
  - a "Check for Updates…" menu item.
- **Spike first:** confirm that Sparkle updates work and that the Keychain key survives an update, both with a self-signed certificate on macOS 14, 15 and 26. If either fails, use the file-based key store fallback.
- **`.github/workflows/release.yml`** (macos runner), on tag push:
  1. `brew install xcodegen create-dmg`, then `xcodegen generate`.
  2. Import the self-signed .p12 from secrets into a temporary keychain.
  3. `xcodebuild archive`, then export.
  4. `codesign --deep` with the certificate.
  5. `create-dmg`.
  6. Sparkle `generate_appcast` with the EdDSA key from secrets.
  7. Upload the DMG and `appcast.xml` to the GitHub Release.
- Add a CI workflow that runs the tests on every PR.
- Add the **Requests gate** for unknown peers.

#### Phase 2: Reliability

- A durable per-recipient outbox in SwiftData (message × recipient, with status and a 7-day expiry).
  - It replaces the in-memory 10 s outbox (`NetworkManager.swift:31, 574-597`).
  - Flush it after each handshake.
  - Receivers already deduplicate on `Message.id`, so resending is safe.
- An `ack` payload kind.
- Real per-recipient sent / delivered ticks: one quiet glyph, not a read-receipt system.

#### Phase 3: Groups

- **`Conversation` model:** kind (direct/group), retention (persistent/ephemeral), and a roster.
  - 1:1 becomes a two-member conversation, so there is one code path for both.
- **Roster:**
  - The creator is the admin. The roster carries `groupID`, `epoch`, and members as (peerID, public key, name).
  - It's sent pairwise as a `roster` payload. Members accept it only from the admin, and only with a higher epoch.
  - Members who've never met pin each other's keys on the admin's word. The UI says so, e.g. "Ana vouched for Ben".
- **Sending:**
  - Fan out through the Phase 2 outbox.
  - Skip peers without the `groups` capability and show them as "needs update".
- **Ordering:** a per-group Lamport counter; sort by (lamport, senderID).
- **Removing a member:**
  - Bump the epoch and stop fanning out to them. No rekeying is needed.
  - The UI says the removed member keeps the history they already have.
- **Member key change:** pause delivery to that member in all groups until you accept the new key.
- **Limits:**
  - At most 8 members.
  - Group files are capped at 25 MB and sent to one member at a time, to limit the Wi-Fi load and memory use (`IncomingFile.buffer`).
- **Refactor while here** (`NetworkManager` is about 750 lines with 9 callbacks):
  - split out a `SessionRouter` (capabilities, outbox, acks) and a `ConversationService`;
  - replace the callbacks with one `NetworkEvent` enum stream.

#### Phase 4: ⌘K command palette (the only new entry point)

- A palette overlay in `ContentView.swift` with fuzzy search over conversations and commands.
- Slash commands in the chat input (`ChatView.swift`):

  | Command | What it does |
  | --- | --- |
  | `/nudge` | Sends a nudge. `@all` nudges a whole group. |
  | `/whisper` | Sends a whisper message. |
  | `/send` | Opens the file picker. |
  | `/room` | Starts a room. |
  | `/group` | Creates a group. |
  | `/verify` | Shows the safety code. |
  | `/radar` | Switches to the radar view. |

- Monospace accents for the palette and IDs, set in `Theme/Theme.swift`.
- **Declutter rule:** no new toolbar buttons. New features live in the palette.

#### Phase 5: Rooms

- A room is a group with `retention: .ephemeral`.
  - Messages live only in memory and are never written to SwiftData or `AttachmentStore`.
  - Text only in v1.
- **When a room ends:** when the creator leaves or quits, or after a TTL chosen with `/room 30m`.
  - A countdown ring shows how long the room has left.
  - Memory is wiped when the room ends or the app quits.
- **Honest label:** "LanLink won't keep this. Others can still screenshot."

#### Phase 6: Radar (last, and can be cut)

- An alternate mode for the `SidebarView.swift` list. It is not a new window.
- **What the rings mean:**
  - inner ring = connected;
  - middle ring = visible;
  - outer ring = recently seen.

  The angle is a stable hash of the peer ID, and activity shows as a pulse.
- It doesn't fake distance: LAN latency and RSSI tell you nothing about where someone is.
- Drag a file onto a peer to send it (contacts only).

### Files touched most


`project.yml`, `LanLink/Resources/{Info.plist,LanLink.entitlements}`, `Security/{CryptoManager,MACAddress,KeychainStore}.swift`, `Networking/{WireProtocol,PeerConnection,NetworkManager}.swift`, `Models/{Contact,Message}.swift` + new `Conversation.swift`, `ViewModels/LanLinkViewModel.swift`, `App/LanLinkApp.swift`, `Views/{ContentView,ChatView,SidebarView,SettingsView,AddDeviceView}.swift`, new `LanLinkTests/`, new `.github/workflows/{ci,release}.yml`, `README.md` (install guide).


### Verification


- **Automated (CI, macOS runner):**
  - `FrameCodec` and payload round-trips;
  - golden wire fixtures;
  - handshake v2: a replayed hello or frame is rejected, and two sessions get different keys;
  - two-instance loopback integration test on ephemeral ports: handshake → message → ack;
  - `RosterReducer` epoch rules;
  - Lamport ordering;
  - outbox retry after reconnect;
  - SwiftData v1 → v2 migration on a fixture store.
- **Manual, on 2–3 Macs:**
  - install the DMG through Open Anyway;
  - ship v1.0.1 through Sparkle and confirm the update applies and the identity fingerprint is unchanged (no red shield);
  - create a group of 3; put one Mac to sleep, send messages, wake it, and confirm they arrive in the same order;
  - remove a member and confirm they get nothing new;
  - start a room and quit the creator: the room ends, and nothing is left in the SwiftData store;
  - ⌘K reaches every new feature.
- **This cloud container is Linux.** It can't build or run the app, so building, testing and signing run on GitHub Actions macOS runners or your Mac.

## Goals vs. Non-Goals


**In scope**
- A free distributable DMG, signed with the self-signed certificate.
  - Friends open it once via System Settings → Privacy & Security → Open Anyway. The README needs a short guide with screenshots.
- Sparkle 2 auto-update: an EdDSA-signed appcast on GitHub Releases, with sandbox XPC setup.
- An app icon, an About panel, and opt-in launch at login (`SMAppService`).
- A GitHub Actions release workflow on a macOS runner.
- A durable outbox: queued messages are resent when the peer returns.
- Groups using sender fan-out over the pairwise sessions.
- The ⌘K palette, rooms, and the radar.
- A test target.

**Out of scope**
- The Mac App Store and notarization (they need a paid account).
- iOS and Linux builds.
- Relaying messages through other members (that would need signatures, i.e. new crypto).
- Group admin handover or co-admins in v1.
- Promising that rooms "disappear" from other people's machines.

## Alternatives Weighed


| Alternative | Why it was rejected |
| --- | --- |
| Paid Developer ID + notarization | Rejected by you: you want to stay free. Self-signed certificate + Open Anyway instead. |
| Docker / Linux port | Apple-only frameworks and a GUI; covered earlier in this conversation. |
| Shared group key (Sender Keys / MLS) | You wanted no new crypto, and removing a member would need a rekey. Pairwise fan-out makes removal real at no extra cost for groups of 8 or fewer. |
| Relaying group messages through members | Needs sender signatures (Ed25519), i.e. new crypto. |
| Rooms as a separate system | Reusing groups with a retention flag avoids duplicate code. |
| Radar positioned by latency | Meaningless on a LAN. Rings show state instead. |
| Read receipts, reactions, edit/delete | You declined: that's the clutter LanLink avoids. |

## Key Decisions & Staging for Next Steps


- Free distribution with a self-signed certificate. Sparkle ships in the first friend build.
- All breaking changes go into Phase 0.
- Identity = public-key fingerprint.
- Groups use admin-owned rosters with epochs, sender fan-out, at most 8 members, and a 25 MB file cap.
- ⌘K is the only new UI entry point.
- Rooms are ephemeral groups with an honest label.
- Radar comes last and can be cut.
