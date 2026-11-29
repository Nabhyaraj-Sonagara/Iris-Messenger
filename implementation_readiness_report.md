# Stage 9: Implementation Readiness Test (round 1): `docs/designs/lanlink-v2.md`

> **Reused as round 1 of the 2026-11-29 "Implementation plan only" run.** The design text is unchanged since commit `264b9df`, so these findings still apply; no fresh reviewers were dispatched for this round.

* **Target:** the DetailedRange, lines 1018–1711. Reviewers could read lines 1–1017 only to look up references.
* **Context:** no GoldfishContext. Reviewers read the source under `LanLink/`, plus `project.yml` and `.gitignore`.
* **Dispatch:** three reviewers ran directly and in parallel. Each started with a fresh context.

## Reviewer status

| Reviewer | Standard | Status | Verdict | 🔴 | 🟡 | 🟢 |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: |
| `egm-implementation-readiness` | implementation-readiness-standard | completed | **FAIL** | 7 | 21 | 12 |
| `egm-codebase-details` | implementation-readiness-standard | completed | **FAIL** | 3 | 24 | 13 |
| `egm-style` | none | completed | Needs revision | 0 | 14 | 21 |

**Round 1 is not clean.** Both readiness reviewers fail the plan for structural reasons: phase ordering and component ownership. These are not wording problems.

**Citations confirmed accurate by both reviewers:**
* `PeerConnection.swift:236` and `:269-273`
* `NetworkManager.swift:345` and `:671`
* the nine closures at `NetworkManager.swift:40-60`
* the Keychain service and accessibility class
* the hardcoded `Info.plist` version
* `PayloadKind.init(from:)`
* `FileTransferConfig.chunkSize` and `stallTimeout`
* the Sparkle `-spks` / `-spki` and `SUEnableInstallerLauncherService` keys
* every file marked Modify or Delete exists

---

## Consolidated Blockers (deduplicated)

| ID | Raised by | Finding |
| :--- | :--- | :--- |
| **S9-B1** | readiness B1, codebase B1 | **Phases 0–1 depend on components built in Phases 2–3.** <br>• Item 11 (Phase 0) moves the outbox to `MessageRouter`, which is item 35 (Phase 2). <br>• Item 10 says `MessageRouter` is the only `NetworkEvent` consumer, but item 19 puts the event loop in the view model. <br>• `Message.status` is computed by `ConversationService`, which is Phase 3. <br>• The Phase 0 `KeyChangeTests` and `DuplicateTests` test logic that only exists in item 35. <br>• `VerifyView` has no routing for `verify*` payloads. <br>• The Phase 1 release would ship with no outbox at all, and with no defined owner for key pinning. <br>• "Each phase ends with a release" is also wrong for Phase 0. <br>(Same issue as Stage 8 N3.) |
| **S9-B2** | readiness B5, codebase B2 | **Verification runs over a session that accepts no payloads.** §2 and item 35 accept nothing from a new-key session, yet item 21 verifies over that session. The plan must exempt `verifyCommit`, `verifyNonce` and `verifyReveal`, and say where the exemption is enforced. (Same issue as Stage 8 N5.) |
| **S9-B3** | readiness B4, codebase B3 | **Ownership of incoming files contradicts "transport only".** <br>• `FileAssembler` events come from `SessionManager`, yet `FileAssembler` must check contacts (the Requests gate) and the store ("already holds it"). It must also send acks, which belong to `MessageRouter`. <br>• `SessionManager` has no file API. <br>• `send(_:toPeer:) -> Bool` drops the `whenProcessed` backpressure that file chunks rely on today (`PeerConnection.swift:137`, `NetworkManager.swift:471-481`). |
| **S9-B4** | readiness B2, codebase M4 | **`OutboxItem` has no payload column.** <br>• `roster`, `epochSync` and `nudge` rows cannot be rebuilt after a relaunch. <br>• `leave` is missing from `payloadKind`. <br>• `epochSync` is listed as an outbox kind but is sent live. |
| **S9-B5** | readiness B3, codebase M7, style M2 | **`RosterReducer.apply` cannot check its own reject rule** "the session's key isn't the admin's pinned key", because it receives neither key as a parameter. |
| **S9-B6** | readiness B6, codebase M1 | **Phase 0 does not compile with the listed files.** <br>• `MessageBubbleView.swift` switches on `.sending` (lines 138, 158, 171, 194, 257) but is only changed in Phase 2. <br>• The receiver-side file states ("Receiving…", "Transfer failed") rely on `status`, which v2 derives from outbox rows that a receiver doesn't have. <br>• A computed `isFromMe` needs this Mac's device ID inside a `@Model`. <br>• The fate of `Message.contact` and the `Contact.messages` cascade is not stated. |
| **S9-B7** | readiness B7, codebase M13 and M14, Stage 8 N8 | **The release pipeline contradicts §12.** <br>• Items 24 and 30 use `$GITHUB_RUN_NUMBER` with no `+1000` offset. <br>• Item 30 omits `environment: release`, the protected environment §12 requires. |

