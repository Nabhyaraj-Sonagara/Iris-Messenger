# Iris

A minimalist, end-to-end encrypted LAN messenger for macOS. No phone
numbers, no accounts, no cloud: messages travel directly between Macs on
the same network, discovered with Bonjour and encrypted with Curve25519 +
AES-256-GCM. One-to-one chats, groups of up to 8, files, nudges and
whispers.

## Install

1. Download the latest `Iris-x.y.z.dmg` from
   [Releases](https://github.com/Nabhyaraj-Sonagara/LanLink/releases/latest).
2. Open it and drag **Iris** to **Applications**.
3. Open Iris. macOS says it "cannot verify the developer", because
   Iris is free and signed with its own certificate instead of a paid
   Apple Developer ID. Click **Done**, then open **System Settings →
   Privacy & Security**, scroll down and click **Open Anyway** next to
   Iris. You only do this once; updates install themselves through
   Sparkle (Settings → General).
4. Approve the **Local Network** prompt on both Macs.

<!-- Screenshots of each step go in docs/images/open-anyway-{1,2,3}.png
     (taken during the release spike, docs/RELEASING.md). -->

## Using it

- Macs on your network appear as avatars under **Nearby** at the top of
  the sidebar. Click one to start a chat; that click is what saves (pins)
  its key. Drop files on a contact's avatar to send them.
- **This Mac** is at the bottom of the sidebar; click it to copy **your
  ID** (the first 8 characters of your key's fingerprint).
- Messages from a Mac you haven't chatted with go to **Message Requests**
  in the chat list — no sound, no badge — where you Accept or Decline.
- **Verify**: the seal button in a chat's toolbar (or right-click →
  Verify…) runs a safety-code check. Both Macs show four emoji; if they
  match, the key is the right one. If a contact's key ever changes, its
  chat shows a banner until you verify and accept or keep the old key.
- **New** (✎ in the sidebar toolbar): a group of up to 8 (you're the
  admin), a room (temporary, never saved), or a connection by IP address.
- **⌘K** searches chats and runs commands; type **/** in a chat for the
  same commands (`/nudge`, `/whisper`, `/room 30m`, `/verify`, …).
- Messages wait in an outbox for up to 7 days and are sent as soon as the
  other Mac is reachable. Under your last message you'll see Sending,
  Sent or Delivered (saved on their Mac).
- The **+** button next to the message field sends a **file** (up to
  100 MB one-to-one, 25 MB in groups; or drag and drop), a **nudge**
  (bounces their Dock and menu bar icon), or turns on **whisper** (the
  message stays blurred until they hover over it).

## If discovery doesn't work

Strict networks (client isolation, mDNS filtering) block Bonjour. Use
**New → Connect by IP Address…** in the sidebar toolbar and enter the other Mac's IP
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

Iris follows Apple's Liquid Glass design: controls that float over
content (the message field, the ⌘K panel, notices) are glass on macOS 26
and translucent on macOS 14–15; content stays plain. **Settings (⌘,) →
Appearance**: Light/Dark, accent colour, and an optional chat wallpaper.
**Settings → General**: open at login, automatic updates.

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
