# LanLink v2: Shippable Mac App, Groups and Its Own Identity

*   **Author:** Nabhyaraj-Sonagara
*   **Status:** Proposed
*   **Date:** 2026-11-28

--------------------------------------------------------------------------------

## Overview

LanLink is a macOS 14+ SwiftUI app for end-to-end encrypted chat between Macs
on the same local network. It finds peers with Bonjour, talks to them directly
over TCP port 42424, and encrypts everything with Curve25519 key agreement and
AES-256-GCM. No server is involved. Today it supports one-to-one text, files up
to 100 MB, nudges, whisper messages, typing indicators, unread badges, a
latency indicator and visual themes.

This design covers three changes:

1.  **Distribution.** Turn LanLink into an app a friend can download as a DMG,
    open, and keep up to date automatically, without anyone paying for an
    Apple Developer account.
2.  **Group chats.** Several Macs in one conversation, built on the existing
    pairwise encrypted sessions.
3.  **A distinct identity.** Add a ⌘K command palette with slash commands,
    short-lived "rooms", and a radar view of nearby Macs. Keep the plain chat
    view as the default, and add no new toolbar buttons.

Before any of that, the design fixes five weaknesses in the current protocol
and storage. Each one becomes expensive to fix once other people have
installed the app.

## The Problem

**Nobody but the author can run LanLink today.** Running it means installing
Xcode, generating the project with XcodeGen and building from source. There is
no app icon, no release build, no update mechanism, no tests and no CI. A
friend who wanted to try it would give up at the first step.

**The current foundations will not survive being shared.** Five issues in the
current code would turn into data loss, security holes or crashes on other
people's machines:

*   **Replayable sessions.** Every session between two Macs derives the same
    encryption keys, because the keys come only from the two long-term keys
    and the two device IDs (`LanLink/Security/CryptoManager.swift:81-103`).
    Someone else on the Wi-Fi can record traffic, later send the victim's
    public `hello` packet, and replay the recorded messages. They decrypt and
    are accepted.
*   **Unstable identity.** A device is identified by its MAC address, which is
    read from `en0`, then `en1`, then the first `en*` interface
    (`LanLink/Security/MACAddress.swift`). On a Mac mini `en0` is Ethernet; on
    a laptop it is Wi-Fi. If the chosen interface changes, the same Mac
    appears as a new contact, and its history splits in two. The MAC address
    is also broadcast in plain text on every network the Mac joins.
*   **No protocol version.** Packets carry no version number. A newer build
    that adds a new outer packet type will drop its connection to an older
    build (`LanLink/Networking/PeerConnection.swift:219-221`). A new payload
    kind sent to an older build is ignored without error, while the sender
    still shows "sent". With auto-update, friends will always be running mixed
    versions for a few days.
*   **Crash on schema change.** The SwiftData store has no schema version and
    calls `fatalError` if it cannot open
    (`LanLink/App/LanLinkApp.swift:12-15`). Groups need new fields, so an
    update would crash on launch on friends' Macs, and they could not recover.
*   **Silent key replacement.** If the app cannot read its identity key from
    the Keychain, it generates a new one without telling anyone
    (`LanLink/Security/CryptoManager.swift:52-65`). Without a paid Developer
    ID, each build may be signed differently, which can block Keychain access
    after an update. Every friend would then see the red "key changed"
    warning on every update.

**Messages to an offline peer are lost.** The outbox lives in memory and gives
up after 10 seconds (`LanLink/Networking/NetworkManager.swift:31, 574-597`).
For one-to-one chat this is a nuisance. For a group it means that, in
practice, most messages reach only some members, because someone's Mac is
nearly always asleep or off the network.

**Strangers can push content to anyone.** Any Mac that completes a handshake
becomes a contact, gets its key pinned, and can send files of up to 100 MB to
disk. A radar showing every Mac on a café network would make this worse.

**The app risks becoming another cluttered messenger.** The author wants
LanLink to feel "fresh, fun, techy" and deliberately unlike WhatsApp. The
counter-risk is that every new feature adds a button, a menu or a screen, and
"techy" becomes "hard to use". The design needs a rule that limits where new
features appear.

## Goals

*   **G1. A friend can install LanLink with no developer tools.** They download
    a DMG from GitHub Releases, drag the app to Applications, approve it once in
    System Settings → Privacy & Security → Open Anyway, and it runs. Success:
    a person who has never used Xcode installs it on macOS 14, 15 and 26 by
    following the README.
*   **G2. Updates arrive on their own.** Once installed, LanLink checks for new
    versions, downloads them and installs them after the user confirms.
    Success: v1.0.1 published on GitHub reaches an installed v1.0.0 without the
    friend downloading anything by hand.
*   **G3. A device keeps the same identity across updates and network
    changes.** Success: after an update, after moving from Wi-Fi to Ethernet,
    and after Wi-Fi private-address rotation, the Mac's fingerprint is
    unchanged and no peer sees a key-change warning.
*   **G4. Recorded traffic cannot be replayed.** Success: a test that replays a
    captured `hello` and sealed frames into a new session is rejected, and two
    sessions between the same pair of Macs use different keys.
    *   Messages from a stranger land in a "Requests" list and do nothing else
        until accepted. Files and group invites from non-contacts are refused.
*   **G5. Old and new builds coexist.** Success: a v2.x build talking to a
    v2.y build never drops the connection over an unknown packet, and never
    shows "delivered" for a message the peer could not understand.
*   **G6. Updates never crash on launch because of stored data.** Success: a
    migration test opens a store from the previous schema and reads every
    contact and message. If opening still fails, the app shows a recovery
    screen instead of crashing.
*   **G7. Messages to an offline peer are delivered when it returns.** Success:
    a message sent while the peer is asleep is delivered within 10 seconds of
    the peer reconnecting, up to 7 days later, and shows a "delivered" mark
    only after the peer confirms receipt.
*   **G8. Small groups work without a server.** Up to 8 Macs share a
    conversation. Members can be added and removed by the creator. A removed
    member receives nothing sent after removal. Members see messages in the
    same order.
*   **G9. Short-lived rooms.** A user can start a room that lasts a set time or
    until its creator leaves. LanLink writes nothing from a room to disk.
*   **G10. New features add no visual clutter.** ⌘K is the only new entry point,
    with one exception: a List/Radar switch at the top of the sidebar.
    Success: there are no new toolbar buttons, that switch is the only new
    always-visible control, and every feature added by this design can be
    reached from the palette.
*   **G11. A radar view that does not mislead.** An alternate sidebar view shows
    nearby Macs by connection state (connected, visible, recently seen). It
    makes no claim about physical distance.

## Non-Goals

*   **Mac App Store distribution or Apple notarization.** Both need a paid
    Apple Developer account, which the author has ruled out. Consequence:
    friends must click "Open Anyway" once, and macOS will show the app as
    from an unidentified developer.
*   **iOS, iPadOS, Linux or Windows versions.** The app uses SwiftUI, AppKit,
    SwiftData and the macOS Keychain throughout.
*   **Read receipts, reactions, replies, editing or deleting sent messages.**
    These are the clutter LanLink is trying to avoid. The only delivery signal
    is a single "delivered" mark.
*   **Groups larger than 8 members.** Sending is one encrypted copy per member,
    so cost grows with group size.
*   **Relaying messages through other group members.** A member who is never
    online at the same time as the sender does not get the message from a
    third member. Relaying would need message signatures, which is new crypto
    the author ruled out.
*   **Handing group admin rights to another member.** If the creator's Mac is
    gone for good, members start a new group.
*   **Guaranteeing that rooms vanish from other people's Macs.** LanLink cannot
    stop screenshots, screen recording, copy and paste, or a modified client.
    The app says so.
*   **Working across networks that block peer-to-peer traffic.** Guest,
    campus and corporate Wi-Fi often isolate clients. The existing manual
    "add by IP" fallback stays; no relay server will be added.
*   **Keeping compatibility with v1.0 builds.** The wire format and storage
    change in incompatible ways in Phase 0. This assumes nobody but the author
    runs LanLink yet.

## Open Questions

*   **Q1. Does a self-signed certificate keep Keychain access and Sparkle
    updates working across builds?** This is untested on macOS 14, 15 and 26.
    If it fails, the identity key moves to a file inside the app's sandbox
    container. That file is readable by any process running as the user, which
    is weaker than the Keychain. This must be answered by a spike at the start
    of Phase 1.
*   **Q2. Does Sparkle 2 install updates for a sandboxed app that is not signed
    with a Developer ID?** Sparkle checks its own EdDSA signature on each
    update, but its installer services also check the app's code signature.
    Untested.
*   **Q3. Where is the Sparkle signing key kept?** A lost EdDSA private key
    means no installed copy can ever auto-update again. A leaked one lets
    anyone push an update to every friend.
*   **Q4. Can a sandboxed app read the Mac's hardware UUID?** The device ID
    (Technical Plan §2) comes from IOKit's `IOPlatformUUID`. Reading it from
    `IOPlatformExpertDevice` is expected to work inside the App Sandbox, but
    this is unconfirmed on macOS 26. If it fails, the device ID falls back to
    a random UUID saved in the app's preferences (the option the author did
    not pick, kept only as a fallback). Checked in the Phase 1 spike.

## Critical User Journeys (CUJs)

### CUJ 1: A friend installs LanLink for the first time

*   **Given**: A friend has a Mac on macOS 14 or later, on the same Wi-Fi as the
    author, and has never used Xcode.
*   **When**: They download the DMG from the GitHub release link, drag LanLink
    to Applications, open it, follow the README steps for "Open Anyway", and
    allow Local Network access.
