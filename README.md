# LanLink

A minimalist, end-to-end encrypted LAN messenger for macOS. No phone
numbers, no accounts, no cloud: messages travel directly between Macs on
the same network, discovered with Bonjour and encrypted with Curve25519 +
AES-256-GCM. One-to-one chats, groups of up to 8, files, nudges and
whispers.

## Install

1. Download the latest `LanLink-x.y.z.dmg` from
   [Releases](https://github.com/Nabhyaraj-Sonagara/LanLink/releases/latest).
2. Open it and drag **LanLink** to **Applications**.
3. Open LanLink. macOS says it "cannot verify the developer", because
   LanLink is free and signed with its own certificate instead of a paid
   Apple Developer ID. Click **Done**, then open **System Settings →
   Privacy & Security**, scroll down and click **Open Anyway** next to
   LanLink. You only do this once; updates install themselves through
   Sparkle (Settings → General).
4. Approve the **Local Network** prompt on both Macs.

<!-- Screenshots of each step go in docs/images/open-anyway-{1,2,3}.png
     (taken during the release spike, docs/RELEASING.md). -->

## Using it

- **Your ID** — the first 8 characters of your key's fingerprint — is in
  the sidebar footer and the menu bar.
- Macs on your network appear under **Nearby**. Click one to start a chat;
  that click is what saves (pins) its key.
- Messages from a Mac you haven't chatted with go to **Requests** at the
  bottom of the sidebar — no sound, no badge — where you Accept or Decline.
- **Verify**: the shield button in a chat (or right-click → Verify…) runs a
  safety-code check. Both Macs show four emoji; if they match, the key is
  the right one. If a contact's key ever changes, its chats show a banner
  until you verify and accept or keep the old key.
- **Groups**: the people button in the sidebar toolbar. Pick up to 7
  contacts; you're the admin and can add or remove members.
- Messages wait in an outbox for up to 7 days and are sent as soon as the
  other Mac is reachable. A single check is "sent", a filled check is
  "delivered" (saved on their Mac).
- **Files** (📎 or drag and drop): up to 100 MB one-to-one, 25 MB in groups.
  **Nudge** (👋) bounces their Dock and menu bar icon. **Whisper** (🌙)
  blurs the message until they hover over it.

## If discovery doesn't work

Strict networks (client isolation, mDNS filtering) block Bonjour. Use the
**＋** toolbar button (**Connect by IP**) and enter the other Mac's IP
address or host name. LanLink dials TCP port **42424**, runs the same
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
open LanLink.xcodeproj
```

Build and run the **LanLink** scheme. ⌘U runs the unit tests (they never
launch the app or touch your real Keychain or data). CI runs the same
tests on every push (`.github/workflows/ci.yml`); releases are described in
[docs/RELEASING.md](docs/RELEASING.md).

## Customization & Liquid Glass

**Settings (⌘,) → Appearance**: bubble themes, chat backgrounds (gradients
or your own photo), Light/Dark override, and Liquid Glass surfaces (the
real `glassEffect` on macOS 26 when built with Xcode 26; a material
approximation on macOS 14/15). **Settings → General**: launch at login,
automatic updates, version.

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
