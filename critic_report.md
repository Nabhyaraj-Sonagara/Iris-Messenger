# Stage 7: Critic Review (round 1): `docs/designs/lanlink-v2.md`

* **Target:** lines 1–861 (FeatureRange, everything before `## Detailed Implementation Plan`)
* **GoldfishContext:** none
* **Dispatch:** three reviewers ran directly and in parallel, each in a fresh context.

## Reviewer status

| Reviewer | Standard | Status | 🔴 | 🟡 | 🟢 |
| :--- | :--- | :--- | :---: | :---: | :---: |
| `egm-design` | feature-spec-standard | completed | 2 | 11 | 11 |
| `egm-structural` | feature-spec-standard | completed | 2 | 6 | 9 |
| `egm-style` | none | completed | 0 | 15 | 13+ |

**Round 1 is not clean.** There are 4 Blockers, and many Major findings are unsettled.

---

## egm-design (Design Critic)

All code citations were checked and are accurate, except design-1-15 and design-1-N1.

### 🔴 Blockers

- **design-1-1 — The safety code can be defeated by an attacker in the middle (lines 364–369, 206–212, 356–358, 589–595).**
  - The code is the first 4 bytes of SHA-256 over the two sorted peer IDs, so it is computed per pair.
  - An attacker in the middle only needs code(A, M1) to equal code(B, M2). That is a birthday search of about 2^16 keys per side, which takes milliseconds.
  - It can be done before first contact, because the peer IDs are broadcast in the Bonjour TXT record.
  - Every trust decision in the design depends on comparing this code.
  - **Fix options:**
    - each device shows its own key fingerprint at 80 bits or more (Signal-style);
    - or a commitment-based short authentication string.
  - Either way, state the work an attacker needs.

- **design-1-2 — Anyone on the network can freeze delivery to any contact (lines 324–325, 344–363, 589–599, Alt M).**
  - The device ID is only a claim, and it is sent in plaintext in hello and helloAck, so anyone can learn it.
  - An attacker who sends a victim's device ID with their own key causes LanLink to:
    - mark the contact `keyChanged`;
    - overwrite `pendingPublicKey`;
    - pause delivery to that contact in every conversation, and keep the warning after relaunch.
  - A malicious admin can do the same through a roster.
  - This is a free, repeatable denial of service, and it trains users to click "accept".
  - **Fix:**
    - never pause sessions that prove the pinned key;
    - show the new key as a separate pending item, not as a state of the contact;
    - clear or rate-limit that item when the pinned key reconnects;
    - stop roster mismatches from changing a pin the user set directly;
    - move `deviceID` into the sealed `ready` message.

### 🟡 Major

- **design-1-3 — The privacy claims are wrong (lines 55, 330–336, 385–387, 456–458).**
  - The peer ID broadcast in the TXT record is as stable a tracker as the MAC address it replaces.
  - The device ID, public key and name all go in plaintext to anyone who dials.
  - "Impossible to match against the raw hardware UUID" is false: anyone who already knows the UUID can compute the hash.
- **design-1-4 — The Lamport tie-break breaks shared ordering (lines 496, 578–583).** Because `senderID` is "me" for your own messages, ties sort differently on each Mac. Store the real device ID instead.
- **design-1-5 — Duplicate handling rests on a false premise (lines 543–544).**
  - With `@Attribute(.unique)`, SwiftData overwrites an existing row (upsert); it does not ignore the duplicate.
  - Today `receiveMessage` inserts without checking first (`LanLinkViewModel.swift:346-359`).
  - In a group, any member could resend a known message ID with new text and overwrite someone else's message.
  - Fix: check whether (conversation, sender, id) already exists, drop the duplicate and re-ack.
- **design-1-6 — Group removal doesn't meet G8 (lines 120–123, 584–588).**
  - Members who haven't received the new roster keep sending to, and accepting from, the removed member.
  - Fix: weaken G8, or check the epoch before sending.
