# Iris v3: the Room

**Status:** Approved (Room cap 24; hosts can remove people). Built; see
"As built" at the end for where the build differs from this draft.
**Audience:** friends at events: hackathons, LAN parties, conferences,
workshops, a house full of people with laptops.

## Overview

Every other messenger works through the internet and an account. Iris is
the only one where **being in the same place is the point**. v3 builds
the app around that:

1. **The Room.** Each place gets a shared, live board for everyone there
   running Iris. The first person to arrive opens it and becomes its
   host; newcomers knock and the host lets them in. It's the window you
   live in at an event.
2. **Mementos.** When you leave, the Room you were in becomes a
   read-only postcard of the event: its name, the date, who was there,
   and everything said.
3. **Live.** Conversations can be live: with both people's consent, you
   see each other's words as they're typed, like the Unix `talk` of old.
4. **Glass drops.** While Iris is in the background, a short message
   arrives as a small glass card floating on your desktop, with a reply
   field. No notification banner, no app switch.
5. **The rainbow arc.** Sending draws a short spectrum arc from your
   words to the person or Room they're for. The arc is the delivery
   receipt: it completes when the message lands.

The layout drops the sidebar-and-thread window that every chat app
shares. Iris opens on the place you're in.

## Goals

- At an event, two strangers running Iris can be talking in under ten
  seconds, without exchanging anything.
- Nobody gets into a Room unless its host lets them in.
- What happened at an event can be revisited afterwards, read-only.
- Iris is recognisable from one screenshot or one sent message.
- Everything stays end-to-end encrypted and on the local network.

## Non-goals

- Internet relay, accounts, or reaching people who aren't on the same
  network. (Private messages still queue for up to 7 days, as now.)
- Voice, video or screen sharing.
- Rooms with hundreds of people. A Room holds up to **24** Macs (see
  Risks).
- Reading the Wi-Fi network's name. Since macOS 14 that needs Location
  Services, which a messenger shouldn't ask for. A place is named by its
  host instead.
- Moderation beyond the host's say over who's in, and per-person mute.

## The experience

### The window

```
┌──────────────────────────────────────────────────────────────────────┐
│ ● ● ●        Hack Night · 14 here                        ⌘K   ◐ You │  toolbar (glass)
├──────────────────────────────────────────────────────────────────────┤
│  ◉ Maya  ◉ Theo  ◉ Lena  ◉ Sam  ◉ Ana  ◉ Kofi  ◯ Jo   +7            │  the people strip
├────────────────────────────────────────────┬─────────────────────────┤
│                                            │  Lena          ◖live◗ ✕ │
│  The Room board                            │                         │
│                                            │  a private thread,      │
│  Maya   anyone have a USB-C to HDMI?       │  opened from the strip  │
│  Theo   desk 4, help yourself              │  or from ⌘K             │
│  You    pizza's here ─────── rainbow arc ──┤                         │
│                                            │                         │
│  ╭──────────────────────────────────────╮  │  ╭───────────────────╮  │
│  │  Say something to the room…       ↑ │  │  │ Message Lena…   ↑ │  │
│  ╰──────────────────────────────────────╯  │  ╰───────────────────╯  │
└────────────────────────────────────────────┴─────────────────────────┘
```

- **Top: the place.** Its name in the serif face, how many people are
  here, and the people strip: everyone on the network running Iris, in
  the Room or not. A filled dot is in the Room, a ring is here but
  outside it. Click a person to open a private thread with them.
- **Centre: the Room board.** One shared conversation for everyone in
  the Room, with names on the messages instead of avatars.
- **Right: threads.** A private thread (one-to-one or a group) opens as
  a glass panel on the right and closes back to the Room. Two can sit
  side by side on a wide window.
- **No sidebar.** People who aren't here are found with ⌘K or under
  **Elsewhere** in the people strip's overflow. Their messages still
  queue until they're back.
- **Past places** (⌘⇧P) shows your mementos as a grid of postcards.

When there's no Room yet, the centre shows: "You're the first one here.
Open a Room for this place" with a field for its name, prefilled with
"<your first name>'s Room".

### Arriving at an event

1. Maya opens Iris at Hack Night. Iris sees a Room called "Hack Night"
   advertised on the network and shows it, its host (Theo) and how many
   are inside, with a **Knock** button.