## Consolidated Majors (deduplicated)

### Identity, keys and crypto
* **S9-M1.** The 256-emoji alphabet and its fixture path are not given, so the implementer would have to choose a protocol constant. The byte encoding of the safety-code and `directID` inputs is also unstated: hex/UTF-8 or raw bytes, which nonce is A, and the separators. *(readiness M1, codebase M18, codebase N4, style M8)*
* **S9-M2.** The second Mac's side of `/verify` is undefined: how an incoming `verifyCommit` reaches the UI, who commits first, when the 60 s timeout starts, and what a mismatch or timeout shows. *(readiness M2)*
* **S9-M3.** `LANLINK_FILE_KEYSTORE` has no mechanism. It needs to be either `SWIFT_ACTIVE_COMPILATION_CONDITIONS` with `#if`, or an Info.plist key, and the plan must say which and where it is set. *(readiness M3, codebase M16)*
* **S9-M4.** `KeyStore` details are open:
  * `.error` is typed as "OSStatus or Error"; pick one.
  * The Keychain account `curve25519.private-key` is not named. Without it the existing key would not be found.
  * There is no rule for stored bytes that are not a valid Curve25519 key.
  * `privateKey` has no type.

  *(readiness M4/N1, codebase M17/N1, style M4/M5)*
* **S9-M5.** The device-ID fallback format is open (raw UUID or hashed) and so is its hex case. *(readiness M5, codebase N2)*
* **S9-M6.** Keeping the exact handshake bytes for the transcript needs `FrameCodec.frame` and `PeerConnection.receiveFrame` to keep the body bytes; today both discard them (WireProtocol.swift:150-164, PeerConnection.swift:216-223). The transcript's input order also needs to be written as a formula. *(codebase M6, style M6)*
* **S9-M7.** `WirePacket.senderName` is still sent in plaintext in `hello` (PeerConnection.swift:172-176), which contradicts §2. Remove it. *(codebase M5)*

### Wire format and capabilities
* **S9-M8.** Several capability rules are missing:
  * Capabilities can't be keyed by payload kind alone: `roster` needs `groups` or `rooms`, and a group `message` needs `groups`.
  * Nothing says which capabilities this build advertises.
  * The decode defaults for `isWhisper` and `sentAt` are not given.
  * `[UUID: Int]` encodes as a flat JSON array, not as an object.

  *(readiness M6/M7/N4, codebase N6/N7, style M7)*
* **S9-M9.** The `PeerConnection` API is undefined:
  * the new `init`;
  * the delegate signatures, which take a MAC today;
  * whether the 10 s handshake timeout covers `ready`;
  * a check that a dialled peer ID matches the one expected;
  * behaviour when `ready` doesn't match the transcript.

  *(readiness M8, codebase N8, style N9)*

### SessionManager and tests
* **S9-M10.** Threading of the synchronous `send` and `caps(of:)` calls, made from the main actor against a background queue, is undefined. *(codebase M9)*
* **S9-M11.** Loopback tests have no way to learn the bound port or wait until the listener is ready. Also:
  * `advertise: false` doesn't say whether the browser stays off too;
  * the 42424 → ephemeral-port fallback is neither kept nor removed.

  *(readiness M9, codebase M10)*
