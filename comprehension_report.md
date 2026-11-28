# Stage 6 Comprehension Test: /home/user/LANLink/docs/designs/lanlink-v2.md

* **Reviewer:** `egm-comprehension`, dispatched directly with no document standard and no GoldfishContext.
* **FeatureRange:** lines 1–861. **DetailedRange:** lines 862–1514.
* The reviewer read the persona file and the whole target document, and nothing else.

## FeatureRange paraphrase (lines 1–861)

### How the existing system works, per this document
LanLink is a macOS 14+ SwiftUI app for serverless, end-to-end encrypted chat between Macs on the same LAN. It finds peers with Bonjour, connects over TCP port 42424, and uses Curve25519 key agreement with AES-256-GCM. It supports 1:1 text, files up to 100 MB, nudges, whispers, typing indicators, unread badges, a latency indicator and themes.

Today a device is identified by a MAC address read from en0, en1 or the first en* interface. That MAC is broadcast in plain text. Session keys come only from the two long-term keys and the two device IDs, so every session between the same two Macs uses the same keys and recorded traffic can be replayed. Packets carry no protocol version. An unknown outer packet type drops the connection, and an unknown payload kind is silently ignored.

SwiftData has no schema version and calls `fatalError` if the store cannot open. A Keychain read failure silently creates a new identity key. The outbox lives in memory and gives up after 10 s. Any Mac that completes a handshake becomes a contact with a pinned key and can push files. All networking sits in one 745-line `NetworkManager` that reports through nine closures to `LanLinkViewModel`, which writes to SwiftData. Only the author can build and run the app: there is no icon, release build, updater, tests or CI.

### What this proposes
The design has three product changes, preceded by protocol and storage fixes.

**Distribution and updates**
- Builds are signed with a self-signed certificate.
- CI on GitHub Actions publishes a DMG and a Sparkle 2 appcast. Friends install with a one-time "Open Anyway" step and then auto-update.
- The Keychain-across-updates and Sparkle-with-sandbox assumptions are open questions (Q1, Q2), to be settled by a spike at the start of Phase 1.

**Identity**
- Each device gets a peer ID, which is the first 16 bytes of SHA-256 of its long-term public key. Sessions and rosters use it.
- Each device also gets a device ID: a hashed, prefixed IOPlatformUUID. It is only a claim. Contacts and direct chats are keyed by it.
- If a known device ID shows up with a new key, the contact is marked keyChanged, delivery pauses everywhere, and a banner persists until the user accepts or rejects the new key.
- A four-emoji safety code, derived from both peer IDs, lets users verify each other.
- A Keychain read error shows a blocking recovery screen.

**Handshake v2**
- Each connection makes a fresh ephemeral key pair. Three DH computations (ee, se, es) go into HKDF, salted with a hash of the exact hello and helloAck bytes.
- A sealed `ready` exchange confirms the handshake.
- Per-direction counter nonces replace random nonces. Any gap or repeat closes the connection.
- Simultaneous dials are broken by comparing peer IDs.

**Wire format and storage**
- The wire format gains `proto` and `caps`, and decodes unknown packet types tolerantly.
- Peers below proto 2 are refused.
- A payload that needs a capability the peer lacks is parked as `needsUpdate`.
- SwiftData moves to a versioned SchemaV2 with Conversation and OutboxItem tables, a custom migration from v1, and a recovery screen in place of `fatalError`.

**Delivery**
- A durable per-recipient outbox holds messages for up to 7 days.
- The receiver acks only after saving a message. "Delivered" means every recipient has acked.
- Files stream from disk in 192 KiB chunks.

**Groups (up to 8 members)**
- There is no group key: each member gets its own encrypted copy over the pairwise session.
- The creator is the permanent admin and sends epoch-versioned rosters. A roster can introduce members who have never met, vouching for their keys.
- Lamport clocks give every member the same message order, and late arrivals are labelled.
- A removed member stops receiving messages.

**Requests**
- Messages from non-contacts land in a muted, collapsed Requests list.
- Files and rosters from non-contacts are dropped.

**Rooms**
- Rooms are memory-only conversations that skip the outbox and are text-only, with notifications off.
- A room ends on `roomEnd`, when `endsAt` passes, or 30 s after the session to the creator closes.

**Command palette and radar**
- A ⌘K palette and slash commands are the only new entry point. The one exception is a List/Radar switch.
- Radar rings show connection state, with a fixed angle per peer.

