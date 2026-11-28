# Goldfish Annotated Review Report

**Status:** resolved. Auto-accepted on 2026-11-28: all PROPOSE FIX items applied to `docs/designs/lanlink-v2.md` (and `design_draft.md`), with the DetailedRange consistency edits. CONTEST (Issue 4 wording) and DECLINE (structural N1) left as recorded.

**Target:** `docs/designs/lanlink-v2.md`, FeatureRange lines 1–861
**Source:** `critic_report.md`, Stage 7 round 1 (reviewers `egm-design`, `egm-structural` and `egm-style`)

The author has already decided four questions: D1 to D4 below. Findings that
overlap have been merged and keep every original ID. The "Proposed Edit"
lines describe what will be replaced. The full replacement text is applied
only after you approve.

**Author decisions (made through the question gates):**

| ID | Topic | Decision |
| :--- | :--- | :--- |
| D1 | Device ID | Keep the hashed hardware UUID, with these hardening changes:<br>• it travels only inside the sealed `ready` message;<br>• a new key becomes a separate pending item;<br>• a session that proves the pinned key is never paused;<br>• a roster never changes a key the user pinned. |
| D2 | Safety code | Commit-reveal short authentication string (SAS), still 4 emoji. |
| D3 | v1 migration | Drop it. `SchemaV2` becomes the first versioned schema. |
| D4 | Group removal | Epoch check, both when a roster is applied and on reconnect. |

## Prioritized Findings & AI Suggestions