2. Maya knocks. Theo gets a glass drop: "Maya's MacBook wants to join
   Hack Night." **Let In** or **Not Now**. A host can also switch on
   **Let everyone in** for a big, friendly event.
3. Once she's in, the board fills with the last 200 messages, which
   Theo's Mac sends her, and she can post.

### Being the host

- The first person to open a Room on a network hosts it. Hosting means
  approving newcomers and, if needed, removing someone.
- If the host quits or leaves, hosting passes automatically to whoever
  has been in the Room longest. The Room never depends on one laptop.
- Several Rooms can exist on one network ("Main Hall", "Quiet Room");
  Iris lists them all.

### Leaving: the memento

When you leave the network, or choose **Leave Room**, the Room becomes a
memento: read-only, titled with its name and date ("Hack Night, 12
March"), listing who was there. If you come back to the same Room later,
it carries on in the same memento. Mementos can be deleted, and **Don't
keep a memento** is a per-Room choice for anyone who'd rather not keep
anything.

### Live

- In a private thread, the **live** toggle invites the other person. When
  both have it on, each side sees the other's draft as it's typed, under
  a soft "live" label; the sent message replaces it.
- Either person can switch live off at any moment; it's off by default
  and never on in the Room.

### Glass drops

- While Iris isn't frontmost, a message to you of up to 280 characters
  (text only, no whispers) appears as a glass card near the top-right
  corner of the screen: name, message, a reply field. It fades after 8
  seconds, or stays while the pointer is over it.
- Knocks to a Room you host arrive the same way.
- Settings › Notifications: drops on or off, and whether Room messages
  ever drop (off by default; only @mentions of your name).

### The rainbow arc

- Sending draws a short arc in the theme's spectrum from your composer
  towards the person in the strip (for a private message) or across the
  board (for the Room). The arc fades in two steps: half when the
  message leaves your Mac, fully when it's delivered.
- A queued message leaves a dotted arc stub beside it until delivered.
- Under Reduce Motion the arc doesn't move: a small spectrum tick
  appears beside the message instead and fills on delivery.

## Technical plan

### Discovery: Rooms over Bonjour

Iris already advertises `_iris._tcp`. A Mac hosting a Room adds TXT
records:

| Key | Value |
| --- | --- |
| `room` | the Room's ID (base64url, 16 bytes) |
| `rn` | its name, up to 40 UTF-8 bytes |
| `rc` | member count |

TXT records are unauthenticated, so they only ever produce a "Knock"
button. Everything that matters happens over the encrypted session.

### Joining: knock, admit, roster

New payload kinds (all inside the existing sealed session):

| Kind | Sender → receiver | Carries |
| --- | --- | --- |
| `roomKnock` | newcomer → host | room ID, display name |
| `roomAdmit` | host → newcomer | the roster, the last 200 messages |
| `roomDeny` | host → newcomer | room ID |
| `roomRoster` | host → members | the roster, after anyone joins or leaves |
| `roomPost` | member → each member | a message, Lamport number |
| `roomHandoff` | outgoing host → successor | the roster and the pending knocks |

- A session with a stranger stays **provisional**: it isn't pinned as a
  contact. The host's key is pinned for the Room only (as Rooms already
  do today), so being in a Room never adds anyone to your contacts.
- Room messages go Mac to Mac, each sealed to its recipient (the fan-out
  groups use today). Receivers accept a `roomPost` only if the sender's
  key matches the roster.
- The roster lists each member's device ID, name and public key; its
  version number goes up by one per change, and lower versions are
  ignored.
- Rate limits: 2 posts per second and 30 per minute per member; posts
  over 2,000 characters are refused. Muting someone hides their posts on
  your Mac only.
- New capability flag `place`. Macs without it don't see Rooms; that's
  the only thing that changes for them.

### Storage

- SwiftData schema v3 adds `PlaceRoom` (ID, name, host, joinedAt,
  leftAt, keepMemento) and `PlacePost` (room, sender, sender name, text,
  Lamport number, timestamp). Posts are saved as they arrive, so a crash
  or quit doesn't lose an event.
- A Room becomes a memento when the host's session and its Bonjour TXT
  record have both been gone for 60 seconds, or on Leave Room.
- Migration v2 → v3 is lightweight (new models only).

### Live

- `typing` payloads gain an optional `draft` field, sent at most 5 times
  a second, only when both sides have live on (`liveOffer` /
  `liveAccept` / `liveOff`). Capability flag `live`.
- Drafts are never saved and never sent in groups or Rooms.