The rest of the section explains the module split (KeyStore, Identity, HandshakeV2, Sealer, SessionManager, MessageRouter, Outbox, ConversationService, RoomStore, CommandRegistry, and a single `NetworkEvent` AsyncStream), a testability plan, and why alternatives A–N were rejected.

## DetailedRange paraphrase (lines 862–1514)

The work is split into phases, each ending with a release.

**Phase 0 (foundations)**
- Adds a test target and versioned Info.plist values.
- Adds `KeyStore` (Keychain, file and in-memory versions, chosen by `LANLINK_FILE_KEYSTORE`), `Identity` (device ID read from IOKit, falling back to UserDefaults), `SafetyCode`, the pure `HandshakeV2`, and `Sealer`.
- Updates the wire types and makes `PeerConnection` do handshake v2.
- Adds the `NetworkEvent` enum and renames `NetworkManager` to `SessionManager`, which keys sessions by peer ID, gates sessions on the pinned key, and moves the outbox and file code out.
- Adds `FileStreamer` / `FileAssembler`, which write to a `.part` file, and the AttachmentStore helpers.
- Adds the SchemaV1/V2 migration plan, the model changes, `RecoveryView`, `VerifyView`, the MAC-to-peer-ID UI renames, and a list of test files.

**Phase 1 (ship 1:1)**
- Icon script, Sparkle package and Info.plist/entitlement keys, `Updater` and `LoginItem`, About panel and General settings.
- A manual spike on macOS 14, 15 and 26 that gates the CI and release workflows.
- `RELEASING.md`, the README install section with screenshots, and the Requests gate, which lives in the view model for now.

**Phase 2 (reliability)**
- `MessageRouter`, which decides when to send, parks rows as `needsUpdate` or `blocked`, flushes on reconnect, handles acks, and expires rows hourly.
- A status glyph on message bubbles, and outbox tests.

**Phase 3 (groups)**
- `ConversationService`, which takes over all send and receive logic and applies Lamport ordering.
- A pure `RosterReducer` that returns reject, create, update or removedSelf.
- `Ordering`, a composer sheet, a group info view, system lines in chat, and tests.

**Phase 4 (palette)**
- `CommandRegistry`, with subsequence matching and duration parsing from 5 min to 12 h.
- The palette overlay and slash suggestions, a monospaced font, and tests.

**Phase 5 (rooms)**
- `RoomStore` and `RoomChatView`, with the three ways a room ends, and tests.

**Phase 6 (radar)**
- A Canvas radar with drop targets and the List/Radar control.

**Verification plan**
- macOS-15 CI builds and tests, strict concurrency for Security/ and Networking/, 90% coverage on the core pure modules, loopback tests, manual CUJ checks, and the spike must pass before the first release.

## Findings

### Major

**1. The direct-conversation ID is defined two different ways.**
- Location: §5 lines 504–506 versus item 15 lines 1079–1081.
- §5 builds it from the two sorted *device IDs*, explicitly "so it survives a key change".
- Item 15 `Conversation.directID` builds it from the two sorted *peer IDs*. Peer IDs change when a key changes, which defeats the reason §5 gives.
- An implementer cannot tell which to build, and the two Macs must agree.

**2. A migrated direct conversation cannot get a stable ID.**
- Location: §5 lines 512–520 and item 15 lines 1086–1087.
- A migrated contact has the placeholder device ID `v1:<MAC>`, but the direct `Conversation` ID is supposed to come from both device IDs.
- Either the migrated conversation is created with an ID the peer will never compute, or its ID must change when the placeholder is replaced. The document covers neither case.
- The lookup is also undefined. `SessionManager` (item 11, line 1018) checks "the contact pinned for its device ID", but an incoming real device ID will not match `v1:...`. The document never says the lookup falls back to matching by key, so the session could be treated as a stranger or Request.

**3. The `NetworkEvent` cases disagree.**
- Location: §1 lines 305–309 versus item 10 lines 1004–1006 and item 11 line 1021.
- §1 lists `keyMismatch(deviceID, newPeerID, newKey)` and has no `sessionClosed`.
- Item 10 adds `sessionClosed(peerID)` and drops `keyMismatch`, yet item 11 emits `keyMismatch`.
- The `sessionOpened` and `ack` fields also differ between the two lists.

