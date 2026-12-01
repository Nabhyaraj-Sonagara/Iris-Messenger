# LanLink

A minimalist, end-to-end encrypted LAN messenger for macOS. Devices are
identified by their hardware **MAC address** — no phone numbers, no
accounts, no cloud. Messages travel directly between Macs on the same
Wi-Fi network over TCP, discovered via Bonjour/mDNS, encrypted with
Curve25519 + AES-256-GCM.

## Requirements

- macOS 14 (Sonoma) or later, two Macs on the same network to test
- Xcode 15+

## Build

**Option A — XcodeGen** (fastest):

```bash
brew install xcodegen
xcodegen generate
open LanLink.xcodeproj
```

**Option B — by hand:**

1. Xcode → *File → New → Project… → macOS App*, product name `LanLink`,
   interface SwiftUI, storage None, minimum deployment **macOS 14.0**.
2. Delete the template `ContentView.swift` / `LanLinkApp.swift` and drag the
   `LanLink/` source folder into the project (create groups).
3. Target → *Info*: point `INFOPLIST_FILE` at `LanLink/Resources/Info.plist`
   (or copy the `NSLocalNetworkUsageDescription` and `NSBonjourServices`
   keys into your generated Info settings).
4. Target → *Signing & Capabilities*: keep **App Sandbox** and enable both
   **Incoming Connections (Server)** and **Outgoing Connections (Client)** —
   or point `CODE_SIGN_ENTITLEMENTS` at `LanLink/Resources/LanLink.entitlements`.

## First run

- macOS will prompt for **Local Network** access on first launch — this is
  the `NSLocalNetworkUsageDescription` prompt; approve it on both Macs
  (System Settings → Privacy & Security → Local Network if you missed it).
- Each Mac appears in the other's **Nearby** sidebar section within a few
  seconds, identified by MAC address with a green presence dot.
- Sending the first message saves the device permanently to the sidebar;
  right-click it to set an alias like "John's MacBook".

## If discovery doesn't work

Strict networks (client isolation, mDNS filtering) block Bonjour. Use the
**＋** toolbar button (*Add Device by MAC*): enter the peer's MAC (shown in
their sidebar footer) and current IP. LanLink dials the IP directly on TCP
port **42424** and runs the identical encrypted handshake. Also check
System Settings → Network → Firewall isn't blocking inbound connections.

## Feature notes

- **File & image sharing** (📎 button, or drop a file anywhere in the
  chat): any file up to 100 MB travels over the same encrypted session,
  chunked and streamed with live progress on both ends. Images render as
  inline thumbnails; other files get a card with Open / Save As… / Show in
  Finder. Whisper Mode blurs images too.
- **Nudge** (👋 button): sends an encrypted attention packet — the peer's
  menu bar icon bounces, their Dock icon bounces, and a soft "Tink" plays.
- **Whisper Mode** (🌙 toggle): the message arrives blurred on the peer's
  screen; they must hover the mouse over the bubble to reveal it.
- **Typing indicators**: encrypted like everything else — the peer sees
  "typing…" in the chat title, a pulsing three-dot bubble, and in the sidebar.
- **Unread badges**: chats that aren't front-most collect a count badge in
  the sidebar and play a soft pop.
- **Signal bars**: the Wi-Fi icon in the chat toolbar reflects measured
  round-trip latency to that peer (encrypted ping every 5 s):
  3 bars < 40 ms, 2 bars < 120 ms, 1 bar above.

## Customization & Liquid Glass

Open **Settings (⌘,) → Appearance** to make LanLink yours:

- **Message bubbles**: six gradient themes (the accent color follows).
- **Chat background**: preset color-field gradients (rendered as
  MeshGradients on macOS 15+), your own photo, or none — plus a dimming
  slider for readability.
- **Liquid Glass surfaces**: the input bar and banners sit on glass;
  messages stay on solid fills, since Apple's HIG keeps glass out of the
  content layer. Built with Xcode 26 and run on macOS 26 (Tahoe), this is
  the real system `glassEffect`; on macOS 14/15 LanLink falls back to a
  translucent-material approximation.
- **Appearance and accessibility follow the system**: Light/Dark, Reduce
  Transparency and Increase Contrast come from System Settings (there is
  no in-app override). With Reduce Transparency or Increase Contrast on,
  the macOS 14/15 fallback glass turns opaque with a visible edge.

## Security model

- Long-term Curve25519 identity key per device, stored in the Keychain
  (device-only accessibility class — never migrates to another machine).
- Per-peer session keys via ECDH → HKDF-SHA256, split into **directional**
  send/receive keys so a captured ciphertext replayed back at its sender
  fails authentication. All payloads (including heartbeats and nudges) are
  sealed with AES-256-GCM. No plaintext on the wire.
- Trust-on-first-use: a peer's public key is pinned on first contact; if it
  later changes, a red shield warning appears in that chat's toolbar.
- Privacy option: broadcast `SHA-256(MAC)` instead of the raw MAC by
  swapping `identity.hashedID` in where `identity.macAddress` is used
  (see comments in `MACAddress.swift` / `NetworkManager.swift`).