- **design-1-7 — Rooms write to disk (lines 124–125, 568–571, 617–623).**
  - A room roster that introduces an unknown member creates a persistent `Contact` in SwiftData.
  - It's unclear whether the Requests rule applies inside rooms.
  - The roster table is missing the room fields.
- **design-1-8 — Admin authority and vouched contacts are under-specified (lines 563–571, 593–599).**
  - `adminID` is only a claim, so authority must be checked against the admin's pinned key.
  - Contacts the admin introduces skip the Requests rule.
  - The admin can change introduced contacts' keys at will, which is a permanent attacker-in-the-middle ability.
  - The `removedSelf` check compares a peer ID against a list of device IDs.
- **design-1-9 — Version coexistence (G5) has gaps (lines 109–111, 446–455, 469–471).**
  - A `SecurePayload` decode failure after successful decryption tears down the session (`PeerConnection.swift:269-273`).
  - An unknown payload kind is never acked, so the sender resends it for 7 days and then shows "failed".
  - `needsUpdate` relies on cached capabilities, and nothing says when rows are re-checked after the peer updates.
- **design-1-10 — Strangers can fill the disk through Requests (lines 79–81, 603–613).**
  - Device IDs cost nothing to make up, so the number of request contacts and their messages is unlimited.
  - Fix: cap the number of senders and messages per sender.
- **design-1-11 — Signing-key lifecycle risks have no mitigation (lines 166–178, 670–686).**
  - A self-signed certificate is valid for 1 year by default. Renewing it changes the signing identity, which breaks Keychain access and Sparkle updates for everyone.
  - The `.p12` and the EdDSA key both live in GitHub secrets, so one account compromise means a malicious signed update reaches everyone.
  - Q3 has no default answer.
- **design-1-12 — The standard's rules on Risks and Alternatives are not met.**
  - There is no Risks & Mitigations section.
  - Rejections are attributed to "Rejected by author:" without a link.
  - "the brief" and "the review" are not linked.
  - Alternative C's rationale is history, not a trade-off.
- **design-1-13 — G10 contradicts the design (lines 126–130, 655–657).** The design adds:
  - the Requests row;
  - key-change banners;
  - a "Check for Updates…" item;
  - a "Launch at login" toggle;
  - a countdown ring.

### 🟢 Nits

- **N1 (lines 79–80):** "any handshake makes a contact" is wrong. A contact is created on the first message or file, not on handshake (`LanLinkViewModel.swift:465`).
- **N2 (line 394):** say that the transcript hashes the exact bytes sent and received, not re-encoded JSON.
- **N3 (line 428):** the 2^32 limit has no stated reason.
- **N4 (lines 107–108):** the Requests rule is nested under G4.
- **N5 (lines 512–520):** if the key changed, the v1 placeholder device ID is never resolved. The v1 migration also conflicts with the non-goal.
- **N6 (line 620):** `endsAt` depends on the creator's clock. Send a duration instead.
- **N7 (lines 168–170):** "readable by any process" overstates the risk. macOS 14 protects app containers.
- **N8 (lines 545–555):** unacked 100 MB files are resent in full on every reconnect. Dedupe at `fileStart`.
- **N9 (lines 116–119):** the "within 10 s" claim fails for contacts added by IP. The dial-retry cadence is undefined.
- **N10 (lines 691–694):** the GitHub run number can reset. Add an offset.
- **N11:** the Alternatives are ordered A…K, M, N, L.

---

## egm-structural

### Structure map

- **Headings:**
  - one H1 and eight H2s, with no skipped heading levels;
  - all fences and tables are closed.
- **Mapping to the standard:**

  | Standard section | This document |
  | :--- | :--- |
  | Problem Statement | The Problem |
  | Goals & Non-Goals | Goals + Non-Goals |
  | Proposed Architecture | Technical Plan |
  | Alternatives | Alternatives Considered |
  | Risks & Mitigations | **missing** |

### 🔴 Blockers