**4. The `SessionManager.send` signature contradicts itself.**
- Location: item 11, line 1023 versus line 1033.
- Line 1023 has `send(_:to deviceID:)`; line 1033 has `send(_ payload:, to peerID:)`.
- Which ID routes outbound traffic is central to the key-pinning rule, so this needs one answer.

**5. "Your safety code" is undefined.**
- Location: CUJ 1 line 195, item 17 lines 1103–1104, item 20 line 1133.
- §2 (lines 364–369) defines a safety code only for a *pair* of peer IDs.
- CUJ 1, the menu bar ("You: 🦊🌵🛸🎲") and the sidebar footer all show a single-device safety code. Nothing says how it is computed or what it is for.

**6. The Lamport tie-break with `senderID = "me"` breaks "same order on every Mac".**
- Location: §5 line 496, §7 lines 576–583, item 40.
- Messages are sorted by `(lamport, senderID[, id])`, and `Message.senderID` is "deviceID or 'me'".
- Locally sent messages carry "me" on the sender's Mac but a real device ID on everyone else's. Ties then sort differently on different Macs, which contradicts G8 and the "same order on 3 instances" test.
- §7 and item 40 also disagree on whether `id` is part of the sort key.

**7. The radar angle source is inconsistent and partly impossible.**
- Location: §11 line 659 versus item 48 line 1472.
- §11 takes the angle from the peer ID. Item 48 uses the first 2 bytes of the device ID.
- The device ID travels only inside the handshake (line 334), so a "visible" peer with no session has no known device ID to place it with.

**8. A non-admin cannot leave a group, protocol-wise.**
- Location: G8, §7, item 41 line 1389.
- Item 41 adds a "Leave" button, but there is no leave payload or rule. Only the admin can change the roster, so after a member leaves, the admin and others keep queuing messages to them for up to 7 days.

**9. There is no defined way to make a contact other than accepting a Request.**
- Location: §8, CUJ 1, CUJ 5, item 20 line 1134.
- CUJ 5 assumes "four friends are contacts", and CUJ 1 shows the author's Mac under Nearby.
- The document never says what happens when *you* message a Nearby non-contact. Does that make them a contact on your side? Does each side see the other as a Request?
- The same question applies to "Connect by IP" followed by VerifyView, and to whether `/group` or `/room` can include such peers. The Requests gate makes this path essential.

**10. The Requests row may conflict with G10.**
- Location: G10 lines 126–130 versus §8 line 607 and item 34 line 1299.
- G10 says the List/Radar switch is the only new always-visible control.
- Item 34 adds a collapsed "Requests (n)" row at the bottom of the sidebar, which is also always visible. The keyChanged banners are new persistent UI too.
- Either G10 needs to list these exceptions or the design needs to explain why they do not count.

**11. Loopback tests would hit the self-connection check.**
- Location: §13 lines 707–711, item 4, item 9 lines 990–992, item 22 LoopbackTests.
- `Identity.load(from:)` reads the device ID from hardware. Two `SessionManager` instances in one process would therefore share a device ID, and `PeerConnection` rejects a `deviceID` equal to its own.
- §13 says Identity is injected, but item 4 gives no way to build an Identity with a chosen device ID.
- The tests also dial on a system-chosen port, but the public API `connect(toHost:)` has no port parameter.

### Minor

**12. Who consumes `NetworkEvent` is unclear.**
- Location: §1 diagram (lines 276–279) versus item 10 line 1007 and item 19 lines 1124–1125.
- The diagram sends the stream to MessageRouter (network queue). Item 10 delivers it on the main actor, and item 19 puts the event loop in the view model.
- An AsyncStream normally has one consumer, so the order between consumers is undefined.

**13. Message status derivation is incomplete.**
- Location: §5 lines 507–510.
- The rules never say when the status is `sent`, which item 36 shows as a glyph.
- They also do not cover mixed outcomes: some rows acked and others expired, or rows in `needsUpdate` or `blocked`.

**14. "Keep old key" does not match "closes such sessions on sight".**
- Location: §2 line 358 versus item 21 lines 1151–1152.
- Clearing `pendingPublicKey` leaves no record of the rejected key. The next session with that key would look like a fresh mismatch and could re-raise the warning.

**15. The forged device ID explanation leaves out a side effect.**
- Location: §2 lines 360–363.
- The explanation does not mention that the forgery pauses delivery to the *real* contact everywhere until the user acts.
- The case of the same key arriving with a different device ID is not covered either.

