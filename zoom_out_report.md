# Stage 5: Initial Zoom Out Review: `docs/designs/lanlink-v2.md`

* **Target:** `docs/designs/lanlink-v2.md` (lines 1–1514)
* **GoldfishContext:** none supplied
* **Reviewers:** `egm-zoom-out` (standard `zoom-out-standard`) and `egm-inventive-catalyst` (Mode: REVIEW), dispatched directly and in parallel
* **Failed reviewers:** none

## Results

| Reviewer | Verdict | Major | Nit |
| :--- | :--- | :---: | :---: |
| Zoom Out | Needs revision (no blockers) | 6 | 7 |
| Inventive Catalyst | False compromises found | 3 | 3 |

---

## Part A: Zoom Out reviewer

The objective and the reasons for it are clear, so the context check passes.
The Phase 0 foundation fixes address real root causes. Every code citation the
reviewer checked is accurate:

* `CryptoManager.swift:52-65` and `:81-103`
* `PeerConnection.swift:219-221` and `:236`
* `NetworkManager.swift:31` and `:574-597`
* the nine `on*` closures in `NetworkManager.swift`
* `trustWarnings` in `LanLinkViewModel.swift:40`

The main problems are:

* optional features are bundled into the design as goals;
* a second identity concept is added and used inconsistently;
* there is a v1 migration path that the design itself says is not needed;
* the network and storage layers end up coupled again.

### Major

**ZO-M1. One document holds three or four designs, and optional features have become goals.**

* **Where:** Overview; G9–G11; Phases 4–6.
* **Problem:**
  * The brief calls Radar "last, and can be cut" and rooms "optional". Here
    they are Goals G9 and G11, each with a success bar. The radar also gets
    a new always-visible control, which forces an exception into G10.
  * Fifty plan items commit palette, room and radar decisions before any
    friend has used v2.
  * `/radar` alone would meet G10 without the exception.
* **Recommendation:** limit this design to Phases 0–2 plus groups. Either mark
  palette, rooms and radar as stretch phases that can be cut, or move them to
  follow-up designs reviewed once there is real usage.

**ZO-M2. The second identity (the hardware-derived device ID) adds cost throughout the design and is mixed up with the peer ID.**

* **Where:** §2, Q4, §5, §7; items 4, 11, 15 and 48; Alternatives M and N.
* **Problem:** The brief settled on one identity, the key fingerprint. The
  device ID brings with it:
  * a dependency on IOKit;
  * an unverified sandbox assumption (Q4) with a UserDefaults fallback;
  * `v1:<MAC>` placeholder IDs;
  * a permanent identifier that can be tracked across networks;
  * a "forged device ID" threat case.
* **Inconsistencies:**

  | Topic | One place says | Another place says |
  | :--- | :--- | :--- |
  | Direct-conversation ID | §5: from device IDs | Item 15: from peer IDs |
  | `SessionManager.send` | `to deviceID:` | `to peerID:` |
  | Roster `removedSelf` check | Uses the peer ID | `memberIDs` are device IDs |
  | Radar angle | §11: from the peer ID | Item 48: from the device ID |

* **Recommendation:**
  * State one rule for which ID keys contacts, conversations and rosters,
    and which keys sessions, and apply it everywhere.
  * Reconsider whether the device ID earns its cost. Its only benefit is a
    key-changed warning, instead of a new request, when a contact reinstalls
    macOS on the same Mac.
  * If it stays, switch to the random UUID kept in preferences
    (Alternative N). That removes Q4, the IOKit dependency and the tracking
    concern.

**ZO-M3. A custom v1→v2 SwiftData migration conflicts with the stated non-goal.**

* **Where:** Non-Goals, §5 "Migration from v1", items 14 and 15, the
  `MigrationTests` fixture.
* **Problem:** The design declares v1 compatibility a non-goal, and only the
  author runs v1. It still builds and tests a custom migration with
  placeholder IDs, "(old)" conversations and a scripted v1 fixture store.
* **Recommendation:**
  * Ship `SchemaV2` as the first `VersionedSchema`, with an empty migration
    plan.
  * The author starts fresh, using the recovery screen's backup option.
  * The first real migration test is V2→V3.
  * Remove all `v1:` handling.

**ZO-M4. The network layer is coupled to storage and trust policy again.**

* **Where:** §1 table and the rule beneath it; items 11 and 35.
* **Problem:**
  * §1 says the network side never touches SwiftData. Yet `SessionManager`
    asks the main actor for the pinned contact before it offers a session,
    and decides between `sessionOpened` and `keyMismatch`.
  * `MessageRouter` is listed as running on the network queue, but it reads
    and writes `OutboxItem` rows on the main actor.
  * Key-pin policy therefore lives in two places.
  * `NetworkEvent` is defined twice with different cases. §1 has
    `keyMismatch` and no `sessionClosed`; item 10 has the reverse. Rooms
    depend on `sessionClosed`.