- **structural-1-1 — The required "Risks & Mitigations" section is missing.**
  - Risks are scattered across Q1–Q4, the forged device ID case, the safety-code limit, "What this does not fix", device ID privacy, room swap, the 2^32 limit and Q3.
  - Several have no mitigation, such as Q3 and the Q1 file fallback.
  - Fix: add an H2 with a table: Risk / Impact / Mitigation / Phase.
- **structural-1-2 — All 14 alternatives say "Rejected by author:" with no link (lines 723…859).**
  - Drop the attribution and keep the technical reason.
  - Alternative C needs a real reason.
  - The same applies to "Chosen by the author" (lines 330, 378).

### 🟡 Major

- **structural-1-3 — Alternatives are labelled out of order:** A–K, then M, N, L.
- **structural-1-4 — The Requests requirement is nested under G4** with no ID and no success criterion. Make it its own goal.
- **structural-1-5 — G10's "no new always-visible control" contradicts the plan.** The plan adds the Requests row, Check for Updates, the Launch at login toggle and slash suggestions.
- **structural-1-6 — The payload table (line 466) is missing fields.** It has no `room` or `endsAt` (§9), and the shape of `members` is undefined.
- **structural-1-7 — Unlinked sources:** "the review" (line 427) and "the brief" (lines 810, 838–841).
- **structural-1-8 — CUJ 1 shows a safety code** before any pair of Macs exists, but the safety code is defined per pair.

### 🟢 Nits

- **N1:** the heading names differ from the standard's names.
- **N2:** two cross-reference styles are mixed ("§2" vs "section 2").
- **N3:** line 505 is not wrapped.
- **N4:** the list at lines 350–359 mixes styles, and its last line runs into the bullet above.
- **N5:** there are backticks inside a `text` code fence (lines 402–403).
- **N6:** the Open Questions don't share a structure. Use question / impact / fallback / resolved-by.
- **N7:** "Option A" refers to an option list that isn't in this document. Point to Alternatives D and E instead.
- **N8:** the update check in CUJ 2 (at launch) doesn't match §12. CUJ 6 leaves out the 30 s grace period.
- **N9:** the `sent` status is never derived.

---

## egm-style

The code citations were verified, except style-1-20.

### 🟡 Major

- **style-1-1 (lines 56–58):** the text says the wrong side drops the connection. It's the **older** build that drops it when it receives an unknown packet.
- **style-1-2 (lines 62–65):** the crash claim goes too far. SwiftData migrates many additive changes automatically. Rewrite it as "a schema change SwiftData can't migrate automatically makes the app crash with no recovery".
- **style-1-3 (lines 68–71):** hedged premises lead to an absolute conclusion ("every friend… on every update"). Make the conclusion conditional and link it to Q1.
- **style-1-4 (lines 107–108):** the Requests requirement is nested under G4.
- **style-1-5:** version numbers conflict. G2 uses v1.0.0→v1.0.1; CUJ 2 uses v2.0.0→v2.0.1. Use v2 throughout.
- **style-1-6:** the Non-Goal ("storage incompatible") conflicts with the v1→v2 migration in §5. Narrow the Non-Goal to wire compatibility.
- **style-1-7:** G8's "same order" promise is stronger than §7 delivers. Order only converges once members have the same messages.
- **style-1-8:** "writes nothing to disk" is absolute in G9, CUJ 6 and Alternative I, but §9 admits swap and sleep-image writes. Narrow the wording.
- **style-1-9:** "only new control" is inconsistent between G10 and §11, and the controls listed in design-1-13 contradict it. Also, there are no palette commands for:
  - accepting or declining a request;
  - accepting a new key;
  - adding or removing a group member;
  - leaving a room;
  - checking for updates.
- **style-1-10 (lines 334–336):** "impossible to match the hardware UUID" is false (same issue as design-1-3).
- **style-1-11 (lines 360–363):** the forged device ID case leaves out the denial of service (same issue as design-1-2).
- **style-1-12 (line 378):** "Option A" collides with "Alternative A".
- **style-1-13:** peer IDs and device IDs are mixed in the roster check and the `senderID` sort key (same issue as design-1-4 and design-1-8).
- **style-1-14 (lines 504–517):** "Both Macs compute the same ID" is not true for migrated contacts.
- **style-1-15 (Alternative F, G8):** "removal takes effect at once" is overstated (same issue as design-1-6).

