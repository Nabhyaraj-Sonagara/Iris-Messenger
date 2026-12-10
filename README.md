# Iris

A minimalist, end-to-end encrypted LAN messenger for macOS. No phone
numbers, no accounts, no cloud: messages travel directly between Macs on
the same network, discovered with Bonjour and encrypted with Curve25519 +
AES-256-GCM. One-to-one chats, groups of up to 8, files, nudges and
whispers.

**Website:** [nabhyaraj-sonagara.github.io/Iris](https://nabhyaraj-sonagara.github.io/Iris/)
· [Documentation](https://nabhyaraj-sonagara.github.io/Iris/docs/)

## Install

Requires macOS 14 Sonoma or later, on Apple silicon or Intel. No Xcode
needed.

### With one command (recommended)

Paste this into Terminal:

```bash
curl -fsSL https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/releases/download/nightly/install.sh | bash
```

It downloads the latest build, checks its SHA-256 checksum, quits Iris
if it's running, installs it in `/Applications` (or `~/Applications` if
you can't write there) and opens it. It finishes with the version it
installed, e.g. `Installed Iris 2.0.0 (build 4)`. To install a tagged
release instead of the latest build, set `IRIS_TAG`:

```bash
curl -fsSL https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/releases/download/nightly/install.sh | IRIS_TAG=v2.0.0 bash
```

To keep Iris somewhere other than Applications, set `IRIS_DIR`. Iris
runs from any folder, Downloads included:

```bash
curl -fsSL https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/releases/download/nightly/install.sh | IRIS_DIR=~/Downloads bash
```

### By hand

1. Download `Iris.zip` from the
   [nightly release](https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/releases/tag/nightly).
2. Unzip it. Iris runs from wherever it is: leave it in Downloads or
   drag it to Applications.
3. Open it. The build is signed but not notarized by Apple, so the first
   time macOS says it can't check it. On macOS 15 or later, open
   **System Settings › Privacy & Security**, scroll down and click
   **Open Anyway**. On macOS 14, right-click Iris and choose **Open**.

If you open Iris straight from a browser download, macOS runs a
temporary copy of it. Messaging works; to use **Open at login**, move
Iris with Finder to any folder and open it from there (Settings ›
General shows where Iris is running from).

### First launch

- Approve the **Local Network** prompt on both Macs; without it Iris
  can't find or reach other Macs.
- After an update macOS may ask whether Iris can use its key in your
  Keychain. Click **Always Allow**. (Each build has a new ad-hoc
  signature, so macOS asks again.)

### Updating and removing

- Iris updates itself: every few hours it checks the nightly release
  and offers the new build (Settings › General › **Check Now** checks
  straight away). Copies installed before updates were switched on need
  the install command once more; after that they update themselves.
- You can still run the install command again at any time.
- To remove Iris, quit it and delete it from Applications. Your messages
  and settings stay in `~/Library/Containers/com.iris.app`; delete that
  folder too to remove everything. The identity key is the
  `com.iris.identity` item in Keychain Access.

### If it won't open

If macOS says Iris "cannot be opened because of a problem", open
**Console › Crash Reports**, select the newest **Iris** report and
[open an issue](https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/issues)
with its first 30 lines.

## Using it

Iris opens on **the place you're in**, not on a chat list.

- **People here** run along the top, by full name: everyone on this
  network running Iris. Click someone to open a private chat with them;
  it opens as a panel on the right (Esc closes it). That first click is
  what saves (pins) their key.
- **Chats** run down the left: every chat you have, here or not, with
  the last message, plus groups, private rooms and **Message Requests**.
  Messages to people who aren't here wait in an outbox for up to 7 days.
- **The Room** fills the middle: one shared board for everyone at the
  event. If nobody has opened one, open it and you're the host. If
  there is one, **Knock**; the host clicks **Let In** (or turns on
  **Let everyone in**). Up to 24 people. The host can remove someone,
  who can't knock again; anyone can mute someone on their own Mac. If
  the host leaves, hosting passes to whoever has been in longest.
- **Leaving** (or walking away from the network) turns the Room into a
  read-only **memento**. **Past Places** (⇧⌘P) keeps them as postcards;
  switch off **Keep a memento** in the Room's people list to keep nothing.
- **Iris delivers**: when you send, a tiny Iris, the winged messenger
  goddess, flies your message to the person (or the Room) with a rainbow
  unfurling behind her. She waits there until it's delivered, lets it go
  in a burst of colour and rises away. Off under Reduce Motion.
- **Edit** any message you sent: right-click › **Edit**, or press **↑**
  in an empty composer to edit your last one. Return saves, Esc cancels.
  Edited messages say so, for everyone. Works in chats, groups and the
  Room.
- **Live** (⌃⌘L, the waves button in a chat): when both of you turn it
  on, you see each other's words as they're typed.
- **Glass drops**: while Iris is in the background, short messages,
  @mentions of your name in the Room and knocks float on your desktop as
  glass cards you can answer right there (Settings › General).
- In a chat: **Nudge** (⌃⌘N), **Attach** (⇧⌘A, up to 100 MB one-to-one,
  25 MB in groups, or drag and drop), **Whisper Mode** (⌃⌘W, blurred
  until hovered), **Encryption Details** (⌥⌘E, compare four emoji to
  verify), **Device Info** (⌘I), **Rename Device…** (⌘R).
- **+** in the toolbar: **Add Device…** (⌘N, by IP address), **New
  Group…** (⇧⌘N, up to 8), **New Private Room…** (⌥⌘N, invite-only and
  never saved), **Message Requests…** and **Past Places…**.
- **⌘K** searches chats and runs commands; type **/** in a chat for the
  same commands.
- **Settings › Appearance**: a theme from the Iris spectrum that colours
  everything, glass included; Light/Dark/System; **Clear** Liquid Glass;
  **See-through window**. **View › Text Size** (⌘+, ⌘−, ⌘0).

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
sidebar, the toolbar group, the composer, notices). The full spectrum appears
in three places: the composer in Whisper Mode, the file-transfer bar,
and the mark. The default accent is iris violet
(following your own accent colour if you set one in System Settings);
Settings › Appearance offers the other spectrum themes (each colours
the bubbles, accents and glass), clear chrome-like glass and a
see-through window. Increase contrast and Reduce
transparency always follow System Settings. Display type is Cormorant Garamond (SIL Open Font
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