* **S9-M12.** The tests run inside the app, so every test run boots the full network stack, real Keychain, Bonjour and port 42424. Make the tests hostless or skip startup under XCTest. *(codebase M11)*
* **S9-M13.** No `SessionManager` protocol is defined for the `OutboxTests` double. *(readiness M17, codebase M8, style N16)*
* **S9-M14.** `.recent(Date)` presence needs `Contact.lastSeenAt`, which `SessionManager` can't read. The relationship to `isOnline` and `unreachableSince` is unstated. *(readiness M11, codebase N9)*
* **S9-M15.** Build, CI and verification settings are missing:
  * the scheme name and test action are not given, and `.gitignore` excludes `.xcodeproj`, so the scheme must be defined through XcodeGen `schemes:`;
  * coverage collection and the 90% gate (`-enableCodeCoverage`, an `xccov` step) are absent;
  * strict concurrency and warnings-as-errors are not set in any `project.yml` item, and nothing plans for fixing today's warnings;
  * the IOKit link syntax is not given;
  * `CODE_SIGNING_ALLOWED=NO` differs between CI and the verification plan.

  *(readiness M21/N2/N8, codebase M12/N3, style M13/N20)*
* **S9-M16.** Test files and fixtures are named as classes, not paths. Tests are missing for `FileStreamer`/`FileAssembler`, the Requests caps, `FileKeyStore` and Lamport ordering on receive. *(readiness M21, codebase M24)*

### Storage
* **S9-M17.** `ModelContainer(for: SchemaV2.self, migrationPlan:)` does not compile. It needs `Schema(versionedSchema:)`. *(readiness M12, codebase M2)*
* **S9-M18.** v1 store detection is undefined:
  * the store's name or URL;
  * how it is detected;
  * the `<date>` format;
  * whether v2 uses a named `ModelConfiguration`.

  §5 (recovery screen) and item 14 (moved aside silently) also disagree. *(readiness M12, codebase M3, Stage 8 N7)*
* **S9-M19.** The schema is missing fields the later phases need:
  * an "arrived late" flag;
  * system lines such as "Ana added Ben";
  * whether `@Attribute(.unique)` stays on `Message.id`.

  Adding any of these later forces a V3 migration. *(readiness M13, codebase M4)*

### Delivery, files and Requests
* **S9-M20.** `FileStreamer` doesn't say whether it waits for an "already held" ack after `fileStart`. Also missing:
  * which size limit (25 or 100 MB) the receiver enforces;
  * reuse of today's file-announcement and chunk checks (`NetworkManager.swift:486-532`);
  * the session-close cleanup and stall sweep (`:601-605`, `:732-742`).

  *(readiness M10, codebase M22)*
* **S9-M21.** The Requests gate (item 34) leaves out:
  * the G12 caps;
  * refusing rosters from requests;
  * what Accept and Decline do;
  * tests for all of these.

  It also doesn't say whether a stranger's session creates a request contact on handshake or only on its first message. *(readiness M15/M16, codebase M19)*
* **S9-M22.** Connect-by-IP doesn't say when the contact and its `lastKnownAddress` are created, now that the device ID is only known after `ready`. It also doesn't say how `AddDeviceView` matches `sessionOpened(address)`, or whether the alias field is kept. *(readiness M14, codebase M20)*
* **S9-M23.** `epochSync` handling is incomplete: there is no wait timeout, and no rule for peers without the `groups` capability. *(readiness M16; same issue as Stage 8 N4)*
* **S9-M24.** Item 35 states the receive-`message` rule twice, with different ack conditions. Merge them into one ordered rule, and check that each ack comes from the row's recipient. *(style M1, codebase N11, readiness N11; same issue as Stage 8 N2)*
* **S9-M25.** The outbox-state → glyph mapping doesn't cover `needsUpdate`, `blocked` or `expired`. *(style M10, readiness N9)*

### Groups, rooms, palette and release
* **S9-M26.** No method sends `leave`, and the group-info screen has no Add-member UI. *(readiness M18/N12)*
* **S9-M27.** Rooms are under-specified:
  * there is no acceptance rule for received room rosters;
  * `RoomMessage` is undefined;
  * how a room payload is routed is undefined;
  * the "honest label" text is not given.

  Sending `roomEnd` from `applicationWillTerminate` is unreliable, and the app has no `NSApplicationDelegateAdaptor`. *(readiness M19, codebase M21, style M11)*