*   **Then**: LanLink opens, shows their emoji safety code, and lists the
    author's Mac under Nearby within a few seconds.

### CUJ 2: An update arrives

*   **Given**: The friend runs v2.0.0 and the author publishes v2.0.1.
*   **When**: LanLink checks for updates (at launch, then daily) and the friend
    confirms the prompt.
*   **Then**: The app restarts on v2.0.1, keeps all contacts and history, and
    shows the same fingerprint. No peer sees a key-change warning.

### CUJ 3: Two friends verify each other

*   **Given**: Two Macs have exchanged their first message.
*   **When**: Both users run `/verify` and compare the four emoji on screen.
*   **Then**: If the emoji match, each marks the other as verified. If either
    key later changes, sending to that contact pauses until the user accepts
    the new key.

### CUJ 4: A message waits for a sleeping Mac

*   **Given**: A contact's Mac is asleep.
*   **When**: The user sends three messages, and the contact's Mac wakes two
    hours later.
*   **Then**: All three messages arrive in order within 10 seconds of the
    reconnect. The sender sees each change from "queued" to "delivered".

### CUJ 5: A group of four

*   **Given**: Four friends are contacts of the user.
*   **When**: The user runs `/group`, names it, and adds the three friends. One
    friend's Mac is offline. The user later removes another member.
*   **Then**: Online members get the invite and can chat at once. The offline
    friend receives the invite and the queued messages when they return. The
    removed member gets nothing sent after the removal, and the UI notes that
    they keep what they already received.

### CUJ 6: A room for a meeting

*   **Given**: Three people are on the same Wi-Fi.
*   **When**: One runs `/room 30m` and invites the other two.
*   **Then**: A countdown ring shows the time left. When the 30 minutes pass or
    the creator quits, the room ends on every Mac and its messages are removed
    from memory. Nothing from the room was ever written to disk.

### CUJ 7: Finding a Mac on the radar

*   **Given**: Several Macs on the network run LanLink.
*   **When**: The user presses ⌘K, types `radar`, and drags a file onto a
    contact's dot.
*   **Then**: The sidebar switches to the radar view, the file is sent to that
    contact, and dots for non-contacts accept no drops.

## Technical Plan (Architecture)

The plan keeps LanLink's current shape (one Mac talks directly to another
over TCP, with no server) and changes four things underneath it: how a device
is identified, how a session's keys are made, where unsent messages are kept,
and how the network code is split into parts. Groups, rooms, the palette and
the radar are then built on those parts.

### 1. Components, before and after

Today almost all networking sits in one 745-line class with nine callback
closures. The view model reacts to those callbacks and writes to SwiftData.

```text
TODAY
  Views ──> LanLinkViewModel ──(9 closures)── NetworkManager ──> PeerConnection ──> TCP
                 │                              (discovery, dial, sessions,
                 └──> SwiftData                  heartbeat, outbox, files)
```

After the change, each part has one job, and the network side reports to the
app through a single stream of events.

```text
AFTER
  Views ──> LanLinkViewModel ──> ConversationService ──> SwiftData (persistent)
     │                │                  │          └──> RoomStore (memory only)
     │                │                  ▼
     │                │            MessageRouter ──> Outbox (SwiftData)
     │                │                  │   ▲
     │                │      send(...)   ▼   │ NetworkEvent stream
     │                └───────────> SessionManager ──> PeerConnection ──> TCP
     │                                   │                  │
     └── CommandRegistry (⌘K)      Bonjour + heartbeat   HandshakeV2 + Sealer
                                         │
                                   KeyStore (Keychain or file)
```

| Component | Job | Runs on |
| :--- | :--- | :--- |
| `KeyStore` | Loads and saves the long-term private key. Two versions: Keychain (default) and a file in the sandbox container (used only if the Phase 1 spike shows the Keychain loses the key across self-signed updates). | any |
| `Identity` | This device's peer ID (fingerprint of its public key), device ID (hashed hardware UUID), display name and safety code. Replaces `LocalIdentity` and `MACAddress`. | any |
| `HandshakeV2` | Builds and checks `hello` / `helloAck`, and derives the session keys (section 3). Pure functions, no networking, so it can be tested on its own. | network queue |
| `Sealer` | Encrypts and decrypts payloads for one session, using a counter instead of random nonces. | network queue |
| `PeerConnection` | One TCP connection: framing, handshake, sealed payloads. Keeps its current job, minus the key maths. | network queue |
| `SessionManager` | What `NetworkManager` becomes: Bonjour advertising and browsing, dialing, the set of live sessions, heartbeat and presence. No outbox, no file assembly. | network queue |
| `MessageRouter` | Decides whether a payload can go now, waits in the outbox, or is blocked (peer lacks a capability, or its key changed). Sends acks and handles received acks. Streams files in chunks from disk. | network queue |
| `Outbox` | SwiftData table of payloads waiting for a specific recipient. Survives quitting and restarting the app. | main actor |
| `ConversationService` | Direct chats, groups and rooms. Applies roster changes, Lamport ordering and the Requests rule. Writes persistent conversations to SwiftData and rooms to `RoomStore`. | main actor |
| `RoomStore` | Room conversations and messages, held only in memory. | main actor |
| `CommandRegistry` | The list of commands shown in ⌘K and matched by slash commands. | main actor |

The network side never touches SwiftData directly. `MessageRouter` asks the
main actor to read or update outbox rows, which matches today's rule that UI
and database work happens on the main thread and socket work on a background
queue.

`NetworkEvent` is a single enum delivered through an `AsyncStream`, replacing
the nine closures: `presence([PeerPresence])`, `sessionOpened(peer, caps,
publicKey)`, `payload(peer, SecurePayload)`, `fileProgress(id, fraction)`,
`fileComplete(peer, id, url)`, `fileFailed(id)`, `ack(peer, messageID)`,
`keyMismatch(deviceID, newPeerID, newKey)`.

### 2. Identity

Each device has two IDs with different jobs:

*   The **peer ID** is the first 16 bytes of SHA-256 of the device's long-term
    Curve25519 public key, written as 32 lowercase hex characters. It names a
    key. The handshake proves the sender owns it. Sessions, safety codes and
    group rosters use it.
*   The **device ID** names a Mac. It is SHA-256 of the string
    `"LanLink-device|" + IOPlatformUUID`, first 16 bytes, as 32 hex
    characters. `IOPlatformUUID` is the hardware UUID macOS reports for the
    Mac, so the device ID stays the same across app updates, Keychain loss
    and reinstalling macOS on the same Mac. Contacts and direct conversations
    are keyed by it. It is only a claim: nothing proves a peer owns the
    device ID it sends.

Both IDs stay the same across network changes, interface changes and Wi-Fi
address rotation. The MAC address is no longer read, broadcast or stored.

Chosen by the author: the hashed hardware UUID, over a random UUID saved in
preferences. The cost is privacy. The device ID never changes for a given
Mac, so any peer that has connected once can recognise that Mac again on any
network, even after an erase-and-reinstall. To limit who sees it, the device
ID travels only inside the handshake (never in the Bonjour broadcast), and
the prefix makes it impossible to match against the raw hardware UUID shown
in System Information.

Rules that follow from this:

*   **A peer cannot claim an ID it does not own.** A received `hello` is
    rejected unless its `peerID` equals the fingerprint of the public key in
    the same packet. The handshake (section 3) then proves the sender holds
    the matching private key.
*   **Each contact pins one key.** A contact stores the device ID and the
    public key seen on first contact (trust on first use, as today).
*   **A key change is a warning on the same contact.** If a session arrives
    with a known device ID but a different key (for example after the
    contact reinstalled macOS or lost their Keychain), LanLink cannot tell
    "reinstalled" from "impostor claiming that device ID". So it:
    *   marks the contact `keyChanged` and saves the new key as
        `pendingPublicKey`;
    *   accepts no payloads from that session, and pauses delivery to that
        contact in every conversation, including groups;
    *   shows a persistent banner in each affected chat: "<name>'s key
        changed. Compare safety codes before continuing."
    *   When the user accepts after comparing the new safety code, the new
        key is pinned and delivery resumes. Rejecting keeps the old key and
        closes such sessions on sight.
    The warning survives relaunch (today it is held only in memory).
*   **What a forged device ID can do.** Another Mac can send someone else's
    device ID with its own key. It gets the key-changed warning above, with
    delivery paused. It cannot read or receive anything until the user
    accepts its key.
*   **The safety code** is four emoji chosen from a fixed list of 256. They are
    taken from the first four bytes of SHA-256 over the two peer IDs, sorted
    and joined. Both Macs therefore show the same four emoji. This gives about
    4 billion combinations, which is enough for an in-person check, not for
    an attacker who can try keys offline at scale. That limit is accepted for
    a LAN app and written down in the UI help text.
