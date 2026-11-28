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
| `SessionManager` | Transport only: Bonjour advertising and browsing, dialing, the set of live sessions, heartbeat and presence. Knows nothing about contacts, pins or the outbox. | network queue |
| `MessageRouter` | Delivery policy: checks the session's key against the contact's pinned key, decides whether a payload goes now, waits in the outbox, or is blocked; sends and handles acks; streams files from disk. | main actor |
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
*   `sessionOpened(peerID, deviceID, name, publicKey, caps, address)`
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
*   To limit who sees it, the device ID and the display name travel only
    inside the sealed `ready` message (§3), never in plaintext and never in
    the Bonjour broadcast.
*   The peer ID *is* in the Bonjour broadcast, so it is a stable identifier
    visible to everyone on the network. This is listed in Risks.

Rules that follow from this:

*   **A peer cannot claim a peer ID it does not own.** A received `hello` is
    rejected unless its `peerID` equals the fingerprint of the public key in
    the same packet. The handshake (§3) then proves the sender holds the
    matching private key.
*   **Each contact pins one key.** A contact stores the device ID and the
    public key seen on first contact (trust on first use, as today).
*   **A different key for a known device ID is a pending item, not a frozen
    contact.** If a session's `ready` names a known device ID but its key
    differs from the pinned one (for example after the contact reinstalled
    macOS, or an impostor claims that device ID), LanLink cannot tell which.
    `MessageRouter` then:
    *   keeps delivering to and accepting from any session that proves the
        **pinned** key, as normal;
    *   accepts no payloads from the new-key session and sends nothing to it;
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
    `senderMAC` is replaced by `peerID`. The device ID and name travel in
    `ready`.
*   `PacketType` decoding becomes tolerant: an unknown value decodes as
    `.unknown` and the packet is skipped, using the same pattern
    `PayloadKind` already uses.
*   A sealed payload that opens (authenticates) but fails to decode is skipped
    and logged; the session stays open. Every field added by this design is
    optional, so older v2 builds can decode newer payloads.
*   A peer whose `proto` is lower than 2 is refused with no reply. A peer with
    a higher `proto` is accepted; features it offers are used only if they
    appear in both sides' `caps`.
*   Capabilities in this design: `ack`, `groups`, `rooms`, `verify`. Every
    payload kind added by this design requires one of them and is never sent
    to a peer that lacks it. Such an outbox row waits with state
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
| `roster` | `groups` or `rooms` | `conversationID`, `epoch`, `title`, `adminID`, `isRoom`, `durationSeconds` (rooms only), `members: [{deviceID, publicKey, name}]` | Group or room membership, sent by its admin. |
| `epochSync` | `groups` | `epochs: {conversationID: epoch}` | Sent on `sessionOpened` before group rows flush (§7). |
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
Message                                messageID      → Message.id
  id            UUID                   recipientID    deviceID
  conversationID                       payloadKind    message | nudge | file |
  senderID      deviceID (incl. own)                  roster | epochSync
  lamport       int                    createdAt, attempts
  text, isWhisper, timestamp           state          waiting | needsUpdate |
  status        queued | sent |                       blocked | sent | acked |
                delivered | failed                    expired | cancelled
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
*   **If the store cannot open**, or a v1 store is found, the app shows a
    recovery screen with "Quit", "Reveal data folder" and "Start fresh (keeps
    a backup copy)". It does not call `fatalError`.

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
    asks `SessionManager` to dial it every 30 seconds while it is visible via
    Bonjour, and every 60 seconds at its last known address for contacts
    added by IP.
