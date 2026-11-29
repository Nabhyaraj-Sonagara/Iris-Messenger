# Stage 9: Implementation Readiness Test (round 2): `docs/designs/lanlink-v2.md`

* **Target:** DetailedRange, lines 1051–2120. Reviewers read lines 1–1050 only to resolve references.
* **Context:** `concepts_brief.md` (linked from the design). Reviewers also read the source under `LanLink/`, `project.yml`, `.gitignore`, `Info.plist`, the entitlements file and `README.md`.
* **Dispatch:** three fresh reviewers, sent directly and in parallel. This round reviews the plan as rewritten in commit `9e4435c`. Round 1 is in git history at `264b9df..9e4435c`.

## Reviewer status

| Reviewer | Standard | Status | Verdict | 🔴 | 🟡 | 🟢 |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: |
| `egm-implementation-readiness` | implementation-readiness-standard | completed | **FAIL** | 2 | 17 | 15 |
| `egm-codebase-details` | implementation-readiness-standard | completed | **FAIL** | 1 | 25 | 15 |
| `egm-style` | none | completed | Needs revision | 0 | 14 | 19 |

**Progress since round 1:** 7 → 3 Blockers. Every round-1 Blocker is resolved. Both readiness reviewers say the crypto, wire format, file pacing, schema container, Sparkle, and CI/release items are close to ready, and they confirmed every code citation.

**Round 2 is still not clean.** What remains is mostly the wiring between components: first contact, `/verify`, how the UI connects to the services, and test isolation.

---

## Consolidated Blockers

| ID | Raised by | Finding |
| :--- | :--- | :--- |
| **R2-B1** | readiness B1, codebase M10/M14 | **No key is pinned at first contact, and there is no Nearby → chat flow.** <br>• `MessageRouter.send` requires a pinned key, but no item pins one: not the stranger's request `Contact`, not Connect by IP, not first send. Today's `latestPeerKeys` logic is not carried over. <br>• `PeerPresence` has no `deviceID`, so a visible peer cannot be turned into a `Conversation.directID` or a `Contact`. <br>• Result: every Phase 0 send fails, and CUJ 1 cannot complete. |
| **R2-B2** | readiness B2, codebase M5/M6 | **`/verify` cannot be built from the defined APIs.** <br>• The session `transcript` never reaches the main actor; it is not in `sessionOpened` or the delegate. <br>• There is no send path over a quarantined session. <br>• `VerifySession` has two owners: the router and `VerifyView`. <br>• It has no `init`, no injectable clock or randomness, and no rule for when the higher-ID side runs `/verify` first. |
| **R2-B3** | codebase B1, readiness M6 | **`xcodegen generate` fails in Phase 0.** The test target lists `LanLink/Commands`, which does not exist until Phase 4. It is not marked `optional: true`. |

## Consolidated Majors

### Wiring between components
* **R2-M1.** The connections between `MessageRouter`, `ConversationService` and `LanLinkViewModel` are undefined:
  * the router calls the service, and the service calls the router, a circular dependency;
  * the init order is not given;
  * "post `pendingKeyChanged`" has no mechanism;
  * how presence, file events, typing, nudges and unread counts reach the view model is not given.

  *(readiness M2, codebase M12)*
* **R2-M2.** There is no table of how each incoming payload kind is handled. "`message`, `nudge`, `typing`, file `ack` and the others" would save or ack typing and nudges, and "file ack" is undefined. Typing must stay best-effort and never queued, but `MessageRouter.send` retries for 10 s. *(readiness M3, codebase M11/M12, style M6)*
* **R2-M3.** Delivery status in Phases 0–1 contradicts itself:
  * an ack updates an in-memory entry that no longer exists;
  * nothing defines how a message reaches `delivered` before Phase 2.

  *(readiness M4)*
* **R2-M4.** At the end of Phase 0, strangers land in Requests, but there is no UI to accept them until Phase 1. Item 34 repeats the creation step from item 19. *(readiness M5, style M10)*
* **R2-M5.** Connect by IP waits on an event stream that only the router consumes. A hostname is compared against a resolved IP. There is no router API such as `connect(host:) async -> deviceID?`. *(readiness M9, codebase M19)*
* **R2-M6.** `LanLinkApp` can't be restructured as described:
  * `App.init` can't throw or await `start()`;
  * the scene has no defined way to switch to `RecoveryView`;
  * Retry, new identity and sandboxed relaunch have no mechanism.

  *(readiness M16, codebase M18)*