*   **Loading the key.** `KeyStore.load()` returns one of three results: key
    found, no key stored (first launch), or a read error. Only "no key stored"
    creates a new key. A read error shows a blocking screen ("LanLink can't
    read its identity key") with Retry and "Create a new identity" buttons,
    instead of quietly replacing the key as today.

### 3. Handshake v2 (three key agreements)

Chosen by the author: Option A. Each side has a long-term key pair (`s`) and
makes a new one-time key pair (`e`) for every connection. The one-time private
key is thrown away once the session keys are derived.

```text
Initiator (I)                                          Responder (R)
  makes e_I                                              makes e_R
  ── hello { proto, caps, peerID_I, deviceID_I, name_I, s_I.pub, e_I.pub } ─>
                                       checks peerID_I == fingerprint(s_I.pub)
  <─ helloAck { proto, caps, peerID_R, deviceID_R, name_R, s_R.pub, e_R.pub }
  checks peerID_R == fingerprint(s_R.pub)

  Both sides compute:
    dh1 = DH(e_I, e_R)      fresh for every session      (stops replay)
    dh2 = DH(s_I, e_R)      only the real I can compute  (proves I)
    dh3 = DH(e_I, s_R)      only the real R can compute  (proves R)
    transcript = SHA-256(hello bytes ‖ helloAck bytes)
    keys = HKDF-SHA256(ikm = dh1 ‖ dh2 ‖ dh3,
                       salt = transcript,
                       info = "LanLink-v2 session", 64 bytes)
    I→R key = first 32 bytes, R→I key = last 32 bytes

  ── sealed(ready { transcript }) ─────────────────────────────────────────>
  <──────────────────────────────────────── sealed(ready { transcript }) ──
  Each side accepts no other payload until it has opened the peer's `ready`
  and checked its transcript matches.
```

Why each part is there:

*   `dh1` makes every session's keys new, so a recorded session cannot be
    replayed into a new one. Because both one-time keys are deleted after use,
    someone who steals a long-term key later still cannot rebuild `dh1` for
    old sessions (forward secrecy).
*   `dh2` and `dh3` tie the session to both long-term keys. An attacker who
    sends someone else's `hello` without their private key cannot compute
    `dh2`, so their `ready` will not open and the connection closes.
*   The transcript hash covers both handshake packets byte for byte, so
    changing any field in transit (for example removing a capability) gives
    different keys and the `ready` check fails.
*   The `ready` exchange catches a failed handshake straight away, instead of
    on the first real message.

**Nonces and replay inside a session.** Each direction keeps a 64-bit counter
starting at 0. The AES-GCM nonce is 4 zero bytes followed by the counter (8
bytes, big-endian), and the counter goes up by one per sealed payload. The
receiver expects exactly the next number; anything else closes the
connection. TCP delivers bytes in order, so a gap or repeat can only mean
tampering. Random nonces are no longer used, which removes the long-term
nonce-collision risk raised in the review. A session that reaches 2^32
payloads closes and reconnects (in practice this never happens).

**Simultaneous dials.** Two Macs often dial each other at the same moment.
Today the tie-break compares MAC strings (`NetworkManager.swift:345`). It will
compare peer IDs instead: the connection started by the lower peer ID is kept,
the other is closed.

**What this does not fix.** The first contact with a stranger is still
trust-on-first-use. The safety code (section 2) is the way to check it.

### 4. Wire format and versioning

The outer frame stays the same: a 4-byte length, then JSON, at most 1 MiB.

*   `WirePacket` gains `proto` (integer, `2` for this design) and `caps` (list
    of strings), both sent only in `hello` / `helloAck`. `senderMAC` is
    replaced by `peerID` and `deviceID`. A new `ephemeralKey` field carries
    `e.pub`.
*   `PacketType` decoding becomes tolerant: an unknown value decodes as
    `.unknown` and the packet is skipped, using the same pattern
    `PayloadKind` already uses.
*   A peer whose `proto` is lower than 2 is refused with no reply. A peer with
    a higher `proto` is accepted; features it offers are used only if they
    appear in both sides' `caps`.
*   Capabilities in this design: `ack`, `outbox`, `groups`, `rooms`. A payload
    that needs a capability the peer lacks is never sent to that peer.
    Instead the outbox row waits with status `needsUpdate`, and the UI shows
    "<name> needs to update LanLink".
*   Bonjour TXT record: `id` (peer ID), `name`, `proto`. The public key and
    MAC address are removed from the TXT record. The key arrives in the
    handshake, so publishing it to everyone on the network adds nothing.

New payload kinds inside the encryption:

| Kind | Fields used | Purpose |
| :--- | :--- | :--- |
| `ready` | `transcript` | Handshake confirmation (section 3). |
| `ack` | `id` = the acknowledged message | "I have stored this." Drives the delivered mark. |
| `roster` | `conversationID`, `epoch`, `title`, `members` | Group or room membership, sent by its admin. |
| `roomEnd` | `conversationID` | The room's creator closed it. |

`message`, `nudge`, `fileStart` and `fileChunk` gain two optional fields:
`conversationID` (absent means the direct chat with the sender) and `lamport`
(the ordering number, section 7).

### 5. Stored data (SwiftData schema v2)

The current schema is frozen as `SchemaV1` and a `SchemaV2` is added, with a
`MigrationPlan` that runs one custom stage.

```text
Contact (v2)                         Conversation (new)
  deviceID      unique, string         id            unique UUID
  peerID        of pinned key          kind          direct | group
  publicKey     pinned key, Data       title         string?
  pendingPublicKey  Data? (changed)    adminID       deviceID (groups only)
  alias, deviceName                    epoch         int, roster version
  lastKnownAddress                     lamport       int, highest seen
  trust         unverified |           memberIDs     [deviceID]
                verified | keyChanged  removedSelf   bool (we were removed)
  isRequest     bool                   createdAt, lastActivityAt
  introducedBy  deviceID? (via group)
  capsRaw       last seen caps
  createdAt, lastSeenAt              OutboxItem (new)
                                       id             unique UUID
Message (v2)                           messageID      → Message.id
  id            unique UUID            recipientID    deviceID
  conversationID                       payloadKind    message | nudge | file | roster
  senderID      deviceID or "me"       createdAt, attempts
  lamport       int                    state          waiting | needsUpdate |
  text, isWhisper, timestamp                          blocked | sent | acked | expired
  status        queued | sent |
                delivered | failed
  attachmentName/File/Size
```

*   A direct chat is a `Conversation` of kind `direct` whose ID is a UUID made
    from SHA-256 of the two device IDs, sorted, so it survives a key change. Both Macs compute the same ID
    without talking about it.
*   A message's `status` is worked out from its outbox rows: `queued` while
    any row is waiting, `delivered` when every recipient has acked, `failed`
    when every remaining row has expired. For a group, the bubble shows
    "delivered to 3 of 4" in a tooltip, not as extra marks.
*   Rooms are **not** in this schema. They live in `RoomStore` only.
*   **Migration from v1.** v1 never recorded device IDs, so a migrated contact
    starts with a placeholder device ID `v1:<old MAC>`. On the first v2
    handshake whose key matches the pinned key, the placeholder is replaced by
    the real device ID. For each old `Contact` that has a `pinnedPublicKey`,
    compute the peer ID from that key, keep the alias and history, and create
    its direct `Conversation`. Old contacts with no pinned key cannot be
    mapped to a peer ID; their messages are kept in a read-only conversation
    titled "<name> (old)". Old `Message.peerMAC` maps to the new
    `conversationID` and `senderID`.
*   **If the store still cannot open**, the app shows a recovery screen with
    "Quit", "Reveal data folder" and "Start fresh (keeps a backup copy)". It
    does not call `fatalError`.

### 6. Delivery: outbox and acks

```text
send(message to conversation)
  → ConversationService writes Message (status queued)
  → for each recipient: OutboxItem(state waiting)
  → MessageRouter: is there a live session with this recipient
                   that has the needed caps and an unchanged key?
       yes → seal and send → state sent
       no  → stay waiting
  ... peer reconnects → sessionOpened event → flush that peer's rows
      in createdAt order
  ← ack(messageID) from the peer → state acked → Message status updated
  rows older than 7 days → state expired
```

*   The receiver sends `ack` only after it has saved the message, so
    "delivered" means "on their disk", not "reached their network card".
*   Sending the same message twice is harmless: the receiver already ignores a
    repeated `Message.id` (it is unique in SwiftData), and it acks again.
*   A row in state `sent` that gets no ack is sent again on the next
    reconnect. This covers a connection that drops after sending but before
    the ack.
*   **Files** in the outbox point to the sender's own copy in
    `AttachmentStore` (the sender already keeps one). They are read from disk
    in 192 KiB chunks when sent, instead of being held in memory as today. On
    the receiving side, chunks are appended to a temporary file in the
    attachments folder, rather than held in a `Data` buffer, and the file is
    moved into place when the last chunk arrives.
*   Group files: at most 25 MB, sent to one recipient at a time. One-to-one
    files keep the 100 MB limit.

### 7. Groups

*   **Creating.** The creator is the admin. They pick contacts (at most 7
    others) and a title. `ConversationService` creates the `Conversation`
    with `epoch = 1` and queues a `roster` payload to each member through the
    outbox. The roster lists every member's device ID, public key and name.
*   **Receiving a roster.** A member accepts it only if: it came over a
    session with the conversation's admin (for a new group, the sender
    becomes the admin), its epoch is higher than the stored one, and the
    sender is a contact (not a request). If the receiver's own peer ID is not
    in the list, the group is marked `removedSelf` and becomes read-only.
*   **Members who have not met.** When a roster introduces a member the
    receiver does not know, LanLink creates a `Contact` for them with
    `introducedBy = admin` and pins the key from the roster. The chat shows
    "Ana added Ben (key vouched for by Ana)".
*   **Sending.** One sealed copy per member, over each pairwise session,
    through the outbox. No group key exists.
*   **Accepting a group message.** The receiver drops a message whose sender
    is not in the current roster of that conversation.
*   **Ordering (Lamport clock).** Each conversation keeps a `lamport` number.
    Before sending, the sender sets it to `lamport + 1` and attaches it. On
    receive, the receiver sets its own to `max(own, received)`. Messages are
    shown sorted by `(lamport, senderID)`. All members end up with the same
    order once they have the same messages. A message that arrives late (for
    example from a member who was offline) is placed where its number puts
    it, which can be above messages already on screen. It gets a small
    "arrived late" label so the change is visible.