*   **Files** in the outbox point to the sender's own copy in
    `AttachmentStore` (the sender already keeps one). They are read from disk
    in chunks of `FileTransferConfig.chunkSize` when sent, instead of being
    held in memory as today. On the receiving side, chunks are appended to a
    temporary file in the attachments folder and the file is moved into place
    when the last chunk arrives. If the receiver already has the file when a
    `fileStart` arrives, it acks at once and the sender stops, so a resend
    after a lost ack does not re-transfer the whole file.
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
    *   On `sessionOpened`, before flushing group rows, the two sides send
        `epochSync` with their epoch for each group they share. A group row
        is sent only if the recipient is in the higher-epoch roster. The side
        with the older epoch sends no group rows for that group until it
        receives the newer roster over a session with the admin (rosters are
        accepted only from the admin, so a member cannot forward one).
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
    `isRequest = true`. The message is stored but makes no sound, no
    notification and no unread badge. It appears under a collapsed "Requests"
    row in the sidebar.
*   Requests are capped at 20 senders and 50 text messages of at most 4 KB per
    sender; past either cap, the oldest are dropped first (G12).
*   `fileStart` and `roster` from a request (or a non-contact) are refused:
    the router drops them and sends nothing back.
*   Accepting a request (`/requests accept`, or the Accept button) turns it
    into a normal contact. Declining deletes it and its messages. A declined
    peer can message again; there is no block list in this design.

### 9. Rooms

*   A room is a conversation held in `RoomStore` (memory only) instead of
    SwiftData. It has a creator, a member list (at most 8, all contacts of
    the creator), and an optional duration.
*   `/room 30m` creates one and sends a `roster` with `isRoom = true` and
    `durationSeconds` (a duration, not an end time, so the two Macs' clocks
    need not agree) to the chosen contacts. Rooms do not use the outbox,
    because the outbox is on disk: room payloads are sent only over live
    sessions, so a member who is offline when the room starts does not get
    it. Room messages are not acked.
*   A room roster never creates `Contact` rows. Co-members the receiver does
    not know exist only in `RoomStore`, by name and key, for the life of the
    room. The Requests rule does not apply inside a room.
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
        `UserDefaults` under `LanLink.deviceID` (Open Question Q3).
    *   `project.yml` links `IOKit.framework`.
    *   `static func load(from: KeyStore) throws -> Identity`:
        *   `.notFound` → generate a key and save it; a save failure throws.
        *   `.error` → throws `IdentityError.unreadable`.
    *   `init(privateKey:deviceID:displayName:)` builds an `Identity` with an
        injected device ID, for tests.
    *   `static func fingerprint(_ publicKey: Data) -> String` returns
        32 lowercase hex characters, from the first 16 bytes of SHA-256.
    *   `displayName` comes from `Host.current().localizedName`, as today.
    *   Why: Technical Plan §2. The MAC-reading code and `hashedID` are removed.

#### 5. `LanLink/Security/SafetyCode.swift` (Create)
*   **Type / Scope**: Swift, pure state machine.
*   **Proposed Changes**:
    *   `static let alphabet: [String]` holds 256 distinct emoji, fixed
        forever. They are chosen so no two look alike (no skin-tone or
        gender variants), and the list is a test fixture.
    *   `struct VerifySession` runs the commit-then-reveal exchange of
        Technical Plan §2: states `idle → committed → nonceReceived →
        revealed → done | failed`; produces `verifyCommit`, `verifyNonce` and
        `verifyReveal` payloads; rejects a reveal that does not match the
        commit; times out after 60 s.
    *   `static func code(peerA:, peerB:, transcript:, nonceA:, nonceB:) -> [String]`
        hashes sorted peer IDs ‖ transcript ‖ nonceA ‖ nonceB with SHA-256
        and maps the first 4 bytes to emoji.
    *   Why: Technical Plan §2, CUJ 3.

#### 6. `LanLink/Security/HandshakeV2.swift` (Create) and `LanLink/Security/CryptoManager.swift` (Delete)
*   **Type / Scope**: Swift, crypto (CryptoKit only), pure.
*   **Proposed Changes**:
    *   `struct HelloFields { proto, caps, peerID, staticKey, ephemeralKey }`.
    *   `struct ReadyFields { transcript, deviceID, name }`, sent sealed.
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
    *   Why: Technical Plan §3 (the three-key-agreement handshake). Today's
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
    *   If a counter would overflow, both calls throw `.counterExhausted`;
        `PeerConnection` then closes the session and it reconnects.
    *   Why: Technical Plan §3 (nonces and replay within a session).