* **Recommendation:**
  * Make `SessionManager` pure transport that only emits
    `sessionOpened(peerID, deviceID, publicKey, caps)`.
  * Run `MessageRouter` on the main actor as policy plus storage, so the pin
    check happens in one place.

**ZO-M5. Rooms are built as a parallel conversation system.**

* **Where:** §9, item 46, Alternative I.
* **Problem:** "Off disk" justifies not storing rooms as SwiftData rows. It
  does not justify a separate model, a separate `RoomChatView`, a separate
  send path, and separate rules for ending, notifications and badges.
* **Recommendation:** use one conversation and message shape behind a small
  repository interface with persistent and in-memory backends. Reuse
  `ChatView` with features turned off, and draw the countdown as an overlay.
  Deferring rooms (see ZO-M1) is also reasonable.

**ZO-M6. A custom three-DH handshake that cites no known pattern.**

* **Where:** §3, Alternative E, items 6 and 7.
* **Problem:** The ee/se/es pattern plus a transcript hash amounts to a
  hand-built Noise-style handshake, but the design never says which one.
* **Recommendation:** name the Noise pattern it matches and follow that
  pattern's DH order and key confirmation, still implemented with CryptoKit.
  The `ready` step and the rekey rule can then be justified by reference.

### Nits

* **ZO-N1. `FileKeyStore` is built too early.**
  * `FileKeyStore` and the `LANLINK_FILE_KEYSTORE` switch are built in
    Phase 0, before the spike shows they are needed.
  * Build only the protocol and `InMemoryKeyStore` at that point.
* **ZO-N2. The `outbox` capability means nothing on the wire.**
  * The outbox is local to the sender, so a peer doesn't need to support it.
  * Drop it.
* **ZO-N3. Requests logic is written twice.**
  * It goes into the view model in Phase 1 and moves to
    `ConversationService` in Phase 3.
  * Introduce a thin `ConversationService` early instead.
* **ZO-N4. Some details are too low-level for a design document and will go
  stale:**
  * the full `RosterReducer.apply` signature;
  * the `Command` struct fields;
  * the UUID version bits;
  * the radar angle formula;
  * the 0.6 s pulse;
  * "27 sites found by grep".
* **ZO-N5. Items 49 and 50 are housekeeping.**
  * Item 49 is the design doc itself; item 50 is "No change".
  * Remove both.
* **ZO-N6. `Ordering.swift` is a file for one sort.**
  * The "arrived late" rule appears in both item 38 and item 40.
  * Keep one owner for it.
* **ZO-N7. Warnings-as-errors can't be set per folder in Xcode.**
  * Build settings apply per target.
  * Make the setting target-wide, or split out a framework target.

### Reuse check

* `AttachmentStore` is extended correctly.
* Tolerant `PacketType` decoding copies the `PayloadKind.init(from:)` pattern
  correctly.
* `FileStreamer` and `FileAssembler` should reuse `FileTransferConfig.chunkSize`
  and `stallTimeout` rather than restate 192 KiB and 30 s.
* No existing component was missed for `KeyStore`, `Identity`, `SafetyCode`,
  `MessageRouter` or `CommandRegistry`.

---

## Part B: Inventive Catalyst reviewer (REVIEW mode)

Most of the architecture is balanced: pairwise sessions for groups of up to 8,
the memory-only `RoomStore`, the ephemeral-static handshake, and the durable
outbox with acks. Many trade-offs are honest constraints. Six findings remain
where the design treats a trade-off as unavoidable, or as already solved, when
it is not.

### Major

**IC-1. Relaying is ruled out by an inference that doesn't hold.**

* **Where:** Non-Goals (relaying), Alternative G, §7.
* **False compromise:** the design reasons "relay needs signatures → Ed25519 →
  new crypto". But authenticated one-way sealing is already possible with the
  Curve25519 DH used in §3: key = HKDF(DH(e_S, s_R) ‖ DH(s_S, s_R)), the
  Noise "K/X one-way" shape. Only the recipient can open it, and only the
  holder of s_S could have created it. A relay can neither read nor forge it.
  Without this, two members who are never online at the same time never
  exchange messages. That is the main group failure mode the Problem section
  describes.
* **Proposed resolution:** a "sealed-for" envelope (recipient, sender,
  ciphertext) that the sender gives to any online member. The relay delivers
  it, in one hop, only directly to the named recipient. The existing
  `Message.id` check removes duplicates, and the ack comes back the same way.