*   **Removing a member.** The admin increases the epoch, sends the new roster
    to everyone, including the removed member (so their copy becomes
    read-only), and stops queuing messages to them. Since there is no group
    key, nothing needs rekeying. The removed member keeps what they already
    received; the UI says so in the confirmation dialog.
*   **Key changes.** If any member's key changes (section 2), outbox rows to
    that member in every conversation move to `blocked`, and payloads from
    the new key are not accepted. They are released when the user accepts the
    new key after comparing safety codes. Each member decides for themselves.
    If the user is a group's admin, accepting also sends a new roster with
    the member's new key, so members who never met that person directly see
    the change as "Ana updated Ben's key" instead of a warning.
*   **Roster keys versus a member's own pin.** If a roster lists a key for a
    member that differs from the key this Mac has pinned for that device ID,
    the existing contact is marked `keyChanged` as above. The roster does not
    override a key the user pinned directly.
*   **Peers on old builds.** Members without the `groups` capability get rows
    in state `needsUpdate` instead of being skipped silently.

### 8. Requests (strangers)

*   A message from a peer who is not a contact creates a `Contact` with
    `isRequest = true`. The message is stored but makes no sound, no
    notification and no unread badge. It appears under a collapsed "Requests"
    row in the sidebar.
*   `fileStart` and `roster` from a request (or a non-contact) are refused:
    the router drops them and sends nothing back.
*   Accepting a request turns it into a normal contact. Declining deletes it
    and its messages. A declined peer can message again; there is no block
    list in this design.

### 9. Rooms

*   A room is a conversation held in `RoomStore` (memory only) instead of
    SwiftData. It has a creator, a member list (at most 8), and an optional
    end time.
*   `/room 30m` creates one and sends a `roster` payload with `room: true` and
    `endsAt` to the chosen contacts. Rooms do not use the outbox, because the
    outbox is on disk: a member who is offline when the room starts does not
    get it.
*   Text only. Files and whisper are turned off in rooms.
*   **When a room ends** on each Mac: the creator sends `roomEnd`, or `endsAt`
    passes, or the session to the creator has been closed for 30 seconds
    (long enough to ride out the presence flapping seen today, short enough
    to match "ends when the creator leaves"). The room and its messages are
    then removed from memory. Quitting the app also clears all rooms.
*   **What LanLink still writes.** macOS may write process memory to swap or a
    sleep image; LanLink cannot prevent that. Notifications for room messages
    are turned off so their text is not stored by Notification Center.
*   The room view shows a countdown ring and the line "LanLink won't keep
    this. Others can still screenshot."

### 10. Command palette and slash commands

*   `CommandRegistry` holds commands: `id`, title, keywords, whether it is
    available right now (for example `/nudge` needs an open conversation with
    an online peer), and an action.
*   ⌘K opens an overlay with one text field and a filtered list. The list
    mixes conversations (switch to) and commands (run). Matching is a simple
    subsequence match on title and keywords, ranked by how early the match
    starts. Enter runs the top result; Esc closes.
*   In the chat input, text starting with `/` shows the matching commands
    above the field. `/whisper hello` sends "hello" as a whisper; `/nudge
    @all` nudges every online member of a group.
*   Commands in this design: `/nudge`, `/whisper`, `/send`, `/group`, `/room`,
    `/verify`, `/radar`, `/requests`, `/settings`.
*   The palette and peer IDs use a monospaced font. That is the only new visual
    style; the rest of the theme system stays as it is.

### 11. Radar

*   A second mode of the sidebar, switched with `/radar` or a small segmented
    control at the top of the sidebar (the only new control in the UI, and it
    replaces nothing).
*   Three rings from the centre: connected (live session), visible (seen via
    Bonjour, no session), recently seen (last 24 hours). Each peer's angle is
    taken from its peer ID, so it stays in the same place between launches.
    A peer pulses briefly when a payload arrives from it.
*   Distance from the centre means connection state only. Latency is still
    shown as the existing three-bar glyph.
*   Dropping a file on a contact's dot sends it. Requests and non-contacts do
    not accept drops.

### 12. Distribution and updates

```text
git tag v2.0.0 ──> GitHub Actions (macOS runner)
   xcodegen generate
   import self-signed certificate (.p12 from secrets) into a temporary keychain
   xcodebuild archive  ──> LanLink.app signed with the self-signed certificate
   create-dmg          ──> LanLink-2.0.0.dmg
   Sparkle generate_appcast (EdDSA private key from secrets) ──> appcast.xml
   upload DMG + appcast.xml to the GitHub release

Installed LanLink ──(daily, and on "Check for Updates…")──> appcast.xml
   ──> download DMG ──> Sparkle checks EdDSA signature ──> installs, restarts
```

*   **Signing identity.** One self-signed code-signing certificate, made once
    in Keychain Access and kept as a GitHub secret. Every build is signed
    with it, so the app's signing identity is the same across versions. This
    is what keeps Keychain access to the identity key working after updates,
    if Open Question Q1 is answered yes.
*   **Sparkle 2** is added through Swift Package Manager. The feed URL points at
    the latest GitHub release's `appcast.xml`. The sandbox needs Sparkle's
    installer and status XPC services turned on in `Info.plist`, and two
    mach-lookup exceptions in the entitlements file.
*   **Version numbers.** `Info.plist` reads `MARKETING_VERSION` and
    `CURRENT_PROJECT_VERSION` from the build settings. CI sets the build number
    to the GitHub run number, so every release has a higher number than the
    last, which Sparkle needs.
*   **First install.** Friends see "LanLink can't be opened because Apple
    cannot check it for malicious software". The README shows the steps with
    screenshots: open it once, then System Settings → Privacy & Security →
    Open Anyway. Updates installed by Sparkle do not repeat this step (to be
    confirmed by Open Question Q2).
*   **About, icon, launch at login.** An asset catalog with the app icon; the
    standard About panel with version, build and peer ID; a "Launch at login"
    toggle in Settings using `SMAppService.mainApp`, off by default, showing
    the real state if the user changes it in System Settings.

### 13. Testing

The code becomes testable by injecting three things that are fixed today: the
`KeyStore`, the `Identity`, and the listening port (0 in tests, so the system
picks a free one). Two `SessionManager` instances can then run in one test
process with different identities and talk over the loopback interface.
Bonjour is not used in tests; the test dials the other instance directly.

## Alternatives Considered

### Alternative A: Paid Apple Developer ID with notarization

*   **Pros**: Friends open the app with no "Open Anyway" step. Apple's
    notarization scans each build. The signing identity is stable, so
    Keychain access across updates is a known-good setup, and Sparkle's
    documented path is followed exactly. Open Questions Q1 and Q2 go away.
*   **Cons**: Costs $99 per year for as long as the app is distributed. If the
    membership lapses, new builds cannot be notarized.
*   **Reason for Rejection**: Rejected by author: the project must stay free.
    The self-signed certificate is the cheaper path, at the cost of a worse
    first-install step and two unverified assumptions (Q1, Q2).

### Alternative B: Unsigned or ad-hoc signed builds

*   **Pros**: No certificate to create or protect. Simplest CI.
*   **Cons**: An ad-hoc signature is different on every build. macOS is then
    likely to treat each update as a different app for Keychain access, so the
    identity key is lost and every friend sees a new peer ID after every
    update. Sparkle may also refuse to replace an app whose signature changed.
*   **Reason for Rejection**: Rejected by author: it breaks Goal G3 (same
    identity across updates). The self-signed certificate costs nothing and
    gives a stable signature.

### Alternative C: Docker or a Linux port

*   **Pros**: Would run on more machines.
*   **Cons**: The app uses SwiftUI, AppKit, SwiftData, the Keychain and Network
    framework, none of which exist on Linux. Docker on a Mac runs a Linux VM,
    which cannot show a macOS window, and whose virtual network breaks Bonjour
    discovery.
*   **Reason for Rejection**: Rejected by author: discussed at the start of the
    project. The goal is a native Mac app.

### Alternative D: Random values in the HKDF salt instead of three key agreements

*   **Pros**: About 40 lines instead of about 200. Close to the current code.
    Stops replay, because every session gets new keys.
*   **Cons**: No forward secrecy. Anyone who later copies a Mac's long-term key
    can decrypt every session they recorded. That risk grows if Q1 forces the
    key out of the Keychain into a file.
*   **Reason for Rejection**: Rejected by author: chose the three-key-agreement
    handshake for forward secrecy and proof of key ownership.

### Alternative E: A third-party Noise protocol library

*   **Pros**: A standard, reviewed handshake pattern with the same protection as
    the chosen design.
*   **Cons**: Adds a dependency in the crypto path. Swift Noise packages are
    small projects maintained by one or two people. LanLink's JSON framing
    would need an adapter.
*   **Reason for Rejection**: Rejected by author: a CryptoKit-only handshake
    keeps the crypto code in the repository and under the project's control.

### Alternative F: A shared group key (Sender Keys or MLS)

*   **Pros**: A sender encrypts once instead of once per member. Scales to large
    groups.
*   **Cons**: New crypto. Removing a member needs a new key sent to everyone,
    and if a remaining member is offline, they cannot read new messages until
    they get it. MLS needs an ordering service that a serverless LAN does not
    have.
*   **Reason for Rejection**: Rejected by author: no new crypto, and groups are
    capped at 8, where sending one copy per member costs little. Pairwise
    sending also makes removal take effect the moment the admin stops sending.