### [Issue 1] [`egm-design`] - Severity: Blocker — the safety code can be beaten by birthday search (design-1-1)
*   **Affected Scope:** [Lines 364-369](docs/designs/lanlink-v2.md#L364-L369) (§2), CUJ 3, lines 356-358 and 589-595
*   **Discrepancy Description:** The code is a 32-bit value computed per pair, over peer IDs the attacker can choose. An attacker in the middle at first contact needs only about 2^16 work per side to make both victims see the same code.
*   **Rationale:** Every trust decision rests on comparing this code.
*   ***AI Suggestion:*** PROPOSE FIX (D2)
*   ***Justification:*** The critique is valid, and the author chose commit-reveal.
*   ***Proposed Edit:***
    *   §2: replace the safety-code bullet with a commit-reveal SAS run by `/verify` over the live session:
        1. A sends H(nonce_A).
        2. B replies with nonce_B.
        3. A reveals nonce_A.
        4. Code = first 4 bytes of SHA-256(sorted peer IDs ‖ session transcript ‖ nonce_A ‖ nonce_B), shown as 4 emoji.
    *   State the attacker's chance: 2^-32 per attempt. Each failed comparison is visible to the users.
    *   Update CUJ 3 to match ("both Macs connected, both run `/verify`").
    *   Remove the "4 billion is enough" sentence.

### [Issue 2] [`egm-design`, `egm-style`] - Severity: Blocker — anyone can freeze delivery to any contact (design-1-2, style-1-11)
*   **Affected Scope:** [Lines 324-363](docs/designs/lanlink-v2.md#L324-L363) (§2), lines 589-599 (§7)
*   **Discrepancy Description:**
    *   The device ID is sent in plaintext and is only a claim.
    *   Sending a contact's device ID with any key marks that contact `keyChanged` and pauses delivery everywhere.
    *   A malicious admin can do the same through a roster.
*   **Rationale:** This is a free, repeatable denial of service. It also trains users to click "accept".
*   ***AI Suggestion:*** PROPOSE FIX (D1)
*   ***Justification:*** The critique is valid.
*   ***Proposed Edit:***
    *   §2: replace "marks the contact `keyChanged`… pauses delivery" with a **pending-key item**. Delivery to and from sessions that prove the pinned key carries on as normal. At most one pending item exists per contact. It is replaced only after 24 h, or after the pinned key reconnects and the pending item is cleared. Nothing is sent to the new key until the user accepts it.
    *   Rewrite "What a forged device ID can do" to state the remaining effect: a banner is shown, and nothing is paused.
    *   §7: a roster key never overrides a key the user pinned. It can only create a pending item.

### [Issue 3] [`egm-structural`] - Severity: Blocker — no Risks & Mitigations section (structural-1-1, design-1-12 part)
*   **Affected Scope:** whole FeatureRange
*   **Discrepancy Description:** The standard requires a Risks & Mitigations section. Risks are currently scattered, and several have no mitigation.
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** Add the H2 `## Risks & Mitigations` before Alternatives. It is a table with the columns Risk / Impact / Mitigation / Phase, and 13 rows:
    1. Signing key or certificate lost or leaked
    2. Q1/Q2 spike fails
    3. Q4 IOKit access
    4. Device ID tracks a Mac for life
    5. Peer ID broadcast in TXT
    6. Pending-key denial of service
    7. TOFU (trust on first use) at first contact
    8. Admin's vouching for other members' keys
    9. Request flooding
    10. Room text in swap
    11. Client-isolating Wi-Fi
    12. No relay
    13. Version skew

### [Issue 4] [`egm-structural`] - Severity: Blocker — every alternative says "Rejected by author:" with no link (structural-1-2, design-1-12 part)
*   **Affected Scope:** [Lines 713-860](docs/designs/lanlink-v2.md#L713-L860)
*   **Discrepancy Description:** The rejections are attributed with no link. Alternative C's rationale is history, not a reason. "The brief" is cited but not linked.
*   ***AI Suggestion:*** CONTEST (attribution) / PROPOSE FIX (Alternative C, links)
*   ***Justification:***
    *   The standard's rule (`feature-spec-standard.md`, Alternatives Rule) forbids attributing a rejection to a **maintainer** without a link.
    *   The author here is the design's own author, and the EGM draft template (`skills/egm-draft/SKILL.md`, Step 4.3) asks for the wording "Rejected by author: [technical rationale]".
    *   Each entry already gives a technical rationale.
*   ***Proposed Edit:***
    *   Keep the "Rejected by author:" wording.
    *   Rewrite Alternative C's reason: SwiftUI/AppKit/SwiftData/Keychain don't exist on Linux, and Docker's Linux VM can't show a macOS window and breaks Bonjour.
    *   Link `concepts_brief.md` (`../../concepts_brief.md`) at every mention of "the brief".

### [Issue 5] [`egm-design`, `egm-style`] - Severity: Major — the identity privacy claims are wrong (design-1-3, style-1-10)
*   **Affected Scope:** [Lines 330-336](docs/designs/lanlink-v2.md#L330-L336), 385-387, 456-458
*   **Discrepancy Description:**
    *   The device ID, key and name are sent in plaintext.
    *   The claim that it's "impossible to match the hardware UUID" is false.
    *   The peer ID in TXT is a stable tracker.
*   ***AI Suggestion:*** PROPOSE FIX (D1)
*   ***Proposed Edit:***
    *   §2: the device ID and name are sent only inside the sealed `ready` message.
    *   Replace the "impossible" sentence with: "The device ID does not reveal the hardware UUID, but anyone who already knows a Mac's UUID can compute it."
    *   State that the TXT `id` (peer ID) is a stable identifier visible to everyone on the network, and list it in Risks.
    *   §3 diagram: hello and helloAck carry `proto, caps, peerID, s.pub, e.pub`. `ready` carries `transcript, deviceID, name`.

### [Issue 6] [`egm-design`, `egm-style`] - Severity: Major — the Lamport tie-break uses "me" (design-1-4, style-1-13 part)
*   **Affected Scope:** line 496, lines 578-583
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:***
    *   `Message.senderID` always holds a real device ID, including this Mac's own. `isFromMe` is derived from it.
    *   Sort by (lamport, senderID, id).

### [Issue 7] [`egm-design`] - Severity: Major — a SwiftData unique attribute upserts, so duplicates overwrite (design-1-5)
*   **Affected Scope:** lines 543-544. See also `LanLink/ViewModels/LanLinkViewModel.swift:346-359`.
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** §6: before inserting, look up (conversationID, senderID, id). A match is dropped and re-acked, never overwritten. A matching `id` with a different sender or conversation is dropped as invalid.

### [Issue 8] [`egm-design`, `egm-style`] - Severity: Major — removal is not instant (design-1-6, style-1-15)
*   **Affected Scope:** G8 (lines 120-123), §7 (lines 584-588), Alternative F
*   ***AI Suggestion:*** PROPOSE FIX (D4)
*   ***Proposed Edit:***
    *   §7: applying a roster cancels outbox rows to removed members.
    *   On `sessionOpened`, both sides exchange `epochSync {conversationID: epoch}` for the groups they share before flushing group rows. A group row is sent only if the recipient is in the higher-epoch roster. The side with the older epoch asks for the roster from the admin, or from a peer who has it, and verifies it against the admin's pinned key.
    *   G8 and Alternative F: say that removal takes effect for each sender as soon as it holds, or learns of, the newer epoch.

### [Issue 9] [`egm-design`] - Severity: Major — rooms write to disk (design-1-7)
*   **Affected Scope:** G9, §7 "members who have not met", §9
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:***
    *   §9: room invites go only to the creator's contacts.
    *   A roster with `isRoom = true` never creates `Contact` rows. Unknown co-members exist only in `RoomStore`, by name and key, for the life of the room.
    *   The Requests rule doesn't apply inside a room.

### [Issue 10] [`egm-design`, `egm-style`] - Severity: Major — admin authority and vouched contacts; ID mix-ups (design-1-8, style-1-13 part)
*   **Affected Scope:** lines 563-571, 593-599
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:***
    *   §7: a roster is accepted only over a session whose key equals the pinned key of the conversation's admin.
    *   Introduced contacts can post in that group. Their direct messages and files go to Requests until the user accepts them.
    *   `removedSelf` checks this Mac's own **device ID**.
    *   The admin's vouching for introduced members' keys is listed in Risks as accepted.

### [Issue 11] [`egm-design`] - Severity: Major — gaps in version coexistence (design-1-9)
*   **Affected Scope:** G5, §4
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** Add to §4:
    *   A payload that opens (authenticates) but fails to decode is skipped and logged. The session stays open.
    *   All new fields are optional.
    *   Each new payload kind needs a capability and is never sent without it.
    *   Outbox rows are re-checked against the latest caps on every `sessionOpened`.
    *   Drop the `outbox` capability (ZO-N2).

### [Issue 12] [`egm-design`] - Severity: Major — Requests can fill the disk (design-1-10)
*   **Affected Scope:** §8
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** §8 and the new G12: at most 20 request senders and 50 text messages per sender, of up to 4 KB each. Beyond that the oldest are dropped. Requests may not send files or rosters.

### [Issue 13] [`egm-design`] - Severity: Major — signing-key lifecycle (design-1-11)
*   **Affected Scope:** Q3, §12
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:***
    *   §12: the certificate is created with 20-year validity.
    *   Both the `.p12` and the EdDSA key are backed up offline.
    *   The release workflow uses a GitHub environment that requires approval.
    *   Build number = 1000 + run number.
    *   Q3 is removed from Open Questions and listed in Risks.

### [Issue 14] [`egm-design`, `egm-structural`, `egm-style`] - Severity: Major — G10 contradicts the design (design-1-13, structural-1-5, style-1-9)
*   **Affected Scope:** G10 (lines 126-130), §11 (lines 655-657), §10
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:***
    *   G10 becomes: "No new toolbar buttons. One new navigation control (the List/Radar switch). Status indicators (the Requests row, key banners, the room countdown) and Settings or app-menu items are allowed. Every new action can be run from ⌘K."
    *   §10 adds `/requests`, `/key accept|keep`, `/members add|remove`, `/leave`, `/room end` and `/updates`. It defines `/send` (opens the file picker) and `@all`.
    *   §11 uses the same wording as G10.

### [Issue 15] [`egm-structural`, `egm-style`] - Severity: Major — the Requests rule is nested under G4 (structural-1-4, style-1-4, design N4)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** Move it out as **G12. Strangers can't push content**, with a success line taken from Issue 12.

### [Issue 16] [`egm-structural`, `egm-design`] - Severity: Major — the roster table is missing fields (structural-1-6, design-1-7 part, style N24)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** The §4 table defines:
    *   `roster {conversationID, epoch, title, adminID, isRoom, durationSeconds?, members:[{deviceID, publicKey, name}]}`
    *   `epochSync`
    *   `verifyCommit` / `verifyNonce` / `verifyReveal`
*   `durationSeconds` replaces `endsAt`, which avoids clock skew (design N6).

### [Issue 17] [`egm-structural`] - Severity: Major — alternatives are lettered out of order (structural-1-3, design N11)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** Move L (relay server) before M, so the letters run A–N.

### [Issue 18] [`egm-structural`] - Severity: Major — "the review" and "the brief" are not linked (structural-1-7, style N27)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** Link `../../concepts_brief.md`. Replace "raised in the review" with "raised in the brainstorm review recorded in the brief".

### [Issue 19] [`egm-structural`] - Severity: Major — CUJ 1 shows a safety code before a pair exists (structural-1-8)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** CUJ 1 shows "your ID" (the first 8 characters of the peer ID). The menu bar and the sidebar footer show the same value.

### [Issue 20] [`egm-style`] - Severity: Major — the wrong side drops the connection (style-1-1)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** "An older build that receives an unknown outer packet type drops the connection."

### [Issue 21] [`egm-style`] - Severity: Major — the crash claim is overstated (style-1-2)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** "Any schema change SwiftData cannot migrate automatically makes the app crash on launch, with no way to recover."

### [Issue 22] [`egm-style`] - Severity: Major — hedged premises lead to an absolute conclusion (style-1-3)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** "If an update loses Keychain access (Open Question Q1), the app creates a new key and every peer sees the key-changed warning."

### [Issue 23] [`egm-style`] - Severity: Major — version numbers (style-1-5)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** G2 uses v2.0.0 → v2.0.1.

### [Issue 24] [`egm-style`] - Severity: Major — the Non-Goal conflicts with the migration (style-1-6, style-1-14, design N5)
*   ***AI Suggestion:*** PROPOSE FIX (D3)
*   ***Proposed Edit:***
    *   Remove the §5 "Migration from v1" bullet.
    *   `SchemaV2` is the first versioned schema, with an empty migration plan.
    *   If a v1 store is found, it is moved to `backup-<date>/` and the app starts fresh.
    *   The Non-Goal says this.

### [Issue 25] [`egm-style`] - Severity: Major — the G8 ordering promise is too strong (style-1-7)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** "Members who have received the same messages show them in the same order."

### [Issue 26] [`egm-style`] - Severity: Major — "writes nothing to disk" is absolute (style-1-8)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** In G9, CUJ 6 and Alternative I: "LanLink writes no room content to disk itself. macOS swap and sleep images are outside its control."

### [Issue 27] [`egm-style`] - Severity: Major — "Option A" collides with "Alternative A" (style-1-12, structural N7)
*   ***AI Suggestion:*** PROPOSE FIX
*   ***Proposed Edit:*** "Chosen by the author: the three-key-agreement handshake, over Alternatives D and E."

### [Issues 28–55] Nits
| ID | Finding | Suggestion |
| :--- | :--- | :--- |
| design N1 | Contacts are made on the first message or file, not at handshake | PROPOSE FIX |
| design N2 | Transcript should hash the exact bytes | PROPOSE FIX |
| design N3, style 21 | The 2^32 cap is unexplained; "can only mean tampering"; "in practice never" | PROPOSE FIX: 64-bit counter, close at overflow; "is treated as tampering" |
| design N7, style hk | "Any process can read" is overstated | PROPOSE FIX: calibrate (macOS 14+ app-container protection) |
| design N8 | Unacked files are re-sent in full | PROPOSE FIX: receiver acks at `fileStart` if it already has the file |
| design N9, style hk | "Within 10 s" / "a few seconds" have no stated dial cadence | PROPOSE FIX: retry every 30 s while visible, every 60 s for IP contacts |
| design N10 | Run number can reset | PROPOSE FIX (Issue 13) |
| structural N1 | Heading names differ from the template | DECLINE |
| structural N2 | Cross-references use two styles | PROPOSE FIX: use "§n" |
| structural N3, style hk | Line 505 wrap | PROPOSE FIX |
| structural N4 | Lazy list at lines 350–359 | PROPOSE FIX |
| structural N5 | Backticks inside a text fence | PROPOSE FIX |
| structural N6 | Open Questions have uneven shapes | PROPOSE FIX: question / impact / fallback / resolved by |
| structural N8 | CUJ 2 and CUJ 6 don't match §12 and §9 | PROPOSE FIX |
| structural N9, style 25 | `sent` and mixed status not derived | PROPOSE FIX: `sent` = some rows sent, none acked; mixed = "delivered to n of m" |
| style 15, 17, 18, 19 | Speculative or opinion wording | PROPOSE FIX |
| style 16 | "Encrypts everything" | PROPOSE FIX: "every payload after the handshake" |
| style 20 | Tie-break citation | PROPOSE FIX: cite `NetworkManager.swift:345` and `:671` |
| style 22 | dh2 "only the real I" | PROPOSE FIX: "an outsider without s_I cannot compute it" |
| style 23 | Gatekeeper string differs between two places | PROPOSE FIX: one wording, captured in the spike |
| style 26 | Unsourced claims (flapping, RTT, Noise maintainers) | PROPOSE FIX: calibrate the wording |
| style hk | "Each part has one job" | PROPOSE FIX: "each part owns one area" |
| style hk | "simple" | PROPOSE FIX: drop |
| style hk | Q4 repeats Alternative N | PROPOSE FIX: cross-reference instead |
| style hk | Alternative C reason | PROPOSE FIX (Issue 4) |

## DetailedRange consistency edits (follow from D1–D4; Stage 9 reviews them)

* **Item 4:** add `Identity(deviceID:)` as a test initializer.
* **Item 5:** the SAS is a state machine with `verifyCommit`, `verifyNonce` and `verifyReveal`.
* **Items 8–11:**
  * `deviceID` and `name` move into `ready`.
  * There is one `NetworkEvent` list.
  * `SessionManager` is transport only. It provides `send(_:toPeer:)` and `connect(toHost:port:)`.
  * The pin policy lives in `MessageRouter`, on the main actor.
* **Items 14, 15 and 22:**
  * No `SchemaV1`, no `v1:` placeholders, no `MigrationTests`.
  * `directID` comes from device IDs.
* **Item 21:** the pending-key item has Accept and Keep. Keep records the rejected key.
* **Item 35:** epoch check, plus dedupe at `fileStart`.
* **Items 40 and 48:** the tie-break uses the device ID; the radar angle comes from the peer ID.
* **Items 49 and 50:** remove both.

## Counts
* **PROPOSE FIX:** 26 Blocker/Major issues (Issue 4 is partly contested), plus 24 Nits
* **CONTEST:** 1 (the "Rejected by author" wording in Issue 4)
* **ESCALATE:** 0
* **DECLINE:** 1 (structural N1)