#### 8. `LanLink/Networking/WireProtocol.swift` (Modify)
*   **Type / Scope**: Swift, wire types.
*   **Proposed Changes**:
    *   `PacketType` gains `.unknown` with a tolerant `init(from:)`, copied
        from `PayloadKind`.
    *   `WirePacket`:
        *   `senderMAC` → `peerID`;
        *   `publicKey` → `staticKey`;
        *   adds `proto: Int?`, `caps: [String]?`, `ephemeralKey: Data?`.
    *   `PayloadKind` adds `ready`, `ack`, `roster`, `epochSync`, `leave`,
        `roomEnd`, `verifyCommit`, `verifyNonce`, `verifyReveal`.
    *   `SecurePayload` adds optional `conversationID: UUID?`,
        `lamport: Int?`, `transcript: Data?`, `deviceID: String?`,
        `name: String?`, `roster: RosterPayload?`,
        `epochs: [UUID: Int]?`, `commit: Data?`, `nonce: Data?`.
        Existing required fields (`isWhisper`, `sentAt`) get defaults when
        missing, so every field is effectively optional on decode.
    *   `struct RosterPayload { epoch, title, adminID, isRoom, durationSeconds: Int?, members: [RosterMember(deviceID, publicKey, name)] }`.
    *   `enum Capability: String { ack, groups, rooms, verify }`, plus a
        table mapping each new `PayloadKind` to its required capability.
    *   `static let protocolVersion = 2`.
    *   `FileTransferConfig` adds `groupMaxFileBytes = 25 MB`.
    *   Why: Technical Plan §4.

#### 9. `LanLink/Networking/PeerConnection.swift` (Modify)
*   **Type / Scope**: Swift, one TCP session.
*   **Proposed Changes**:
    *   Takes an `Identity` and makes an ephemeral key per connection.
    *   Sends `hello` / `helloAck` with all `HelloFields`, keeping the
        exact sent and received bytes for the transcript.
    *   Rejects a `proto` below 2, a failed `validate`, or a `peerID` equal
        to its own; after `ready`, rejects a `deviceID` equal to its own
        (replaces the MAC loopback check at line 236).
    *   After deriving keys, it sends sealed `ready` (transcript, device ID,
        name) and accepts nothing else until the peer's `ready` matches the
        transcript. Exposes `remoteDeviceID` and `remoteName` from it.
    *   A sealed payload that opens but fails to decode is skipped and
        logged; the session stays open (today it closes,
        `PeerConnection.swift:269-273`).
    *   Exposes `remoteCaps` and `remotePublicKey`.
    *   `.unknown` packet types are skipped.
    *   Encryption goes through `Sealer`.
    *   Why: Technical Plan §3–4.

#### 10. `LanLink/Networking/NetworkEvent.swift` (Create)
*   **Type / Scope**: Swift enum.
*   **Proposed Changes**:
    *   `enum NetworkEvent` with exactly the cases listed in Technical
        Plan §1: `presence`, `sessionOpened(peerID, deviceID, name, publicKey, caps, address)`,
        `sessionClosed(peerID)`, `payload(peerID, SecurePayload)`,
        `fileProgress`, `fileComplete(peerID, id, url)`, `fileFailed`.
        Acks arrive as `payload` with kind `ack`.
    *   Delivered on the main actor through `AsyncStream`; its single
        consumer is `MessageRouter`.
    *   Why: replaces the nine callback closures (Technical Plan §1).