### Alternative G: Relaying group messages through other members

*   **Pros**: A member who is never online at the same time as the sender would
    still get messages from whoever is online.
*   **Cons**: A relayed message must prove who wrote it, so each message needs
    a signature, and signing needs a second key type (Ed25519). The relay
    also needs rules to stop loops and duplicates.
*   **Reason for Rejection**: Rejected by author: this is new crypto. The
    durable outbox covers the common case (the sender comes back online
    later).

### Alternative H: Keep the MAC address as identity, or use a hashed MAC

*   **Pros**: No change to identity. Users already know MAC addresses from the
    current UI.
*   **Cons**: The MAC address read depends on which interface is `en0`, changes
    with Wi-Fi private addresses, and is not bound to the key, so it is only a
    claim. Hashing hides the address but keeps every other problem.
*   **Reason for Rejection**: Rejected by author: breaks Goal G3. The public key
    already exists and is stable, so its fingerprint costs nothing extra.

### Alternative I: Rooms as groups with a retention flag in SwiftData

*   **Pros**: One storage path for every conversation. Less code.
*   **Cons**: Rows marked "ephemeral" would still be written to the database
    file and its write-ahead log before being deleted, and deleted rows can
    stay in the file until it is compacted. That breaks the promise that
    LanLink writes nothing from a room to disk.
*   **Reason for Rejection**: Rejected by author: rooms keep the same
    conversation shape but live in a memory-only store. (This changes the
    brief, which said "a room is a group with a flag".)

### Alternative J: Radar placed by latency or signal strength

*   **Pros**: Looks more like a real radar.
*   **Cons**: On a LAN, round-trip time is 1–10 ms and mostly reflects Wi-Fi
    power saving, not distance. A sandboxed app cannot read other Macs' signal
    strength. Dots would move at random and suggest a meaning that is not
    there.
*   **Reason for Rejection**: Rejected by author: rings show connection state,
    and the angle is fixed per peer.

### Alternative K: Read receipts, reactions, replies, editing and deleting

*   **Pros**: Familiar from other messengers.
*   **Cons**: Each adds controls, menus and states to every message, which is
    the clutter LanLink is meant to avoid.
*   **Reason for Rejection**: Rejected by author: LanLink should not look like
    every other messenger. The single "delivered" mark is the only delivery
    signal.

### Alternative M: New key means a new peer ID, linked to the old contact by hand

*   **Pros**: Contacts are keyed only by something the handshake proves (the
    key fingerprint). No identity is taken on the peer's word. No hardware
    identifier is shared.
*   **Cons**: A contact who reinstalls macOS shows up as a stranger. The user
    must link them to the old contact by hand, and in groups only the admin
    can fix the roster. Breaks the brief's "pause until you accept the new
    key" behaviour.
*   **Reason for Rejection**: Rejected by author: the brief's key-changed
    warning on the same contact was kept. Contacts are keyed by a device ID
    instead.

### Alternative N: A random device ID saved in preferences

*   **Pros**: Reveals nothing about the hardware, and the value can be reset.
*   **Cons**: It is lost on macOS reinstall, a new Mac, or deleting the app's
    container, so the key-changed warning only appears for Keychain loss.
    Reinstalls still show up as new contacts.
*   **Reason for Rejection**: Rejected by author: the hashed hardware UUID
    also covers reinstalling macOS on the same Mac. Kept only as the fallback
    if Open Question Q4 fails.

### Alternative L: A relay server for networks that block peer-to-peer traffic

*   **Pros**: Would work on guest, campus and corporate Wi-Fi.
*   **Cons**: Needs a server to run and pay for, and puts traffic outside the
    local network, which is the opposite of what LanLink promises.
*   **Reason for Rejection**: Rejected by author: out of scope. Manual "add by
    IP" stays as the fallback.

## Detailed Implementation Plan

Work is done in the phase order from the brief. Each phase ends with a
release. Paths are relative to the repository root. "Delete" means the file's
job moves to the file named.

### Phase 0: Foundations

#### 1. `project.yml` (Modify)
*   **Type / Scope**: Build configuration (XcodeGen).
*   **Proposed Changes**:
    *   Add a `LanLinkTests` unit-test target (macOS, host app `LanLink`)
        with sources `LanLinkTests/`.
    *   Add `LanLinkTests/Fixtures` as test resources.
    *   Set `MARKETING_VERSION: "2.0.0"`.
    *   Add a scheme that runs the tests.
    *   Why: there are no tests today, and every later phase depends on them.

#### 2. `LanLink/Resources/Info.plist` (Modify)
*   **Type / Scope**: App metadata.
*   **Proposed Changes**:
    *   `CFBundleShortVersionString` → `$(MARKETING_VERSION)`.
    *   `CFBundleVersion` → `$(CURRENT_PROJECT_VERSION)`.
    *   Why: today these are hardcoded to `1.0` / `1`, so a build number
        set in CI would never reach the app, and Sparkle compares that number.

#### 3. `LanLink/Security/KeyStore.swift` (Create) and `LanLink/Security/KeychainStore.swift` (Delete)
*   **Type / Scope**: Swift, key storage.
*   **Proposed Changes**:
    *   Add `protocol KeyStore { func load() -> KeyLoadResult; func save(_ key: Data) throws }`,
        where `KeyLoadResult` is `.found(Data)`, `.notFound` or `.error(OSStatus or Error)`.
    *   `KeychainKeyStore` keeps today's query (service `com.lanlink.identity`,
        `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`). It maps
        `errSecItemNotFound` to `.notFound` and every other failure to `.error`.
    *   `FileKeyStore` writes `Application Support/LanLink/identity.key`
        with POSIX mode 0600. It is used only if the Phase 1 spike fails.
        A build setting `LANLINK_FILE_KEYSTORE` picks which store is used.
    *   `InMemoryKeyStore` is for tests.
    *   Why: separates key storage from crypto, so tests can inject it and
        the spike's fallback is a one-line switch.

#### 4. `LanLink/Security/Identity.swift` (Create) and `LanLink/Security/MACAddress.swift` (Delete)
*   **Type / Scope**: Swift, device identity.
*   **Proposed Changes**:
    *   `struct Identity { let privateKey; let publicKey: Data; let peerID: String; let deviceID: String; let displayName: String }`.
    *   `static func deviceID() -> String` reads `kIOPlatformUUIDKey` from the
        `IOPlatformExpertDevice` registry entry with IOKit, then returns the
        first 16 bytes of SHA-256 of `"LanLink-device|" + uuid` as hex. If
        IOKit returns nothing, it falls back to a random UUID stored in
        `UserDefaults` under `LanLink.deviceID` (Open Question Q4).
    *   `project.yml` links `IOKit.framework`.
    *   `static func load(from: KeyStore) throws -> Identity`:
        *   `.notFound` → generate a key and save it; a save failure throws.
        *   `.error` → throws `IdentityError.unreadable`.
    *   `static func fingerprint(_ publicKey: Data) -> String` returns
        32 lowercase hex characters, from the first 16 bytes of SHA-256.
    *   `displayName` comes from `Host.current().localizedName`, as today.
    *   Why: Technical Plan §2. The MAC-reading code and `hashedID` are removed.

#### 5. `LanLink/Security/SafetyCode.swift` (Create)
*   **Type / Scope**: Swift, pure function.
*   **Proposed Changes**:
    *   `static let alphabet: [String]` holds 256 distinct emoji, fixed
        forever. They are chosen so no two look alike (no skin-tone or
        gender variants), and the list is a test fixture.
    *   `static func code(_ a: String, _ b: String) -> [String]` sorts the
        two peer IDs, joins them with `|`, hashes with SHA-256, and maps the
        first 4 bytes to emoji.
    *   Why: Technical Plan §2, CUJ 3.

#### 6. `LanLink/Security/HandshakeV2.swift` (Create) and `LanLink/Security/CryptoManager.swift` (Delete)
*   **Type / Scope**: Swift, crypto (CryptoKit only), pure.
*   **Proposed Changes**:
    *   `struct HelloFields { proto, caps, peerID, deviceID, name, staticKey, ephemeralKey }`.
    *   `func validate(_ hello: HelloFields) -> Bool` checks that
        `peerID == Identity.fingerprint(staticKey)` and that both keys
        parse as Curve25519.
    *   `func deriveKeys(local: Identity, localEphemeral: PrivateKey, remote: HelloFields, isInitiator: Bool, transcript: Data) throws -> SessionKeys`:
        *   `dh1 = DH(e_I, e_R)`, `dh2 = DH(s_I, e_R)`, `dh3 = DH(e_I, s_R)`.
            Each side computes these from its own role.
        *   HKDF-SHA256 with ikm `dh1‖dh2‖dh3`, salt `transcript`, info
            `"LanLink-v2 session"`, 64 bytes out.
        *   I→R key = bytes 0–31, R→I key = bytes 32–63.
    *   `func transcript(helloBytes: Data, helloAckBytes: Data) -> Data` =
        SHA-256 of the two packets, using the exact JSON bytes each side
        sent or received. It never re-encodes them.
    *   The ephemeral private key goes out of scope after `deriveKeys`; it
        is never stored.
    *   Why: Technical Plan §3, Option A chosen by the author. Today's
        static key exchange in `CryptoManager.sessionKeys` is removed.

