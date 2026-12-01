# Iris

A minimalist, end-to-end encrypted LAN messenger for macOS. No phone
numbers, no accounts, no cloud: messages travel directly between Macs on
the same network, discovered with Bonjour and encrypted with Curve25519 +
AES-256-GCM. One-to-one chats, groups of up to 8, files, nudges and
whispers.

## Install

Paste this into Terminal (macOS 14 or later):

```bash
curl -fsSL https://github.com/Nabhyaraj-Sonagara/LANLink/releases/download/nightly/install.sh | bash
```

It downloads the latest build, puts **Iris** in Applications and opens it.
Run it again to update. Approve the **Local Network** prompt on both Macs.

Or by hand: download `Iris.zip` from the
[nightly release](https://github.com/Nabhyaraj-Sonagara/LANLink/releases/tag/nightly),
unzip it, drag **Iris** to Applications, then **right-click → Open** the
first time (the build isn't notarized by Apple, so macOS asks once).

<!-- Screenshots of each step go in docs/images/open-anyway-{1,2,3}.png
     (taken during the release spike, docs/RELEASING.md). -->

## Using it

- **Devices** in the sidebar are the Macs you message: a green dot when
  one is online (a hollow ring when not), its name and ID, and either an
  unread count or its latency. **Nearby** lists Macs on the network you
  haven't messaged; click one to start a chat, which is what saves (pins)
  its key. Drop files on a device to send them.
- **This Mac** at the foot of the sidebar shows **your ID** (the first 8
  characters of your key's fingerprint); click to copy it.
- Messages from a Mac you haven't chatted with go to **Message Requests**
  under Devices — no sound, no badge — where you Accept or Decline.
- **Encryption Details** (the shield in a chat's toolbar, ⌥⌘E) compares
  safety codes: both Macs show four emoji, and if they match the key is
  the right one. If a contact's key changes, the chat shows a warning
  until you verify and accept it or keep the old key.
- **+** in the sidebar toolbar: **Add Device…** (⌘N, by IP address),
  **New Group…** (⇧⌘N, up to 8, you're the admin) and **New Room…**
  (⌥⌘N, temporary, never saved).
- The message field has **Nudge** (bounces their Dock and menu bar icon,
  ⌃⌘N), **Attach** (a file up to 100 MB one-to-one, 25 MB in groups, or
  drag and drop, ⇧⌘A), **Whisper Mode** (messages stay blurred until they
  hover over them, ⌃⌘W) and Send. All of them are in the **Conversation**
  menu too, with Device Info (⌘I) and Rename Device… (⌘R).
- **⌘K** searches chats and runs commands; type **/** in a chat for the
  same commands (`/nudge`, `/whisper`, `/room 30m`, `/verify`, …).
- Messages wait in an outbox for up to 7 days and are sent as soon as the
  other Mac is reachable. Under your last message you'll see Sending…,
  Sent or Delivered (saved on their Mac).
- **View › Text Size** (⌘+, ⌘−, ⌘0) or **Settings › Messages** sets the
  message text size, 85% to 200%.

## If discovery doesn't work

Strict networks (client isolation, mDNS filtering) block Bonjour. Use
**File › Add Device…** (⌘N) and enter the other Mac's IP
address or host name. Iris dials TCP port **42424**, runs the same
encrypted handshake, and offers to verify straight away. Also check that
System Settings → Network → Firewall allows incoming connections.

## Build from source

Requirements: macOS 14 or later and Xcode 16.

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open Iris.xcodeproj
```

Build and run the **Iris** scheme. ⌘U runs the unit tests (they never
launch the app or touch your real Keychain or data). CI runs the same
tests on every push (`.github/workflows/ci.yml`); releases are described in
[docs/RELEASING.md](docs/RELEASING.md).

## Design

Iris has its own design system: quiet Liquid Glass with one thread of
spectrum, the path a message travels. The conversation fills the window
on a solid surface; glass is only the frame floating over it (the
sidebar, the toolbar group, the composer, notices). The spectrum appears
in four places: the rim of your own messages, the composer in Whisper
Mode, the file-transfer bar, and the mark. The accent is iris violet;
if you choose your own accent colour in System Settings, Iris follows it.
Light and dark, Increase contrast and Reduce transparency all follow
System Settings. Display type is Cormorant Garamond (SIL Open Font
License, bundled); everything else is SF Pro.

## Security model

Full details: [docs/designs/lanlink-v2.md](docs/designs/lanlink-v2.md),
Technical Plan §2–§4.

- Each Mac has a long-term Curve25519 key in the Keychain. Its **peer ID**
  is the first 16 bytes of SHA-256 of the public key; a peer can't claim a
  peer ID it doesn't hold the key for.
- **Handshake v2**: both sides send a fresh one-time key with their
  long-term key; the session keys come from three key agreements
  (one-time × one-time, and each one-time × the other's long-term key)
  through HKDF, salted with a hash of the exact handshake bytes. Each
  direction has its own key; nonces are counters, so replayed, reordered or
  dropped frames are rejected. The one-time keys are thrown away
  (forward secrecy).
- The device ID and name travel only inside the encrypted channel. The
  Bonjour broadcast carries the peer ID and display name.
- Keys are pinned only when **you** act (start a chat, accept a request,
  connect by IP). A changed key never replaces a pin silently.
- `/verify` is a commit-then-reveal safety code over the live session, so
  an attacker in the middle can't precompute matching codes.
- Groups have no shared key: every message is sealed separately to each
  member over its own session. The admin's roster decides membership.
- Messages are stored decrypted on your Mac only (like other desktop
  messengers); nothing goes to any server.