* **S9-M28.** Slash commands are under-specified:
  * `Context` is undefined;
  * how `/members`, `/requests` and `/key` pick their target is not stated;
  * it's unclear whether `15m / 1h / 90m` is a full grammar or examples;
  * there's no default for a bare `/room`.

  *(readiness N10, codebase M23, style M14)*
* **S9-M29.** Release versions are not pinned:
  * Sparkle `from: "2.6.0"` floats, and `Package.resolved` is gitignored, so the Sparkle tool version used in the release job can't be known;
  * the source of `MARKETING_VERSION` at release time is unstated.

  *(readiness M20, codebase M15)*
* **S9-M30.** The "your ID" naming is ambiguous. There are two different 8-character IDs: the peer ID and the device-ID fallback. RecoveryView's "contacts will see a new ID" is wrong; contacts would see a key-change banner. *(style M9)*
* **S9-M31.** The spike records whether "Open Anyway" comes back but attaches no decision to it, and "return to the design" is vague. *(style M12)*
* **S9-M32.** `NetworkEvent` is called "exactly the cases" but some of them have no associated values. *(style M3)*

## Nits (grouped)

* **Undefined types and signatures:**
  * `HelloFields`, `ReadyFields` and `SessionKeys`;
  * the HandshakeV2 namespace, and the CryptoKit HKDF path (`withUnsafeBytes` → `HKDF<SHA256>.deriveKey`);
  * the type of `.counterExhausted`, and of `address`;
  * the replacement for `bonjourName()`, which uses a MAC suffix today;
  * `AttachmentStore` method signatures, and `store(copying:)` parameters plus security-scoped access.
* **Notation:** the pseudo-signature notation is not consistent Swift. Some paths are not repo-relative (`ChatView.swift` and others). Line-number citations will go stale; use symbol names.
* **Missing API names:**
  * `SMAppService.openSystemSettingsLoginItems()`;
  * `orderFrontStandardAboutPanel(options:)`;
  * `openSettings`;
  * `accessibilityReduceMotion`;
  * SF Symbol names.
* **Unstated details:**
  * whether "first 2 bytes" of the peer ID means the first 4 hex characters;
  * when `ChatView` switches from timestamp sorting to `Ordering`;
  * that nothing sets the outbox row's `blocked` state or its `attempts` counter.
* **Wording:**
  * items 23 onward have no Type / Scope line;
  * the 10 icon sizes should be listed;
  * redundant text: "request or non-contact", "fake … double", "thin layer", "effectively";
  * awkward text: the `leave` sentence, "sessionClosed lasts 30 s", "stored for fast queries";
  * "Phase 2–3" vs "Phase 3".
* **Housekeeping:** the "three-key-agreement" name, "the brief" without a link, "fixed forever", the Linux-container note and the "Drafted with EGM" footer.

## Overlap with Stage 8 (`intermediate_zoom_out_report.md`)

| Stage 8 | Stage 9 |
| :--- | :--- |
| N2 `MessageRouter` monolith / split receive ownership | S9-M24, S9-B3 |
| N3 Phase 0 depends on Phase 2 component | **S9-B1** |
| N4 `epochSync` edges | S9-M23, S9-B4 |
| N5 `/verify` vs quarantine | **S9-B2** |
| N6 fallbacks built before spike | S9-M3 (related) |
| N7 v1 store contradiction | S9-M18 |
| N8 build number | **S9-B7** |

## Reuse the plan should cite

These come from `egm-codebase-details`:

* the `NetworkManager.handleFileStart` and `handleFileChunk` validations (`:486-532`);
* reaping transfers on session close (`:732-742`) and the stall sweep (`:601-605`);
* the `unreachableSince` presence suppression (`:89`, `:612-626`);
* `AttachmentStore.sanitized` for `.part` and final file names;
* `PeerConnection.send(_:whenProcessed:)` for file-chunk pacing.