* **R2-M7.** The verify notification needs `UserNotifications`, which the app doesn't use yet: authorization, the click handler and the denied case are all unplanned. *(readiness M17, codebase M20)*

### Files
* **R2-M8.** Race between file approval and incoming chunks:
  * chunks can arrive while the async `decide` call is still pending;
  * the streamer has no route to the early-stop ack;
  * a refused file gets no reply, so it counts as `sent` and is resent for 7 days.

  *(readiness M8, codebase M7/M8/M9)*
* **R2-M9.** The existing send-side checks (folder, over 100 MB, unreadable or empty, each with its own banner) have no stated home, and the plan doesn't say where the 25 MB group limit is enforced on send. Outgoing upload progress was keyed on `.sending`, which no longer exists. *(codebase M13/M17)*
* **R2-M10.** The frame-size check is lost: today `frame(_:)` throws `.oversized`, and the new non-throwing `frame(body:)` doesn't say who checks. *(codebase M4)*

### Tests and build
* **R2-M11.** The hostless test target can't compile Commands: `AppServices` is undefined, `Updater` and Sparkle are not available in tests, and `openSettings` is a SwiftUI environment action. *(codebase M1, readiness M6/M15, style M13)*
* **R2-M12.** Test isolation is missing:
  * the alphabet JSON is loaded from `Bundle.main`, which is the XCTest runner in hostless tests;
  * `AttachmentStore`, the v1-store move and the store setup have fixed paths, so tests would touch the real `~/Library/Application Support`;
  * there is no seam for the IOKit fallback or the corrupt-store path.

  *(readiness M7, codebase M2/M21)*
* **R2-M13.** Strict concurrency with warnings as errors won't compile `SessionManager: Sendable`, `InMemoryKeyStore` or the settable `fileApprover` unless `@unchecked Sendable` or a lock is specified. The plan also says warning fixes happen in items 9–12, but the `LanLinkApp` warning is in item 17. *(codebase M3, readiness N3, style M3)*
* **R2-M14.** The CI coverage gate must read the `LanLinkTests` target's entries, because sources compiled into both targets show 0% under the app target. The release job needs `permissions: contents: write`. *(codebase M25)*
* **R2-M15.** The spike builds both versions with `CURRENT_PROJECT_VERSION=1`, so Sparkle won't offer the update and Q2 would wrongly be recorded as failing. *(codebase M24)*

### Data and ordering
* **R2-M16.** SwiftData schema details are missing:
  * how enums are stored (raw strings?);
  * enum type names, and the `MessageStatus` rename;
  * the `file` payload kind, which isn't a `PayloadKind`;
  * the type of `capsRaw`;
  * defaults;
  * whether the direct `Conversation` row is created on the first message.

  This matters because V2 is supposed to be frozen. *(readiness M10, codebase N2/N3)*
* **R2-M17.** Phase 3 sorts direct chats by Lamport number, but direct messages from Phases 0–2 have no Lamport number, so old history gets reordered. *(readiness M11, codebase M22)*
* **R2-M18.** `isOnline` becomes always true: only `.connected` and `.visible` exist, so the `unreachableSince` suppression is lost. *(codebase M15, style M8)*
* **R2-M19.** The display name is still sent in plaintext: it's in the TXT record, and the Bonjour service name becomes `"<displayName>-<4 hex>"`. §2 says names never travel in plaintext. *(codebase M16)*

### Groups, rooms, commands
* **R2-M20.** A new group's roster can name a different admin. The `RosterRejection` cases are never listed, and the plan doesn't say whether the local device must appear in a new roster. *(readiness M14, codebase M23)*
* **R2-M21.** Rooms can't send to co-members who aren't contacts, because `send` needs a pinned key. Also missing:
  * a room-creation API;
  * a way for `Capability.required(for:)` to tell a room conversation from a group one;
  * how `AppDelegate` reaches the services.

  *(readiness M13)*
* **R2-M22.** Command `run` has no way to open sheets or pickers. Availability rules exist only as one example. Keyword matching was dropped. *(readiness M15)*
* **R2-M23.** The per-phase file lists are incomplete:
  * Phase 2 changes `ConversationService` but doesn't list it;
  * `LanLinkViewModel`, `ContentView` and `SidebarView` are missing from Phases 3–6;
  * router routing changes for groups and rooms aren't listed.

  *(readiness M12)*