#### 7. `LanLink/Security/Sealer.swift` (Create)
*   **Type / Scope**: Swift, crypto.
*   **Proposed Changes**:
    *   `final class Sealer { init(send: SymmetricKey, recv: SymmetricKey) }`
        keeps two `UInt64` counters starting at 0.
    *   `seal(_:)` builds the nonce as 4 zero bytes + the 8-byte big-endian
        send counter, then increments the counter. The output is ciphertext
        ‖ tag (no nonce sent).
    *   `open(_:)` uses the expected receive counter and throws on failure.
        Any failure means the caller closes the connection.
    *   At 2^32 messages in either direction, both calls throw
        `.rekeyRequired`.
    *   Why: Technical Plan §3 (nonces and replay within a session).

#### 8. `LanLink/Networking/WireProtocol.swift` (Modify)
*   **Type / Scope**: Swift, wire types.
*   **Proposed Changes**:
    *   `PacketType` gains `.unknown` with a tolerant `init(from:)`, copied
        from `PayloadKind`.
    *   `WirePacket`:
        *   `senderMAC` → `peerID`;
        *   adds `deviceID: String?`, `proto: Int?`, `caps: [String]?`, `ephemeralKey: Data?`.
    *   `PayloadKind` adds `ready`, `ack`, `roster`, `roomEnd`.
    *   `SecurePayload` adds optional `conversationID: UUID?`,
        `lamport: Int?`, `transcript: Data?`, `roster: RosterPayload?`.
    *   `struct RosterPayload { epoch, title, adminID, isRoom, endsAt: TimeInterval?, members: [RosterMember(deviceID, publicKey, name)] }`.
    *   `enum Capability: String { ack, outbox, groups, rooms }`.
    *   `static let protocolVersion = 2`.
    *   `FileTransferConfig` adds `groupMaxFileBytes = 25 MB`.
    *   Why: Technical Plan §4.

#### 9. `LanLink/Networking/PeerConnection.swift` (Modify)
*   **Type / Scope**: Swift, one TCP session.
*   **Proposed Changes**:
    *   Takes an `Identity` and makes an ephemeral key per connection.
    *   Sends `hello` / `helloAck` with all `HelloFields`, keeping the
        exact sent and received bytes for the transcript.
    *   Rejects a `proto` below 2, a failed `validate`, or a `peerID` or
        `deviceID` equal to its own (replaces the MAC loopback check at
        line 236).
    *   Exposes `remoteDeviceID`.
    *   After deriving keys, it sends sealed `ready` and accepts nothing
        else until the peer's `ready` matches the transcript.
    *   Exposes `remoteCaps` and `remotePublicKey`.
    *   `.unknown` packet types are skipped.
    *   Encryption goes through `Sealer`.
    *   Why: Technical Plan §3–4.

#### 10. `LanLink/Networking/NetworkEvent.swift` (Create)
*   **Type / Scope**: Swift enum.
*   **Proposed Changes**:
    *   `enum NetworkEvent` with cases `presence`, `sessionOpened(peerID, deviceID, name, caps, publicKey, address)`,
        `sessionClosed(peerID)`, `payload(peerID, SecurePayload)`,
        `fileProgress`, `fileComplete(peerID, id, url)`, `fileFailed`, `ack`.
    *   Delivered on the main actor through `AsyncStream`.
    *   Why: replaces the nine callback closures (Technical Plan §1).

#### 11. `LanLink/Networking/NetworkManager.swift` → `LanLink/Networking/SessionManager.swift` (Rename + Modify)
*   **Type / Scope**: Swift, discovery and sessions.
*   **Proposed Changes**:
    *   Renamed with `git mv` so history is kept.
    *   `init(identity: Identity, port: UInt16 = 42424, advertise: Bool = true)`.
        Port 0 and `advertise: false` are used in tests.
    *   TXT record: `id`, `name`, `proto`. The `mac` and `pk` entries are
        removed.
    *   Every dictionary is keyed by peer ID. Before a session is offered to
        the app, the main actor checks the contact pinned for its device ID:
        *   no contact, or the same key → `sessionOpened`;
        *   a different key → `keyMismatch`, and the session is held open but
          its payloads are dropped until the key is accepted.
    *   `send(_:to deviceID:)` sends only over a session whose key matches
        the pinned key.
    *   The dial tie-break compares peer IDs.
    *   Removed and moved to other files:
        *   the outbox and `sendTimeout` → `MessageRouter`;
        *   file streaming and assembly → `FileTransfer.swift`.
    *   Keeps the heartbeat (5 s ping, 15 s stale).
    *   `PeerPresence` gains a `state` field: `.connected`, `.visible` or
        `.recent(Date)`.
    *   Public API: `start()`, `stop()`, `events: AsyncStream<NetworkEvent>`,
        `send(_ payload:, to peerID:) -> Bool` (false if there is no ready
        session), `caps(of:)`, `connect(toHost:)`.
    *   Why: Technical Plan §1.

#### 12. `LanLink/Networking/FileTransfer.swift` (Create)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `FileStreamer` reads a file URL from `AttachmentStore` in 192 KiB
        chunks with `FileHandle` and sends `fileStart` + `fileChunk`.
        The whole file is never held in memory.
    *   `FileAssembler`:
        *   appends each chunk to `Attachments/.incoming/<id>.part`;
        *   checks chunk order, the declared size and the 30 s stall timeout;
        *   moves the file into place on completion and deletes the part
          file on failure.
    *   Why: Technical Plan §6. Lowers memory use from up to 100 MB per
        transfer to one chunk.

#### 13. `LanLink/Support/AttachmentStore.swift` (Modify)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   Add `incomingDirectory`, `beginIncoming(id:)`, `append(_:to:)`,
        `finishIncoming(id:name:) -> String` and `discardIncoming(id:)`.
    *   At launch, delete leftover `.part` files.
    *   Add `store(copying url:)`, which copies the file instead of reading
        it into memory first.
    *   Why: supports `FileAssembler` and `FileStreamer`.

#### 14. `LanLink/Models/Schema.swift` (Create)
*   **Type / Scope**: SwiftData.
*   **Proposed Changes**:
    *   `enum SchemaV1: VersionedSchema` holds frozen copies of today's
        `Contact` and `Message` as nested types.
    *   `enum SchemaV2` holds `Contact`, `Message`, `Conversation` and
        `OutboxItem`.
    *   `enum LanLinkMigrationPlan: SchemaMigrationPlan` has one `.custom`
        stage, V1 → V2, mapped as described in Technical Plan §5:
        *   pinned key → peer ID;
        *   create a direct `Conversation`;
        *   map `peerMAC` → `conversationID` / `senderID`;
        *   contacts with no key go to an "(old)" read-only conversation.
    *   Why: Goal G6.

#### 15. `LanLink/Models/Contact.swift`, `LanLink/Models/Message.swift` (Modify) and `LanLink/Models/Conversation.swift`, `LanLink/Models/OutboxItem.swift` (Create)
*   **Type / Scope**: SwiftData models.
*   **Proposed Changes**: The fields listed in Technical Plan §5.
    *   `Conversation.directID(_ a:, _ b:) -> UUID` builds a UUID from the
        first 16 bytes of SHA-256 of the two sorted peer IDs, with the
        version bits set to 4.
    *   `Message.status` is computed from the message's outbox rows by
        `ConversationService` and stored for fast queries.
    *   `Contact` is unique on `deviceID`. `Contact.displayName` falls back to
        the first 8 characters of the device ID, not the MAC.
    *   Migrated v1 contacts get placeholder device ID `v1:<old MAC>`, which
        is replaced on the first v2 handshake whose key matches.
    *   Why: Technical Plan §5.

#### 16. `LanLink/Models/PeerPresence.swift` (Modify)
*   **Type / Scope**: Swift.
*   **Proposed Changes**: `mac` → `peerID`. Add `state` (see item 11).
    `signalLevel` is unchanged.

#### 17. `LanLink/App/LanLinkApp.swift` (Modify)
*   **Type / Scope**: SwiftUI app.
*   **Proposed Changes**:
    *   Create the container with
        `ModelContainer(for: SchemaV2.self, migrationPlan: LanLinkMigrationPlan.self)`.
    *   On failure, show `RecoveryView(kind: .store)` instead of
        `fatalError`.
    *   `Identity.load` failure shows `RecoveryView(kind: .identity)`.
    *   The menu bar shows the safety-code owner line ("You: 🦊🌵🛸🎲")
        instead of the MAC.
    *   Why: Goals G3, G6.

#### 18. `LanLink/Views/RecoveryView.swift` (Create)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   Store failure: buttons Quit, Reveal data folder, and Start fresh.
        Start fresh moves the store to `LanLink/backup-<date>/` first.
    *   Identity failure: buttons Retry and Create a new identity. The
        second asks for confirmation and warns that contacts will see a
        new ID.

#### 19. `LanLink/ViewModels/LanLinkViewModel.swift` (Modify)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   Becomes a thin layer over `ConversationService`.
    *   `selectedMAC` → `selectedConversationID: UUID?`.
    *   Keeps the UI-only state: unread counts, typing, nudge, errors,
        drafts.
    *   Receive and send logic moves to `ConversationService` (Phase 2–3).
    *   In Phase 0 it holds only the peer ID renames and the
        `NetworkEvent` loop.

#### 20. `LanLink/Views/ContentView.swift`, `ChatView.swift`, `SidebarView.swift`, `AddDeviceView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   Replace MAC with peer ID or conversation ID everywhere (27 sites
        found by `grep`).
    *   `ChatView(conversationID:)` queries `Message.conversationID`.
    *   The sidebar footer shows your safety code, not the MAC.
    *   `AddDeviceView` becomes "Connect by IP": a host field only. After
        the handshake, it opens `VerifyView`.
    *   The in-memory `trustWarnings` set is replaced by `Contact.trust`.
        A `keyChanged` contact shows a persistent banner in its chats with
        "Compare codes" (opens item 21).

