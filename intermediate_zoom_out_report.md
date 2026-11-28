# Stage 8: Intermediate Zoom Out Review: `docs/designs/lanlink-v2.md`

* **Target:** the full file, lines 1–1711. The Detailed Implementation Plan starts at line 1018.
* **Context:** `zoom_out_report.md` (Stage 5), `concepts_brief.md`, and the source code. No other context files were used.
* **Reviewer:** `egm-zoom-out`, dispatched directly with standard `zoom-out-standard`. It completed.

**Context check:** passes. The objective and motivation are clear (lines 11–90).

**Verdict:** needs revision. There are no blockers.

## 1. Status of the Stage 5 findings

### Major

| ID | Status | Evidence |
| :--- | :--- | :--- |
| ZO-M1 Scope bundling | **Still open** | G9 (line 126) and G11 (line 136) are still goals. G10 still makes an exception for the radar (lines 131–132). Phases 4–6 (lines 1600–1685) are not marked as cuttable, although the brief says the radar can be cut (brief lines 169 and 251). |
| ZO-M2 Device ID | **Inconsistencies fixed; cost made worse** | One rule for which ID keys what is now stated (lines 337–349) and applied everywhere. But the hardware UUID, IOKit, Q3 and the UserDefaults fallback all remain (lines 190–194 and 1063–1068). The device ID now also drives a pending-key subsystem (see N1). |
| ZO-M3 v1 migration | **Fixed, with one contradiction** | There is no migration and no `v1:` IDs. However, §5 (line 585) says a v1 store shows the recovery screen, while Non-Goals (lines 171–172), item 14 (line 1248) and `StoreTests` (line 1345) say it is moved aside automatically (see N7). |
| ZO-M4 Network/storage coupling | **Fixed** | `SessionManager` is transport only (lines 310, 317, 1195–1198). `MessageRouter` runs on the main actor. `NetworkEvent` is defined once. A new concern follows from this: N2. |
| ZO-M5 Rooms as a parallel system | **Still open** | `Room`, `RoomMessage`, `RoomChatView` and the room send path are still separate (lines 1638–1647). Alternative I now says "same conversation shape" (lines 964–965), which item 46 contradicts. The brief rejected a separate rooms system (brief line 238). |
| ZO-M6 Unnamed handshake | **Partly fixed; named wrongly** | The text cites "Noise KK-style" (line 429). KK includes an `ss` DH and needs pre-known statics. The {ee, se, es} set with statics exchanged in the first round matches XX. The design also uses one HKDF over the concatenated DHs, where XX uses MixKey chaining and key confirmation. |

### Nits

| ID | Status | Evidence |
| :--- | :--- | :--- |
| ZO-N1 `FileKeyStore` built early | **Still open, and widened** | `FileKeyStore` is still built before the spike (lines 1052–1054). A UserDefaults device-ID fallback is now also built early (lines 1066–1067). |
| ZO-N2 `outbox` capability | **Fixed** | Capabilities are now `ack`, `groups`, `rooms` and `verify` (lines 512 and 1149). |
| ZO-N3 Requests logic written twice | **Still open** | The logic is written in the view model in Phase 1 and moved later. The text also disagrees on when: "Phase 2–3" at line 1299 versus "Phase 3" at line 1483. |
| ZO-N4 Low-level detail | **Mostly still open** | Still present: the `RosterReducer` signature, the `Command` struct, the 0.6 s pulse and the "first 2 bytes" angle. New: the `KeyStore`, `Identity`, `deriveKeys` and `Sealer` signatures, and the `VerifySession` state names. |
| ZO-N5 Housekeeping items | **Fixed** | The plan now ends at item 48. |
| ZO-N6 `Ordering.swift` | **Still open** | The late-arrival rule appears in both item 38 (lines 1551–1552) and item 40 (line 1577). |
| ZO-N7 Warnings-as-errors | **Fixed** | Lines 1697–1699. |
| Reuse of `chunkSize`/`stallTimeout` | **Fixed** | Lines 622, 1217 and 1224. |

### Inventive Catalyst

| ID | Status | Evidence |
| :--- | :--- | :--- |
| IC-1 Relaying rationale | **Still open** | Line 160 still says relaying "would need signatures". Keeping relaying out is the right call, but the reason given is wrong. Restate it as a scope decision. |
| IC-2 Safety code | **Fixed** | Commit-then-reveal is now used (lines 402–419, items 5 and 21). It introduces a new contradiction: N5. |
| IC-3 Device ID in plaintext | **Partly fixed** | The device ID and name are now sealed in `ready` (lines 362–364 and 454–455). The peer ID is still in the TXT record; this is an accepted risk (line 856). |
| IC-4 Room messages lost in a flap | **Still open** | Implicitly accepted (lines 713–716). It should be listed in Risks. |
| IC-5 Outbox on its own `@ModelActor` | **Not adopted** | Correctly not adopted. No change needed. |
| IC-6 Removal for offline members | **Fixed, at a cost** | Cancelling on roster apply and `epochSync` were added. The mechanism is heavier than it needs to be: see N4. |

## 2. New findings

