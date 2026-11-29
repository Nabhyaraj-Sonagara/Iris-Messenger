# Goldfish Annotated Review Report: Stage 9 resolution

**Status:** resolved, 2026-11-29. The author asked for every planning problem to be fixed, so all PROPOSE FIX items were applied to `docs/designs/lanlink-v2.md` and `design_draft.md`.

**Target:** `docs/designs/lanlink-v2.md`. The DetailedRange starts at `## Detailed Implementation Plan`. Some edits were also made in FeatureRange §1, §2, §4, §5, §6 and §7 so the two parts stay consistent.

**Source:** `implementation_readiness_report.md`. That is Stage 9 round 1, covering S9-B1–B7, S9-M1–M32 and the Nit groups.

*This file replaces the Stage 7 resolution report. That earlier version is in git history at commit `264b9df`.*

## Author decisions

| Finding | Decision | Applied where |
| :--- | :--- | :--- |
| S9-B1: where pin, dedupe and outbox logic live in Phases 0–1 | **A thin `MessageRouter` from Phase 0**: pins, quarantine, dedupe, acks, file approval, and today's 10 s in-memory retry. Phase 2 adds the durable outbox. | New phase-ownership table; item 11a (Phase 0); item 35 (Phase 2 extension); §1 table |
| S9-B3: file ownership and pacing | **`SessionManager` assembles and streams files**, keeping the write-callback pacing. For each `fileStart` it asks `MessageRouter` through `FileApprover`, which answers accept, refuse or alreadyHave. The author asked for the recommended option. | Items 11, 11a, 12; §1 table; §6 Files |
| Stage 8 N4 / S9-M23: `epochSync` | **Keep `epochSync` and fill its gaps.** It is sent live, never through the outbox. Each side waits at most 5 s. Peers without `groups` are skipped. A higher epoch pauses only that group, until the admin's roster or confirmation arrives. | §4 table, §5 `payloadKind`, §7, item 35 |
| S9-M1: 256-emoji alphabet | **A rule plus a committed fixture.** The rule selects from Emoji 13.0 `emoji-test.txt`: five groups, only single code points, the first 256 in list order. The result is committed as `SafetyCodeAlphabet.json` and checked by a hash test. | Item 5 |

## Blockers, all PROPOSE FIX, applied

* **S9-B1:** see the decision above. `ConversationService` is also created in Phase 0 for direct chats (item 19), so receive and send logic is written only once.
* **S9-B2:** `verify*` payloads are exempt from the quarantine. This is stated in §2 and enforced in item 11a. VerifyView runs over the quarantined session (item 21).
* **S9-B3:** see the decision above.
* **S9-B4:** `OutboxItem` gains `payload: Data`, plus an optional `messageID` and `conversationID`. `payloadKind` now includes `leave`. `epochSync` is removed from the outbox (§5, item 15).
* **S9-B5:** `RosterReducer.apply` now takes a `RosterContext`, which includes the session key and the pinned admin key (item 39).
* **S9-B6:**
  * `MessageBubbleView` moves into Phase 0 (item 20).
  * `MessageStatus` gains `receiving` for incoming files.
  * `isFromMe` is no longer stored or computed on the model.
  * The `Contact.messages` and `Message.contact` relationships are removed, and Decline deletes conversations explicitly (items 15 and 34).
* **S9-B7:** the build number is `1000 + GITHUB_RUN_NUMBER` everywhere. The release job uses `environment: release` (items 24 and 30).

## Majors, all PROPOSE FIX, applied