#### 21. `LanLink/Views/VerifyView.swift` (Create)
*   **Type / Scope**: SwiftUI sheet.
*   **Proposed Changes**:
    *   Shows the 4-emoji code large, both peer IDs in monospace, and
        "Mark as verified" (sets `trust = .verified`).
    *   For a `keyChanged` contact it shows the code for the new key, and
        two buttons:
        *   **Accept new key**: pin `pendingPublicKey`, set
          `trust = .unverified`, move `blocked` outbox rows back to
          `waiting`, and, if the user is admin of any group with this
          member, queue a new roster.
        *   **Keep old key**: clear `pendingPublicKey`; sessions with the
          new key keep being refused.
    *   Why: Technical Plan §2, §7, CUJ 3.

#### 22. `LanLinkTests/` (Create)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**:

    | Test file | What it covers |
    | :--- | :--- |
    | `IdentityTests` | Fingerprint vectors. Device ID hashing vector and the fallback path. `.notFound` creates a key; `.error` throws. |
    | `KeyChangeTests` | A known device ID with a new key gives `keyMismatch`. Payloads are dropped and outbox rows are `blocked` until accept. Accept pins the key and releases rows. The flag survives a relaunch. |
    | `SafetyCodeTests` | The alphabet has 256 unique entries. The code is the same in both directions. Vectors. |
    | `HandshakeV2Tests` | Both sides derive the same keys. Two sessions give different keys. Changing any hello byte gives different keys. A forged `peerID` fails validation. A responder with the wrong static key fails `ready`. A replayed old `hello` plus old sealed frames is rejected. |
    | `SealerTests` | Round trip. Reordered, repeated or skipped frames fail. The counter limit throws. |
    | `WireProtocolTests` | Golden JSON fixtures in `Fixtures/wire-v2/*.json` decode. Unknown `PacketType` and `PayloadKind` decode as `.unknown`. Frame size limit. |
    | `MigrationTests` | Opens `Fixtures/store-v1/LanLink.store`, built by a script from today's schema with 3 contacts (one without a pinned key) and 20 messages, and checks the v2 mapping. |
    | `LoopbackTests` | Two `SessionManager` instances on port 0, `advertise: false`, with `InMemoryKeyStore`. Dial, handshake, message, and close; simultaneous dial keeps one session. |

### Phase 1: Ship 1:1 to friends

#### 23. `scripts/make_icon.swift` (Create) and `LanLink/Resources/Assets.xcassets/AppIcon.appiconset/*` (Create)
*   **Type / Scope**: Script + asset catalog.
*   **Proposed Changes**:
    *   The script draws three concentric radar rings and a dot on a dark
        gradient with Core Graphics.
    *   It writes the 10 macOS icon sizes (16–1024, @1x and @2x) and
        `Contents.json`.
    *   Run once by hand; the PNGs are committed.
    *   `project.yml` adds `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.

#### 24. `project.yml` (Modify)
*   **Proposed Changes**:
    *   `packages: Sparkle: { url: https://github.com/sparkle-project/Sparkle, from: "2.6.0" }`
        and a dependency on product `Sparkle` in the app target.
    *   `CURRENT_PROJECT_VERSION` is overridden by CI with
        `CURRENT_PROJECT_VERSION=$GITHUB_RUN_NUMBER`.
    *   `CODE_SIGN_STYLE: Manual` and `CODE_SIGN_IDENTITY: "LanLink Self-Signed"`
        for Release; Debug keeps local automatic signing.

#### 25. `LanLink/Resources/Info.plist` and `LanLink/Resources/LanLink.entitlements` (Modify)
*   **Proposed Changes**:
    *   Info.plist:
        *   `SUFeedURL` =
            `https://github.com/Nabhyaraj-Sonagara/LanLink/releases/latest/download/appcast.xml`;
        *   `SUPublicEDKey` = the public key printed by Sparkle's
            `generate_keys`;
        *   `SUEnableInstallerLauncherService = YES`;
        *   `SUEnableAutomaticChecks = YES`, `SUScheduledCheckInterval = 86400`.
    *   Entitlements: add
        `com.apple.security.temporary-exception.mach-lookup.global-name`
        with `$(PRODUCT_BUNDLE_IDENTIFIER)-spks` and
        `$(PRODUCT_BUNDLE_IDENTIFIER)-spki`.
    *   Why: Sparkle's documented sandbox setup.

#### 26. `LanLink/App/Updater.swift` (Create) and `LanLink/App/LoginItem.swift` (Create)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `Updater` wraps `SPUStandardUpdaterController` and provides a
        "Check for Updates…" command in the app menu.
    *   `LoginItem`:
        *   `isEnabled` reads `SMAppService.mainApp.status`;
        *   `setEnabled(_:)` calls `register()` / `unregister()` and shows
            the system's error text on failure;
        *   `.requiresApproval` shows a button that opens System Settings →
            Login Items.

#### 27. `LanLink/App/LanLinkApp.swift` and `LanLink/Views/SettingsView.swift` (Modify)
*   **Proposed Changes**:
    *   App: `CommandGroup(replacing: .appInfo)` opens the standard About
        panel, with credits holding the peer ID and "End-to-end encrypted,
        local network only". Also adds the Updater command.
    *   Settings: a new "General" tab with:
        *   Launch at login (off by default);
        *   Automatically check for updates (Sparkle's
          `automaticallyChecksForUpdates`);
        *   version and build.

#### 28. Spike: self-signed signing, Keychain and Sparkle (Task, no file)
*   **Proposed Changes**: Before items 29–31, on macOS 14, 15 and 26:
    1.  Build v2.0.0 and v2.0.1, both signed with the self-signed
        certificate.
    2.  Install v2.0.0 from a quarantined DMG and approve "Open Anyway".
    3.  Update to v2.0.1 through Sparkle.
    4.  Record whether the update installs, whether "Open Anyway" comes
        back, and whether the peer ID is unchanged.
    5.  Log whether the sandboxed app can read `IOPlatformUUID` (Open
        Question Q4).

    If the peer ID changes, set `LANLINK_FILE_KEYSTORE=1` (item 3). If
    Sparkle refuses the update, stop and return to the design. Results go
    into the design's Open Questions Q1 and Q2.

#### 29. `.github/workflows/ci.yml` (Create)
*   **Type / Scope**: GitHub Actions.
*   **Proposed Changes**:
    *   On pull request and push: `runs-on: macos-15`.
    *   Steps: `brew install xcodegen`, `xcodegen generate`, then
        `xcodebuild test -scheme LanLink -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`.

#### 30. `.github/workflows/release.yml` and `scripts/ExportOptions.plist` (Create)
*   **Type / Scope**: GitHub Actions.
*   **Proposed Changes**: On a `v*` tag push, `runs-on: macos-15`:
    1.  `brew install xcodegen create-dmg`, then `xcodegen generate`.
    2.  Decode secret `SIGNING_CERT_P12` (base64) with
        `SIGNING_CERT_PASSWORD` into a temporary keychain.
    3.  `xcodebuild archive` with `CURRENT_PROJECT_VERSION=$GITHUB_RUN_NUMBER`.
    4.  `xcodebuild -exportArchive` with `ExportOptions.plist`
        (method `mac-application`, manual signing, the self-signed
        identity).
    5.  `codesign --verify --deep --strict`.
    6.  `create-dmg` → `LanLink-<version>.dmg`.
    7.  Download Sparkle's release tools at the same version as the SPM
        package, then run `generate_appcast` with the `SPARKLE_ED_PRIVATE_KEY`
        secret, using the release download URL prefix.
    8.  `gh release create` with the DMG and `appcast.xml`.
    9.  Delete the temporary keychain in an `always()` step.

#### 31. `docs/RELEASING.md` (Create)
*   **Type / Scope**: Docs.
*   **Proposed Changes**:
    *   Creating the self-signed code-signing certificate in Keychain
        Access (Certificate Assistant → Code Signing) and exporting the
        .p12.
    *   Running Sparkle `generate_keys`. The private key is kept in a
        password manager as the offline backup, and the GitHub secret is
        created from it.
    *   The list of secrets.
    *   How to tag a release.
    *   What happens if a key is lost or leaked: a lost EdDSA key means
        every friend reinstalls by hand; a leaked one means rotating it
        and asking friends to reinstall.

#### 32. `README.md` (Modify)
*   **Proposed Changes**:
    *   New "Install" section first: download the DMG, drag the app to
        Applications, then "Open Anyway" with 3 screenshots in
        `docs/images/`.
    *   The Build section moves below it.
    *   MAC wording becomes peer ID / safety code.
    *   The security model section is updated for handshake v2.

#### 33. `docs/images/open-anyway-1.png` … `-3.png` (Create)
*   **Proposed Changes**: Screenshots taken by the author on macOS 15
    during the spike.

#### 34. Requests gate: `LanLink/Views/RequestsView.swift` (Create) and `SidebarView.swift` (Modify)
*   **Proposed Changes**:
    *   A collapsed "Requests (n)" row at the bottom of the sidebar opens a
        list with Accept and Decline.
    *   Receive logic (in the view model for Phase 1, moved to
        `ConversationService` in Phase 3):
        *   a sender with no contact → `Contact(isRequest: true)`, no
          sound, no badge;
        *   `fileStart` from a request or non-contact → not accepted, and
          the assembler is never started.
    *   Why: Technical Plan §8.

### Phase 2: Reliability

#### 35. `LanLink/Networking/MessageRouter.swift` (Create)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `enqueue(messageID:, recipients:, payload:)` writes `OutboxItem`
        rows on the main actor.
    *   `trySend(row)`, in order:
        1.  If the needed capability is missing → `needsUpdate`.
        2.  If the contact is `keyChanged` → the row becomes `blocked`.
        3.  If `SessionManager.send` succeeds → `sent`.
    *   On `sessionOpened(peer)`: send that peer's `waiting`, `sent` and
        `needsUpdate` rows in `createdAt` order, re-checking capabilities.
    *   On `ack`: mark the row `acked` and recompute `Message.status`.
    *   An hourly timer and a check at launch mark rows older than 7 days
        `expired`.
    *   File rows use `FileStreamer`, one recipient at a time per file.
    *   Received `message`: save it, then send `ack` (only if the peer has
        the `ack` capability).
    *   Why: Technical Plan §6, Goal G7.

#### 36. `LanLink/Views/MessageBubbleView.swift` (Modify)
*   **Proposed Changes**:
    *   One glyph for status: clock = queued, single check = sent,
        filled check = delivered, exclamation = failed.
    *   Group tooltip: "Delivered to 3 of 4".
    *   No other marks.

#### 37. `LanLinkTests/OutboxTests.swift` (Create)
*   **Proposed Changes**: A fake `SessionManager` protocol double. Tests:
    *   queued while offline, sent and acked on reconnect;
    *   duplicate delivery is ignored and acked again;
    *   `sent` with no ack is resent on the next session;
    *   7-day expiry;
    *   `needsUpdate` when the peer lacks the capability.

### Phase 3: Groups

#### 38. `LanLink/Services/ConversationService.swift` (Create)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   `createGroup(title:, members:)` (at most 7 others, contacts only).
    *   `addMember`, `removeMember` (admin only; bumps `epoch`; queues a
        roster to all current members plus the removed one).
    *   `send(text:, whisper:, in:)` and `sendFile(url:, in:)`. The 25 MB
        limit applies to groups.
    *   `handle(payload:, from:)` sends each kind to the right handler,
        applying the Requests rule and roster membership.
    *   Lamport: the next value is `conversation.lamport + 1` on send; on
        receive the conversation's value becomes `max(own, received)`.
    *   Late-arrival label: set if the message's lamport is below the
        highest lamport already shown when it arrives.
    *   All receive and send logic from `LanLinkViewModel` moves here.

#### 39. `LanLink/Services/RosterReducer.swift` (Create)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**:
    *   `func apply(_ roster: RosterPayload, from sender: String, current: Conversation?, localID: String, senderIsContact: Bool) -> RosterDecision`,
        which returns one of:
        *   `.reject(reason)`, when the sender isn't a contact, isn't the
          admin, the epoch isn't higher, or there are more than 8 members;
        *   `.create`;
        *   `.update(added:, removed:)`;
        *   `.removedSelf`.
    *   `ConversationService` applies the decision and creates
        `introducedBy` contacts. A roster key that differs from a key the
        user pinned marks that contact `keyChanged`; it never overwrites the
        pin.

#### 40. `LanLink/Services/Ordering.swift` (Create)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**: `static func sorted(_ messages:) -> [Message]` by
    `(lamport, senderID, id)`, plus the late-arrival rule.

#### 41. Views: `LanLink/Views/ConversationComposerView.swift`, `LanLink/Views/GroupInfoView.swift` (Create); `SidebarView.swift`, `ChatView.swift`, `MessageBubbleView.swift` (Modify)
*   **Proposed Changes**:
    *   Composer sheet: title, contact picker (8 max), and "Room" options
        (duration) used in Phase 5.
    *   Group info: members with safety-code status, "needs update" or
        "waiting for new key" badges, admin-only Remove with the "they
        keep what they already received" dialog, and Leave.
    *   The sidebar lists conversations sorted by `lastActivityAt`.
    *   Group bubbles show the sender's name above each run of messages.
    *   The chat shows system lines: "Ana added Ben (key vouched for by
        Ana)" and "You were removed".