* **Liabilities:**
  * Relayed messages have no forward secrecy if the recipient's key is
    compromised.
  * Relays need a storage cap and an expiry.
  * A relay learns who messages whom, and when.
  * Uniqueness of `Message.id` becomes security-critical.

**IC-2. The 4-emoji safety code can be beaten in seconds by an attacker in the middle at first contact.**

* **Where:** §2 safety code, CUJ 3, item 5.
* **False compromise:**
  * The code is a fixed function of two static peer IDs. An attacker in the
    middle at first contact picks both substitute keys, M1 and M2, and only
    needs code(A, M1) == code(M2, B).
  * That is a birthday search of about 2^16 key generations per side, which
    can be done ahead of time.
  * The weakness comes from computing the code over inputs the attacker
    chooses, not from the code being short.
* **Proposed resolution:** commit-then-reveal, like the short authentication
  string in ZRTP, run over the sealed session during `/verify`:
  1. One side sends H(nonce_A).
  2. The other side replies with nonce_B.
  3. The first side reveals nonce_A.
  4. SAS = H(sorted peer IDs ‖ transcript ‖ nonce_A ‖ nonce_B).

  Each attempt then succeeds with probability 2^-32. The 4-emoji UI stays as
  it is.
* **Liabilities:**
  * Both users must run `/verify` in the same live session.
  * It needs 2–3 new payload kinds and a small state machine.
  * The menu-bar emoji becomes cosmetic only.

**IC-3. The "device ID only travels inside the handshake" mitigation is not true.**

* **Where:** §2 device ID privacy, §3 hello/helloAck, §4 TXT record.
* **False compromise:**
  * `hello` and `helloAck` are sent in the clear, before any keys exist. A
    passive listener sees deviceID_I, and anyone who dials gets deviceID_R
    and s.pub.
  * The TXT record broadcasts `id`, the stable key fingerprint, on every
    network. That is the same tracking problem the design raises against the
    MAC address.
* **Proposed resolution:**
  * Move deviceID, and optionally s.pub, into the sealed `ready` payload.
    The ordering is like Noise XX, with static keys encrypted under dh1.
  * Advertise a random per-launch token in TXT instead of `id`.
  * Optionally add a rotating contact-only token,
    HMAC(DH(s_A, s_B), hour), so the radar can still recognise contacts.
* **Liabilities:**
  * The handshake must be re-verified, and its transcript must cover the
    encrypted static keys.
  * Peers can't be filtered before dialing, so more connections are made
    speculatively.
  * Non-contacts show as unnamed dots until a handshake.
  * Rotating tokens depend on the two clocks agreeing.

### Nits

**IC-4. Rooms skip the outbox only because the outbox is on disk.**

* **Problem:** "Holding a message until a session exists" and "storing it on
  disk" are two separate properties. Because of this, room messages sent
  during a short presence flap are lost silently.
* **Proposed resolution:** give `MessageRouter` a second, memory-only queue
  for room payloads.
* **Liabilities:**
  * Two queues to keep in step.
  * Receivers need a rule to drop messages for a room they don't know.

**IC-5. Every outbox operation crosses to the main actor.**

* **Problem:** "Database work on the main thread" is a habit carried over
  from today's code, not a SwiftData requirement.
* **Proposed resolution:** move outbox access into a `@ModelActor` with its
  own context.
* **Liabilities:**
  * Two contexts must be kept in step.
  * The UI may briefly show a stale status.
  * The code is harder to keep correct under strict concurrency checking.

**IC-6. Removal is not instant for members who are offline when it happens.**

* **Problem:** Members who haven't yet received the new roster still flush
  rows to the removed member later. G8 is therefore not met for them.
* **Proposed resolution:**
  * Cancel rows to removed members when a roster is applied.
  * On `sessionOpened`, compare epochs per shared group, and only send to
    members of the higher epoch.
* **Liabilities:**
  * One extra round trip before group rows flush.
  * The epoch logic needs its own tests.
  * More "withdrawn" outcomes appear in the delivery count.

---

## Cross-reviewer overlap

| Topic | Zoom Out | Inventive Catalyst | Note |
| :--- | :--- | :--- | :--- |
| Device ID | ZO-M2: costly and inconsistent; drop it or use a random UUID | IC-3: it leaks in the plaintext hello | Both weaken the case for the hashed hardware UUID. |
| Handshake | ZO-M6: name the Noise pattern | IC-3: move static IDs inside the encryption (XX ordering) | Both point to adopting a named Noise pattern. |
| Rooms | ZO-M5: parallel system; reuse views or defer | IC-4: rooms need an in-memory queue | Both say rooms are under-integrated with groups. |
| Scope | ZO-M1: cut or split Phases 4–6 | n/a | |