#### 11. `LanLink/Networking/NetworkManager.swift` → `LanLink/Networking/SessionManager.swift` (Rename + Modify)
*   **Type / Scope**: Swift, discovery and sessions.
*   **Proposed Changes**:
    *   Renamed with `git mv` so history is kept.
    *   `init(identity: Identity, port: UInt16 = 42424, advertise: Bool = true)`.
        Port 0 and `advertise: false` are used in tests.
    *   TXT record: `id`, `name`, `proto`. The `mac` and `pk` entries are
        removed.
    *   Transport only: every dictionary is keyed by peer ID, and it knows
        nothing about contacts, pins or the outbox. It emits `sessionOpened`
        for every completed handshake; `MessageRouter` decides what to do
        with it.
    *   The dial filter and tie-break (`NetworkManager.swift:345` and
        `:671` today) compare peer IDs.
    *   Removed and moved to other files:
        *   the outbox and `sendTimeout` → `MessageRouter`;
        *   file streaming and assembly → `FileTransfer.swift`.
    *   Keeps the heartbeat (5 s ping, 15 s stale).
    *   `PeerPresence` gains a `state` field: `.connected`, `.visible` or
        `.recent(Date)`.
    *   Public API: `start()`, `stop()`, `events: AsyncStream<NetworkEvent>`,
        `send(_ payload:, toPeer peerID:) -> Bool` (false if there is no
        ready session), `caps(of peerID:)`, `connect(toHost:port:)` (port
        defaults to 42424), `dial(peerID:)` for a visible peer.
    *   Why: Technical Plan §1.

#### 12. `LanLink/Networking/FileTransfer.swift` (Create)
*   **Type / Scope**: Swift.
*   **Proposed Changes**:
    *   `FileStreamer` reads a file URL from `AttachmentStore` in
        `FileTransferConfig.chunkSize` chunks with `FileHandle` and sends
        `fileStart` + `fileChunk`. It stops if the receiver acks at
        `fileStart` (file already held).
        The whole file is never held in memory.
    *   `FileAssembler`:
        *   appends each chunk to `Attachments/.incoming/<id>.part`;
        *   checks chunk order, the declared size and
          `FileTransferConfig.stallTimeout`;
        *   on `fileStart` for a file it already holds, acks immediately;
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
    *   `enum SchemaV2: VersionedSchema` holds `Contact`, `Message`,
        `Conversation` and `OutboxItem`. It is the first versioned schema.
    *   `enum LanLinkMigrationPlan: SchemaMigrationPlan` lists `SchemaV2`
        with no stages yet; V2 → V3 will be the first stage.
    *   At launch, a v1 store (no schema version) is detected and moved to
        `LanLink/backup-<date>/` before the container opens. There is no v1
        migration (Non-Goals).
    *   Why: Goal G6.

#### 15. `LanLink/Models/Contact.swift`, `LanLink/Models/Message.swift` (Modify) and `LanLink/Models/Conversation.swift`, `LanLink/Models/OutboxItem.swift` (Create)
*   **Type / Scope**: SwiftData models.
*   **Proposed Changes**: The fields listed in Technical Plan §5.
    *   `Conversation.directID(_ a:, _ b:) -> UUID` builds a UUID from the
        first 16 bytes of SHA-256 of the two sorted **device IDs**.
    *   `Message.status` is computed from the message's outbox rows by
        `ConversationService` and stored for fast queries.
    *   `Contact` is unique on `deviceID`. `Contact.displayName` falls back to
        the first 8 characters of the device ID, not the MAC.
    *   `Message.senderID` always holds a device ID, including this Mac's
        own; `isFromMe` is computed.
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
    *   The menu bar shows "your ID" (first 8 characters of the peer ID)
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
    *   Replace every MAC use with the device ID (contacts) or the
        conversation ID (chats).
    *   `ChatView(conversationID:)` queries `Message.conversationID`.
    *   The sidebar footer shows "your ID", not the MAC.
    *   `AddDeviceView` becomes "Connect by IP": a host field only. After
        the handshake, it opens `VerifyView`.
    *   The in-memory `trustWarnings` set is replaced by
        `Contact.pendingPublicKey`. A contact with a pending key shows a
        persistent banner in its chats with "Verify" (opens item 21).