| ID | Fix |
| :--- | :--- |
| S9-M1 | Alphabet rule and fixture. The `code()` byte encoding is spelled out (item 5). |
| S9-M2 | Committer is the lower peer ID. The second Mac auto-opens VerifyView, or shows a notification if it is not in front. The timeout starts at the first `verify*` payload. Mismatch, timeout and disconnect each have their own message (items 5 and 21). |
| S9-M3 | The `LANLINK_FILE_KEYSTORE` switch is removed. `FileKeyStore` is added only if the spike fails (item 3). |
| S9-M4 | `KeyLoadResult.error(Error)` wraps `KeyStoreError.keychain(OSStatus)`. The account `curve25519.private-key` is named. A corrupt key throws `.corrupt`. `privateKey` is typed (items 3 and 4). |
| S9-M5 | The fallback device ID is hashed in the same way as the hardware one: lowercase hex (item 4). |
| S9-M6 | `FrameCodec.encodeBody` and `frame(body:)` keep the exact bytes. The transcript formula is stated (items 6, 8 and 9). |
| S9-M7 | `senderName` is removed from `WirePacket` (§4, item 8). |
| S9-M8 | `Capability.required(for:)` is a function of the whole payload. All four capabilities are advertised. Decode defaults are given. `EpochEntry` is an array (§4, item 8). |
| S9-M9 | New `PeerConnection` init and delegate signatures; the handshake timeout covers `ready`; the expected peer ID is checked when dialling; a `ready` that doesn't match closes the session (item 9). |
| S9-M10 | `SessionTransport` is an `async` API that hops onto the queue (item 11). |
| S9-M11 | `boundPort`, `start() async throws` until ready, and a `browse: false` option; the 42424 fallback is kept (item 11). |
| S9-M12 | The test target is hostless (item 1). |
| S9-M13 | New `SessionTransport` protocol, used by the test fakes (item 11). |
| S9-M14 | `PresenceState` is `.connected` or `.visible`. "Recent" is computed by the radar from `lastSeenAt` and the router's last-seen map; `isOnline` is kept (items 11, 16 and 48). |
| S9-M15 | The scheme is defined in XcodeGen `schemes:` with coverage on. Strict concurrency and warnings-as-errors are on for both targets. IOKit link syntax and a coverage script are added (items 1, 29 and 29a). |
| S9-M16 | Test file paths and fixture names are given. New `FileTransferTests` and `RequestsTests`. Lamport-on-receive is tested (items 22, 34 and 42). |
| S9-M17 | `ModelContainer(for: Schema(versionedSchema:), migrationPlan:, configurations:)` (item 17). |
| S9-M18 | The v1 `default.store` is moved to a dated backup folder automatically. v2 uses its own named store. §5 is aligned with this (§5, item 14). |
| S9-M19 | New fields `Message.systemEvent` and `arrivedLate`. `Message.id` is not unique (§5, item 15). |
| S9-M20 | The streamer starts at once and stops on an early ack. It reuses today's announcement and chunk checks, stall sweep and reap-on-close. The approver supplies `maxBytes` (items 11a and 12). |
| S9-M21 | Requests caps, truncation, refused files and rosters, Accept/Decline, and tests (item 34). A stranger's request contact is created on its first message (item 11a). |
| S9-M22 | Connect by IP: match on `sessionOpened.address` within 10 s, then create or update the Contact with the alias and `lastKnownAddress` (item 20). |
| S9-M23 | `epochSync` decision (see above). |
| S9-M24 | One ordered receive rule. Acks are accepted only from the row's recipient. Requests are acked (item 11a). |
| S9-M25 | Glyphs and tooltips for every state (items 20 and 36). |
| S9-M26 | `ConversationService.leave` and an admin-only Add UI (items 38 and 41). |
| S9-M27 | Room roster acceptance rule, `RoomMessage`, routing by `conversationID`, the exact label text, and room end on quit via `applicationShouldTerminate` with `.terminateLater` and a 1 s wait (item 46). |
| S9-M28 | `CommandContext`, target resolution by name, duration grammar (`<n>m` or `<n>h`, 5 min to 12 h, default 30 min), `openSettings`, `/updates` (item 43). |
| S9-M29 | Sparkle is pinned to `exactVersion: "2.6.4"` and the matching tools are downloaded. The tag must equal `v$MARKETING_VERSION` (items 24 and 30). |
| S9-M30 | The Recovery warning wording is fixed. "Your ID" is defined once and used consistently (item 18). |
| S9-M31 | Each spike observation now has a decision table (item 28). |
| S9-M32 | `NetworkEvent` has full associated values and the `address` type (item 10). |

## Nits

Applied:
* types for `HelloFields`, `ReadyFields` and `SessionKeys`, and the HandshakeV2 namespace;
* the CryptoKit HKDF path;
* the `SealerError` type;
* the `address` type, and the `bonjourName()` replacement;
* `AttachmentStore` signatures;
* repo-relative paths, and symbol references instead of line numbers in the plan;
* API names: `openSystemSettingsLoginItems`, `orderFrontStandardAboutPanel`, `openSettings`, `accessibilityReduceMotion`, SF Symbols;
* the radar angle given as 4 hex characters;
* when ChatView switches to `Ordering`;
* `blocked` and `attempts` are now set by the router;
* a Type / Scope line on every item;
* icon file names listed;
* the wording fixes (`leave`, "thin layer", "effectively", "lasts 30 s");
* the Phase 0 release wording;
* housekeeping items 49 and 50 stay removed.