* **N1 🟡 Major: the pending-key subsystem is the cost of keeping the device ID, and it keeps growing**
  * **Where:** lines 376–401, 549–551, 762, 1321–1330, 1340.
  * **What was added:** single pending key, 24 h replacement window, `rejectedKeys` with no size limit, a rate limit on forged-ID banners, a roster-versus-pin path, `/key accept|keep`, and its own test suite.
  * **Why it exists:** all of this follows from keying contacts by a claim that is never proven.
  * **Recommendation:** at least put a limit on `rejectedKeys`. Better, reconsider whether the device ID is worth it. This is the second review to ask.

* **N2 🟡 Major: `MessageRouter` has become the new monolith, and ownership of incoming messages is split**
  * **Where:** lines 311, 332, 1492–1520, 1547.
  * **Problem:**
    * Item 35 owns pin policy, pending keys, `epochSync`, the outbox, capability gating, reconnect timers, expiry, file streaming, dedupe, acks and saving messages.
    * `ConversationService.handle(payload:)` also handles receiving and the Requests rule.
    * Three questions have no answer: which component saves a message, whether the Requests check happens before saving and acking, and whether requests are acked.
    * There are two "Received `message`" bullets.
  * **Recommendation:**
    * The router does gating, the outbox and acks.
    * `ConversationService` does persistence, Requests and rosters.
    * State the order of incoming steps once.

* **N3 🟡 Major: Phase 0 depends on a component that is only built in Phase 2**
  * **Problem:**
    * Item 10 and §2 put pin and pending policy in `MessageRouter`.
    * Phase 0 ships the pending-key UI and `KeyChangeTests`.
    * `MessageRouter` is created in item 35, which is in Phase 2.
    * Item 19 puts the event loop in the view model in Phase 0.
  * **Recommendation:** create a thin `MessageRouter` (pin gate plus event fan-out) in Phase 0, and add the outbox to it in Phase 2.

* **N4 🟡 Major: `epochSync` is a blocking exchange before flushing, with unclear edge cases, for little gain**
  * **Where:** lines 528, 599, 675–680, 1505–1507.
  * **Problem:**
    * There is no timeout, and nothing says what happens when the peer sends no `epochSync`.
    * Each side decides "shared groups" on its own, so they can disagree.
    * The epoch is not authenticated, so any member can freeze another's rows for a group.
    * It is listed as an outbox payload kind but is sent live.
    * A malicious removed member can lie in `epochSync` anyway.
  * **Simpler alternative:** carry `epoch` on every group payload. A sender that sees a higher epoch freezes that group until it receives the admin's roster.

* **N5 🟡 Major: `/verify` for a pending key contradicts the quarantine**
  * **Problem:**
    * §2 says nothing is accepted from or sent to the new-key session (line 383).
    * Item 21 runs `VerifySession` over that same session (lines 1323–1324). So `verify*` payloads must be exempt from the quarantine, or the key-change path in CUJ 3 cannot finish.
    * After a successful verify, "Accept new key" sets `trust = .unverified` (line 1326). Explain why, or set it to `.verified`.

* **N6 🟢 Nit: two fallbacks are built before the spike decides**
  * `FileKeyStore` and the UserDefaults device-ID fallback are both built in Phase 0.
  * Build the protocol and one implementation. Let the spike decide whether the other is needed.

* **N7 🟢 Nit: v1 store handling contradicts itself**
  * §5 line 585 conflicts with lines 171–172, 1248 and 1345 (see ZO-M3).
  * Simpler: drop v1 detection, and let the store-open failure path ("Start fresh, keeps a backup") cover it.

* **N8 🟢 Nit: the build-number rule is stated two ways**
  * §12 says 1000 + run number (lines 818–821).
  * Items 24 (line 1366) and 30 (line 1438) use `$GITHUB_RUN_NUMBER` with no offset.
  * Pick one rule. The "raise the offset" caveat is a manual trap.

* **N9 🟢 Nit: the command table grew without adding any capability**
  * `/send`, `/updates`, `/settings` and `/key` duplicate existing UI.
  * `/key` is a second way to make a security decision without seeing the code.
  * Drop `/key`, and have `/verify` open `VerifyView`.

* **N10 🟢 Nit: G12 and the Risks table are well-scoped**
  * Both are net simplifications.
  * Add IC-4 (room messages lost in a presence flap) to Risks.

## 3. Verdict

**Needs revision.** There are no blockers.

**What the Stage 6/7 fixes solved:**
* the ID rule;
* `NetworkEvent`;
* the transport-only `SessionManager`;
* the v1 migration;
* the `outbox` capability;
* warnings-as-errors.

The commit-then-reveal `/verify` is justified.

**Where scope grew:** almost all of the growth comes from two decisions that were kept:
* the device ID, which brought the pending-key subsystem (N1);
* pairwise groups, which brought `epochSync` (N4).

**Other problems:**
* `MessageRouter` has become the new monolith and is placed in the wrong phase (N2, N3).
* The quarantine blocks `/verify` (N5).
* ZO-M1 (cuttable phases) and ZO-M5 (a parallel rooms system) are still the largest simplification opportunities.

**Top three actions:**
1. Mark Phases 4–6 as cuttable, or move them into follow-up designs.
2. Replace `epochSync` with an epoch carried on every group payload.
3. Create a thin `MessageRouter` in Phase 0 that owns pin policy, and exempt `verify*` payloads from the quarantine.
