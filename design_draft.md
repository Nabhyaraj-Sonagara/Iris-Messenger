# LanLink v2: Shippable Mac App, Groups and Its Own Identity

*   **Author:** Nabhyaraj-Sonagara
*   **Status:** Proposed
*   **Date:** 2026-11-28
*   **Brief:** [concepts_brief.md](../../concepts_brief.md) (brainstorm
    record this design was drafted from)

--------------------------------------------------------------------------------

## Overview

LanLink is a macOS 14+ SwiftUI app for end-to-end encrypted chat between Macs
on the same local network. It finds peers with Bonjour, talks to them directly
over TCP port 42424, and encrypts every payload after the handshake with
Curve25519 key agreement and AES-256-GCM. No server is involved. Today it
supports one-to-one text, files up to 100 MB, nudges (an attention ping that
bounces the peer's menu bar and Dock icon), whisper messages (shown blurred
until the reader hovers over them), typing indicators, unread badges, a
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
no app icon, no release build, no update mechanism, no tests and no CI.

**Five issues in the current code would cause data loss, security holes or
crashes once other people run it:**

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
*   **No protocol version.** Packets carry no version number. An older build
    that receives an unknown outer packet type drops the connection
    (`LanLink/Networking/PeerConnection.swift:219-221`). A new payload kind
    sent to an older build is ignored without error, while the sender still
    shows "sent". With auto-update, friends will run mixed versions for days
    after each release.
*   **Crash on schema change.** The SwiftData store has no schema version and
    calls `fatalError` if it cannot open
    (`LanLink/App/LanLinkApp.swift:12-15`). Any schema change that SwiftData
    cannot migrate automatically makes the app crash on launch, with no way
    for the user to recover.
*   **Silent key replacement.** If the app cannot read its identity key from
    the Keychain, it generates a new one without telling anyone
    (`LanLink/Security/CryptoManager.swift:52-65`). If an update loses
    Keychain access (Open Question Q1), every peer then sees the red "key
    changed" warning.

**Messages to an offline peer are lost.** The outbox lives in memory and gives
up after 10 seconds (`LanLink/Networking/NetworkManager.swift:31, 574-597`).
A group message would therefore reach only the members who are online within
10 seconds of it being sent.

**Strangers can push content to anyone.** The first message or file from any
Mac that completes a handshake creates a contact for it
(`LanLink/ViewModels/LanLinkViewModel.swift`, `upsertContact`), and that Mac
can send files of up to 100 MB to disk. A radar showing every Mac on a café
network would make this worse.

**The app risks becoming another cluttered messenger.** The author wants
LanLink to feel "fresh, fun, techy" and deliberately unlike WhatsApp. The
counter-risk is that every new feature adds a button, a menu or a screen, and
"techy" becomes "hard to use". The design needs a rule that limits where new
features appear (G10).

## Goals

*   **G1. A friend can install LanLink with no developer tools.** They download
    a DMG from GitHub Releases, drag the app to Applications, approve it once in
    System Settings → Privacy & Security → Open Anyway, and it runs. Success:
    a person who has never used Xcode installs it on macOS 14, 15 and 26 by
    following the README.
*   **G2. Updates arrive on their own.** Once installed, LanLink checks for new
    versions, downloads them and installs them after the user confirms.
    Success: v2.0.1 published on GitHub reaches an installed v2.0.0 without the
    friend downloading anything by hand.
*   **G3. A device keeps the same identity across updates and network
    changes.** Success: after an update, after moving from Wi-Fi to Ethernet,
    and after Wi-Fi private-address rotation, the Mac's peer ID and device ID
    are unchanged and no peer sees a key-change warning.
*   **G4. Recorded traffic cannot be replayed.** Success: a test that replays a
    captured `hello` and sealed frames into a new session is rejected, and two
    sessions between the same pair of Macs use different keys.
*   **G5. Old and new builds coexist.** Success: a v2.x build talking to a
    v2.y build never drops the connection over an unknown packet or payload,
    and never shows "delivered" for a message the peer could not understand.
*   **G6. Updates never crash on launch because of stored data.** Success: a
    migration test opens a store from the previous shipped v2 schema and reads
    every contact and message. If opening still fails, the app shows a
    recovery screen instead of crashing.
*   **G7. Messages to an offline peer are delivered when it returns.** Success:
    a message sent while the peer is asleep is delivered within 30 seconds of
    the peer becoming reachable again, up to 7 days later, and shows a
    "delivered" mark only after the peer confirms receipt.
*   **G8. Small groups work without a server.** Up to 8 Macs (the creator and
    7 others) share a conversation. Members can be added and removed by the
    creator. Members who have received the same messages show them in the
    same order. Success: once a sender holds or learns of a newer roster, it
    sends nothing more to a removed member (§7).
*   **G9. Short-lived rooms.** A user can start a room that lasts a set time or
    until its creator leaves. LanLink writes no room content to disk itself
    (no database, files or notifications); macOS swap and sleep images are
    outside its control.
*   **G10. New features add no visual clutter.** Success: there are no new
    toolbar buttons; there is one new navigation control (the List/Radar
    switch at the top of the sidebar); the only other new visible elements
    are status indicators (the Requests row, key-change banners, the room
    countdown) and Settings or app-menu items; and every new action can be
    run from ⌘K.
*   **G11. A radar view that does not mislead.** An alternate sidebar view shows
    nearby Macs by connection state (connected, visible, recently seen). It
    makes no claim about physical distance.
*   **G12. Strangers cannot push content.** Messages from a Mac that is not a
    contact land in a muted "Requests" list and do nothing else until
    accepted. Success: requests are capped at 20 senders and 50 text messages
    of at most 4 KB per sender, oldest dropped first; files, group invites and
    room invites from non-contacts are refused.

## Non-Goals

*   **Mac App Store distribution or Apple notarization.** Both need a paid
    Apple Developer account, which the author has ruled out. Consequence:
    friends must click "Open Anyway" once, and Gatekeeper warns that the app
    is not verified (exact wording captured during the Phase 1 spike).
*   **iOS, iPadOS, Linux or Windows versions.** The app uses SwiftUI, AppKit,
    SwiftData and the macOS Keychain throughout.
*   **Read receipts, reactions, replies, editing or deleting sent messages.**
    Each would add per-message controls, which conflicts with G10. The only
    delivery signal is a single "delivered" mark.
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
*   **Compatibility with v1.0 builds or data.** v2 builds cannot talk to v1
    builds, and the v1 store is not migrated. On first launch, a v1 store is
    moved to a backup folder and v2 starts empty. This assumes nobody but the
    author runs LanLink yet.

## Open Questions

*   **Q1. Does a self-signed certificate keep Keychain access across builds?**
    *   *Impact:* if not, every update gives each friend a new key (G3 fails).
    *   *Fallback:* store the identity key in a file in the app's sandbox
        container. macOS 14+ app-container protection limits which other apps
        can read it, but it is weaker than the Keychain.
    *   *Resolved by:* the Phase 1 spike on macOS 14, 15 and 26.
*   **Q2. Does Sparkle 2 install updates for a sandboxed app that is not signed
    with a Developer ID?**
    *   *Impact:* if not, G2 fails and friends update by hand.
    *   *Fallback:* none in this design; the work returns to design review.
    *   *Resolved by:* the Phase 1 spike (Sparkle checks its own EdDSA
        signature, but its installer services also check the app's code
        signature).
*   **Q3. Can a sandboxed app read the Mac's hardware UUID?**
    *   *Impact:* the device ID (§2) comes from IOKit's `IOPlatformUUID`.
    *   *Fallback:* a random UUID saved in the app's preferences
        (Alternative N).
    *   *Resolved by:* the Phase 1 spike.

Where the Sparkle signing key is kept was an open question; it is now
answered in Risks & Mitigations.

## Critical User Journeys (CUJs)

### CUJ 1: A friend installs LanLink for the first time

*   **Given**: A friend has a Mac on macOS 14 or later, on the same Wi-Fi as the
    author, and has never used Xcode.
*   **When**: They download the DMG from the GitHub release link, drag LanLink
    to Applications, open it, follow the README steps for "Open Anyway", and
    allow Local Network access.
*   **Then**: LanLink opens, shows "your ID" (the first 8 characters of their
    peer ID), and lists the author's Mac under Nearby within 10 seconds.

### CUJ 2: An update arrives

*   **Given**: The friend runs v2.0.0 and the author publishes v2.0.1.
*   **When**: LanLink checks for updates (at launch, then daily) and the friend
    confirms the prompt.
*   **Then**: The app restarts on v2.0.1, keeps all contacts and history, and
    shows the same ID. No peer sees a key-change warning.

### CUJ 3: Two friends verify each other

*   **Given**: Two Macs are contacts and connected.
*   **When**: Both users run `/verify`. LanLink runs a short commit-then-reveal
    exchange (§2) and both screens show four emoji.
*   **Then**: If the emoji match, each marks the other as verified. If either
    key later changes, the new key appears as a pending item, and nothing is
    sent to it until the user accepts it after a new `/verify`.

### CUJ 4: A message waits for a sleeping Mac

*   **Given**: A contact's Mac is asleep.
*   **When**: The user sends three messages, and the contact's Mac wakes two
    hours later.
*   **Then**: All three messages arrive in order within 30 seconds of the Mac
    becoming reachable. The sender sees each change from "queued" to
    "delivered".

### CUJ 5: A group of four

*   **Given**: Four friends are contacts of the user.
*   **When**: The user runs `/group`, names it, and adds the three friends. One
    friend's Mac is offline. The user later removes another member.
*   **Then**: Online members get the invite and can chat at once. The offline
    friend receives the invite and the queued messages when they return. The
    removed member gets nothing from any member who has the new roster, and
    the UI notes that they keep what they already received.

### CUJ 6: A room for a meeting

*   **Given**: Three people on the same Wi-Fi are contacts of the room's
    creator.
*   **When**: The creator runs `/room 30m` and invites the other two.
*   **Then**: A countdown ring shows the time left. When the 30 minutes pass,
    the creator runs `/room end`, or the creator has been unreachable for
    30 seconds, the room ends on every Mac and its messages are removed from
    memory. LanLink wrote no room content to disk itself.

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

After the change, each part owns one area, and the network side reports to
the app through a single stream of events.

```text
AFTER
  Views ──> LanLinkViewModel ──> ConversationService ──> SwiftData (persistent)
     │                                   │          └──> RoomStore (memory only)
     │                                   ▼
     │                             MessageRouter ──> Outbox (SwiftData)
     │                                   │   ▲
     │                       send(...)   ▼   │ NetworkEvent stream
     │                             SessionManager ──> PeerConnection ──> TCP
     │                                   │                  │
     └── CommandRegistry (⌘K)      Bonjour + heartbeat   HandshakeV2 + Sealer
                                         │
                                   KeyStore (Keychain or file)
```