**16. Room invites have gaps.**
- Location: §9 and item 46.
- CUJ 6 says only "three people on the same Wi-Fi", but rosters from non-contacts are refused (§8), so non-contacts cannot be invited. The CUJ should say they are contacts.
- Nothing covers a member who lacks the `rooms` capability. `needsUpdate` cannot apply because rooms skip the outbox.
- Nothing says how receivers route a room `message` to `RoomStore` instead of SwiftData, or whether room messages are acked.

**17. `/room end` is not a registered command.**
- Location: item 46 line 1449.
- It does not appear in the §10 command list or the item 43 registration list.
- §9 says the roster carries `room: true`, while items 8 and 46 call the field `isRoom`.

**18. Member limits are inconsistent.**
- Location: §7 "at most 7 others", §9 "at most 8" for rooms, item 41 "contact picker (8 max)".
- 8 picked contacts plus the creator would be 9.

**19. The roster check compares the wrong kind of ID.**
- Location: §7 line 566.
- "If the receiver's own peer ID is not in the list", but roster members and `memberIDs` are device IDs (line 486, item 8 `RosterMember(deviceID, ...)`).
- The document also never says the roster's `adminID` must equal the sender.

**20. Typing indicators, whispers and nudges in groups are unspecified.**
- Location: §4 line 469.
- Only `message`, `nudge`, `fileStart` and `fileChunk` gain `conversationID`. Typing indicators, which exist today, would then show up in the direct chat.
- Whisper behaviour in groups is not described.
- "Whisper" and "nudge" are never explained for a new reader.

**21. `/send` is undefined.**
- Location: §10 line 648 and item 43.
- Every other command can be inferred from context. `@all` syntax appears once and is never defined in general.

**22. Phase sequencing has gaps.**
- Location: lines 864–866, item 28.
- "Each phase ends with a release", but Phase 0 comes before any release pipeline or updater, so it is unclear what a Phase 0 release is.
- The spike needs Sparkle updates from v2.0.0 to v2.0.1 before the release workflow (items 29–31) exists. The document does not say where the appcast and DMG are hosted for the spike.
- If the spike switches to `FileKeyStore`, nothing says what happens to a key already in the Keychain.

**23. Sealer limit wording differs.**
- Location: §3 lines 427–428 versus item 7 lines 963–964.
- §3 says a session "closes and reconnects". Item 7 says the Sealer throws `.rekeyRequired`, and neither section says who handles it.
- Why a 64-bit counter is capped at 2^32 is not explained.

**24. `ack` capability fallback is undefined.**
- Location: item 35 line 1327.
- The receiver acks only if the peer has the `ack` capability. Nothing says what the sender does for a peer without it, whose rows would never reach `acked` and might be resent on every reconnect.

### Nit

**25. Undefined project or process terms.**
- "the brief" / `concepts_brief.md` (lines 810, 838, 864): its content is never summarised.
- "the review" (line 427), "EGM draft Step 6" (line 1486) and "presence flapping seen today" (line 627).
- "fingerprint" in G3 (line 102) is presumably the peer ID; say so.

**26. The Requests rule is nested under G4.**
- Location: lines 107–108.
- G4 is the anti-replay goal, and the Requests rule has no success criterion of its own.

**27. Q3 looks answered.**
- Location: Q3 versus item 31 lines 1275–1277.
- Item 31 keeps the key in a password manager and a GitHub secret, but Q3 is still listed as open.

**28. Palette Enter behaviour differs.**
- Location: §10 line 644 versus item 44 line 1423.
- §10: "Enter runs the top result". Item 44: arrow keys move a selection and Enter runs the selection.

**29. Radar details are missing.**
- Location: item 48 line 1473 and §11.
- The label is "the alias", but non-contacts have none.
- The document does not say where "recently seen (last 24 h)" is stored for non-contacts.

**30. Per-folder strict concurrency is not explained.**
- Location: Verification Plan lines 1500–1502.
- It does not say how strict concurrency and warnings-as-errors apply to only the Security/ and Networking/ folders inside a single target.

**31. The static-key field is not named.**
- Location: item 8.
- The `WirePacket` field that carries the static public key in hello is never named; only `ephemeralKey` is added.

**32. Ordering oddities.**
- Alternatives are lettered K, M, N, L out of order.
- Item 49 "creates" the document that contains it.