### 🟢 Nits

- **Speculative or opinion wording:**
  - 15: "would give up at the first step"; "will not survive being shared";
  - 18: "a nuisance", "most messages", "nearly always";
  - 19: "clutter" and "every other messenger" are opinions; tie them to G10 instead.
- **Overstatements:**
  - 16: "encrypts everything" (Bonjour and hello are plaintext);
  - 21: "can only mean tampering", plus "in practice never happens" (also "the review" is undefined, and the 2^32 limit has no reason);
  - 22: "only the real I can compute" dh2 (R can compute it too).
- **Wording and consistency:**
  - 17: "always… for a few days" contradicts itself;
  - 23: the Gatekeeper message is quoted two different ways.
- **Missing references and fields:**
  - 20: the tie-break citation should also cite `NetworkManager.swift:671`;
  - 24: room fields are missing from the roster table;
  - 25: `sent` and mixed outcomes are underived;
  - 26: three claims have no source: "flapping seen today", "RTT 1–10 ms", and "Noise packages maintained by 1–2 people";
  - 27: "the brief" is undefined.
- **Housekeeping:**
  - "each part has one job", but MessageRouter has four;
  - line 505 wrap;
  - "simple" in "simple subsequence match";
  - Alternative C's reason;
  - Alternative order A…K, M, N, L;
  - Q4 repeats Alternative N;
  - "any process" overstates the risk;
  - "within a few seconds" is unmeasured.

---

## Overlap with Stages 5 and 6

| Topic | Stage 7 IDs | Earlier stages |
| :--- | :--- | :--- |
| Safety code can be beaten | design-1-1 | Inventive IC-2 |
| Device ID leaks in plaintext and enables a DoS; privacy claim is false | design-1-2, design-1-3, style-1-10, style-1-11 | Zoom Out ZO-M2; Inventive IC-3; Comprehension #15 |
| Lamport `"me"` tie-break | design-1-4, style-1-13 | Comprehension #6 |
| Removal not instant | design-1-6, style-1-15 | Inventive IC-6 |
| peer ID vs device ID mix-ups | design-1-8, style-1-13, style-1-14 | Zoom Out ZO-M2; Comprehension #1, #2, #4, #7, #19 |
| v1 migration conflicts with Non-Goal | style-1-6, design N5 | Zoom Out ZO-M3; Comprehension #2 |
| G10 exceptions | design-1-13, structural-1-5, style-1-9 | Zoom Out ZO-M1; Comprehension #10 |
| Requests nested under G4 | structural-1-4, style-1-4, design N4 | Comprehension #26 |
| Roster fields missing | structural-1-6, style N24, design-1-7 | Comprehension #16, #17 |
| `sent` status not derived | structural N9, style N25 | Comprehension #13 |
| "the brief" / "the review" unlinked | structural-1-7, style N27, design-1-12 | Comprehension #25 |
| Alternatives out of order | structural-1-3, design N11 | Comprehension #32 |
| Q3 open; key custody | design-1-11 | Comprehension #27 |

## New in Stage 7 (not raised earlier)

- design-1-5: SwiftData upsert allows overwriting messages.
- design-1-9: a decode failure tears down the session; unknown kinds are never acked.
- design-1-10: Requests have no storage cap.
- design-1-11: the self-signed certificate expires and its keys are concentrated in one place.
- structural-1-1: there is no Risks & Mitigations section.
- structural-1-2: rejections are attributed to the author.
- style-1-1: the wrong side is named as dropping the connection.
- style-1-2: the crash claim goes too far.
- style-1-3: hedged premises lead to an absolute conclusion.
- style-1-5: version numbers conflict.
- style-1-8: "writes nothing to disk" is too absolute.