#### 21. `LanLink/Views/VerifyView.swift` (Create)
*   **Type / Scope**: SwiftUI sheet.
*   **Proposed Changes**:
    *   Runs `VerifySession` (item 5) over the live session and shows the
        4-emoji code large, both peer IDs in monospace, and "Mark as
        verified" (sets `trust = .verified`). Shows "not connected" if there
        is no live session.
    *   For a contact with a pending key it verifies over the new-key
        session, and offers two buttons:
        *   **Accept new key**: pin `pendingPublicKey`, set
          `trust = .unverified`, clear the pending item, and, if the user is
          admin of any group with this member, queue a new roster.
        *   **Keep old key**: add the key to `rejectedKeys` and clear the
          pending item; sessions with that key are refused with no new
          banner.
    *   Why: Technical Plan §2, §7, CUJ 3.

#### 22. `LanLinkTests/` (Create)
*   **Type / Scope**: XCTest.
*   **Proposed Changes**:

    | Test file | What it covers |
    | :--- | :--- |
    | `IdentityTests` | Fingerprint vectors. Device ID hashing vector and the fallback path. `.notFound` creates a key; `.error` throws. |
    | `KeyChangeTests` | A known device ID with a new key creates one pending item; delivery over the pinned key's sessions continues; nothing is sent to the new key; a second new key within 24 h does not replace the pending one; Accept pins; Keep records the rejected key; state survives relaunch. |
    | `SafetyCodeTests` | The alphabet has 256 unique entries. Both sides compute the same code. A reveal that does not match the commit fails. A changed transcript or nonce changes the code. Timeout. |
    | `HandshakeV2Tests` | Both sides derive the same keys. Two sessions give different keys. Changing any hello byte gives different keys. A forged `peerID` fails validation. A responder with the wrong static key fails `ready`. A replayed old `hello` plus old sealed frames is rejected. |
    | `SealerTests` | Round trip. Reordered, repeated or skipped frames fail. The counter limit throws. |
    | `WireProtocolTests` | Golden JSON fixtures in `Fixtures/wire-v2/*.json` decode. Unknown `PacketType` and `PayloadKind` decode as `.unknown`. Frame size limit. |
    | `StoreTests` | A v1 store is moved to the backup folder and the app starts empty. A store that cannot open shows the recovery screen. |
    | `DuplicateTests` | A repeated (conversationID, senderID, id) is dropped and re-acked, never overwritten; the same `id` from another sender is dropped. |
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
        Question Q3).

    If the peer ID changes, set `LANLINK_FILE_KEYSTORE=1` (item 3). If
    Sparkle refuses the update, stop and return to the design. Results go
    into the design's Open Questions Q1, Q2 and Q3. For the spike, the
    v2.0.1 DMG and `appcast.xml` are uploaded by hand to a draft GitHub
    release, and a local spike build points `SUFeedURL` at it.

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
    *   MAC wording becomes "your ID" and `/verify`.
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
        2.  Send only over a session whose key is the contact's pinned key;
            if none, leave the row `waiting`.
        3.  If `SessionManager.send` succeeds → `sent`.
    *   On `sessionOpened`: compare the session's key with the pin for its
        device ID (first contact: pin it; same: continue; rejected key:
        close; different: record a pending key per Technical Plan §2 and
        accept no payloads from it). Then send `epochSync` for shared
        groups, wait for the peer's, cancel rows to members outside the
        higher-epoch roster, and send that peer's `waiting`, `sent` and
        `needsUpdate` rows in `createdAt` order, re-checking capabilities.
    *   Received `message`: check (conversationID, senderID, id) first;
        duplicates are dropped and acked again, never inserted.
    *   Reconnect timer: every 30 s, dial contacts that have waiting rows
        and are visible; every 60 s, dial IP-added contacts with waiting
        rows at their last known address.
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
        *   `.reject(reason)`, when the sender isn't a contact, the session's
          key isn't the admin's pinned key, `adminID` isn't the sender's
          device ID, the epoch isn't higher, or there are more than 8
          members;
        *   `.create`;
        *   `.update(added:, removed:)`;
        *   `.removedSelf`.
    *   `ConversationService` applies the decision and creates
        `introducedBy` contacts (not for rooms). A roster key that differs
        from a key the user pinned becomes a pending key; it never
        overwrites the pin. Applying a roster cancels outbox rows to removed
        members. A received `leave` from a member, at the admin, removes
        them with a new epoch.