#### 42. `LanLinkTests/RosterReducerTests.swift`, `OrderingTests.swift`, `GroupLoopbackTests.swift` (Create)
*   **Proposed Changes**:
    *   Every reject reason.
    *   Removed member receives nothing after the epoch bump.
    *   Same order on 3 instances after random delivery delays.
    *   Late-arrival label.
    *   Three `SessionManager` instances on loopback: create, message,
        remove.

### Phase 4: Command palette

#### 43. `LanLink/Commands/CommandRegistry.swift` (Create)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   `struct Command { id, title, keywords, slash: String?, isAvailable: (Context) -> Bool, run: (Context, String) -> Void }`.
    *   Registers `/nudge [@all]`, `/whisper <text>`, `/send`, `/group`,
        `/room [duration]`, `/verify`, `/radar`, `/requests`, `/settings`.
    *   `func match(_ query:) -> [Command]` is a case-insensitive
        subsequence match, ranked by the earliest match start and then by
        title length.
    *   Durations accept `15m`, `1h` and `90m`, between 5 minutes and
        12 hours.

#### 44. `LanLink/Views/CommandPaletteView.swift`, `LanLink/Views/SlashSuggestionsView.swift` (Create); `ContentView.swift`, `ChatView.swift`, `LanLinkApp.swift`, `LanLink/Theme/Theme.swift` (Modify)
*   **Proposed Changes**:
    *   The palette is an overlay on `ContentView`, opened by a
        `CommandGroup` menu item "Command Palette" (⌘K).
    *   It lists conversations and commands together.
    *   Arrow keys move the selection, Enter runs it, and Esc closes the
        palette.
    *   `ChatView` shows `SlashSuggestionsView` above the input when the
        draft starts with `/`. Enter runs the command with the rest of the
        line as its argument.
    *   The whisper toggle and nudge button stay as they are. The palette
        adds no toolbar items.
    *   `Theme.swift` adds `Font.lanlinkMono`
        (`.system(.body, design: .monospaced)`).

#### 45. `LanLinkTests/CommandRegistryTests.swift` (Create)
*   **Proposed Changes**: Match ranking, duration parsing, and availability
    rules.

### Phase 5: Rooms

#### 46. `LanLink/Services/RoomStore.swift` (Create) and `LanLink/Views/RoomChatView.swift` (Create)
*   **Type / Scope**: Swift + SwiftUI.
*   **Proposed Changes**:
    *   `@Observable final class RoomStore` holds `rooms: [UUID: Room]`.
        `Room` has an ID, a creator, members, `endsAt` and
        `messages: [RoomMessage]`. Nothing is `@Model` and nothing is
        written to disk.
    *   `ConversationService` sends `roster` payloads with `isRoom = true`
        directly through `SessionManager.send`, skipping the outbox.
    *   Ending a room:
        *   the creator runs `/room end` or quits (`roomEnd` is sent from
          `applicationWillTerminate`);
        *   `endsAt` passes (1 s timer);
        *   the creator's `sessionClosed` lasts 30 s.
    *   The room view is text only, with a countdown ring (`Gauge`) and
        the honest label. File drop and whisper are turned off.
    *   Room messages never post sounds or badges outside the room view.
    *   Why: Technical Plan §9.

#### 47. `LanLinkTests/RoomTests.swift` (Create)
*   **Proposed Changes**:
    *   A room ends in each of the 3 ways.
    *   After the room ends, `RoomStore` is empty, and the SwiftData store
        has no row with the room's ID.
    *   Room payloads never create `OutboxItem` rows.

### Phase 6: Radar

#### 48. `LanLink/Views/RadarView.swift` (Create) and `SidebarView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   `Canvas` draws 3 rings.
    *   Each peer's dot sits on the ring for its `PeerPresence.state`, at
        an angle of `(first 2 bytes of deviceID as UInt16) / 65536 × 360°`.
        The label is the alias.
    *   The dot pulses for 0.6 s on a received payload.
    *   Contacts' dots accept file drops (`.dropDestination(for: URL.self)`)
        and send through `ConversationService`.
    *   A segmented "List / Radar" control at the top of the sidebar, plus
        `/radar`.
    *   `prefers reduced motion` turns the pulse off.
    *   Why: Technical Plan §11.

### Final documents

#### 49. `docs/designs/lanlink-v2.md` (Create)
*   **Proposed Changes**: The finished copy of this design, saved by EGM
    draft Step 6.

#### 50. `concepts_brief.md` (No change)
*   Kept as the brainstorm record that this design was drafted from.

### Verification Plan

*   **Compilation/Build**: `xcodegen generate && xcodebuild build -scheme LanLink -destination 'platform=macOS'`
    on GitHub Actions `macos-15`. This repository's cloud container is
    Linux and cannot build the app.
*   **Unit Tests**:
    *   `xcodebuild test -scheme LanLink -destination 'platform=macOS'`;
    *   runs on every PR (item 29);
    *   covers items 22, 37, 42, 45 and 47.
*   **Static Analysis & Linting**: Build with
    `SWIFT_STRICT_CONCURRENCY=complete` and warnings treated as errors for
    the `Security/` and `Networking/` folders.
*   **Test Coverage Requirement**: 90%+ line coverage for `HandshakeV2`,
    `Sealer`, `RosterReducer`, `Ordering`, `MessageRouter` and
    `SafetyCode`, from the Xcode coverage report in CI. UI files have no
    coverage target.
*   **E2E/Integration**:
    *   Loopback tests (items 22, 42) run in CI.
    *   Manual checks on 2–3 real Macs, one per phase, following CUJs 1–7.
    *   The Phase 1 spike (item 28) must pass before the first release.

--------------------------------------------------------------------------------

*Drafted with EGM*