### Glass drops

- A non-activating `NSPanel` at the screen's top-right, floating level,
  drawn with the same glass as the rest of Iris (clear and chrome when
  that theme is on). Typing in its reply field doesn't bring Iris
  forward.
- Shown only while Iris isn't the active app. Drops queue, three at most
  on screen, newest on top.

### The rainbow arc

- A `Canvas` overlay above the window draws a quadratic curve from the
  composer's send button to the anchor of the target (a person's dot in
  the strip, or the board's centre), stroked with the theme's spectrum.
  It animates with `TimelineView` over 600 ms, then holds at half
  strength until the delivery acknowledgement arrives.

### What changes in today's app

- The sidebar goes. One-to-one chats and groups become threads, opened
  from the people strip, ⌘K or Elsewhere.
- Today's memory-only Rooms (`/room`) are replaced by place Rooms with
  **Don't keep a memento**; the `/room` command opens or knocks on the
  Room here.
- Nearby, presence dots, verification, Whisper, Nudge, files, groups,
  themes and glass all stay.

## Phases

Each phase ships with CI green and the app launch-tested:

1. **Layout.** The place header and people strip, threads as glass
   panels, Elsewhere, ⌘K. Today's features in the new layout.
2. **The Room.** Bonjour TXT, knock and admit, roster, posts, host
   handoff, rate limits and mute, with unit tests for the roster and
   handoff rules.
3. **Mementos.** Schema v3, Past places, Don't keep a memento.
4. **The rainbow arc.**
5. **Glass drops.**
6. **Live.**

## Risks

- **Fan-out cost.** In a full Room of 24, each post is sealed and sent 23
  times; at 30 posts a minute that's fine on a LAN, and the cap keeps it
  so. Larger events would need a relay through the host (Alternative B).
- **Spoofed Room names.** Anyone can advertise "Hack Night". The knock
  shows the host's name and key fingerprint, and two Rooms with the same
  name show both hosts.
- **Hostile networks.** Strict networks that block Bonjour also block
  Rooms; Add Device by IP still works for private threads.
- **The host's battery dies.** Handoff covers a host that leaves cleanly;
  a host that vanishes is replaced after 60 seconds by the longest-present
  member, who holds the same roster.

## Alternatives considered

- **A. Name places by Wi-Fi network.** Needs Location Services, and
  hotel or conference networks share names. Rejected.
- **B. Relay Room posts through the host.** Fewer sessions per Mac, but
  the host's Mac becomes a bottleneck and must read every message to
  re-seal it. Worth revisiting for Rooms over 24.
- **C. Keep the sidebar layout and add the Room as a sidebar item.**
  Least work, but Iris would still look like every other messenger.
- **D. Open Rooms with no approval.** Faster at friendly events; offered
  as the host's **Let everyone in** switch rather than the default.

## Open questions for you

1. Room size: is a cap of 24 right for your events, or do you need more
   (which means Alternative B)?
2. Should the board show **who's typing** ("Maya and Theo are typing")
   in the Room, or only in private threads?
3. Should a host be able to **remove** someone after letting them in?
   (Proposed: yes, and they can't knock again for that event.)

## As built

- **Mementos are JSON files, not SwiftData.** Each Room is one file
  under `Iris/Places` (`PlaceArchive`), saved as posts arrive. Rooms
  never mix with contacts or chats, and a file per Room can't be damaged
  by a schema migration, so schema v3 wasn't needed.
- **Today's memory-only rooms stay, as private rooms** (invite-only,
  never saved; New Private Room…, `/room`). Replacing them would have
  removed a tested feature for no gain; the place Room is the one in the
  middle of the window.
- **Removing someone** is in the Room's people list; they get the new
  roster, the Room becomes their memento, and their knocks are refused.
- **Typing indicators in the Room** aren't built (open question 2 had no
  answer); private chats keep theirs.
- **Live** uses two optional fields on `typing` payloads (`liveOn`,
  `liveDraft`) instead of separate `liveOffer`/`liveAccept` kinds: each
  side says whether its own Live is on, and drafts flow only while both
  are. Capability `live`.
- **Code:** `PlaceRules` (pure rules, tested), `PlaceEngine` (protocol),
  `PlaceArchive`, `PlaceViews` (window, people strip, lobby, board, Past
  Places), `GlassDrops`, `RainbowArc`. Tests: `PlaceTests.swift`.