* **R2-M24.** `addMember` side effects are unstated (epoch bump, roster, system line). A room with no time limit can't exist: `endsAt` is non-optional and a bare `/room` means 30 min, yet G9 and §9 allow "until the creator leaves". `blocked` clearing doesn't match §7. *(style M11/M13/M14, readiness N8)*

### Claims that need narrowing
* **R2-M25.** The plan cites the brief as its authority, then departs from it (migration, refactor phase, dedupe key). Narrow the statement to phase order only. *(style M1)*
* **R2-M26.** "The v1 user keeps the same peer ID" overstates. v1 had no peer ID, and Keychain access across signatures is Open Question Q1. *(style M4)*
* **R2-M27.** "Why: Goal G6" claims more than the plan delivers. There is no migration test until V3, and no plan to keep a v2.0.0 fixture store. *(style M7, codebase N15)*
* **R2-M28.** Delivery "within 30 s" (G7) can't be met for IP-added contacts, which are redialed every 60 s, and no test checks the timing. *(style M12)*
* **R2-M29.** The definition of "Delete" doesn't match item 6, because `seal`/`open` move to item 7. *(style M2)*
* **R2-M30.** "Your ID" means three different hex fragments in different places. Define it once. *(style M9)*

## Nits (grouped)

* **Types and APIs:**
  * `HandshakeV2.SessionKeys` qualification;
  * `SymmetricKey(data:)` for the HKDF input key material;
  * owner of `protocolVersion`;
  * `[Capability]` vs `[String]`;
  * `os.Logger` subsystem;
  * rename `expectedMAC` → `expectedPeerID`;
  * port 0 → `NWListener`;
  * `fileComplete` URL vs stored name;
  * old `store(_ data:)` kept or removed;
  * attachment deletion on Decline;
  * orphaned v1 attachments;
  * `static let` in schemas;
  * an explicit `ModelConfiguration(url:)`;
  * `Sendable` status of CryptoKit types on the CI SDK.
* **Build and release:**
  * correct XcodeGen syntax for resources and optional sources;
  * no-op items (`CURRENT_PROJECT_VERSION: "1"`, the asset catalog is already a source);
  * `scripts/make_alphabet.swift` and `RequestsTests.swift` missing from item headings;
  * the source and version of `emoji-test.txt`;
  * where the alphabet SHA-256 constant lives;
  * keychain, archive, export and `generate_appcast` command flags;
  * no pinned Xcode version;
  * the tool that reads the tag check;
  * the test command differs between the verification plan and CI.
* **Tests:**
  * no `directID` vector;
  * no unit tests for the `PeerConnection` rejection rules, the Phase 0 `ConversationService` status, or the radar angle.
* **Wording:**
  * the "(author's decision)" parentheticals;
  * "app usable";
  * `Debug-FileKeyStore` mentioned but not used;
  * mixed "Why" forms;
  * a bare §n next to item numbers;
  * "row's recipient" used in Phase 0;
  * "Non-Goals explain why";
  * V2 vs v2;
  * the meaning of `attempts`;
  * the garbled room-routing sentence;
  * "3 ways" (quit is a fourth);
  * the Sparkle doc link;
  * "Static Analysis" for compiler flags;
  * the CUJ-to-phase map;
  * "spike must pass" overstates the gate;
  * which macOS version the screenshots use;
  * whether "4 KB" means UTF-8 bytes;
  * whether nudges and typing from requests are dropped;
  * the `failed` glyph colour;
  * the composer offering Room options before Phase 5;
  * the `createGroup` error type.

## What changed since round 1

| Round 1 | Status in round 2 |
| :--- | :--- |
| S9-B1 phase ordering | **Resolved** (thin router and service from Phase 0). New gap: first-contact pinning (R2-B1). |
| S9-B2 verify vs quarantine | **Partly resolved** (exemption stated). Still missing: transcript plumbing and a send path (R2-B2). |
| S9-B3 file ownership | **Resolved** (transport assembles, router approves). New gaps: approval race and ack route (R2-M8). |
| S9-B4 outbox payload | **Resolved** |
| S9-B5 RosterReducer inputs | **Resolved**. New-group admin check still open (R2-M20). |
| S9-B6 Phase 0 compile | **Resolved** for `MessageBubbleView` status. `isFromMe` uses and upload progress still open (R2-M9). |
| S9-B7 build number / environment | **Resolved**. Release permissions still open (R2-M14). |