#### 40. `LanLink/Services/Ordering.swift` (Create)
*   **Type / Scope**: Swift, pure.
*   **Proposed Changes**: `static func sorted(_ messages:) -> [Message]` by
    `(lamport, senderID, id)`, plus the late-arrival rule.

#### 41. Views: `LanLink/Views/ConversationComposerView.swift`, `LanLink/Views/GroupInfoView.swift` (Create); `SidebarView.swift`, `ChatView.swift`, `MessageBubbleView.swift` (Modify)
*   **Proposed Changes**:
    *   Composer sheet: title, contact picker (7 others max), and "Room" options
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
    *   Registers every command in the Technical Plan §10 table: `/nudge
        [@all]`, `/whisper <text>`, `/send`, `/group`, `/members add|remove`,
        `/leave`, `/room [duration]`, `/room end`, `/verify`,
        `/key accept|keep`, `/requests [accept|decline]`, `/radar`,
        `/updates`, `/settings`.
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
        `Room` has an ID, a creator, members, `durationSeconds`, a local
        end time computed on receipt, and
        `messages: [RoomMessage]`. Nothing is `@Model` and nothing is
        written to disk.
    *   `ConversationService` sends `roster` payloads with `isRoom = true`
        directly through `SessionManager.send`, skipping the outbox.
    *   Ending a room:
        *   the creator runs `/room end` or quits (`roomEnd` is sent from
          `applicationWillTerminate`);
        *   the local end time passes (1 s timer);
        *   the creator's `sessionClosed` lasts 30 s.
    *   The room view is text only, with a countdown ring (`Gauge`) and
        the honest label. File drop and whisper are turned off.
    *   Room messages never post sounds or badges outside the room view.
    *   Room rosters never create `Contact` rows; unknown co-members are
        kept in the `Room` only. Room messages for an unknown room are
        dropped. Contacts without the `rooms` capability are shown as
        "can't join".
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
        an angle taken from the first 2 bytes of its **peer ID** (known from
        Bonjour before any session). The label is the alias or device name
        for contacts, and the Bonjour name for others.
    *   The dot pulses for 0.6 s on a received payload.
    *   Contacts' dots accept file drops (`.dropDestination(for: URL.self)`)
        and send through `ConversationService`.
    *   The List/Radar switch at the top of the sidebar (the one navigation
        control G10 allows), plus `/radar`.
    *   `prefers reduced motion` turns the pulse off.
    *   Why: Technical Plan §11.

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
    the whole app target (Xcode build settings apply per target, not per
    folder).
*   **Test Coverage Requirement**: 90%+ line coverage for `HandshakeV2`,
    `Sealer`, `RosterReducer`, `Ordering`, `MessageRouter` and
    `SafetyCode` (`VerifySession`), from the Xcode coverage report in CI. UI files have no
    coverage target.
*   **E2E/Integration**:
    *   Loopback tests (items 22, 42) run in CI.
    *   Manual checks on 2–3 real Macs, one per phase, following CUJs 1–7.
    *   The Phase 1 spike (item 28) must pass before the first release.

--------------------------------------------------------------------------------

*Drafted with EGM*