| Component | Area it owns | Runs on |
| :--- | :--- | :--- |
| `KeyStore` | Loads and saves the long-term private key. Keychain by default; a file in the sandbox container only if the Phase 1 spike shows the Keychain loses the key across self-signed updates. | any |
| `Identity` | This device's peer ID, device ID and display name. Replaces `LocalIdentity` and `MACAddress`. | any |
| `HandshakeV2` | Builds and checks `hello` / `helloAck` / `ready`, and derives the session keys (§3). Pure functions, so it can be tested on its own. | network queue |
| `Sealer` | Encrypts and decrypts payloads for one session, using a counter instead of random nonces. | network queue |
| `PeerConnection` | One TCP connection: framing, handshake, sealed payloads. | network queue |
| `SessionManager` | Transport: Bonjour advertising and browsing, dialing, the set of live sessions, heartbeat, presence, and file streaming and assembly (off the main thread, with today's per-chunk write pacing). Knows nothing about contacts, pins or the outbox; for each incoming `fileStart` it asks `MessageRouter` once whether to accept it (§6). | network queue |
| `MessageRouter` | Delivery policy: checks the session's key against the contact's pinned key (quarantine), drops duplicates, decides whether a payload goes now, waits in the outbox, or is blocked; sends and handles acks; approves or refuses incoming files. Created in Phase 0 with an in-memory retry; the durable outbox is added in Phase 2. | main actor |
| `Outbox` | SwiftData table of payloads waiting for a specific recipient. Survives quitting and restarting the app. | main actor |
| `ConversationService` | Direct chats, groups and rooms. Applies roster changes, Lamport ordering and the Requests rule. Writes persistent conversations to SwiftData and rooms to `RoomStore`. | main actor |
| `RoomStore` | Room conversations and messages, held only in memory. | main actor |
| `CommandRegistry` | The list of commands shown in ⌘K and matched by slash commands. | main actor |

`SessionManager` never touches SwiftData or contact data. All pin and outbox
decisions are made in one place, `MessageRouter`, on the main actor, which
matches today's rule that UI and database work happens on the main thread and
socket work on a background queue.

`NetworkEvent` is a single enum delivered to `MessageRouter` through an
`AsyncStream` on the main actor, replacing the nine closures:

*   `presence([PeerPresence])`
*   `sessionOpened(peerID, deviceID, name, publicKey, caps, address,
    transcript)`
*   `sessionClosed(peerID)`
*   `payload(peerID, SecurePayload)`
*   `fileProgress(id, fraction)`, `fileComplete(peerID, id, url)`,
    `fileFailed(id)`

`MessageRouter` passes UI-relevant results (new messages, acks, presence,
pending keys) on to `ConversationService` and the view model.

### 2. Identity

Each device has two IDs with different jobs:

*   The **peer ID** is the first 16 bytes of SHA-256 of the device's long-term
    Curve25519 public key, written as 32 lowercase hex characters. It names a
    key. The handshake proves the sender owns it. Sessions and the safety
    code use it. "Your ID" in the UI is its first 8 characters.
*   The **device ID** names a Mac. It is SHA-256 of the string
    `"LanLink-device|" + IOPlatformUUID`, first 16 bytes, as 32 hex
    characters. `IOPlatformUUID` is the hardware UUID macOS reports for the
    Mac, so the device ID stays the same across app updates, Keychain loss
    and reinstalling macOS on the same Mac. Contacts, direct conversations
    and group rosters are keyed by it. It is only a claim: nothing proves a
    peer owns the device ID it sends.

Both IDs stay the same across network changes, interface changes and Wi-Fi
address rotation. The MAC address is no longer read, broadcast or stored.

Chosen by the author: the hashed hardware UUID, over a random UUID saved in
preferences (Alternative N). The cost is privacy:

*   The device ID never changes for a given Mac, so any peer that has
    connected once can recognise that Mac again on any network, even after an
    erase-and-reinstall.
*   The device ID does not reveal the hardware UUID, but anyone who already
    knows a Mac's UUID (for example from an inventory list) can compute it.
*   To limit who sees it, the device ID travels only inside the sealed
    `ready` message (§3), never in plaintext and never in the Bonjour
    broadcast. The display name is the exception, chosen by the author: it
    is in the Bonjour broadcast (TXT `name` and the service name), as today
    and as AirDrop does, so the Nearby list can label Macs before
    connecting. It is listed in Risks.
*   The peer ID *is* in the Bonjour broadcast, so it is a stable identifier
    visible to everyone on the network. This is listed in Risks.

Rules that follow from this:

*   **A peer cannot claim a peer ID it does not own.** A received `hello` is
    rejected unless its `peerID` equals the fingerprint of the public key in
    the same packet. The handshake (§3) then proves the sender holds the
    matching private key.
*   **Each contact pins one key, and only the user creates a pin.**
    Chosen by the author: a key is pinned only when the user acts, never
    because a stranger sent something. A key is pinned when the user:
    *   starts a chat with a Nearby Mac (LanLink dials it, waits for its
        sealed `ready`, and pins the key from that session);
    *   accepts a Request (the request's provisional key becomes the pin);
    *   finishes Connect by IP (the key from that session is pinned).

    A Request holds a **provisional** key: the key of the session its first
    message came on. It is shown but not trusted. If a request's sender comes
    back with a different key before the user decides, the provisional key is
    replaced and the request shows "This Mac's key changed before you
    accepted"; the user can run `/verify` before accepting. Contacts that
    are not requests always have a pinned key.
*   **A different key for a known device ID is a pending item, not a frozen
    contact.** If a session's `ready` names a known device ID but its key
    differs from the pinned one (for example after the contact reinstalled
    macOS, or an impostor claims that device ID), LanLink cannot tell which.
    `MessageRouter` then:
    *   keeps delivering to and accepting from any session that proves the
        **pinned** key, as normal;
    *   accepts no payloads from the new-key session and sends nothing to it,
        except the `verifyCommit`, `verifyNonce` and `verifyReveal` payloads
        of a `/verify` run, so the user can check the new key;
    *   records the new key as the contact's single pending key and shows a
        banner in that contact's chats: "<name> may have a new key. Run
        /verify to check.";
    *   keeps at most one pending key per contact. A different new key
        replaces it only after 24 hours, or after the pinned key reconnects
        (which clears the pending item).

    The banner and pending key survive relaunch (today the warning is held
    only in memory). Accepting the pending key after `/verify` pins it.
    Keeping the old key records the rejected key, so later sessions with it
    are refused without a new banner.
*   **What a forged device ID can do.** Another Mac can send someone else's
    device ID with its own key. The effect is one banner on that contact, at
    most once per 24 hours. Delivery to the real contact is not paused, and
    the forger receives nothing.
*   **Rosters never override a pin.** A group roster's key for a member only
    pins that member if this Mac has no pin for that device ID yet. If it
    differs from an existing pin, it becomes a pending key as above.
*   **The safety code (`/verify`) is a commit-then-reveal code.** A fixed
    per-pair code over static IDs can be beaten: an attacker in the middle at
    first contact picks both substitute keys and needs only about 2^16 tries
    per side to make the two codes match. So the code is computed afresh over
    the live session:
    1.  The side with the lower peer ID sends `verifyCommit` =
        SHA-256(nonce_A), where nonce_A is 32 random bytes.
    2.  The other side replies with `verifyNonce` = nonce_B (32 random bytes).
    3.  The first side sends `verifyReveal` = nonce_A; the other checks it
        against the commit.
    4.  Both compute SHA-256(sorted peer IDs ‖ session transcript ‖ nonce_A ‖
        nonce_B) and show its first 4 bytes as four emoji from a fixed list
        of 256.

    An attacker must commit before seeing the other nonce, so each attempt
    succeeds with probability 2^-32, and a failed attempt shows mismatched
    emoji to both users. Both Macs must be connected while running
    `/verify`; the code cannot be printed or shared in advance.
*   **Loading the key.** `KeyStore.load()` returns one of three results: key
    found, no key stored (first launch), or a read error. Only "no key stored"
    creates a new key. A read error shows a blocking screen ("LanLink can't
    read its identity key") with Retry and "Create a new identity" buttons,
    instead of quietly replacing the key as today.

### 3. Handshake v2 (three key agreements)

Chosen by the author: the three-key-agreement handshake, over Alternatives D
and E. It follows the shape of the Noise protocol's KK-style patterns (an
ephemeral-ephemeral agreement plus one agreement between each side's
ephemeral key and the other side's long-term key), built with CryptoKit only.
Each side has a long-term key pair (`s`) and makes a new one-time key pair
(`e`) for every connection. The one-time private key is thrown away once the
session keys are derived.

```text
Initiator (I)                                          Responder (R)
  makes e_I                                              makes e_R
  ── hello { proto, caps, peerID_I, s_I.pub, e_I.pub } ────────────────>
                                       checks peerID_I == fingerprint(s_I.pub)
  <──────────── helloAck { proto, caps, peerID_R, s_R.pub, e_R.pub } ──
  checks peerID_R == fingerprint(s_R.pub)

  Both sides compute:
    dh1 = DH(e_I, e_R)      fresh for every session       (stops replay)
    dh2 = DH(s_I, e_R)      needs s_I or e_R's private key (proves I)
    dh3 = DH(e_I, s_R)      needs e_I's private key or s_R (proves R)
    transcript = SHA-256(hello bytes ‖ helloAck bytes)
    keys = HKDF-SHA256(ikm = dh1 ‖ dh2 ‖ dh3,
                       salt = transcript,
                       info = "LanLink-v2 session", 64 bytes)
    I→R key = first 32 bytes, R→I key = last 32 bytes

  ── sealed(ready { transcript, deviceID_I, name_I }) ─────────────────>
  <───────────────── sealed(ready { transcript, deviceID_R, name_R }) ──
  Each side accepts no other payload until it has opened the peer's ready
  and checked its transcript matches.
```

Why each part is there:

*   `dh1` makes every session's keys new, so a recorded session cannot be
    replayed into a new one. Because both one-time keys are deleted after use,
    someone who steals a long-term key later still cannot rebuild `dh1` for
    old sessions (forward secrecy).
*   `dh2` and `dh3` tie the session to both long-term keys. An outsider who
    sends someone else's `hello` without that person's private key cannot
    compute `dh2`, so their `ready` will not open and the connection closes.
*   The transcript hash covers the exact bytes of both handshake packets as
    sent and received (never re-encoded JSON), so changing any field in
    transit (for example removing a capability) gives different keys and the
    `ready` check fails.
*   The `ready` exchange catches a failed handshake straight away, and carries
    the device ID and name encrypted.

**Nonces and replay inside a session.** Each direction keeps a 64-bit counter
starting at 0. The AES-GCM nonce is 4 zero bytes followed by the counter (8
bytes, big-endian), and the counter goes up by one per sealed payload. The
receiver expects exactly the next number; anything else is treated as
tampering and closes the connection, because TCP delivers bytes in order.
Random nonces are no longer used, which removes the nonce-collision risk of
random 96-bit nonces under one key raised in the brainstorm review (see the
brief). If a counter would overflow, the session closes and reconnects.

**Simultaneous dials.** Two Macs often dial each other at the same moment.
Today the dial filter and duplicate tie-break compare MAC strings
(`LanLink/Networking/NetworkManager.swift:345` and `:671`). They will compare
peer IDs instead: the connection started by the lower peer ID is kept, the
other is closed.

**What this does not fix.** The first contact with a stranger is still
trust-on-first-use. `/verify` (§2) is the way to check it.

### 4. Wire format and versioning

The outer frame stays the same: a 4-byte length, then JSON, at most 1 MiB.

*   `WirePacket` gains `proto` (integer, `2` for this design), `caps` (list of
    strings), `staticKey` (`s.pub`, replacing today's `publicKey`) and
    `ephemeralKey` (`e.pub`), all sent only in `hello` / `helloAck`.
    `senderMAC` is replaced by `peerID`. `senderName` is removed: the device
    ID and name travel only in the sealed `ready`.
*   `PacketType` decoding becomes tolerant: an unknown value decodes as
    `.unknown` and the packet is skipped, using the same pattern
    `PayloadKind` already uses.
*   A sealed payload that opens (authenticates) but fails to decode is skipped
    and logged; the session stays open. Every field added by this design is
    optional, so older v2 builds can decode newer payloads.
*   A peer whose `proto` is lower than 2 is refused with no reply. A peer with
    a higher `proto` is accepted; features it offers are used only if they
    appear in both sides' `caps`.
*   Capabilities in this design: `ack`, `groups`, `rooms`, `verify`. A v2.0
    build advertises all four. The capability a payload needs is decided by
    a function of the whole payload, not its kind alone:
    *   `roster` with `isRoom = true`, and `roomEnd`, need `rooms`;
    *   any other `roster`, `epochSync`, `leave`, and any `message`,
        `nudge`, `typing`, `fileStart` or `fileChunk` that carries a group
        `conversationID`, need `groups`;
    *   `ack` needs `ack`; the three `verify*` kinds need `verify`;
    *   everything else needs no capability.

    A payload is never sent to a peer that lacks its capability. Such an
    outbox row waits with state
    `needsUpdate`, and the UI shows "<name> needs to update LanLink". Waiting
    rows are re-checked against the peer's latest caps on every
    `sessionOpened`.
*   Bonjour TXT record: `id` (peer ID), `name`, `proto`. The public key and
    MAC address are removed from the TXT record.

New payload kinds inside the encryption:

| Kind | Capability | Fields | Purpose |
| :--- | :--- | :--- | :--- |
| `ready` | (handshake) | `transcript`, `deviceID`, `name` | Handshake confirmation; carries the encrypted identity (§3). |
| `ack` | `ack` | `id` (the acknowledged message or file) | "I have stored this." Drives the delivered mark. |
| `fileReply` | (none) | `id` (the transfer), `decision`: `accept` \| `refuse` \| `alreadyHave` | The receiver's answer to `fileStart`; the sender streams chunks only after `accept`. |
| `roster` | `groups` or `rooms` | `conversationID`, `epoch`, `title`, `adminID`, `isRoom`, `durationSeconds` (rooms only), `members: [{deviceID, publicKey, name}]` | Group or room membership, sent by its admin. |
| `epochSync` | `groups` | `epochs: [{conversationID, epoch}]` | Sent live (never through the outbox) on `sessionOpened`, before group rows flush (§7). |
| `leave` | `groups` | `conversationID` | A member left; the admin removes them with a new roster. |
| `roomEnd` | `rooms` | `conversationID` | The room's creator closed it. |
| `verifyCommit` / `verifyNonce` / `verifyReveal` | `verify` | `commit` / `nonce` | The `/verify` exchange (§2). |

`message`, `nudge`, `typing`, `fileStart` and `fileChunk` gain two optional
fields: `conversationID` (absent means the direct chat with the sender) and
`lamport` (the ordering number, §7). A whisper in a group is a normal group
message with `isWhisper = true`.

### 5. Stored data (SwiftData schema v2)

`SchemaV2` is the first `VersionedSchema`, with an empty migration plan, so
that every later schema change (V2 → V3 and on) is a planned, tested stage.
There is no v1 migration (see Non-Goals).

```text
Contact                              Conversation
  deviceID      unique, string         id            unique UUID
  peerID        of pinned key          kind          direct | group
  publicKey     pinned key, Data       title         string?
  pendingPublicKey  Data?              adminID       deviceID (groups only)
  pendingSince  Date?                  epoch         int, roster version
  rejectedKeys  [Data]                 lamport       int, highest seen
  alias, deviceName                    memberIDs     [deviceID]
  lastKnownAddress                     removedSelf   bool (we were removed)
  trust         unverified | verified  createdAt, lastActivityAt
  isRequest     bool
  introducedBy  deviceID? (via group)
  capsRaw       last seen caps
  createdAt, lastSeenAt              OutboxItem
                                       id             unique UUID
Message                                messageID      UUID? (→ Message.id)
  id            UUID (not unique;      recipientID    deviceID
                checked in code, §6)   conversationID UUID?
  conversationID                       payloadKind    message | nudge | file |
  senderID      deviceID (incl. own)                  roster | leave
  lamport       int                    payload        Data (encoded
  text, isWhisper, timestamp                          SecurePayload)
  systemEvent   String? (system line)  createdAt, attempts
  arrivedLate   Bool                   state          waiting | needsUpdate |
  status        queued | sent |                       blocked | sent | acked |
                delivered | failed |                  expired | cancelled
                receiving (incoming
                file still arriving) |
                refused (file refused
                by the receiver)
  attachmentName/File/Size
```

*   A direct chat is a `Conversation` of kind `direct` whose ID is a UUID made
    from SHA-256 of the two device IDs, sorted, so it survives a key change.
    Both Macs compute the same ID without talking about it.
*   `senderID` is always a real device ID, including this Mac's own;
    "from me" is derived by comparing it with this Mac's device ID.
*   A message's `status` is worked out from its outbox rows:
    *   `queued` while no row has been sent;
    *   `sent` once at least one row is sent and none is acked;
    *   `delivered` once every non-cancelled row is acked;
    *   `failed` once every remaining row has expired.

    For a group, the bubble shows "delivered to 3 of 4" in a tooltip when
    some rows are acked and others are still waiting or have expired.
*   Rooms are **not** in this schema. They live in `RoomStore` only.
*   **A v1 store** (the unnamed default store from today's
    `ModelContainer(for: Contact.self, Message.self)`) is moved to a backup
    folder at launch without asking, and v2 starts empty in its own named
    store (Non-Goals).
*   **If the v2 store cannot open**, the app shows a recovery screen with
    "Quit", "Reveal data folder" and "Start fresh (keeps a backup copy)". It
    does not call `fatalError`.

### 6. Delivery: outbox and acks

```text
send(message to conversation)
  → ConversationService writes Message (status queued)
  → for each recipient: OutboxItem(state waiting)
  → MessageRouter: is there a live session with this recipient whose key
                   is the pinned key, and which has the needed caps?
       yes → seal and send → state sent
       no  → stay waiting
  ... peer reconnects → sessionOpened → (groups: epochSync, §7)
      → flush that peer's rows in createdAt order
  ← ack(messageID) from the peer → state acked → Message status updated
  rows older than 7 days → state expired
```

*   The receiver sends `ack` only after it has saved the message, so
    "delivered" means "on their disk", not "reached their network card".
*   **Duplicates.** A SwiftData unique attribute overwrites an existing row
    rather than ignoring it, so the receiver checks explicitly before
    inserting. A message whose (conversationID, senderID, id) already exists
    is dropped and acked again; it never overwrites. A message whose `id`
    exists under a different sender or conversation is dropped as invalid.
*   A row in state `sent` that gets no ack is sent again on the next
    reconnect. This covers a connection that drops after sending but before
    the ack. A peer without the `ack` capability is never sent rows that need
    it (§4).
*   **Reconnect cadence.** While a contact has waiting rows, `MessageRouter`
    asks `SessionManager` to dial it every 30 seconds, both while it is
    visible via Bonjour and at its last known address for contacts added by
    IP, so G7's 30-second bound holds for both.
*   **Files** in the outbox point to the sender's own copy in
    `AttachmentStore` (the sender already keeps one). `SessionManager` reads
    them from disk in chunks of `FileTransferConfig.chunkSize` when sent,
    pacing each chunk on the connection's write-complete callback as today,
    instead of holding the file in memory.
*   **Starting a transfer (author's decision: wait for a reply).** The
    sender sends `fileStart` and waits up to 10 seconds for `fileReply`
    before sending any chunk. The receiver's `SessionManager` asks
    `MessageRouter` once whether to accept and replies:
    *   `accept`: the sender streams the chunks;
    *   `refuse` (requests, non-contacts, quarantined sessions, over the size
        limit): the sender stops and marks the file "Refused by <name>";
        the outbox row becomes `cancelled`, so it is never resent;
    *   `alreadyHave`: the sender stops and treats the file as delivered, so
        a resend after a lost ack does not re-transfer the whole file.

    No reply within 10 seconds counts as a failed send attempt (Phase 0–1:
    `failed`; Phase 2+: the row stays `sent` and is retried next session).
    Accepted chunks are appended to a temporary file in the attachments
    folder and the file is moved into place when the last chunk arrives.
*   Group files: at most 25 MB, sent to one recipient at a time. One-to-one
    files keep the 100 MB limit.

### 7. Groups

*   **Creating.** The creator is the admin. They pick contacts (at most 7
    others, 8 members in total) and a title. `ConversationService` creates
    the `Conversation` with `epoch = 1` and queues a `roster` payload to each
    member through the outbox. The roster lists every member's device ID,
    public key and name.
*   **Receiving a roster.** A member accepts it only if all of these hold:
    *   the sender is a contact (not a request);
    *   for an existing group, the session's proven key is the pinned key of
        the conversation's admin, and `adminID` equals the sender's device
        ID; for a new group, the sender becomes the admin;
    *   its epoch is higher than the stored one.

    If the receiver's own **device ID** is not in the list, the group is
    marked `removedSelf` and becomes read-only.
*   **Members who have not met.** When a roster introduces a member the
    receiver does not know, LanLink creates a `Contact` for them with
    `introducedBy = admin` and pins the key from the roster (unless a pin
    already exists, §2). The chat shows "Ana added Ben (key vouched for by
    Ana)". Introduced members can post in that group. Their direct messages
    and files go to Requests until the user accepts them. Trusting the
    admin's word for these keys is an accepted risk (see Risks).
*   **Sending.** One sealed copy per member, over each pairwise session,
    through the outbox. No group key exists.
*   **Accepting a group message.** The receiver drops a message whose sender
    is not in its current roster of that conversation.
*   **Ordering (Lamport clock).** Each conversation keeps a `lamport` number.
    Before sending, the sender sets it to `lamport + 1` and attaches it. On
    receive, the receiver sets its own to `max(own, received)`. Messages are
    shown sorted by `(lamport, senderID, id)`, where `senderID` is always a
    real device ID, so every Mac breaks ties the same way. Members who have
    the same messages show the same order. A message that arrives late (for
    example from a member who was offline) is placed where its number puts
    it, which can be above messages already on screen, and gets a small
    "arrived late" label.
*   **Removing a member, and the epoch check.**
    *   The admin increases the epoch, sends the new roster to everyone,
        including the removed member (so their copy becomes read-only), and
        stops queuing messages to them. Since there is no group key, nothing
        needs rekeying. The removed member keeps what they already received;
        the UI says so in the confirmation dialog.
    *   Applying a roster (on any member's Mac) cancels that Mac's outbox
        rows to members no longer listed.
    *   On `sessionOpened` with a peer that has the `groups` capability,
        before flushing group rows, each side sends `epochSync` listing its
        epoch for every group whose roster (on its own Mac) includes the
        other. Each side waits at most 5 seconds for the other's `epochSync`;
        on timeout it flushes using only its own roster. A group row is sent
        only if the recipient is in the higher-epoch roster known to the
        sender. If the peer reports a higher epoch, the sender pauses that
        one group (other groups and direct chats flush normally) until it
        receives the newer roster over a session with the admin; rosters are
        accepted only from the admin, so a member cannot forward one. A
        higher epoch claimed by a non-admin is unauthenticated, so the pause
        is limited to that group and ends when the admin's roster arrives or
        the admin confirms the current epoch is unchanged.
    *   Peers without the `groups` capability are never sent `epochSync` and
        hold no group rows (they are `needsUpdate`).
    *   So removal takes effect for each sender as soon as it holds or
        learns of the newer epoch.
*   **Key changes.** If a member's key changes (§2), it becomes a pending key.
    Rows to that member stay on the pinned key's sessions; nothing goes to
    the new key until the user accepts it. Each member decides for
    themselves. If the user is a group's admin, accepting also sends a new
    roster with the member's new key, which other members treat as a pending
    key if they already pinned that member themselves.
*   **Peers on old builds.** Members without the `groups` capability get rows
    in state `needsUpdate` instead of being skipped silently.

### 8. Requests (strangers)

*   A message from a peer who is not a contact creates a `Contact` with
    `isRequest = true` and the session's key as its provisional key (§2). The
    message is stored but makes no sound, no notification and no unread
    badge. It appears under a collapsed "Requests" row in the sidebar.
*   Requests are capped at 20 senders and 50 text messages of at most 4 KB per
    sender; past either cap, the oldest are dropped first (G12).
*   `fileStart` and `roster` from a request (or a non-contact) are refused:
    the router drops them and sends nothing back.
*   Accepting a request (`/requests accept`, or the Accept button) pins its
    provisional key and turns it into a normal contact. Declining deletes it and its messages. A declined
    peer can message again; there is no block list in this design.

### 9. Rooms

*   A room is a conversation held in `RoomStore` (memory only) instead of
    SwiftData. It has a creator, a member list (at most 8, all contacts of
    the creator), and an optional duration.
*   `/room 30m` creates one and sends a `roster` with `isRoom = true` and
    `durationSeconds` (a duration, not an end time, so the two Macs' clocks
    need not agree) to the chosen contacts. A bare `/room` has no
    `durationSeconds`: the room lasts until its creator ends it or leaves
    (G9). Rooms do not use the outbox,
    because the outbox is on disk: room payloads are sent only over live
    sessions, so a member who is offline when the room starts does not get
    it. Room messages are not acked.
*   A room roster never creates `Contact` rows. Co-members the receiver does
    not know exist only in `RoomStore`, by name and key, for the life of the
    room. The Requests rule does not apply inside a room. Within the room,
    the roster's key for each co-member acts as a room-scoped pin: room
    payloads to and from that co-member are allowed only over a session
    whose key equals it, and the key is forgotten when the room ends.
*   A chosen contact without the `rooms` capability is shown as "can't join
    (needs update)" and is not sent the roster.
*   Text only. Files and whisper are turned off in rooms.
*   **When a room ends** on each Mac: the creator sends `roomEnd`
    (`/room end`, or quitting), or the duration passes, or the session to the
    creator has been closed for 30 seconds (long enough to ride out brief
    presence drops, short enough to match "ends when the creator leaves").
    The room and its messages are then removed from memory. Quitting the app
    also clears all rooms. A room message for a room the receiver does not
    know is dropped.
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
    mixes conversations (switch to) and commands (run). Matching is a
    subsequence match on title and keywords, ranked by how early the match
    starts. The top result is selected first; arrow keys move the selection;
    Enter runs the selected item; Esc closes.
*   In the chat input, text starting with `/` shows the matching commands
    above the field. `/whisper hello` sends "hello" as a whisper. `@all`
    after a command applies it to every online member of the current group
    (used by `/nudge @all`).
*   Commands in this design:

    | Command | Does |
    | :--- | :--- |
    | `/nudge [@all]` | Nudge the peer, or every online group member. |
    | `/whisper <text>` | Send a whisper. |
    | `/send` | Open the file picker for the current conversation. |
    | `/group` | Create a group. |
    | `/members add\|remove` | Admin: change group members. |
    | `/leave` | Leave a group: it becomes read-only here and a `leave` payload is queued to the admin. |
    | `/room [duration]`, `/room end` | Start or end a room. |
    | `/verify` | Run the commit-then-reveal safety check (§2). |
    | `/key accept\|keep` | Decide a pending key after `/verify`. |
    | `/requests [accept\|decline]` | Show or answer requests. |
    | `/radar` | Switch the sidebar to the radar view. |
    | `/updates` | Check for updates. |
    | `/settings` | Open Settings. |

*   The palette and IDs use a monospaced font. That is the only new visual
    style; the rest of the theme system stays as it is.

### 11. Radar

*   A second mode of the sidebar, switched with `/radar` or the List/Radar
    switch at the top of the sidebar (the one new navigation control G10
    allows).
*   Three rings from the centre: connected (live session), visible (seen via
    Bonjour, no session), recently seen (last 24 hours, kept in memory for
    non-contacts and in `Contact.lastSeenAt` for contacts). Each peer's angle
    is taken from its peer ID, which is known from the Bonjour record even
    before a session, so it stays in the same place between launches. A peer
    pulses briefly when a payload arrives from it. Contacts are labelled by
    alias or device name; non-contacts by their Bonjour name.
*   Distance from the centre means connection state only. Latency is still
    shown as the existing three-bar glyph.
*   Dropping a file on a contact's dot sends it. Requests and non-contacts do
    not accept drops.

### 12. Distribution and updates

```text
git tag v2.0.0 ──> GitHub Actions (macOS runner, protected "release" environment)
   xcodegen generate
   import self-signed certificate (.p12 from secrets) into a temporary keychain
   xcodebuild archive  ──> LanLink.app signed with the self-signed certificate
   create-dmg          ──> LanLink-2.0.0.dmg
   Sparkle generate_appcast (EdDSA private key from secrets) ──> appcast.xml
   upload DMG + appcast.xml to the GitHub release

Installed LanLink ──(at launch, then daily, and on "Check for Updates…")──> appcast.xml
   ──> download DMG ──> Sparkle checks EdDSA signature ──> installs, restarts
```

*   **Signing identity.** One self-signed code-signing certificate, made once
    in Keychain Access with a 20-year validity, and kept as a GitHub secret.
    Every build is signed with it, so the app's signing identity is the same
    across versions. This is what keeps Keychain access to the identity key
    working after updates, if Open Question Q1 is answered yes. A short
    validity would be a problem: renewing the certificate changes the signing
    identity for every installed copy.
*   **Sparkle 2** is added through Swift Package Manager. The feed URL points at
    the latest GitHub release's `appcast.xml`. The sandbox needs Sparkle's
    installer and status XPC services turned on in `Info.plist`, and two
    mach-lookup exceptions in the entitlements file.
*   **Keys.** The `.p12` and the Sparkle EdDSA private key are each backed up
    offline in the author's password manager. The release job runs in a
    GitHub environment that requires the author's approval.
*   **Version numbers.** `Info.plist` reads `MARKETING_VERSION` and
    `CURRENT_PROJECT_VERSION` from the build settings. CI sets the build number
    to 1000 + the GitHub run number, so every release has a higher number than
    the last (which Sparkle needs) even if the workflow is recreated and its
    run count resets, as long as the offset is raised then.
*   **First install.** Gatekeeper refuses to open the app the first time and
    warns that it cannot be verified. The README shows the steps with
    screenshots: open it once, then System Settings → Privacy & Security →
    Open Anyway. Updates installed by Sparkle are expected not to repeat this
    step (Open Question Q2).
*   **About, icon, launch at login.** An asset catalog with the app icon; the
    standard About panel with version, build and "your ID"; a "Launch at
    login" toggle in Settings using `SMAppService.mainApp`, off by default,
    showing the real state if the user changes it in System Settings.

### 13. Testing

The code becomes testable by injecting three things that are fixed today:

*   the `KeyStore`;
*   the `Identity`, including a chosen device ID, so two instances in one
    process are not mistaken for the same Mac;
*   the listening port (0 in tests, so the system picks a free one), with
    `connect(toHost:port:)` to dial it.

Two `SessionManager` instances can then run in one test process with
different identities and talk over the loopback interface. Bonjour is not
used in tests; the test dials the other instance directly.

## Risks & Mitigations

| Risk | Impact | Mitigation | Phase |
| :--- | :--- | :--- | :--- |
| Signing certificate or Sparkle EdDSA key lost | No installed copy can auto-update; friends must reinstall by hand | 20-year certificate; both keys backed up offline in the author's password manager | 1 |
| Signing certificate or EdDSA key leaked (e.g. GitHub account compromise) | Anyone can push a signed malicious update to every friend; no notarization backstop | Release job in a protected GitHub environment needing the author's approval; on a leak, rotate keys and ask friends to reinstall | 1 |
| Self-signed builds lose Keychain access across updates (Q1) | New key on each update; G3 fails | Phase 1 spike; fallback to a file-based key store | 1 |
| Sparkle refuses to install non-Developer-ID updates (Q2) | G2 fails | Phase 1 spike; if it fails, the work returns to design review | 1 |
| Sandbox cannot read the hardware UUID (Q3) | No device ID | Fallback to a random UUID in preferences (Alternative N) | 1 |
| Device ID is a lifetime identifier for a Mac | Any peer that connected once can recognise the Mac on any network, even after a reinstall | Sent only inside the sealed `ready`; never broadcast; accepted by the author for the key-change UX | 0 |
| Peer ID is broadcast in Bonjour TXT | Anyone on the network can track a Mac by its peer ID | Accepted; needed for discovery and the radar. A rotating identifier is a possible future improvement | 0 |
| Display name is broadcast in Bonjour | Anyone on the network sees the Mac's name (as with AirDrop today) | Accepted by the author so Nearby can show names before connecting | 0 |
| Room message sent during a brief disconnect | That message is lost (rooms skip the outbox) | Accepted; the sender's bubble shows "not delivered" | 5 |
| Forged device ID | Spurious pending-key banner on a contact | Delivery is never paused; at most one banner per contact per 24 h | 0 |
| First contact is trust-on-first-use | An attacker present at first contact can sit in the middle | Commit-then-reveal `/verify` (2^-32 per attempt) | 0 |
| Group admin vouches for keys of members you never met | A malicious admin can introduce a key it controls for a member | Accepted; roster keys never override your own pins; `/verify` with that member detects it | 3 |
| Request flooding | Disk filled by strangers | 20 senders × 50 messages × 4 KB cap; no files from requests | 1 |
| Room text in swap or sleep image | Room content may reach disk outside LanLink's control | Stated in G9 and in the room view; notifications off | 5 |
| Client-isolating Wi-Fi | Discovery and connections fail | Manual "Connect by IP" fallback; out of scope otherwise | — |
| No relaying | Two members never online together never exchange messages | Accepted for v2; outbox covers the sender-returns case | 3 |
| Version skew between friends | Features silently not delivered | Capabilities gate every new payload kind; `needsUpdate` shown in the UI | 0 |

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
*   **Reason for Rejection**: Rejected by author: a port would mean rewriting
    the UI, storage and key handling for Linux, and a Docker container could
    neither show the app's window nor take part in Bonjour discovery on the
    host's network. The goal is a native Mac app.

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
    small, independently maintained projects. LanLink's JSON framing would
    need an adapter.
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
    capped at 8, where sending one copy per member costs little. With
    pairwise sending, removal takes effect for each sender as soon as it holds
    the newer epoch (§7), with no rekeying.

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
    stay in the file until it is compacted. That breaks G9: LanLink would
    write room content to disk itself.
*   **Reason for Rejection**: Rejected by author: rooms keep the same
    conversation shape but live in a memory-only store. (This changes the
    [brief](../../concepts_brief.md), which said "a room is a group with a
    flag".)

### Alternative J: Radar placed by latency or signal strength

*   **Pros**: Looks more like a real radar.
*   **Cons**: On a LAN, round-trip time is small and mostly reflects Wi-Fi
    power saving and scheduling, not distance. A sandboxed app cannot read
    other Macs' signal strength. Dot positions would change without meaning
    and suggest a distance that is not there.
*   **Reason for Rejection**: Rejected by author: rings show connection state,
    and the angle is fixed per peer.

### Alternative K: Read receipts, reactions, replies, editing and deleting

*   **Pros**: Familiar from other messengers.
*   **Cons**: Each adds controls, menus and states to every message, which
    conflicts with G10.
*   **Reason for Rejection**: Rejected by author: the single "delivered" mark
    is the only delivery signal.

### Alternative L: A relay server for networks that block peer-to-peer traffic

*   **Pros**: Would work on guest, campus and corporate Wi-Fi.
*   **Cons**: Needs a server to run and pay for, and puts traffic outside the
    local network, which is the opposite of what LanLink promises.
*   **Reason for Rejection**: Rejected by author: out of scope. Manual "add by
    IP" stays as the fallback.

### Alternative M: New key means a new peer ID, linked to the old contact by hand

*   **Pros**: Contacts are keyed only by something the handshake proves (the
    key fingerprint). No identity is taken on the peer's word. No hardware
    identifier is shared.
*   **Cons**: A contact who reinstalls macOS shows up as a stranger. The user
    must link them to the old contact by hand, and in groups only the admin
    can fix the roster. Breaks the [brief](../../concepts_brief.md)'s "pause
    until you accept the new key" behaviour.
*   **Reason for Rejection**: Rejected by author: the brief's key-change
    warning on the same contact was kept. Contacts are keyed by a device ID
    instead.

### Alternative N: A random device ID saved in preferences

*   **Pros**: Reveals nothing about the hardware, and the value can be reset.
*   **Cons**: It is lost on macOS reinstall, a new Mac, or deleting the app's
    container, so the key-change banner only appears for Keychain loss.
    Reinstalls still show up as new contacts.
*   **Reason for Rejection**: Rejected by author: the hashed hardware UUID
    also covers reinstalling macOS on the same Mac. Kept as the fallback for
    Open Question Q3.

## Detailed Implementation Plan

The [brief](../../concepts_brief.md) sets the **phase order** only. Where
this plan differs from the brief in content (no v1 migration, the router and
conversation service created in Phase 0, duplicates keyed by
(conversationID, senderID, id)), the Technical Plan above is the authority.

Every phase ends with: the project generating and building, all tests
passing, and the CUJs that phase enables passing a manual check on two Macs
(CUJ map below). Phases 1 and later each end with a release; Phase 0 ends
with a tagged internal build (no release pipeline exists yet).

Conventions:
*   Paths are relative to the repository root.
*   "Delete" means the file is removed and its responsibilities move to the
    files named in that item.
*   Signatures use Swift syntax; they fix names and types, not final code.
*   "Your ID" always means the first 8 characters of this Mac's **peer ID**
    (§2). It is the only identifier the UI shows. Device IDs are never
    shown; a contact without a name is labelled with its Bonjour name or
    "Unnamed Mac".
*   "Technical Plan §n" refers to the numbered sections above; "item n" to
    the numbered items below.

**Where policy lives in each phase:**

| Concern | Phase 0–1 | Phase 2 | Phase 3+ |
| :--- | :--- | :--- | :--- |
| Key pinning (only on user action), pending keys, quarantine, `/verify` | `MessageRouter` | same | same |
| Duplicate check and acks | `MessageRouter` | same | same |
| Waiting for a session | `MessageRouter`, in-memory pending list (10 s to send, 30 s to be acked) | `MessageRouter` + durable `OutboxItem` rows, 7 days | same |
| Saving and showing messages, Requests (list and Accept/Decline) | `ConversationService` (direct chats) | same | + groups, rosters |
| Message status | in-memory pending list → `ConversationService` | outbox rows → `ConversationService` | same |
| File accept/refuse | `MessageRouter` answers `SessionManager`, which replies `fileReply` | same | same |

**CUJ map** (manual check at the end of each phase): Phase 0 — CUJ 3, CUJ 4
(within the 10 s in-memory window only); Phase 1 — CUJ 1, 2, 3; Phase 2 —
CUJ 4; Phase 3 — CUJ 5; Phase 5 — CUJ 6; Phase 6 — CUJ 7. Phase 4 has no CUJ
of its own; it is checked with the command table in Technical Plan §10.

**How the main-actor objects reach each other** (wiring, built in item 17):

```text
AppModel (@Observable, owns everything below; created by LanLinkApp)
  ├── SessionManager           (transport, network queue)
  ├── MessageRouter            init(transport:context:identity:clock:)
  │      .conversations: ConversationService   (set by AppModel right after both exist; unowned)
  │      .ui: UIEventSink                      (= LanLinkViewModel; weak)
  ├── ConversationService      init(context:identity:router:)
  └── LanLinkViewModel         conforms to UIEventSink
```

`ConversationService` calls `router.send` / `router.sendLive`; the router
calls `conversations.receive(...)` and `ui.*`. Neither creates the other, so
there is no initialisation cycle. `UIEventSink` is the only way network-side
events reach the UI:

```swift
@MainActor protocol UIEventSink: AnyObject {
    func presenceChanged(_ peers: [PeerPresence])
    func incomingMessage(in conversationID: UUID, isRequest: Bool)   // unread count, Pop sound
    func nudgeReceived(from deviceID: String)                        // Tink, Dock bounce, banner
    func typingChanged(deviceID: String, isTyping: Bool)
    func pendingKeyChanged(deviceID: String)
    func verifyRequested(peerID: String)                             // opens VerifyView, Dock bounce
    func fileProgress(messageID: UUID, fraction: Double)
    func showError(_ text: String)
}
```

**What happens to each incoming payload kind** (owned by `MessageRouter`,
item 11a; "trust" is the session trust of item 11a):

| Kind | Dedupe | Saved as | Acked | Sent with | Handled by |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `message` | yes | `Message` | yes, after save | `send` (queued, retried) | `ConversationService.receive` |
| `fileStart` / `fileChunk` | at `fileStart` (by `id`) | `Message` with attachment | yes, after the file completes | `sendFile` | `SessionManager` + router `FileApprover`, then `ConversationService` |
| `fileReply` | no | — | no | `SessionManager` (live) | `SessionManager` (`FileStreamer`) |
| `nudge` | no | — | no | `sendLive` (no retry) | `ui.nudgeReceived` |
| `typing` | no | — | no | `sendLive` (no retry, dropped if no session) | `ui.typingChanged` |
| `ack` | no | updates status | no | `sendLive` | router |
| `ping` / `pong` | no | — | no | `SessionManager` | `SessionManager` (latency) |
| `verifyCommit` / `verifyNonce` / `verifyReveal` | no | — | no | `sendVerify` (any trust but refused) | router `VerifySession` |
| `roster`, `leave` | no (epoch rule instead) | `Conversation` | yes | `send` | `ConversationService` (Phase 3) |
| `epochSync` | no | — | no | `sendLive` | router (Phase 2+) |
| `roomEnd` and room messages | no | in memory only | no | `sendLive` (room-scoped pin) | `RoomStore` (Phase 5) |
| `unknown` | no | — | no | — | dropped |

Payloads from a request (`trust == .provisional` or `.unknown`) other than
`message` are dropped, except `verify*`.

### Phase 0: Foundations

#### 1. `project.yml` (Modify)
*   **Type / Scope**: Build configuration (XcodeGen).
*   **Proposed Changes**:
    *   Add target `LanLinkTests` (type `bundle.unit-test`, platform macOS)
        with **no host application**, so tests never launch the app, bind
        port 42424 or touch the real Keychain. Its sources, in XcodeGen
        syntax:
        ```yaml
        sources:
          - path: LanLinkTests
          - path: LanLink/Security
          - path: LanLink/Networking
          - path: LanLink/Models
          - path: LanLink/Support
          - path: LanLink/Services
            optional: true      # created in Phase 0 (item 19)
          - path: LanLink/Commands
            optional: true      # created in Phase 4 (item 43)
        ```
        `optional: true` lets `xcodegen generate` succeed while a folder
        does not exist yet. Fixture files under `LanLinkTests/Fixtures/` are
        picked up as resources from the `LanLinkTests` path.
    *   Add scheme `LanLink` (in `schemes:`, because `.gitignore` excludes
        `*.xcodeproj/`) with build target `LanLink`, test target
        `LanLinkTests`, and `gatherCoverageData: true`.
    *   App target dependencies: `- sdk: IOKit.framework`.
    *   Base settings: `MARKETING_VERSION: "2.0.0"`,
        `SWIFT_STRICT_CONCURRENCY: complete`,
        `SWIFT_TREAT_WARNINGS_AS_ERRORS: YES` (both targets).
    *   Configuration `Debug-FileKeyStore` is not added now; see item 3.
    *   Why: there are no tests today, and every later phase depends on them.
        Strict concurrency is turned on now because the refactor touches
        every cross-thread call. Existing warnings are fixed where the code
        is rewritten: `queue.async { self… }` on non-`Sendable` classes in
        items 9–12 (see the `Sendable` rules in item 11), and
        `MainActor.assumeIsolated` in `LanLinkApp.init` in item 17, which
        removes it. Items 1–17 land as one change, so the build is never
        red between them.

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
    *   ```swift
        enum KeyLoadResult { case found(Data), notFound, error(Error) }
        protocol KeyStore: Sendable {
            func load() -> KeyLoadResult
            func save(_ key: Data) throws
        }
        ```
        `KeyStoreError.keychain(OSStatus)` wraps Keychain status codes.
    *   `KeychainKeyStore` keeps today's query exactly: service
        `com.lanlink.identity`, account `curve25519.private-key`,
        `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. It maps
        `errSecItemNotFound` to `.notFound` and every other failure to
        `.error(KeyStoreError.keychain(status))`. Because the query is
        unchanged, the v1 key is reused if the new build's signature can
        still read the item (Open Question Q1); its fingerprint becomes that
        user's peer ID.
    *   `final class InMemoryKeyStore: KeyStore, @unchecked Sendable` (tests)
        guards its `Data?` with an `NSLock`.
    *   `FileKeyStore` is **not** written in Phase 0. If the item 28 spike
        shows the peer ID changes across a self-signed update, Phase 1 adds
        `FileKeyStore` (writes `Application Support/LanLink/identity.key`,
        POSIX mode 0600) and makes it the default in `LanLinkApp`; nothing
        else changes, because callers only see `KeyStore`.
    *   Why: separates key storage from crypto, so tests can inject it.

#### 4. `LanLink/Security/Identity.swift` (Create) and `LanLink/Security/MACAddress.swift` (Delete)
*   **Type / Scope**: Swift, device identity.
*   **Proposed Changes**:
    *   ```swift
        struct Identity: Sendable {
            let privateKey: Curve25519.KeyAgreement.PrivateKey
            let publicKey: Data          // 32 bytes, raw
            let peerID: String           // fingerprint(publicKey)
            let deviceID: String
            let displayName: String
            init(privateKey: Curve25519.KeyAgreement.PrivateKey,
                 deviceID: String, displayName: String)   // tests use this
            static func load(from store: KeyStore) throws -> Identity
            static func fingerprint(_ publicKey: Data) -> String
            static func hardwareDeviceID() -> String
        }
        ```
    *   `load(from:)`:
        *   `.found(data)` → parse with
            `Curve25519.KeyAgreement.PrivateKey(rawRepresentation:)`; if
            parsing fails, throw `IdentityError.corrupt` (never regenerate
            silently);
        *   `.notFound` → generate a key and save it; a save failure throws
            `IdentityError.unsaved`;
        *   `.error` → throw `IdentityError.unreadable`.
    *   `fingerprint(_:)` = first 16 bytes of SHA-256 of the raw public key,
        as 32 lowercase hex characters.
    *   `hardwareDeviceID()` reads `kIOPlatformUUIDKey` from the
        `IOPlatformExpertDevice` registry entry with IOKit and returns the
        first 16 bytes of SHA-256 of the UTF-8 string
        `"LanLink-device|" + uuid`, as 32 lowercase hex characters. If IOKit
        returns nothing (Open Question Q3), it uses a random UUID stored in
        `UserDefaults` under `LanLink.deviceID`, hashed the same way, so the
        device ID always has the same format. For tests the function is
        `hardwareDeviceID(platformUUID: () -> String? = IOKitPlatformUUID.read,
        defaults: UserDefaults = .standard)`, so the IOKit-failure path is
        exercised by passing `{ nil }` and a scratch `UserDefaults(suiteName:)`.
    *   `displayName` comes from `Host.current().localizedName`, as today.
    *   Why: Technical Plan §2. The MAC-reading code and `hashedID` are
        removed.

#### 5. `LanLink/Security/SafetyCode.swift`, `LanLink/Security/SafetyCodeAlphabet.json`, `LanLink/Security/BundleToken.swift`, `scripts/make_alphabet.swift` (Create)
*   **Type / Scope**: Swift, pure state machine, plus a committed data file.
*   **Proposed Changes**:
    *   **Alphabet** (author's decision: a rule plus a committed fixture).
        `SafetyCodeAlphabet.json` is a JSON array of exactly 256 strings.
        It is generated once in Phase 0 by `scripts/make_alphabet.swift`
        (reads `scripts/emoji-test-13.0.txt`, the Unicode file vendored into
        the repo so the input never changes) and
        committed; it must never change after v2.0.0, because changing it
        changes every safety code. The rule:
        1.  Start from the Unicode Emoji 13.0 `emoji-test.txt` list,
            `fully-qualified` entries only.
        2.  Keep only these groups: *Animals & Nature*, *Food & Drink*,
            *Travel & Places*, *Activities*, *Objects*.
        3.  Drop every entry that is a ZWJ sequence, has a skin-tone or
            gender modifier, is a flag or keycap, or is more than one
            code point apart from a trailing U+FE0F.
        4.  Keep the list order of `emoji-test.txt` and take the first 256.
    *   `SafetyCode.alphabet: [String]` loads the JSON at first use from
        `Bundle(for: BundleToken.self)`, where `final class BundleToken {}`
        lives in `LanLink/Security/`, so the same code finds the file in the
        app bundle and in the hostless test bundle. If the file is missing or
        does not hold exactly 256 entries, `alphabet` returns an empty array
        and `/verify` shows "Safety codes unavailable in this build" (no
        crash); `SafetyCodeTests` fails the build in that case.
    *   ```swift
        static func code(peerA: String, peerB: String, transcript: Data,
                         nonceA: Data, nonceB: Data) -> [String]
        ```
        Input to SHA-256: the two peer IDs sorted, each as its 32 ASCII hex
        bytes, joined with `0x7C` (`|`); then `transcript` (32 raw bytes);
        then `nonceA` (32 raw bytes, the committer's); then `nonceB`
        (32 raw bytes). The first 4 bytes of the hash index the alphabet.
    *   `struct VerifySession` is a pure value type (no timers, no I/O):
        ```swift
        struct VerifySession {
            init(localPeerID: String, remotePeerID: String, transcript: Data,
                 now: Date, randomBytes: (Int) -> Data)
            mutating func start(now: Date) -> SecurePayload        // verifyCommit
            mutating func receive(_ p: SecurePayload, now: Date) -> SecurePayload?
            mutating func tick(now: Date)                          // applies the timeout
            var state: VerifyState { get }
            var code: [String]? { get }                            // set when .done
        }
        enum VerifyState { case idle, committed, awaitingReveal, nonceSent,
                           done, failed(VerifyFailure) }
        enum VerifyFailure { case mismatch, timeout, disconnected }
        ```
        `randomBytes` is `SystemRandomNumberGenerator`-backed in the app and
        deterministic in tests; `now` comes from the caller, so tests advance
        time without waiting.
    *   Roles: **whoever runs `/verify` first is the committer**; its
        `start` sends `verifyCommit`. A side that receives `verifyCommit`
        while idle becomes the responder and replies `verifyNonce`
        (and the UI opens VerifyView). If both sides send `verifyCommit`
        before seeing the other's, the side with the lower peer ID stays
        committer and the other discards its own commit and answers as
        responder. The committer then sends `verifyReveal`; both compute
        `code`. CUJ 3 ("both users run `/verify`") therefore works in any
        order.
    *   Timeout: `tick` fails the session with `.timeout` 60 s after the
        first `verify*` payload was sent or received.
    *   A reveal whose SHA-256 does not equal the commit → `failed(.mismatch)`.
    *   Why: Technical Plan §2, CUJ 3.

#### 6. `LanLink/Security/HandshakeV2.swift` (Create) and `LanLink/Security/CryptoManager.swift` (Delete)
*   **Type / Scope**: Swift, crypto (CryptoKit only), pure. Namespace
    `enum HandshakeV2`.
*   **Proposed Changes**:
    *   ```swift
        struct HelloFields: Codable, Sendable {
            let proto: Int; let caps: [String]; let peerID: String
            let staticKey: Data; let ephemeralKey: Data
        }
        struct ReadyFields: Codable, Sendable {
            let transcript: Data; let deviceID: String; let name: String
        }
        struct SessionKeys: Sendable { let send: SymmetricKey; let recv: SymmetricKey }
        static func validate(_ hello: HelloFields) -> Bool
        static func transcript(helloBytes: Data, helloAckBytes: Data) -> Data
        static func deriveKeys(local: Identity,
                               localEphemeral: Curve25519.KeyAgreement.PrivateKey,
                               remote: HelloFields, isInitiator: Bool,
                               transcript: Data) throws -> SessionKeys
        ```
    *   `validate` checks `peerID == Identity.fingerprint(staticKey)` and
        that both keys parse as Curve25519 public keys.
    *   `transcript` = SHA-256(`helloBytes` ‖ `helloAckBytes`), always in
        that order (initiator's packet first), over the exact JSON body
        bytes each side sent or received. It never re-encodes them.
    *   `deriveKeys`: `dh1 = DH(e_I, e_R)`, `dh2 = DH(s_I, e_R)`,
        `dh3 = DH(e_I, s_R)`, each computed from the caller's role. The three
        `SharedSecret` values are converted to bytes with `withUnsafeBytes`,
        concatenated, and passed as input key material to
        `HKDF<SHA256>.deriveKey(inputKeyMaterial:salt:info:outputByteCount:)`
        with salt `transcript`, info `"LanLink-v2 session"`, 64 bytes. I→R
        key = bytes 0–31, R→I key = bytes 32–63; `send`/`recv` are chosen by
        `isInitiator`.
    *   The ephemeral private key goes out of scope after `deriveKeys`; it
        is never stored.
    *   Why: Technical Plan §3. Responsibilities of the deleted
        `CryptoManager.swift`: `sessionKeys` → `HandshakeV2.deriveKeys`
        (this item); `seal` / `open` → `Sealer` (item 7); key loading →
        `Identity.load` (item 4).

#### 7. `LanLink/Security/Sealer.swift` (Create)
*   **Type / Scope**: Swift, crypto.
*   **Proposed Changes**:
    *   ```swift
        final class Sealer {
            init(keys: SessionKeys)
            func seal(_ plaintext: Data) throws -> Data
            func open(_ ciphertext: Data) throws -> Data
        }
        enum SealerError: Error { case counterExhausted, authenticationFailed }
        ```
        Used only on the connection's queue (not `Sendable`).
    *   Two `UInt64` counters start at 0. `seal` builds the nonce as 4 zero
        bytes + the 8-byte big-endian send counter, then increments it. The
        output is ciphertext ‖ tag (the nonce is not sent).
    *   `open` uses the expected receive counter; any failure throws
        `.authenticationFailed` and the caller closes the connection.
    *   If a counter would overflow, both calls throw `.counterExhausted`;
        `PeerConnection` closes, and `SessionManager` redials as for any
        closed session.
    *   Why: Technical Plan §3 (nonces and replay within a session).

#### 8. `LanLink/Networking/WireProtocol.swift` (Modify)
*   **Type / Scope**: Swift, wire types.
*   **Proposed Changes**:
    *   `PacketType` gains `.unknown` with a tolerant `init(from:)`, copied
        from `PayloadKind.init(from:)` (same file).
    *   `WirePacket`: `senderMAC` → `peerID`; `publicKey` → `staticKey`;
        **remove `senderName`**; add `proto: Int?`, `caps: [String]?`,
        `ephemeralKey: Data?`. Sealed packets carry `peerID` and
        `ciphertext` only.
    *   `PayloadKind` adds `ready`, `ack`, `fileReply`, `roster`,
        `epochSync`, `leave`, `roomEnd`, `verifyCommit`, `verifyNonce`,
        `verifyReveal`. `SecurePayload` gains `fileDecision: FileDecisionWire?`
        (`enum FileDecisionWire: String, Codable { case accept, refuse, alreadyHave }`).
    *   `SecurePayload`: `kind` and `id` stay required. Every other field is
        decoded with `decodeIfPresent`; `isWhisper` defaults to `false` and
        `sentAt` to `0` when absent. New optional fields:
        `conversationID: UUID?`, `lamport: Int?`, `epoch: Int?`,
        `transcript: Data?`, `deviceID: String?`, `name: String?`,
        `roster: RosterPayload?`, `epochs: [EpochEntry]?`, `commit: Data?`,
        `nonce: Data?`.
    *   `struct EpochEntry: Codable { let conversationID: UUID; let epoch: Int }`
        (an array, so the JSON is an array of objects).
    *   `struct RosterPayload: Codable { let epoch: Int; let title: String;
        let adminID: String; let isRoom: Bool; let durationSeconds: Int?;
        let members: [RosterMember] }` and `struct RosterMember: Codable {
        let deviceID: String; let publicKey: Data; let name: String }`.
    *   `enum Capability: String, CaseIterable { case ack, groups, rooms, verify }`;
        `static let advertised = Capability.allCases`;
        `static func required(for payload: SecurePayload, isRoomConversation: Bool) -> Capability?`
        implements the rule in Technical Plan §4; the caller (the router)
        passes `isRoomConversation = roomStore.rooms[payload.conversationID] != nil`,
        so the function stays pure.
    *   `FrameCodec.frame(_:)` becomes `frame(body: Data) -> Data` plus
        `encodeBody(_ packet: WirePacket) throws -> Data`, so `PeerConnection`
        can keep the exact body bytes it sent. `encodeBody` keeps today's
        send-side check: it throws `FrameError.oversized` when the encoded
        body exceeds `maxFrameLength`, and the caller reports the send as
        failed instead of tearing down the peer's session.
    *   `static let protocolVersion = 2`.
    *   `FileTransferConfig` adds `groupMaxFileBytes = 25 * 1024 * 1024`.
    *   Why: Technical Plan §4.

#### 9. `LanLink/Networking/PeerConnection.swift` (Modify)
*   **Type / Scope**: Swift, one TCP session.
*   **Proposed Changes**:
    *   `init(connection: NWConnection, direction: Direction, identity: Identity, queue: DispatchQueue)`.
        A fresh ephemeral key is made per connection.
    *   Delegate (all called on the connection's queue):
        ```swift
        protocol PeerConnectionDelegate: AnyObject {
            func peerConnection(_ c: PeerConnection, didBecomeReady peerID: String,
                                deviceID: String, name: String,
                                publicKey: Data, caps: [String], transcript: Data)
            func peerConnection(_ c: PeerConnection, didReceive payload: SecurePayload)
            func peerConnection(_ c: PeerConnection, didMeasureRoundTrip rtt: TimeInterval)
            func peerConnectionDidClose(_ c: PeerConnection)
        }
        ```
    *   Sends `hello` / `helloAck`, keeping the exact body bytes it sent
        (`FrameCodec.encodeBody`) and the exact body bytes it received
        (`receiveFrame` hands the raw body to `handle` before decoding).
    *   Rejects (closes) on: `proto` below 2; failed `validate`; a `peerID`
        equal to its own (replaces the MAC loopback check in `handle(_:)`);
        on an outbound dial with an expected peer ID, a different `peerID`.
    *   After deriving keys it sends sealed `ready` (`ReadyFields`) and
        accepts nothing else until the peer's `ready` opens and its
        `transcript` matches; otherwise it closes. A `ready` whose
        `deviceID` equals its own also closes. The existing 10 s handshake
        timeout covers everything up to the received `ready`.
    *   A sealed payload that opens but fails to decode is skipped and
        logged; the session stays open (today it closes in `handle(_:)`).
        `.unknown` packet types and payload kinds are skipped.
    *   Keeps `send(_:whenProcessed:)` for paced sends (used by file
        streaming, item 12).
    *   Encryption goes through `Sealer`.
    *   Why: Technical Plan §3–4.

#### 10. `LanLink/Networking/NetworkEvent.swift` (Create)
*   **Type / Scope**: Swift enum.
*   **Proposed Changes**:
    *   ```swift
        enum NetworkEvent: Sendable {
            case presence([PeerPresence])
            case sessionOpened(peerID: String, deviceID: String, name: String,
                               publicKey: Data, caps: [String], address: String?,
                               transcript: Data)
            case sessionClosed(peerID: String)
            case payload(peerID: String, SecurePayload)
            case fileProgress(id: UUID, fraction: Double)
            case fileComplete(peerID: String, id: UUID, url: URL)
            case fileFailed(id: UUID)
        }
        ```
        `address` is the host string passed to `connect(toHost:port:)` for
        a session that came from that call (so `mac.local` stays
        `mac.local`); otherwise the resolved remote IP as a string
        (`"192.168.1.20"`), or `nil` for Bonjour endpoints without a resolved
        host. `transcript` is the 32-byte handshake transcript (§3), needed
        by `/verify`. Acks arrive as
        `payload` with kind `ack`.
    *   Delivered on the main actor through `AsyncStream<NetworkEvent>`. Its
        single consumer is `MessageRouter` (item 11a), which passes results
        on to `ConversationService` and the view model.
    *   Why: replaces the nine callback closures (Technical Plan §1).

#### 11. `LanLink/Networking/NetworkManager.swift` → `LanLink/Networking/SessionManager.swift` (Rename + Modify)
*   **Type / Scope**: Swift, discovery, sessions and file transfer.
*   **Proposed Changes**:
    *   Renamed with `git mv` so history is kept.
    *   ```swift
        protocol SessionTransport: AnyObject, Sendable {
            var events: AsyncStream<NetworkEvent> { get }
            func send(_ payload: SecurePayload, toPeer peerID: String) async -> Bool
            func caps(of peerID: String) async -> [String]?
            func dial(peerID: String) async
            func connect(toHost host: String, port: UInt16) async   // the resulting
                                         // sessionOpened carries address = host
            func sendFile(at url: URL, id: UUID, name: String, toPeer peerID: String,
                          payloadTemplate: SecurePayload) async -> FileSendResult
            func close(peerID: String) async
            func setFileApprover(_ approver: FileApprover) async   // once, before start()
        }
        enum FileSendResult: Sendable { case delivered, alreadyHad, refused, failed }
        final class SessionManager: SessionTransport, @unchecked Sendable {
            init(identity: Identity, attachments: AttachmentStore,
                 port: UInt16 = 42424, advertise: Bool = true, browse: Bool = true)
            func start() async throws     // returns once the listener is ready
            func stop() async
            var boundPort: UInt16 { get async }
        }
        ```
        All mutable state stays on the existing serial `queue`; the `async`
        methods hop onto it with a continuation, so callers on the main actor
        never block. That queue confinement is why the class is
        `@unchecked Sendable`; every stored property is documented as
        "queue only". The approver is held `weak` (no router ↔ transport
        retain cycle). `send` returns `false` if there is no ready session.
        `PeerConnection` and `FileStreamer`/`FileAssembler` are not
        `Sendable` and never leave the queue.
    *   `sendFile` sends `fileStart`, waits up to 10 s for `fileReply`
        (Technical Plan §6), streams on `accept`, and returns `.delivered`
        when the receiver's `ack` for the transfer `id` arrives,
        `.alreadyHad` on `alreadyHave`, `.refused` on `refuse`, `.failed` on
        timeout or a closed session. `SessionManager` reads `fileReply` and
        file `ack` payloads itself and forwards them to the waiting
        `FileStreamer` (it also emits them as `.payload` events, which the
        router ignores for files).
        `MessageRouter` depends on `SessionTransport`, so tests use a fake.
    *   Tests construct it with `port: 0, advertise: false, browse: false`
        and dial `boundPort` on `127.0.0.1`. Today's fallback to an
        ephemeral port when 42424 is taken (`startListener`) is kept for
        the app.
    *   TXT record: `id`, `name`, `proto`. The `mac` and `pk` entries are
        removed. `bonjourName()` becomes `"<displayName>-<first 4 hex of
        peerID>"`.
    *   Transport only: every dictionary is keyed by peer ID, and it knows
        nothing about contacts, pins or the outbox.
    *   The dial filter (`handleBrowseResults`) and duplicate-session
        tie-break (`peerConnection(_:didEstablishSessionWith:…)`) compare
        peer IDs.
    *   Today's 10 s in-memory outbox (`outbox`, `sendTimeout`,
        `flushOutbox`) is removed from here; the same retry moves into
        `MessageRouter` (item 11a).
    *   **File transfer stays here** (author's decision), in
        `FileTransfer.swift` (item 12): `sendFile` streams from disk with
        per-chunk pacing; incoming `fileStart` payloads are handed to
        `fileApprover` before any chunk is buffered.
    *   Presence: keeps the heartbeat (5 s ping, 15 s stale) and the
        `unreachableSince` suppression. `PeerPresence` gains
        `state: PresenceState` (`.connected` or `.visible`); the
        "recently seen" ring is computed by the radar from
        `Contact.lastSeenAt` and an in-memory last-seen map in
        `MessageRouter`, not here.
    *   Why: Technical Plan §1.

#### 11a. `LanLink/Networking/MessageRouter.swift` (Create; Phase 0 part)
*   **Type / Scope**: Swift, `@MainActor final class`.
*   **Proposed Changes** (thin router in Phase 0; outbox added in Phase 2,
    item 35):
    *   `init(transport: SessionTransport, context: ModelContext, identity: Identity, clock: @escaping () -> Date = Date.init)`;
        calls `await transport.setFileApprover(self)` before `start()`; consumes
        `transport.events` in a single `Task`.
    *   **Session table.** For every `sessionOpened` the router records a
        `SessionInfo { peerID, deviceID, name, publicKey, caps, address,
        transcript, trust }` keyed by peer ID, where `trust` is one of:

        | `trust` | When | What is allowed |
        | :--- | :--- | :--- |
        | `.pinned` | a non-request `Contact` exists for the device ID and the key equals its pin | everything |
        | `.unknown` | no `Contact` exists for the device ID | incoming text payloads become a Request (§8); outgoing: only `verify*` and the first message of a user-started chat (below) |
        | `.provisional` | a request `Contact` exists for the device ID | incoming text goes to that request; if the key differs from the stored provisional key, the provisional key is replaced and a system line is added (§2); outgoing: only `verify*` |
        | `.quarantined` | a non-request `Contact` exists and the key differs from its pin | only `verify*` in both directions; records the pending key (one per contact; replaced only after 24 h or when the pinned key reconnects) |
        | refused | the key is in the contact's `rejectedKeys` | `transport.close(peerID:)` |

        `sessionClosed` removes the entry. The table is the one place views
        and services ask "who is this peer?": `func session(forPeer:) ->
        SessionInfo?`, `func session(forDevice:) -> SessionInfo?`.
    *   **Pinning (author's decision: only on user action).** The router
        never pins on its own. It exposes the three user actions of §2:
        *   `func openChat(withPeer peerID: String) async -> UUID?`: used by
            the Nearby list and the radar. If no session exists it calls
            `transport.dial(peerID:)` and waits up to 10 s for
            `sessionOpened`. Then, if `trust` is `.unknown`, it creates
            `Contact(deviceID:, isRequest: false)` with `publicKey`/`peerID`
            from the session (the pin), creates the direct `Conversation`,
            sets `trust = .pinned`, and returns the conversation ID. If
            `trust` is `.pinned` it returns the existing conversation ID. If
            `.provisional`, it behaves like `acceptRequest`. If
            `.quarantined` it returns the conversation ID without changing
            the pin (the banner stays).
        *   `func acceptRequest(deviceID: String)`: sets `isRequest =
            false`; the stored provisional key becomes the pin; live
            sessions with that key become `.pinned`.
        *   `func connect(toHost host: String) async -> UUID?`: used by
            Connect by IP. Calls `transport.connect(toHost:port:)`, then
            waits up to 10 s for the **next** `sessionOpened` that arrives
            from that dial (the transport tags it with the dial's host, so
            hostnames such as `mac.local` match), then pins exactly like
            `openChat` and also stores `lastKnownAddress = host`.
    *   **Verification (single owner).** The router owns one
        `VerifySession` per peer ID and drives it with `clock()` and a
        once-per-second `tick`:
        *   `func startVerify(peerID: String)`: builds a `VerifySession`
            from the session table entry (`transcript`, both peer IDs) and
            sends its `verifyCommit`;
        *   received `verify*` payloads, on a session of **any** trust
            except refused, are passed to that peer's `VerifySession`
            (created on first `verifyCommit` as responder, which also calls
            `ui.verifyRequested(peerID:)`), and its reply is sent with
            `sendVerify`;
        *   `private func sendVerify(_ p: SecurePayload, toPeer: String)`
            calls `transport.send` directly, skipping the pin check. It
            accepts only the three `verify*` kinds;
        *   the router publishes state through `@Observable` property
            `verifications: [String: VerifyState]` (peer ID → state) and
            `codes: [String: [String]]`; `VerifyView` (item 21) only reads
            these and calls `startVerify`, `markVerified`,
            `acceptPendingKey` and `keepOldKey`.
    *   **On `payload`** (after the trust check above), each kind is
        handled as in the per-kind table at the top of this plan:
        *   `message`: duplicate check first. If a `Message` with the same
            (conversationID, senderID, id) exists, drop it and re-ack (if the
            peer has `ack`); if the `id` exists under another sender or
            conversation, drop it. Otherwise call
            `conversations.receive(_:from:session:)`, which saves it and
            applies the Requests rule using `trust` (`.unknown` → create a
            request with the session key as provisional key;
            `.provisional` → append to that request). After a successful save
            the router sends `ack` (if the peer has `ack`). Requests are acked
            too, so the sender's queue empties.
        *   `ack`: Phase 0–1, mark the matching in-memory pending entry
            delivered and call `conversations.setStatus(.delivered, for:)`;
            Phase 2+, the `OutboxItem`. Ignored unless it comes from that
            entry's recipient.
        *   `nudge` → `ui.nudgeReceived`; `typing` → `ui.typingChanged`.
            Neither is saved, deduped or acked. Both are dropped from requests.
        *   `fileStart` / `fileChunk` / `fileReply`: handled inside
            `SessionManager` with this router as `FileApprover`; the router
            ignores them as events.
    *   **Sending.** Two entry points:
        *   `send(_ payload: SecurePayload, to deviceID: String) async -> Bool`
            for `message`, `roster`, `leave`. Only over a session with
            `trust == .pinned` whose caps include
            `Capability.required(for:isRoomConversation:)`. Phase 0–1: the
            payload goes into an in-memory **pending list**. If there is no
            such session, the router dials (`transport.dial`, or `connect`
            to `lastKnownAddress`) and retries every second for up to 10 s,
            then reports failure (`failed`). Once sent, the entry stays in
            the list for up to 30 s waiting for its `ack` (→ `delivered`);
            after 30 s it is dropped and the message stays `sent`. The list
            is lost on quit, as today. Phase 2 replaces it with the outbox
            (item 35). Every contact a user can send to has a pin (from
            `openChat`, `acceptRequest` or `connect`), so a send never fails
            for lack of a pin.
        *   `sendLive(_ payload: SecurePayload, to deviceID: String) async`
            for `typing`, `nudge`, `ack`, `epochSync` and room payloads. One
            attempt over a current session, no dial, no retry, no queue.
            Room payloads use the room-scoped pin (Technical Plan §9)
            instead of the contact pin.
    *   **UI events.** Presence, nudges, typing, pending keys, verify
        requests and file progress go to `ui` (`UIEventSink`, see the wiring
        at the top of this plan). Unread counts and sounds for new messages
        are triggered by `ConversationService` through
        `ui.incomingMessage`.
    *   **File approval** (`FileApprover`):
        ```swift
        protocol FileApprover: AnyObject, Sendable {
            func decide(fileStart: SecurePayload, from peerID: String) async -> FileDecision
        }
        enum FileDecision: Sendable { case accept(maxBytes: Int), refuse, alreadyHave }
        ```
        `refuse` unless `trust == .pinned`; `alreadyHave` when a `Message`
        with that `id` already has an `attachmentFile`; otherwise
        `accept(maxBytes:)` = `groupMaxFileBytes` if the `fileStart` has a
        group `conversationID`, else `maxFileBytes`. On `accept` the router
        also calls `conversations.beginIncomingFile(_:from:)`, which creates
        the `Message` with status `receiving`. `SessionManager` sends the
        `fileReply` itself.
    *   Keeps the in-memory last-seen map for non-contacts (radar).
    *   Why: one owner for pin, quarantine, verification, dedupe and ack
        policy from the first phase.

#### 12. `LanLink/Networking/FileTransfer.swift` (Create)
*   **Type / Scope**: Swift, used by `SessionManager` on its queue (not
    `Sendable`).
*   **Proposed Changes**:
    *   `final class FileStreamer` (sender): sends `fileStart`, then waits up
        to 10 s for `fileReply` (Technical Plan §6). On `accept` it reads the
        file with `FileHandle` in `FileTransferConfig.chunkSize` chunks and
        sends each `fileChunk` only after the previous one's
        `PeerConnection.send(_:whenProcessed:)` callback reports success
        (today's pacing in `sendChunk`); it reports `.delivered` when the
        receiver's `ack` for the transfer `id` arrives (up to 30 s after the
        last chunk), else `.failed`. On `refuse` / `alreadyHave` it sends
        nothing more and reports `.refused` / `.alreadyHad`.
    *   `final class FileAssembler` (receiver): created only after the
        router answered `accept(maxBytes:)` and `SessionManager` sent
        `fileReply(accept)`, so no chunk can arrive before a decision. A
        `fileChunk` for an unknown transfer is dropped. It:
        *   reuses today's checks from `handleFileStart` and
            `handleFileChunk` (declared size within the approved
            `maxBytes`, chunk count, in-order index, total size);
        *   appends to `AttachmentStore.beginIncoming(id:)`'s file handle;
        *   reuses the stall sweep (`FileTransferConfig.stallTimeout`) and
            the reap-on-close logic from `peerConnectionDidClose`;
        *   on completion calls `AttachmentStore.finishIncoming`, sends
            `ack` for the transfer, and emits
            `fileComplete(peerID:id:url:)` where `url` is the final file's
            URL (the router stores `url.lastPathComponent` in
            `Message.attachmentFile`); on failure calls `discardIncoming`
            and emits `fileFailed`.
    *   Why: Technical Plan §6. Lowers memory use from up to 100 MB per
        transfer to one chunk, and keeps file bytes off the main actor.

#### 13. `LanLink/Support/AppPaths.swift` (Create) and `LanLink/Support/AttachmentStore.swift` (Modify)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `struct AppPaths: Sendable { let base: URL }` with
        `static let live = AppPaths(base: <Application Support>)` and
        computed `attachments`, `incoming` (`attachments/.incoming`),
        `v2Store` (`base/LanLink-v2.store`), `v1Store`
        (`base/default.store`), `backups` (`base/LanLink/backups`). Tests
        use `AppPaths(base: <temp dir>)`, so nothing touches the real
        `~/Library/Application Support`.
    *   `AttachmentStore` becomes `struct AttachmentStore: Sendable { let paths: AppPaths }`
        (injected into `SessionManager`, `MessageRouter` and
        `ConversationService`) with:
        ```swift
        func beginIncoming(id: UUID) throws -> FileHandle
        func finishIncoming(id: UUID, name: String) throws -> URL
        func discardIncoming(id: UUID)
        func removeLeftoverIncoming()            // called once at launch
        func store(copying url: URL, preferredName: String, id: UUID) throws -> String
        func url(for fileName: String) -> URL
        func remove(fileName: String)
        ```
        Today's `store(_ data:preferredName:id:)` is deleted (no caller
        remains). Part files are named `<id>.part`; final names reuse
        `sanitized(_:)` and today's `<first 8 of id>-<name>` pattern.
    *   `store(copying:)` copies with `FileManager.copyItem`; the caller
        wraps it in `startAccessingSecurityScopedResource()` as today's
        `sendFile` does.
    *   Why: supports `FileAssembler` and `FileStreamer`, and test isolation.

#### 14. `LanLink/Models/Schema.swift` (Create)
*   **Type / Scope**: SwiftData.
*   **Proposed Changes**:
    *   ```swift
        enum SchemaV2: VersionedSchema {
            static let versionIdentifier = Schema.Version(2, 0, 0)
            static var models: [any PersistentModel.Type] {
                [Contact.self, Message.self, Conversation.self, OutboxItem.self] }
        }
        enum LanLinkMigrationPlan: SchemaMigrationPlan {
            static var schemas: [any VersionedSchema.Type] { [SchemaV2.self] }
            static var stages: [MigrationStage] { [] }
        }
        enum StoreSetup {
            static func moveV1StoreIfPresent(paths: AppPaths) throws -> URL?   // returns backup dir
            static func openContainer(paths: AppPaths) throws -> ModelContainer
            static func backUpV2Store(paths: AppPaths) throws -> URL           // "Start fresh"
        }
        ```
    *   `openContainer` uses
        `ModelConfiguration(schema: Schema(versionedSchema: SchemaV2.self), url: paths.v2Store)`.
    *   **v1 store**: `moveV1StoreIfPresent` moves `default.store` and its
        `-wal`/`-shm` files, plus today's `Attachments/` folder, to
        `backups/v1-<yyyyMMdd-HHmmss>/`. There is no dialog because only the
        author has a v1 store (Non-Goals).
    *   Why: the recovery half of Goal G6 (no crash on a store that cannot
        open). The migration half of G6 starts with the first V3 schema:
        `LanLinkTests/Fixtures/store-v2.0.0/` keeps a store written by the
        v2.0.0 build (item 30 step 11) for the first `SchemaV2 → SchemaV3`
        migration test.

#### 15. `LanLink/Models/Contact.swift`, `LanLink/Models/Message.swift` (Modify) and `LanLink/Models/Conversation.swift`, `LanLink/Models/OutboxItem.swift` (Create)
*   **Type / Scope**: SwiftData models (frozen as `SchemaV2`).
*   **Proposed Changes**: every attribute, type and default, as stored.
    Enums are stored as raw `String` columns with a computed typed accessor
    (today's `statusRaw` pattern), so `#Predicate` filters work on the raw
    value.

    | Model | Attribute | Stored type | Default / note |
    | :--- | :--- | :--- | :--- |
    | `Contact` | `deviceID` | `String`, `@Attribute(.unique)` | |
    | | `peerID`, `publicKey` | `String`, `Data` | the pin; for a request, the provisional key |
    | | `pendingPublicKey`, `pendingSince` | `Data?`, `Date?` | `nil` |
    | | `rejectedKeys` | `[Data]` | `[]`, at most 10 |
    | | `alias`, `deviceName`, `lastKnownAddress` | `String?` | `nil` |
    | | `trustRaw` → `ContactTrust` | `String` | `"unverified"` (`unverified`, `verified`) |
    | | `isRequest` | `Bool` | `false` |
    | | `introducedBy` | `String?` | `nil` |
    | | `caps` | `[String]` | `[]`, updated on each `sessionOpened` |
    | | `createdAt`, `lastSeenAt` | `Date`, `Date?` | now, `nil`; `lastSeenAt` updated on each `sessionOpened` |
    | `Conversation` | `id` | `UUID`, `@Attribute(.unique)` | `directID` for direct chats |
    | | `kindRaw` → `ConversationKind` | `String` | `direct`, `group` |
    | | `title`, `adminID` | `String?` | `nil` |
    | | `epoch`, `lamport` | `Int` | `0`, `0` |
    | | `memberIDs` | `[String]` | both device IDs for direct chats |
    | | `removedSelf` | `Bool` | `false` |
    | | `createdAt`, `lastActivityAt` | `Date` | now |
    | `Message` | `id` | `UUID` (not unique) | |
    | | `conversationID`, `senderID` | `UUID`, `String` | `senderID` is always a device ID, including this Mac's |
    | | `lamport` | `Int` | set for every message, direct and group (item 19) |
    | | `text`, `isWhisper`, `timestamp` | `String`, `Bool`, `Date` | |
    | | `statusRaw` → `MessageStatus` | `String` | `queued`, `sent`, `delivered`, `failed`, `receiving`, `refused` |
    | | `systemEvent` | `String?` | `nil` |
    | | `arrivedLate` | `Bool` | `false` |
    | | `attachmentName`, `attachmentFile`, `attachmentSize` | `String?`, `String?`, `Int?` | as today |
    | `OutboxItem` | `id` | `UUID`, `@Attribute(.unique)` | |
    | | `messageID`, `conversationID` | `UUID?` | |
    | | `recipientID` | `String` | device ID |
    | | `kindRaw` → `OutboxKind` | `String` | `message`, `file`, `roster`, `leave` |
    | | `payload` | `Data` | encoded `SecurePayload`; for `file`, the `fileStart` template |
    | | `stateRaw` → `OutboxState` | `String` | `waiting`, `needsUpdate`, `blocked`, `sent`, `acked`, `expired`, `cancelled` |
    | | `attempts` | `Int` | `0`; +1 each time a send is attempted, success or not |
    | | `createdAt` | `Date` | now |

    *   `Message.DeliveryStatus` is renamed `MessageStatus`; `refused` is new
        (a file the receiver refused).
    *   The `Contact.messages` and `Message.contact` relationships are
        removed; messages belong to a `Conversation` by `conversationID`.
        Deleting a contact (Decline, or the existing Delete action) deletes
        its direct conversation, its messages and their attachment files
        (`AttachmentStore.remove`) in `ConversationService`, as today's
        `delete(_:)` does.
    *   The direct `Conversation` row is created by the router's
        `openChat` / `acceptRequest` / `connect(toHost:)`, and by
        `ConversationService.receive` when a request is created.
    *   There is no `isFromMe` on the model. Views read
        `@Environment(\.localDeviceID)` (an `EnvironmentKey` set from
        `AppModel` in `LanLinkApp`) and compare it with `senderID`.
    *   `Conversation.directID(_ a: String, _ b: String) -> UUID`: the two
        device IDs sorted, as ASCII, joined with `|`, hashed with SHA-256;
        the first 16 bytes form the UUID (version nibble set to 4, variant
        bits to RFC 4122).
    *   Why: Technical Plan §5.

#### 16. `LanLink/Models/PeerPresence.swift` (Modify)
*   **Type / Scope**: Swift.
*   **Proposed Changes**: `mac` → `peerID` (a peer's device ID is looked up
    through the router's session table, not stored here); add `name` and
    `state: PresenceState` (`.connected`, `.visible`). Presence lists only
    reachable peers: a peer suppressed by `unreachableSince` is left out of
    the `presence` event, exactly as today it is reported offline. The
    stored `isOnline` property is removed; callers that used it (nudge
    button, `StatusDot`, `signalLevel`) treat "present in the list" as
    online and "absent" as offline. `signalLevel` keeps its latency
    thresholds.

#### 17. `LanLink/App/AppModel.swift` (Create) and `LanLink/App/LanLinkApp.swift` (Modify)
*   **Type / Scope**: SwiftUI app and startup.
*   **Proposed Changes**:
    *   `@MainActor @Observable final class AppModel` owns startup and the
        object graph:
        ```swift
        enum Phase { case starting, running(Services), failed(RecoveryKind) }
        enum RecoveryKind { case store(Error), identity(Error) }
        struct Services { let container: ModelContainer; let identity: Identity
                          let session: SessionManager; let router: MessageRouter
                          let conversations: ConversationService
                          let viewModel: LanLinkViewModel; let attachments: AttachmentStore }
        var phase: Phase
        func boot() async            // runs the startup order below
        func retry() async           // RecoveryView "Retry"
        func startFresh() async      // back up v2 store, then boot()
        func createNewIdentity() async // delete Keychain item, save a new key, then boot()
        ```
    *   `boot()` order: `attachments.removeLeftoverIncoming()`;
        `StoreSetup.moveV1StoreIfPresent`; `StoreSetup.openContainer`
        (failure → `.failed(.store)`); `Identity.load(from:
        KeychainKeyStore())` (failure → `.failed(.identity)`); build
        `SessionManager`, `MessageRouter`, `ConversationService`,
        `LanLinkViewModel`; set `router.conversations` and `router.ui`;
        `await transport.setFileApprover(router)`; `try await
        session.start()`; `phase = .running`.
    *   `LanLinkApp` holds `@State private var app = AppModel()` and starts
        `boot()` from `.task` on the root view, so `App.init` no longer does
        work (this removes `MainActor.assumeIsolated`). The `WindowGroup`
        root switches on `app.phase`: a progress view while `.starting`,
        `RecoveryView` for `.failed`, and `ContentView()` with
        `.modelContainer(services.container)` and the environment values
        for `.running`. The menu bar extra shows "your ID" when running.
    *   Add `@NSApplicationDelegateAdaptor(AppDelegate.self)`; `AppDelegate`
        gets a `weak var app: AppModel?` set in `.task`, used by Phase 5
        for room end on quit.
    *   Why: Goals G3, G6.

#### 18. `LanLink/Views/RecoveryView.swift` (Create) and `LanLink/App/AppDelegate.swift` (Create)
*   **Type / Scope**: SwiftUI; AppKit delegate.
*   **Proposed Changes**:
    *   Store failure: buttons Quit, Reveal data folder
        (`NSWorkspace.shared.activateFileViewerSelecting([paths.base])`), and
        Start fresh (`app.startFresh()`, which moves the v2 store to
        `backups/v2-<yyyyMMdd-HHmmss>/` and boots again in the same process;
        no relaunch).
    *   Identity failure: buttons Retry (`app.retry()`) and Create a new
        identity (`app.createNewIdentity()`). The second asks for
        confirmation and warns: "Your contacts will see a key-change warning
        for this Mac and must verify you again."
    *   `AppDelegate` is empty in Phase 0 apart from the `app` reference.

#### 19. `LanLink/Services/ConversationService.swift` (Create; Phase 0 part) and `LanLink/ViewModels/LanLinkViewModel.swift` (Modify)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   `@MainActor final class ConversationService` —
        `init(context: ModelContext, identity: Identity, router: MessageRouter,
        attachments: AttachmentStore, ui: UIEventSink)`. Created in Phase 0
        for direct chats, so receive and send logic is written once (groups
        are added in item 38):
        *   `receive(_ payload: SecurePayload, from deviceID: String, session: SessionInfo) -> Bool`
            saves a `Message` in the direct conversation (creating the
            `Conversation` if needed), applies Lamport
            (`conversation.lamport = max(own, received)`), and calls
            `ui.incomingMessage`. For `session.trust == .unknown` it
            creates a request `Contact(isRequest: true)` whose provisional
            key is `session.publicKey`; for `.provisional` it appends to
            that request and, if `session.publicKey` differs from the
            stored provisional key, replaces it and adds the system line of
            Technical Plan §2. It enforces the Requests caps (item 22a).
            Returns whether it was saved (the router acks only then).
        *   `send(text:whisper:in conversationID:)` writes the `Message`
            (status `queued`, `lamport = conversation.lamport + 1`) and
            calls `router.send`; the result sets `sent` or `failed`, and a
            later ack sets `delivered` (Phase 0–1 via `setStatus`).
        *   `sendFile(url:in:)` keeps today's checks in this order, each with
            today's banner text: folder → "Folders can't be sent"; larger
            than the limit (100 MB direct, 25 MB group from Phase 3) → "…is
            larger than <n> MB"; unreadable or empty → "Couldn't read …".
            Then it copies the file with `AttachmentStore.store(copying:)`,
            writes the `Message` (status `queued`) and calls
            `router.sendFile`; `FileSendResult` maps to `delivered`,
            `delivered`, `refused`, `failed`.
        *   `sendNudge(in:)` and `typingChanged(_:in:)` call
            `router.sendLive` (typing keeps today's throttle: send on
            change, at most every 2.5 s, auto-expire after 4 s at the
            receiver).
        *   `beginIncomingFile(_:from:)`, `fileProgress`, `fileComplete` and
            `fileFailed` create or update the matching `Message`
            (`receiving` → `delivered` / `failed`) and forward progress to
            `ui.fileProgress`.
        *   `setStatus(_:for:)` is used by the router for acks.
        *   `delete(_ contact:)` and `decline(_ contact:)` delete as in
            item 15.
    *   `@MainActor @Observable final class LanLinkViewModel: UIEventSink`
        keeps only UI state: `selectedConversationID: UUID?`, `presence`,
        unread counts, typing, active nudge (Tink sound, Dock bounce and
        banner move here from today's `receiveNudge`), errors, drafts,
        pending-key banners, `verifySheetPeerID`. It implements every
        `UIEventSink` method. All receive and send code moves to
        `ConversationService`.

#### 19a. `LanLink/Services/Ordering.swift` (Create)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**: `enum Ordering { static func sorted(_ messages: [Message]) -> [Message] }`
    by `(lamport, senderID, id.uuidString)`. Used by `ChatView` for every
    conversation from Phase 0, so direct chats never change order when
    groups arrive. The late-arrival rule lives only in
    `ConversationService` (item 38). Tested in `LanLinkTests/OrderingTests.swift`
    (Create), extended in Phase 3 (item 42).

#### 20. `LanLink/Views/ContentView.swift`, `LanLink/Views/ChatView.swift`, `LanLink/Views/SidebarView.swift`, `LanLink/Views/AddDeviceView.swift`, `LanLink/Views/MessageBubbleView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   Replace every MAC use with the device ID (contacts) or the
        conversation ID (chats).
    *   `ChatView(conversationID:)` queries `Message.conversationID`,
        sorted with `Ordering.sorted` from Phase 0 (item 40 moves to
        Phase 0 for this; every message has a Lamport number, item 19).
    *   The sidebar footer shows "your ID".
    *   `MessageBubbleView` replaces its 8 uses of `message.isFromMe` with
        `message.senderID == localDeviceID` (environment value, item 15)
        and maps `MessageStatus` in Phase 0:
        *   outgoing `queued` with an attachment and a `fileProgress`
            value → today's `sendingProgressOverlay` (keyed on the
            progress value instead of `.sending`); outgoing `queued`
            otherwise → `clock`;
        *   `sent` → `checkmark`; `delivered` → `checkmark.circle.fill`;
        *   `failed` → `exclamationmark.circle.fill` in red (as today);
        *   `refused` → `nosign` with "Refused by <name>";
        *   incoming `receiving` → today's progress card.

        Item 36 only adds the group tooltip.
    *   **Starting a chat from Nearby.** Selecting a Nearby peer (sidebar or
        radar) calls `MessageRouter.openChat(withPeer:)`; the list shows a
        spinner on that row until it returns, then selects the returned
        conversation ID. A `nil` result shows "Couldn't reach <name>". Nearby
        rows come from `presence` minus peers whose device ID (from the
        router's session table, `session(forPeer:)`) already has a
        `Contact`.
    *   **Connect by IP** (`AddDeviceView`): fields host and optional alias.
        "Connect" calls `MessageRouter.connect(toHost:)`. On success the
        router has already created and pinned the `Contact` with
        `lastKnownAddress = host`; the view sets the alias and opens
        `VerifyView`. On a `nil` result it shows "No LanLink found at
        <host>".
    *   The in-memory `trustWarnings` set is replaced by
        `Contact.pendingPublicKey`; a contact with a pending key shows a
        persistent banner in its chats with "Verify" (opens item 21).
    *   `ContentView` presents `VerifyView` as a sheet whenever
        `viewModel.verifySheetPeerID` is set.

#### 21. `LanLink/Views/VerifyView.swift` (Create)
*   **Type / Scope**: SwiftUI sheet.
*   **Proposed Changes**:
    *   Opened by `/verify`, the banner, or automatically when
        `ui.verifyRequested(peerID:)` fires (an incoming `verifyCommit`).
        If LanLink is not frontmost, `LanLinkViewModel` calls
        `NSApp.requestUserAttention(.criticalRequest)` (Dock bounce) and
        the sheet is already showing when the user returns; the request
        waits for the 60 s verify timeout (author's decision: no system
        notification, so no `UserNotifications` permission).
    *   Owns no verification state. "Verify" calls
        `MessageRouter.startVerify(peerID:)` for the live session (for a
        pending key, the quarantined new-key session; for a request, its
        provisional session) and renders `router.verifications[peerID]` and
        `router.codes[peerID]`. Shows the 4-emoji code large and both peer
        IDs in monospace. On `failed(.mismatch)` it shows "Codes did not
        match — do not trust this key"; on `.timeout` "The other Mac did not
        respond"; on `.disconnected` "Not connected".
    *   Normal contact: "Mark as verified" calls `router.markVerified`,
        which sets `Contact.trust = .verified`.
    *   Request: after a successful run, "Accept" calls
        `router.acceptRequest(deviceID:)`.
    *   Pending key, after a successful run:
        *   **Accept new key** (`router.acceptPendingKey`): pin
          `pendingPublicKey`, set `trust = .verified` (the user has just
          compared codes), clear the pending item, and, if the user is
          admin of any group with this member, queue a new roster;
        *   **Keep old key** (`router.keepOldKey`): add the key to
          `rejectedKeys` (at most the 10 most recent) and clear the
          pending item.
    *   Why: Technical Plan §2, §7, CUJ 3.

#### 22. `LanLinkTests/` (Create)
*   **Type / Scope**: XCTest (hostless).
*   **Proposed Changes**:

    | Test file | What it covers |
    | :--- | :--- |
    | `LanLinkTests/IdentityTests.swift` | Fingerprint vectors; device-ID hash vector; fallback path has the same format; `.found` with corrupt bytes throws `.corrupt`; `.notFound` creates and saves; `.error` throws. |
    | `LanLinkTests/SafetyCodeTests.swift` | Alphabet has 256 unique entries and matches a checked-in SHA-256 of the JSON (constant `expectedAlphabetSHA256` in `SafetyCodeTests.swift`); both sides compute the same code; reveal mismatch fails; changed transcript or nonce changes the code; 60 s timeout. |
    | `LanLinkTests/HandshakeV2Tests.swift` | Both sides derive the same keys; two sessions differ; changing any hello byte changes keys; forged `peerID` fails `validate`; wrong static key fails `ready`; replayed old `hello` plus old sealed frames is rejected. |
    | `LanLinkTests/SealerTests.swift` | Round trip; reordered, repeated or skipped frames fail; counter exhaustion throws. |
    | `LanLinkTests/WireProtocolTests.swift` | Golden fixtures `LanLinkTests/Fixtures/wire-v2/hello.json`, `ready.json`, `message.json`, `roster.json`, `epochSync.json` decode; unknown `PacketType` and `PayloadKind` decode as `.unknown`; missing `isWhisper`/`sentAt` decode with defaults; `Capability.required(for:)` table. |
    | `LanLinkTests/RouterKeyTests.swift` | Using a fake `SessionTransport`: a stranger's message creates a request with a provisional key and no pin; a request's key change replaces the provisional key; `openChat`, `acceptRequest` and `connect(toHost:)` each pin; sending never uses an unpinned session; pinned key allowed; new key on a contact is quarantined with one pending item; payloads dropped except `verify*`; a second new key within 24 h does not replace the pending one; Keep records the rejected key and closes later sessions; state survives a new `ModelContext`. |
    | `LanLinkTests/VerifyFlowTests.swift` | Router with two fake transports: `verify*` crosses a quarantined and a provisional session; the higher-peer-ID side starting first still completes; simultaneous `verifyCommit` resolves to the lower peer ID; the timeout fires after 60 s of injected time; both sides show the same code. |
    | `LanLinkTests/DuplicateTests.swift` | Repeated (conversationID, senderID, id) dropped and re-acked, never overwritten; same `id` from another sender dropped. |
    | `LanLinkTests/FileTransferTests.swift` | `FileDecision` for pinned / unknown / provisional / quarantined / group size / already-have; the receiver creates no assembler before `fileReply(accept)` and drops chunks for unknown transfers; the sender sends no chunk before `accept`, stops on `refuse` and `alreadyHave`, and fails after 10 s without a reply; assembler rejects oversize, out-of-order and stalled transfers. All file I/O under `AppPaths(base: <temp>)`. |
    | `LanLinkTests/StoreTests.swift` | Using `AppPaths(base: <temp>)`: `StoreSetup.moveV1StoreIfPresent` moves `default.store`, its `-wal`/`-shm` and `Attachments/` into `backups/v1-…`, and `openContainer` opens empty; a corrupt `LanLink-v2.store` makes `openContainer` throw and `backUpV2Store` + `openContainer` then succeed. |
    | `LanLinkTests/PeerConnectionTests.swift` | Over a loopback pair: refuses `proto < 2`, its own peer ID, its own device ID in `ready`, a different peer ID on an expected-peer dial, a `ready` whose transcript does not match; skips an undecodable sealed payload without closing; `encodeBody` throws `.oversized` past `maxFrameLength`. |
    | `LanLinkTests/ConversationServiceTests.swift` | With a fake router: `send` sets `queued` → `sent` → `delivered` on ack and `failed` after 10 s; `sendFile` rejects a folder, an oversize and an empty file with the right banner text; `receive` creates the direct conversation and a request; Lamport is set on direct messages; Requests caps; Decline deletes messages and attachment files. |
    | `LanLinkTests/ModelTests.swift` | `Conversation.directID` vector (two fixed device IDs → a fixed UUID) and symmetry; enum raw-value round trips. |
    | `LanLinkTests/LoopbackTests.swift` | Two `SessionManager` instances (`port: 0`, `advertise: false`, `browse: false`, `InMemoryKeyStore`, injected device IDs) dial `boundPort` on `127.0.0.1`: handshake, message, ack, close; simultaneous dial keeps one session; a 1 MB file transfers with pacing. |

#### 22a. `LanLink/Views/RequestsView.swift`, `LanLinkTests/RequestsTests.swift` (Create); `LanLink/Views/SidebarView.swift`, `LanLink/Services/ConversationService.swift` (Modify)
*   **Type / Scope**: SwiftUI + Swift.
*   **Proposed Changes**:
    *   A collapsed "Requests (n)" row at the bottom of the sidebar opens
        `RequestsView`: each request's name, first message and Accept /
        Decline.
    *   Request creation itself is in `ConversationService.receive`
        (item 19); this item adds the list, the caps and Accept/Decline.
        Requests make no sound, notification or badge
        (`ui.incomingMessage(isRequest: true)` is ignored by the view
        model).
    *   Caps (G12): at most 20 request contacts and 50 messages per request,
        text only, at most 4096 UTF-8 bytes each (longer text is cut at the
        last whole character before the limit). Nudges and typing from
        requests are dropped (item 11a). Over a cap,
        the oldest request (or its oldest message) is deleted first.
    *   `MessageRouter`'s `FileApprover` returns `refuse` for requests (item
        11a); `RosterReducer` (Phase 3) rejects rosters from requests.
    *   Accept: `MessageRouter.acceptRequest(deviceID:)` (pins the
        provisional key). Decline: `ConversationService.decline` deletes the
        contact, its direct conversation, its messages and their attachment
        files.
    *   Moved to Phase 0 (author's decision), because keys are pinned only
        on user action: a stranger's first message must be acceptable from
        the first build.
    *   Tests: `LanLinkTests/RequestsTests.swift` (Create) covers the caps,
        truncation, refused files, Accept and Decline.

### Phase 1: Ship 1:1 to friends

#### 23. `scripts/make_icon.swift` (Create) and `LanLink/Resources/Assets.xcassets/AppIcon.appiconset/*` (Create)
*   **Type / Scope**: Script + asset catalog.
*   **Proposed Changes**:
    *   The script draws three concentric radar rings and a dot on a dark
        gradient with Core Graphics.
    *   It writes `icon_16x16.png`, `icon_16x16@2x.png`, and likewise for 32,
        128, 256 and 512 (10 files), plus `Contents.json`.
    *   Run once by hand; the PNGs are committed.
    *   `project.yml` adds the asset catalog and
        `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.

#### 24. `project.yml` (Modify)
*   **Type / Scope**: Build configuration.
*   **Proposed Changes**:
    *   `packages: Sparkle: { url: https://github.com/sparkle-project/Sparkle, exactVersion: "2.6.4" }`
        and a dependency on product `Sparkle` in the app target. The exact
        pin lets the release job download the matching tools (item 30).
    *   `CURRENT_PROJECT_VERSION: "1"` locally; CI passes
        `CURRENT_PROJECT_VERSION=$((1000 + GITHUB_RUN_NUMBER))` (§12).
    *   `MARKETING_VERSION` stays in `project.yml`; the release job checks
        that the pushed tag equals `v$MARKETING_VERSION` and fails
        otherwise.
    *   Release configuration: `CODE_SIGN_STYLE: Manual`,
        `CODE_SIGN_IDENTITY: "LanLink Self-Signed"`; Debug keeps automatic
        local signing.

#### 25. `LanLink/Resources/Info.plist` and `LanLink/Resources/LanLink.entitlements` (Modify)
*   **Type / Scope**: App metadata and entitlements.
*   **Proposed Changes**:
    *   Info.plist: `SUFeedURL` =
        `https://github.com/Nabhyaraj-Sonagara/LanLink/releases/latest/download/appcast.xml`;
        `SUPublicEDKey` = the public key printed by Sparkle's
        `generate_keys`; `SUEnableInstallerLauncherService = YES`;
        `SUEnableAutomaticChecks = YES`; `SUScheduledCheckInterval = 86400`.
    *   Entitlements: add
        `com.apple.security.temporary-exception.mach-lookup.global-name`
        with `$(PRODUCT_BUNDLE_IDENTIFIER)-spks` and
        `$(PRODUCT_BUNDLE_IDENTIFIER)-spki`. `network.client`, already
        present, covers Sparkle's downloads.
    *   Why: Sparkle's documented sandbox setup.

#### 26. `LanLink/App/Updater.swift` (Create) and `LanLink/App/LoginItem.swift` (Create)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `@Observable final class Updater` wraps
        `SPUStandardUpdaterController(startingUpdater: true, …)`, exposes
        `checkForUpdates()` and `automaticallyChecksForUpdates`, and is put
        in the SwiftUI environment for the menu command, Settings and the
        `/updates` command.
    *   `@Observable final class LoginItem`: `isEnabled` reads
        `SMAppService.mainApp.status == .enabled`; `setEnabled(_:)` calls
        `register()` / `unregister()` and shows the error's
        `localizedDescription`; on `.requiresApproval` it shows a button
        that calls `SMAppService.openSystemSettingsLoginItems()`.

#### 27. `LanLink/App/LanLinkApp.swift` and `LanLink/Views/SettingsView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   `CommandGroup(replacing: .appInfo)` calls
        `NSApp.orderFrontStandardAboutPanel(options:)` with credits holding
        "your ID" and "End-to-end encrypted, local network only".
        `CommandGroup(after: .appInfo)` adds "Check for Updates…".
    *   Settings gains a "General" tab: Launch at login (off by default),
        Automatically check for updates, version and build.

#### 28. Spike: self-signed signing, Keychain, Sparkle and IOKit (Task, no file)
*   **Type / Scope**: Manual test, before items 29–31.
*   **Proposed Changes**: on macOS 14, 15 and 26:
    1.  Build v2.0.0 (`MARKETING_VERSION=2.0.0 CURRENT_PROJECT_VERSION=1001`)
        and v2.0.1 (`MARKETING_VERSION=2.0.1 CURRENT_PROJECT_VERSION=1002`)
        locally with the Release configuration and the self-signed
        certificate. The build numbers must differ, because Sparkle compares
        `CFBundleVersion`. Put the v2.0.1 DMG and an
        `appcast.xml` on a draft GitHub release; point a spike build's
        `SUFeedURL` at it.
    2.  Install v2.0.0 from a quarantined DMG and approve "Open Anyway".
        Screenshot each step (item 33). Record Gatekeeper's exact wording.
    3.  Update to v2.0.1 through Sparkle.
    4.  Record, with the action for each result:

        | Observation | If yes | If no |
        | :--- | :--- | :--- |
        | Update installs | continue | Q2 fails: stop Phase 1 and reopen Technical Plan §12 |
        | Peer ID unchanged after update | continue | Q1 fails: add `FileKeyStore` (item 3) and repeat the spike |
        | "Open Anyway" not needed again after update | continue | document the extra step in the README; continue |
        | `IOPlatformUUID` readable in the sandbox | continue | Q3: the UserDefaults fallback is used; note it in Risks |

    5.  Write the results into the design's Open Questions
        (`docs/designs/lanlink-v2.md`, Modify). Rows 1 and 2 must pass
        before item 30 runs; rows 3 and 4 only change docs.

#### 29. `.github/workflows/ci.yml` (Create)
*   **Type / Scope**: GitHub Actions.
*   **Proposed Changes**: on pull request and push, `runs-on: macos-15`:
    1.  `sudo xcode-select -s /Applications/Xcode_16.2.app` (pins Xcode);
        `brew install xcodegen jq`; `xcodegen generate`.
    2.  `xcodebuild test -scheme LanLink -destination 'platform=macOS'
        -enableCodeCoverage YES -resultBundlePath build/tests.xcresult
        CODE_SIGNING_ALLOWED=NO`.
    3.  `scripts/check_coverage.sh build/tests.xcresult` (item 29a).

#### 29a. `scripts/check_coverage.sh` (Create)
*   **Type / Scope**: Shell script.
*   **Proposed Changes**: runs `xcrun xccov view --report --json` on the
    result bundle and reads it with `jq`, using **only the entries under the
    `LanLinkTests` target** (the app sources are compiled into the test
    bundle, so the app target's copy of the same files always shows 0%). It
    fails if line coverage is below 90% for any of `HandshakeV2.swift`,
    `Sealer.swift`, `SafetyCode.swift`, `MessageRouter.swift`,
    `Ordering.swift` or `RosterReducer.swift` (from Phase 3). Files not yet
    present are skipped.

#### 30. `.github/workflows/release.yml` and `scripts/ExportOptions.plist` (Create)
*   **Type / Scope**: GitHub Actions.
*   **Proposed Changes**: on a `v*` tag push, `runs-on: macos-15`,
    `environment: release` (requires the author's approval, Technical
    Plan §12), `permissions: contents: write` (needed by `gh release
    create`):
    1.  Pin Xcode as in item 29. Check the tag equals
        `v$MARKETING_VERSION`, reading it with
        `yq '.targets.LanLink.settings.base.MARKETING_VERSION' project.yml`
        (`brew install yq`).
    2.  `brew install xcodegen create-dmg`; `xcodegen generate`.
    3.  Temporary keychain: `security create-keychain -p "$KC_PW"
        build.keychain`; `security import cert.p12 -k build.keychain -P
        "$SIGNING_CERT_PASSWORD" -T /usr/bin/codesign`; `security
        set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PW"
        build.keychain`; `security list-keychains -d user -s build.keychain
        login.keychain`. `cert.p12` is decoded from secret
        `SIGNING_CERT_P12` (base64); `KC_PW` is a random value made in the
        job.
    4.  `xcodebuild archive -scheme LanLink -configuration Release
        -archivePath build/LanLink.xcarchive
        CURRENT_PROJECT_VERSION=$((1000 + GITHUB_RUN_NUMBER))`.
    5.  `xcodebuild -exportArchive -archivePath build/LanLink.xcarchive
        -exportPath build/export -exportOptionsPlist
        scripts/ExportOptions.plist`, where `ExportOptions.plist` sets
        `method = mac-application`, `signingStyle = manual`,
        `signingCertificate = "LanLink Self-Signed"`.
    6.  `codesign --verify --deep --strict`.
    7.  `create-dmg --volname LanLink --app-drop-link 400 120
        build/LanLink-<MARKETING_VERSION>.dmg build/export/LanLink.app`.
    8.  Download `Sparkle-2.6.4.tar.xz` from Sparkle's GitHub release (the
        version pinned in item 24) and run `bin/generate_appcast
        --ed-key-file -` with the `SPARKLE_ED_PRIVATE_KEY` secret on stdin
        and
        `--download-url-prefix https://github.com/Nabhyaraj-Sonagara/LanLink/releases/download/<tag>/`.
    9.  `gh release create <tag>` with the DMG and `appcast.xml`.
    10. Delete the temporary keychain in an `if: always()` step.
    11. For the v2.0.0 tag only: run the exported app once with
        `--lanlink-write-fixture-store <dir>` (a launch argument handled in
        `AppModel.boot`) to write a store with 2 contacts and 5 messages,
        and commit it to `LanLinkTests/Fixtures/store-v2.0.0/` (item 14) in
        a follow-up PR.

#### 31. `docs/RELEASING.md` (Create)
*   **Type / Scope**: Docs.
*   **Proposed Changes**:
    *   Creating the self-signed code-signing certificate in Keychain
        Access (Certificate Assistant → Code Signing, 20-year validity),
        exporting the `.p12`.
    *   Running Sparkle `generate_keys`; the private key is backed up in a
        password manager and the GitHub secret created from it.
    *   Creating the `release` environment with the author as required
        reviewer.
    *   The list of secrets; how to bump `MARKETING_VERSION` and tag.
    *   Lost key → every friend reinstalls by hand; leaked key → rotate and
        ask friends to reinstall.

#### 32. `README.md` (Modify)
*   **Type / Scope**: Docs.
*   **Proposed Changes**:
    *   New "Install" section first: download the DMG, drag the app to
        Applications, then "Open Anyway", with the screenshots from item 33.
    *   The Build section moves below it and mentions `xcodegen generate`
        and the `LanLink` scheme.
    *   MAC wording becomes "your ID" and `/verify`; the security model
        section describes handshake v2.

#### 33. `docs/images/open-anyway-1.png`, `docs/images/open-anyway-2.png`, `docs/images/open-anyway-3.png` (Create)
*   **Type / Scope**: Images.
*   **Proposed Changes**: screenshots taken by the author on macOS 15
    during the spike (item 28).

#### 34. (Moved)
*   **Type / Scope**: none.
*   **Proposed Changes**: the Requests gate moved to Phase 0 as item 22a.

### Phase 2: Reliability

#### 35. `LanLink/Networking/MessageRouter.swift` and `LanLink/Services/ConversationService.swift` (Modify: durable outbox)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   Replaces the Phase 0–1 in-memory pending list with `OutboxItem`
        rows. `router.send` keeps its signature but now enqueues and returns
        `true` once the row is written; `ConversationService` sets the
        message `queued` and later status changes come from the rows
        (`ConversationService.setStatus` is called by the router when a
        row changes). `ConversationService.sendFile` calls
        `router.enqueueFile` instead of `router.sendFile`.
    *   `enqueue(_ payload: SecurePayload, messageID: UUID?, conversationID: UUID?, recipients: [String])`
        writes one row per recipient with `payload` = the encoded
        `SecurePayload` and `kind` from it.
    *   `trySend(row)`, in order (each attempt does `attempts += 1`):
        1.  If the peer's caps lack
            `Capability.required(for:isRoomConversation:)` → state
            `needsUpdate`.
        2.  If the recipient's contact has a pending key and no session with
            the pinned key is live → stay `waiting` (rows are never sent to
            the new key).
        3.  `transport.send` succeeds → `sent`; fails → stays `waiting`.
        4.  For file rows, `FileSendResult` `.delivered` / `.alreadyHad` →
            `acked`; `.refused` → `cancelled` (message `refused`, never
            resent); `.failed` → stays `waiting`.
    *   On `sessionOpened` (after the Phase 0 pin check):
        1.  if the peer has `groups`, run the `epochSync` exchange of
            Technical Plan §7 (send, wait at most 5 s, cancel rows to
            members outside the higher-epoch roster, pause groups where the
            peer's epoch is higher);
        2.  send that peer's `waiting`, `sent` and `needsUpdate` rows in
            `createdAt` order, re-checking caps.
    *   `blocked` is set on rows for a paused group (step 1). It is cleared,
        and the rows sent, when the admin's newer roster arrives or when an
        `epochSync` from the admin shows the epoch this Mac holds is
        current (Technical Plan §7).
    *   On `ack` from the row's recipient: state `acked`; recompute
        `Message.status` (§5 rules).
    *   Reconnect timer: every 30 s, for each contact with waiting rows,
        `transport.dial` if it is visible, else `transport.connect` to
        `lastKnownAddress` if it has one ("IP-added" means
        `lastKnownAddress != nil`).
    *   An hourly timer and a check at launch mark rows older than 7 days
        `expired`.
    *   File rows call `transport.sendFile`, one recipient at a time per
        file.
    *   Why: Technical Plan §6, Goal G7.

#### 36. `LanLink/Views/MessageBubbleView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**: group messages show a tooltip "Delivered to n of m"
    on the status glyph. A row in `needsUpdate` shows the glyph for
    `queued` with tooltip "<name> needs to update LanLink"; `blocked`
    shows `queued` with tooltip "Waiting for the group admin".

#### 37. `LanLinkTests/OutboxTests.swift` (Create)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**: with a fake `SessionTransport`: queued while
    offline, sent and acked on reconnect; a row survives a new
    `ModelContext` (relaunch) and is rebuilt from `payload`; `sent` with no
    ack is resent next session; ack from a non-recipient ignored; 7-day
    expiry; `needsUpdate` when the peer lacks the capability; a refused
    file row becomes `cancelled` and is never resent; with an injected
    clock, a row is sent within 30 s of the peer becoming reachable both by
    Bonjour and by `lastKnownAddress` (G7).

### Phase 3: Groups

#### 38. `LanLink/Services/ConversationService.swift`, `LanLink/Networking/MessageRouter.swift`, `LanLink/ViewModels/LanLinkViewModel.swift` (Modify: groups)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   `createGroup(title: String, members: [String]) throws(GroupError) -> Conversation`
        with `enum GroupError: Error { case notAContact(String), tooManyMembers }`
        (contacts only, at most 7 others). It creates the `Conversation`
        (`epoch = 1`, `adminID` = this Mac) and enqueues the roster to every
        member.
    *   `addMember(_ deviceID: String, to: Conversation)` (admin only): bump
        `epoch`, enqueue the new roster to all members including the new
        one, insert "You added <name>".
    *   `removeMember(_ deviceID: String, from: Conversation)` (admin only):
        bump `epoch`, enqueue the roster to all current members plus the
        removed one, cancel this Mac's rows to the removed member, insert a
        system line.
    *   `leave(_ conversation: Conversation)`: mark read-only and enqueue a
        `leave` payload to the admin.
    *   `send(text:whisper:in:)`, `sendFile(url:in:)` (25 MB for groups),
        `sendNudge(in:all:)`.
    *   `receive` routes group payloads: roster via `RosterReducer`;
        `leave` at the admin → `removeMember`; messages from senders not in
        the current roster dropped.
    *   Lamport: on send `conversation.lamport + 1`; on receive
        `max(own, received)`. `arrivedLate` is set if the received lamport
        is below the highest lamport already in the conversation.
    *   System lines (`Message.systemEvent`): "Ana added Ben (key vouched
        for by Ana)", "Ben was removed", "You were removed", "Ben left".
    *   `MessageRouter`: passes `roster` and `leave` to
        `conversations.receive`; checks group messages' sender against the
        roster through `conversations.isMember(_:of:)` before saving; uses
        `ui` for group typing.
    *   `LanLinkViewModel`: unread counts and typing keyed by conversation
        ID instead of device ID; `selectedConversationID` can be a group.

#### 39. `LanLink/Services/RosterReducer.swift` (Create)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**:
    *   ```swift
        struct RosterContext {
            let senderDeviceID: String
            let senderSessionKey: Data
            let senderIsContact: Bool
            let pinnedAdminKey: Data?     // nil for a new group
            let current: (epoch: Int, adminID: String, memberIDs: [String])?
            let localDeviceID: String
        }
        enum RosterDecision { case reject(RosterRejection), create,
                              update(added: [String], removed: [String]), removedSelf }
        static func apply(_ roster: RosterPayload, _ ctx: RosterContext) -> RosterDecision
        ```
    *   ```swift
        enum RosterRejection: Error, Equatable {
            case senderNotContact, senderNotAdmin, adminChanged,
                 wrongAdminKey, staleEpoch, tooManyMembers, localDeviceMissing
        }
        ```
    *   Checked in this order:
        *   `senderNotContact`: the sender is a request or unknown;
        *   `senderNotAdmin`: `roster.adminID != senderDeviceID` (for new
            **and** existing groups, so a new roster cannot name a different
            admin);
        *   `adminChanged`: existing group and `current.adminID !=
            roster.adminID`;
        *   `wrongAdminKey`: existing group and `senderSessionKey !=
            pinnedAdminKey`;
        *   `staleEpoch`: existing group and `roster.epoch <= current.epoch`;
        *   `tooManyMembers`: more than 8 members;
        *   `localDeviceMissing`: a **new** group whose members do not
            include `localDeviceID` (an existing group without it is
            `.removedSelf`, not a rejection).
    *   `ConversationService` applies the decision: creates
        `introducedBy` contacts (not for rooms); a roster key that differs
        from a user's pin becomes a pending key and never overwrites it;
        cancels outbox rows to removed members.

#### 40. `LanLink/Services/Ordering.swift` (No change in Phase 3)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**: created in Phase 0 (item 19a); groups use it
    unchanged.

#### 41. `LanLink/Views/ConversationComposerView.swift`, `LanLink/Views/GroupInfoView.swift` (Create); `LanLink/Views/SidebarView.swift`, `LanLink/Views/ChatView.swift`, `LanLink/Views/MessageBubbleView.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   Composer sheet: title and contact picker (up to 7). Phase 5 adds a
        Room option that opens `RoomComposerView` (item 46).
    *   Group info: members with verified / unverified / pending-key /
        needs-update badges; admin-only Add (contact picker) and Remove
        (with the "they keep what they already received" dialog); Leave.
    *   The sidebar lists conversations sorted by `lastActivityAt`.
    *   Group bubbles show the sender's name above each run of messages;
        `arrivedLate` shows a small "arrived late" label; `systemEvent`
        messages render as centred grey lines.

#### 42. `LanLinkTests/RosterReducerTests.swift`, `LanLinkTests/GroupLoopbackTests.swift` (Create); `LanLinkTests/OrderingTests.swift` (Modify)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**: every `RosterRejection` case; removed member receives
    nothing after the epoch bump; `epochSync` timeout, non-`groups` peer,
    and pause-until-admin; same order on 3 instances after random delays;
    `arrivedLate`; Lamport max on receive; three loopback `SessionManager`s:
    create, message, remove, leave.

### Phase 4: Command palette

#### 43. `LanLink/Commands/CommandRegistry.swift`, `LanLink/Commands/AppServices.swift` (Create); `LanLink/App/Updater.swift`, `LanLink/App/AppModel.swift` (Modify)
*   **Type / Scope**: Swift, main actor.
*   **Proposed Changes**:
    *   `AppServices.swift` defines only protocols, so the Commands folder
        compiles in the hostless test target without Sparkle or `LanLink/App`:
        ```swift
        @MainActor protocol ChatActions: AnyObject {           // ConversationService
            func sendNudge(in: UUID, all: Bool); func sendWhisper(_ text: String, in: UUID)
            func createGroup(title: String, members: [String]) throws -> Conversation
            func addMember(_ deviceID: String, to: UUID); func removeMember(_ deviceID: String, from: UUID)
            func leave(_ conversationID: UUID); func endRoom(_ conversationID: UUID)
        }
        @MainActor protocol TrustActions: AnyObject {          // MessageRouter
            func startVerify(peerID: String); func acceptPendingKey(deviceID: String)
            func keepOldKey(deviceID: String); func acceptRequest(deviceID: String)
            func declineRequest(deviceID: String)
        }
        @MainActor protocol UpdateChecking: AnyObject { func checkForUpdates() }   // Updater
        struct AppServices { let chat: ChatActions; let trust: TrustActions
                             let updates: UpdateChecking; let contacts: () -> [Contact] }
        ```
        `AppModel` builds `AppServices` from the real objects; tests pass
        fakes. `Updater` adds `: UpdateChecking`.
    *   ```swift
        struct CommandContext {
            let conversation: Conversation?   // current chat, if any
            let contact: Contact?             // its contact, for direct chats
            let isAdmin: Bool                 // this Mac is the group's admin
            let peerOnline: Bool              // a pinned session to the contact exists
            let services: AppServices
        }
        enum CommandEffect { case none, showError(String), openSheet(Sheet),
                             selectConversation(UUID), setSidebarMode(SidebarMode) }
        enum Sheet { case filePicker, groupComposer, roomComposer(durationSeconds: Int?),
                     verify(peerID: String), requests, settings, chooseContact(commandID: String) }
        struct Command {
            let id: String; let title: String; let keywords: [String]
            let slash: String?
            let isAvailable: (CommandContext) -> Bool
            let run: (CommandContext, _ argument: String) -> CommandEffect
        }
        ```
        Commands never touch views. They return a `CommandEffect`;
        `CommandPaletteView` / `ChatView` handle it: `openSheet(.settings)`
        calls SwiftUI's `openSettings` action there, the other sheets set
        `viewModel.activeSheet`.
    *   Commands, effects and availability:

        | Command | Available when | Effect |
        | :--- | :--- | :--- |
        | `/nudge [@all]` | a conversation is open and `peerOnline` (direct) or any member online (group, `@all`) | `chat.sendNudge` → `.none` |
        | `/whisper <text>` | a conversation is open and text is not empty | `chat.sendWhisper` → `.none` |
        | `/send` | a conversation is open | `.openSheet(.filePicker)` |
        | `/group` | always | `.openSheet(.groupComposer)` |
        | `/members add\|remove <name>` | a group is open and `isAdmin` | `chat.addMember` / `removeMember` → `.none` |
        | `/leave` | a group is open and not `isAdmin` | `chat.leave` → `.none` |
        | `/room [duration]` | always | `.openSheet(.roomComposer(durationSeconds:))` |
        | `/room end` | a room this Mac created is open | `chat.endRoom` → `.none` |
        | `/verify` | a direct chat or request is open and a session exists | `.openSheet(.verify(peerID:))` |
        | `/key accept\|keep` | the open contact has a pending key and its verify state is `.done` | `trust.acceptPendingKey` / `keepOldKey` → `.none` |
        | `/requests [accept\|decline <name>]` | always (bare form); a request exists (with an argument) | `.openSheet(.requests)` or `trust.acceptRequest` / `declineRequest` → `.none` |
        | `/radar` | always | `.setSidebarMode(.radar)` |
        | `/updates` | always | `services.updates.checkForUpdates()` → `.none` |
        | `/settings` | always | `.openSheet(.settings)` |

        A command that is not available is shown greyed in the palette with
        the reason (for example "Only the group admin can do this").
    *   Targets: `<name>` is matched against contacts' display names with
        the same matcher as the palette; no name means the open
        conversation's contact; an ambiguous or missing name returns
        `.openSheet(.chooseContact(commandID:))`.
    *   `func match(_ query: String) -> [Command]`: case-insensitive
        subsequence match on the title **and each keyword**; ranked by
        earliest match start (any field), then title length.
    *   Duration grammar for `/room`: `<n>m` or `<n>h`, one unit only
        (`90m` yes, `1h30m` no), from 5 minutes to 12 hours. A bare `/room`
        has no duration: the room lasts until its creator ends it or leaves
        (G9).

#### 44. `LanLink/Views/CommandPaletteView.swift`, `LanLink/Views/SlashSuggestionsView.swift` (Create); `LanLink/Views/ContentView.swift`, `LanLink/Views/ChatView.swift`, `LanLink/ViewModels/LanLinkViewModel.swift`, `LanLink/App/LanLinkApp.swift`, `LanLink/Theme/Theme.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   The palette is an overlay on `ContentView`, opened by a
        `CommandGroup` menu item "Command Palette" (⌘K).
    *   It lists conversations and commands together; the top result is
        selected first; arrow keys move the selection; Enter runs it; Esc
        closes. The view applies the returned `CommandEffect`.
    *   `ChatView` shows `SlashSuggestionsView` above the input when the
        draft starts with `/`; Enter runs the command with the rest of the
        line as its argument.
    *   `LanLinkViewModel` gains `activeSheet: Sheet?`, `sidebarMode:
        SidebarMode` (`.list`, `.radar`) and `paletteVisible: Bool`.
    *   The whisper toggle and nudge button stay. No toolbar items are added.
    *   `Theme.swift` adds `Font.lanlinkMono`
        (`.system(.body, design: .monospaced)`).

#### 45. `LanLinkTests/CommandRegistryTests.swift` (Create)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**: with fake `ChatActions`, `TrustActions` and
    `UpdateChecking`: match ranking including keywords; duration grammar
    (valid, invalid, bounds, bare `/room` = no limit); every row of the
    availability table above; target resolution by name, including the
    ambiguous case; each command's `CommandEffect`.

### Phase 5: Rooms

#### 46. `LanLink/Services/RoomStore.swift`, `LanLink/Views/RoomChatView.swift`, `LanLink/Views/RoomComposerView.swift` (Create); `LanLink/App/AppDelegate.swift`, `LanLink/Services/ConversationService.swift`, `LanLink/Networking/MessageRouter.swift`, `LanLink/Views/ContentView.swift`, `LanLink/Views/SidebarView.swift`, `LanLink/ViewModels/LanLinkViewModel.swift` (Modify)
*   **Type / Scope**: Swift + SwiftUI.
*   **Proposed Changes**:
    *   ```swift
        struct RoomMessage: Identifiable { let id: UUID; let senderID: String
                                           let text: String; let lamport: Int }
        struct Room { let id: UUID; let creatorID: String
                      var members: [RosterMember]      // includes keys = room-scoped pins
                      let endsAt: Date?                // nil = until the creator ends or leaves
                      var messages: [RoomMessage] }
        @Observable @MainActor final class RoomStore { var rooms: [UUID: Room] }
        ```
        Nothing is `@Model`; nothing is written to disk. `endsAt` is the
        local time of receipt plus `durationSeconds`, or `nil`.
    *   **Creating:** `RoomComposerView` (opened by `/room` and by the Room
        option of the group composer, item 41) picks up to 7 contacts and an
        optional duration, then calls
        `ConversationService.createRoom(members: [String], durationSeconds: Int?) -> UUID`,
        which creates the `Room` locally and sends the roster with
        `router.sendLive` to each chosen contact that has the `rooms`
        capability. Contacts without it are listed as "can't join (needs
        update)" and are not sent the roster.
    *   **Receiving a room roster** (`isRoom = true`): accepted only if the
        sender is a non-request contact, the roster's `adminID` equals the
        sender's device ID, and the local device ID is in the members; it
        creates or updates a `Room` (it does not use `RosterReducer`, which
        works on persisted conversations).
    *   **Room-scoped pins:** `MessageRouter` checks room payloads against
        the `Room.members` key for the sender instead of the contact pin,
        and `sendLive` to a co-member who is not a contact uses the session
        whose key equals that member's roster key (dialing it via
        `transport.dial` if it is visible). `isRoomConversation` for
        `Capability.required` is `roomStore.rooms[id] != nil`.
    *   **Routing:** a message whose `conversationID` is a key in
        `RoomStore.rooms` goes to the room; a message whose
        `conversationID` matches neither a persisted conversation nor a
        room is dropped.
    *   Room payloads are sent with `router.sendLive` (no outbox) and are
        not acked; a send that finds no session marks that bubble "not
        delivered" (Risks).
    *   **Ending** (4 triggers): `/room end` sends `roomEnd`; the local
        `endsAt` passes (1 s timer, rooms with an end time only); no
        session to the creator has existed for 30 s after its
        `sessionClosed`; or the creator quits.
        On quit, `AppDelegate.applicationShouldTerminate` (reaching the
        services through its `weak var app: AppModel?`, item 17) returns
        `.terminateLater`, sends `roomEnd` for rooms this Mac created,
        waits at most 1 s, then calls
        `NSApp.reply(toApplicationShouldTerminate: true)`. A creator that
        crashes is covered by the 30 s rule.
    *   `RoomChatView`: text only, countdown ring (`Gauge`) when `endsAt`
        is set ("Until <name> leaves" otherwise), and the label "LanLink
        won't keep this. Others can still screenshot." File drop and
        whisper are turned off. Room messages post no sounds, badges or
        notifications.
    *   `ContentView` shows `RoomChatView` when `selectedConversationID` is
        a room; `SidebarView` lists active rooms above conversations;
        `LanLinkViewModel` holds the room selection.
    *   Why: Technical Plan §9.

#### 47. `LanLinkTests/RoomTests.swift` (Create)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**: a room ends by each of the 4 triggers (`roomEnd`,
    `endsAt`, 30 s without a session to the creator, quit); a room with no
    duration ends only by the other three; afterwards `RoomStore` is empty
    and the SwiftData store has no row with the room's ID; room payloads
    never create `OutboxItem` rows; rosters from requests and rosters that
    omit the local device are refused; a co-member who is not a contact is
    reachable only over a session matching its roster key.

### Phase 6: Radar

#### 48. `LanLink/Views/RadarView.swift`, `LanLink/Support/RadarLayout.swift`, `LanLinkTests/RadarLayoutTests.swift` (Create); `LanLink/Views/SidebarView.swift`, `LanLink/ViewModels/LanLinkViewModel.swift` (Modify)
*   **Type / Scope**: SwiftUI.
*   **Proposed Changes**:
    *   `Canvas` draws 3 rings: connected, visible, recently seen (contacts
        with `lastSeenAt` in the last 24 h and non-contacts in the router's
        in-memory last-seen map).
    *   Each dot's angle = `RadarLayout.angle(peerID:)` = (first 4 hex
        characters of the peer ID read as a `UInt16`) / 65536 × 360°, in
        `LanLink/Support/RadarLayout.swift` (Create, pure; in `Support` so the
        test target compiles it; tested in
        `LanLinkTests/RadarLayoutTests.swift`, Create). Labels: alias or device
        name for contacts, Bonjour name for others.
    *   A dot pulses briefly when a payload arrives; with
        `accessibilityReduceMotion` the pulse is off.
    *   Clicking a dot calls `MessageRouter.openChat(withPeer:)` (item 20).
        Contacts' dots accept file drops (`.dropDestination(for: URL.self)`)
        and send through `ConversationService.sendFile`.
    *   The List/Radar switch at the top of the sidebar (G10) and `/radar`
        set `viewModel.sidebarMode`.
    *   Why: Technical Plan §11.

### Verification Plan

*   **Compilation/Build**: `xcodegen generate && xcodebuild build -scheme
    LanLink -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO` on
    GitHub Actions `macos-15` with Xcode 16.2 (item 29) and on the author's
    Mac.
*   **Unit Tests**: the item 29 command (`xcodebuild test … -enableCodeCoverage
    YES -resultBundlePath build/tests.xcresult CODE_SIGNING_ALLOWED=NO`) on
    every PR; covers items 22, 22a, 19a, 37, 42, 45, 47 and 48.
*   **Compiler strictness**: `SWIFT_STRICT_CONCURRENCY=complete` and
    `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` on both targets (item 1).
*   **Test Coverage Requirement**: 90%+ line coverage for the files listed
    in item 29a, measured on the `LanLinkTests` target and enforced by
    `scripts/check_coverage.sh` in CI.
*   **E2E/Integration**:
    *   loopback tests (items 22, 42) run in CI;
    *   manual checks on 2–3 real Macs at the end of each phase, following
        the CUJ map at the top of this plan;
    *   the Phase 1 spike (item 28): rows 1 and 2 must pass before the first
        release.
*   **Goal coverage notes**: G6 is met at v2.0.0 only in its recovery half
    (`StoreTests`); its migration half is tested with the first V3 schema
    against `LanLinkTests/Fixtures/store-v2.0.0/` (item 14). G7's 30 s
    bound is tested in `OutboxTests` with an injected clock (item 37).