Declined:
* The "*Drafted with EGM*" footer is now dropped as part of the rewrite.
* "Three-key-agreement" is kept in §3 as the name the author chose. It is described there as KK-style.
  * Stage 8 ZO-M6 notes that the DH set matches XX instead. That is a naming fix in the FeatureRange, recorded here for the next Stage 8/9 pass.

## Not addressed in this pass (outside the Stage 9 scope)

These are open Stage 8 scope items:
* ZO-M1: Phases 4–6 are not marked as cuttable.
* ZO-M5: rooms are still a parallel system.
* N1: the pending-key subsystem is the cost of keeping the device ID. `rejectedKeys` is now bounded to 10 (item 21).
* N9: `/key` duplicates VerifyView.
* IC-1: the reason given for not relaying.
* IC-4: room messages lost during a presence flap should be listed in Risks.

---

# Addendum: Stage 9 round 2 Blockers (2026-11-29)

**Status:** resolved. The author asked for the remaining Blockers to be fixed. Source: `implementation_readiness_report.md`, round 2.

| Blocker | Author decision / fix | Where |
| :--- | :--- | :--- |
| R2-B1: no key pinned at first contact; no Nearby → chat path | **Author's decision: a key is pinned only when the user acts.** That happens on starting a chat from Nearby, accepting a Request, or finishing Connect by IP. A Request holds a *provisional* key. If that key changes before you accept, it is replaced and the request shows a notice. The router keeps a session table with a trust state for each session: pinned, unknown, provisional, quarantined, or refused. New calls: `openChat(withPeer:)`, `acceptRequest(deviceID:)`, `connect(toHost:)`. Sends use pinned sessions only, and every contact you can send to has a pin. | §2, §8, items 11a, 16, 19, 20, 21, 22, 34 |
| R2-B2: `/verify` can't be built | The handshake transcript is now carried in `didBecomeReady` and `sessionOpened`. `MessageRouter` is the only owner of `VerifySession`. It sends `verify*` messages through a private `sendVerify` that skips the pin check, on any session except a refused one. `VerifySession` is a pure value with an injected `now` and `randomBytes`. Whoever starts first commits; if both start at once, the lower peer ID wins. `VerifyView` only reads the router's state. | items 5, 9, 10, 11a, 21, 22 (new `VerifyFlowTests`) |
| R2-B3: `xcodegen generate` fails in Phase 0 | The test target's sources are written as XcodeGen YAML. `LanLink/Services` and `LanLink/Commands` are marked `optional: true`. | item 1 |

**Still open:** the round 2 Majors (R2-M1 to R2-M30) were not part of this pass. Their status is unchanged in `implementation_readiness_report.md`. R2-M5 (Connect by IP matching) is now resolved by `connect(toHost:)` and the `address` rule in item 10.

---

# Addendum: Stage 9 round 2 Majors (2026-11-29)

**Status:** resolved. The author asked for all remaining Majors to be fixed. Every R2-M finding in `implementation_readiness_report.md` was applied to `docs/designs/lanlink-v2.md` and `design_draft.md`.

## Author decisions

The author chose the recommended option in each case.

| Finding | Decision |
| :--- | :--- |
| R2-M4: Requests in Phase 0 | The Requests gate moves to Phase 0 (item 34 becomes item 22a). |
| R2-M8: file approval race | The sender waits up to 10 s for a new `fileReply` (accept, refuse or alreadyHave) before sending any chunk. Refused files are never resent. |
| R2-M7: verify alert in background | In-app only: Dock bounce, and the sheet is already open when you return. No `UserNotifications`. |
| R2-M19: name in Bonjour | The name stays in the broadcast. §2 is corrected and the name is listed in Risks. |

## Fixes by finding

| ID | Fix (where) |
| :--- | :--- |
| M1 | Wiring diagram plus the `UIEventSink` protocol. The router holds `conversations` (unowned) and `ui` (weak). `AppModel` builds the graph (plan header; items 11a, 17, 19). |
| M2 | Table of how each incoming payload kind is handled. New `sendLive` for typing, nudge, ack, `epochSync` and rooms, with no retry (plan header; item 11a). |
| M3 | Phase 0–1 in-memory pending list: 10 s to send, 30 s to be acked, then `delivered` (item 11a; header table). |
| M5 | `connect(toHost:)` together with the `address` rule (fixed with the Blockers). |
| M6 | `AppModel` with phases starting, running and failed; `boot`, `retry`, `startFresh` and `createNewIdentity`. Boot runs from `.task`. No relaunch and no `assumeIsolated` (items 17 and 18). |
| M9 | `sendFile` keeps today's checks and banner text. Upload progress is keyed on `fileProgress`. New `refused` status (items 15, 19, 20). |
| M10 | `encodeBody` throws `.oversized` (item 8). |
| M11 | `AppServices` is built only from protocols (`ChatActions`, `TrustActions`, `UpdateChecking`), so Commands compile in tests (item 43). |
| M12 | `AppPaths` is injected. `AttachmentStore` becomes a struct. `StoreSetup` is injectable. `BundleToken` lets tests find bundled files. There is a seam for the IOKit fallback (items 4, 5, 13, 14). |
| M13 | `@unchecked Sendable` for the queue-confined `SessionManager`, `NSLock` in `InMemoryKeyStore`, and a weak approver set once. Each existing warning has an owning item (items 1, 3, 11). |
| M14 | The coverage script reads only the `LanLinkTests` target, using `jq`. The release job gets `permissions: contents: write` (items 29a, 30). |
| M15 | The spike uses build numbers 1001 and 1002 (item 28). |
| M16 | Full schema table: raw-string enums, type names, defaults, `caps: [String]`, when the direct conversation is created (item 15). |
| M17 | Lamport numbers on every message from Phase 0. `Ordering` moves to Phase 0 as item 19a. |
| M18 | Presence lists only reachable peers. Stored `isOnline` is removed and `unreachableSince` suppression is kept (item 16). |
| M20 | `RosterRejection` enum with an order of checks. A new roster must name the sender as admin and include the local device (item 39). |
| M21 | Room-scoped pins from the roster, `createRoom`, a room flag passed to `Capability.required`, and `AppDelegate` reaching services through `AppModel` (§9, items 8, 46). |
| M22 | `CommandEffect` and `Sheet`. Availability table. Keyword matching (item 43). |
| M23 | Phase file lists completed. Phase 2 lists `ConversationService`; Phases 3–6 list the view model, router, `ContentView` and `SidebarView` (items 35, 38, 44, 46, 48). |
| M24 | `addMember` side effects defined. A bare `/room` has no time limit. The `blocked` clearing rule now matches §7 (§9, items 35, 38, 43, 46). |
| M25 | The brief now governs phase order only, and the plan says the Technical Plan wins where they differ (plan header). |
| M26 | The v1-key claim is narrowed to "if the signature allows (Q1)" (item 3). |
| M27 | G6 is split: recovery is covered now; migration starts with V3, using a fixture store from v2.0.0 (items 14 and 30; Verification Plan). |
| M28 | Redial every 30 s for both Bonjour-visible and IP-added contacts. Timing test added (§6; items 35, 37). |
| M29 | "Delete" is now defined per item, and item 6 names where each `CryptoManager` piece goes. |
| M30 | "Your ID" is defined once as the first 8 characters of the peer ID. Device IDs are never shown (plan header; item 15). |

The cheap round-2 Nits were fixed along the way:
* `HandshakeV2` types;
* `fileComplete` URL versus stored name;
* old `store(_ data:)` removed;
* attachment deletion on Decline;
* v1 attachments backed up;
* `static let` / computed schema members;
* explicit `ModelConfiguration(url:)`;
* XcodeGen YAML;
* vendored `emoji-test.txt` and the SHA-256 constant;
* keychain, archive, export and `generate_appcast` flags;
* pinned Xcode;
* `yq` for the tag check;
* matching test commands;
* `directID`, `PeerConnection`, `ConversationService` and radar tests;
* the CUJ-to-phase map;
* the spike gate wording;
* the 4096-byte UTF-8 cap;
* nudges and typing from requests dropped;
* the red `failed` glyph kept;
* the composer's Room option deferred to Phase 5;
* the `createGroup` error type.

**Not re-reviewed yet.** A fresh Stage 9 run on the revised plan is the next check.
