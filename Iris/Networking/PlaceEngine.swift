import Foundation
import Observation

/// Someone at the door of a Room this Mac hosts.
struct PlaceKnock: Identifiable, Equatable, Sendable {
    let deviceID: String
    let name: String
    let peerID: String
    let publicKey: Data
    let at: Date

    var id: String { deviceID }
}

/// A Room advertised on this network that this Mac isn't in.
struct NearbyPlace: Identifiable, Equatable, Sendable {
    let hostPeerID: String
    let hostName: String
    let advert: PlaceAdvert

    var id: UUID { advert.roomID }
}

/// Runs the place Room (docs/designs/iris-v3.md): opening one, knocking,
/// letting people in, posts, removal, handing over hosting, and turning a
/// Room into a memento when you leave. One Room at a time.
///
/// Sessions come from the router, which already holds one with every Mac
/// on the network. Room traffic is checked against the roster's keys, not
/// the contact pins, so being in a Room never makes anyone a contact.
@MainActor
@Observable
final class PlaceEngine {

    // MARK: Observable state

    /// The Room this Mac is in, if any.
    private(set) var roster: PlaceRoster?
    private(set) var posts: [PlacePost] = []
    /// Knocks waiting for this Mac (as host) to answer.
    private(set) var knocks: [PlaceKnock] = []
    /// The Room this Mac is knocking on.
    private(set) var knocking: NearbyPlace?
    private(set) var mementos: [PlaceRecord] = []
    /// Muted on this Mac only.
    private(set) var muted: Set<String> = []

    // MARK: Callbacks for the interface

    @ObservationIgnored var onNotice: (@MainActor (String) -> Void)?
    @ObservationIgnored var onKnock: (@MainActor (PlaceKnock) -> Void)?
    @ObservationIgnored var onPost: (@MainActor (PlacePost) -> Void)?

    // MARK: Dependencies

    @ObservationIgnored private let router: MessageRouter
    @ObservationIgnored private let archive: PlaceArchive
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var record: PlaceRecord?
    @ObservationIgnored private var limiter = PlaceRateLimiter()
    @ObservationIgnored private var knockingSince: Date?
    @ObservationIgnored private var hostGoneSince: Date?
    @ObservationIgnored private var aloneSince: Date?
    @ObservationIgnored private var advertised: PlaceAdvert?
    /// How long a knock waits for an answer.
    static let knockTimeout: TimeInterval = 60

    init(router: MessageRouter, archive: PlaceArchive, clock: @escaping () -> Date = Date.init) {
        self.router = router
        self.archive = archive
        self.clock = clock
        // A Room still open on disk means Iris quit or crashed inside it.
        for var record in archive.loadAll() where !record.isMemento {
            record.leftAt = record.posts.last?.sentAt ?? record.joinedAt
            archive.save(record)
        }
        reloadMementos()
    }

    private var me: PlaceMember {
        PlaceMember(deviceID: router.identity.deviceID, name: router.identity.displayName,
                    publicKey: router.identity.publicKey)
    }

    var isInside: Bool { roster != nil }
    var isHost: Bool { roster?.hostID == router.identity.deviceID }
    var keepsMemento: Bool { record?.keepMemento ?? true }

    /// Rooms advertised by other Macs here, one per Room.
    var nearby: [NearbyPlace] {
        var byRoom: [UUID: NearbyPlace] = [:]
        for peer in router.presence {
            guard let advert = peer.place, advert.roomID != roster?.roomID else { continue }
            let place = NearbyPlace(hostPeerID: peer.peerID, hostName: peer.name ?? "A Mac", advert: advert)
            if let existing = byRoom[advert.roomID], existing.advert.count >= advert.count { continue }
            byRoom[advert.roomID] = place
        }
        return byRoom.values.sorted { ($0.advert.name, $0.hostPeerID) < ($1.advert.name, $1.hostPeerID) }
    }

    /// Whether a member has a live session whose key matches the roster.
    func isReachable(_ member: PlaceMember) -> Bool {
        member.deviceID == router.identity.deviceID || session(for: member) != nil
    }

    // MARK: - Opening, knocking, leaving

    func openRoom(named name: String) async {
        guard roster == nil else { return }
        let room = PlaceRules.newRoom(name: name, host: me)
        enter(room, posts: [], hostName: me.name)
        await advertise()
    }

    func knock(on place: NearbyPlace) async {
        guard roster == nil, knocking == nil else { return }
        knocking = place
        knockingSince = clock()
        if router.session(forPeer: place.hostPeerID) == nil {
            await router.transport.dial(peerID: place.hostPeerID)
            let deadline = Date().addingTimeInterval(router.dialTimeout)
            while router.session(forPeer: place.hostPeerID) == nil, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        guard let info = router.session(forPeer: place.hostPeerID), info.has(.place) else {
            knocking = nil
            onNotice?(router.session(forPeer: place.hostPeerID) == nil
                      ? "Couldn't reach \(place.hostName)" : "\(place.hostName) needs to update Iris")
            return
        }
        let payload = SecurePayload(kind: .placeKnock,
                                    place: PlacePayload(roomID: place.advert.roomID, name: me.name))
        let sent = await router.transport.send(payload, toPeer: info.peerID)
        if !sent {
            knocking = nil
            onNotice?("Couldn't reach \(place.hostName)")
        }
    }

    func cancelKnock() {
        knocking = nil
        knockingSince = nil
    }

    /// Leave Room. A host hands the Room to the longest-present member first.
    func leave() async {
        guard let roster else { return }
        if isHost {
            if let next = PlaceRules.successor(of: roster, unreachable: unreachableMembers(of: roster)) {
                let handed = PlaceRules.handingOff(roster, to: next, removingHost: true)
                if let successor = handed.member(next) {
                    await send(.placeHandoff, PlacePayload(roomID: roster.roomID, roster: handed), to: successor)
                }
                await broadcast(.placeRoster, PlacePayload(roomID: roster.roomID, roster: handed),
                                in: handed, except: [next])
            }
        } else if let host = roster.host {
            await send(.placeLeave, PlacePayload(roomID: roster.roomID), to: host)
        }
        await becomeMemento()
    }

    // MARK: - Hosting

    func admit(_ knock: PlaceKnock) async {
        knocks.removeAll { $0.deviceID == knock.deviceID }
        guard let roster, isHost else { return }
        switch PlaceRules.admission(of: knock.deviceID, to: roster) {
        case .admit:
            break
        case .alreadyIn:
            return
        case .full, .removed:
            await deny(knock)
            return
        }
        let member = PlaceMember(deviceID: knock.deviceID, name: knock.name, publicKey: knock.publicKey)
        let next = PlaceRules.admitting(member, to: roster)
        apply(next)
        await send(.placeAdmit, PlacePayload(roomID: next.roomID, roster: next, posts: PlaceRules.history(posts)),
                   to: member)
        await broadcast(.placeRoster, PlacePayload(roomID: next.roomID, roster: next), in: next,
                        except: [member.deviceID])
        await advertise()
    }

    func deny(_ knock: PlaceKnock) async {
        knocks.removeAll { $0.deviceID == knock.deviceID }
        guard let roster else { return }
        _ = await router.transport.send(SecurePayload(kind: .placeDeny, place: PlacePayload(roomID: roster.roomID)),
                                        toPeer: knock.peerID)
    }

    /// Removes someone; they can't knock again on this Room.
    func remove(_ deviceID: String) async {
        guard let roster, isHost, let member = roster.member(deviceID), deviceID != roster.hostID else { return }
        let next = PlaceRules.removing(deviceID, from: roster)
        apply(next)
        let payload = PlacePayload(roomID: next.roomID, roster: next)
        await send(.placeRoster, payload, to: member)
        await broadcast(.placeRoster, payload, in: next)
        await advertise()
    }

    func setLetEveryoneIn(_ on: Bool) async {
        guard var next = roster, isHost, next.letEveryoneIn != on else { return }
        next.letEveryoneIn = on
        next.version += 1
        apply(next)
        await broadcast(.placeRoster, PlacePayload(roomID: next.roomID, roster: next), in: next)
        if on {
            for knock in knocks { await admit(knock) }
        }
    }

    // MARK: - Posting

    func post(_ text: String) async {
        guard let roster, let clean = PlaceRules.validText(text) else { return }
        let lamport = (posts.map(\.lamport).max() ?? 0) + 1
        let post = PlacePost(id: UUID(), senderID: me.deviceID, senderName: me.name, text: clean,
                             lamport: lamport, sentAt: clock())
        posts = PlaceRules.merging([post], into: posts)
        saveRecord()
        await broadcast(.placePost, PlacePayload(roomID: roster.roomID, post: post), in: roster)
    }

    /// Changes the text of a post you made, for everyone in the Room.
    func edit(_ postID: UUID, to text: String) async {
        guard let roster, let clean = PlaceRules.validText(text),
              let index = posts.firstIndex(where: { $0.id == postID && $0.senderID == me.deviceID }),
              posts[index].text != clean else { return }
        let edited = posts[index].edited(to: clean, at: clock())
        posts[index] = edited
        saveRecord()
        await broadcast(.placeEdit, PlacePayload(roomID: roster.roomID, post: edited), in: roster)
    }

    func toggleMute(_ deviceID: String) {
        if muted.contains(deviceID) { muted.remove(deviceID) } else { muted.insert(deviceID) }
    }

    func isMuted(_ deviceID: String) -> Bool { muted.contains(deviceID) }

    // MARK: - Mementos

    func setKeepMemento(_ keep: Bool) {
        record?.keepMemento = keep
        saveRecord()
    }

    func deleteMemento(_ roomID: UUID) {
        archive.delete(roomID)
        reloadMementos()
    }

    private func reloadMementos() {
        mementos = archive.loadAll().filter { $0.isMemento && $0.keepMemento }
    }

    // MARK: - Receiving

    func receive(_ payload: SecurePayload, from info: SessionInfo) async {
        guard info.trust != .refused, let place = payload.place else { return }
        switch payload.kind {
        case .placeKnock:
            receiveKnock(place, from: info)
        case .placeAdmit:
            receiveAdmit(place, from: info)
        case .placeDeny:
            guard let knocking, knocking.hostPeerID == info.peerID, knocking.advert.roomID == place.roomID else { return }
            cancelKnock()
            onNotice?("\(knocking.hostName) didn't let you into \(knocking.advert.name)")
        case .placeRoster, .placeHandoff:
            await receiveRoster(place, from: info)
        case .placePost:
            receivePost(place, from: info)
        case .placeEdit:
            receiveEdit(place, from: info)
        case .placeLeave:
            guard let roster, isHost, roster.roomID == place.roomID,
                  roster.member(info.deviceID)?.publicKey == info.publicKey else { return }
            let next = PlaceRules.leaving(info.deviceID, from: roster)
            apply(next)
            await broadcast(.placeRoster, PlacePayload(roomID: next.roomID, roster: next), in: next)
            await advertise()
        default:
            return
        }
    }

    private func receiveKnock(_ place: PlacePayload, from info: SessionInfo) {
        guard let roster, isHost, roster.roomID == place.roomID else { return }
        let name = PlaceRules.cleanName(place.name ?? info.name, fallback: info.name.isEmpty ? "A Mac" : info.name)
        let knock = PlaceKnock(deviceID: info.deviceID, name: name, peerID: info.peerID,
                               publicKey: info.publicKey, at: clock())
        switch PlaceRules.admission(of: info.deviceID, to: roster) {
        case .alreadyIn:
            // Rejoining after a restart: send the Room again if the key matches.
            guard roster.member(info.deviceID)?.publicKey == info.publicKey, let member = roster.member(info.deviceID)
            else { return }
            Task { await self.send(.placeAdmit, PlacePayload(roomID: roster.roomID, roster: roster,
                                                              posts: PlaceRules.history(self.posts)), to: member) }
        case .removed, .full:
            Task { await self.deny(knock) }
        case .admit:
            if roster.letEveryoneIn {
                Task { await self.admit(knock) }
            } else if !knocks.contains(where: { $0.deviceID == knock.deviceID }) {
                knocks.append(knock)
                onKnock?(knock)
            }
        }
    }

    private func receiveAdmit(_ place: PlacePayload, from info: SessionInfo) {
        guard let knocking, knocking.hostPeerID == info.peerID, let incoming = place.roster,
              incoming.roomID == knocking.advert.roomID, incoming.hostID == info.deviceID,
              incoming.member(info.deviceID)?.publicKey == info.publicKey,
              incoming.member(me.deviceID)?.publicKey == me.publicKey,
              incoming.members.count <= PlaceRoster.maxMembers else { return }
        cancelKnock()
        let history = (place.posts ?? []).filter { PlaceRules.validText($0.text) != nil }
        enter(incoming, posts: history, hostName: incoming.host?.name ?? knocking.hostName)
    }

    private func receiveRoster(_ place: PlacePayload, from info: SessionInfo) async {
        guard let current = roster, let incoming = place.roster,
              incoming.member(info.deviceID)?.publicKey == info.publicKey
                || current.member(info.deviceID)?.publicKey == info.publicKey,
              PlaceRules.shouldAccept(incoming, over: current, from: info.deviceID) else { return }
        let myID = me.deviceID
        if incoming.removed.contains(myID) {
            onNotice?("You were removed from \(current.name)")
            await becomeMemento()
            return
        }
        guard incoming.contains(myID) else {
            await becomeMemento()
            return
        }
        let wasHost = isHost
        apply(incoming)
        hostGoneSince = nil
        if !wasHost && isHost {
            onNotice?("You're now hosting \(incoming.name)")
            await broadcast(.placeRoster, PlacePayload(roomID: incoming.roomID, roster: incoming), in: incoming,
                            except: [info.deviceID])
        }
        await advertise()
    }

    private func receivePost(_ place: PlacePayload, from info: SessionInfo) {
        guard let roster, roster.roomID == place.roomID, let post = place.post,
              post.senderID == info.deviceID,
              let member = roster.member(info.deviceID), member.publicKey == info.publicKey,
              let text = PlaceRules.validText(post.text),
              !posts.contains(where: { $0.id == post.id }),
              limiter.allow(info.deviceID, at: clock()) else { return }
        // The name comes from the roster, not the post.
        let stored = PlacePost(id: post.id, senderID: member.deviceID, senderName: member.name, text: text,
                               lamport: max(post.lamport, 0), sentAt: clock())
        posts = PlaceRules.merging([stored], into: posts)
        saveRecord()
        if !muted.contains(member.deviceID) { onPost?(stored) }
    }

    /// An edit of a post: only its sender may make one.
    private func receiveEdit(_ place: PlacePayload, from info: SessionInfo) {
        guard let roster, roster.roomID == place.roomID, let post = place.post,
              post.senderID == info.deviceID,
              let member = roster.member(info.deviceID), member.publicKey == info.publicKey,
              let text = PlaceRules.validText(post.text),
              let index = posts.firstIndex(where: { $0.id == post.id && $0.senderID == info.deviceID }),
              limiter.allow(info.deviceID, at: clock()) else { return }
        posts[index] = posts[index].edited(to: text, at: clock())
        saveRecord()
    }

    // MARK: - Every second

    func tick() async {
        let now = clock()
        if knocking != nil, let since = knockingSince, now.timeIntervalSince(since) >= Self.knockTimeout {
            let name = knocking?.hostName ?? "The host"
            cancelKnock()
            onNotice?("\(name) didn't answer")
        }
        guard let roster else { return }
        let others = roster.members.filter { $0.deviceID != me.deviceID }

        // Everyone else gone for a minute: you've left the event.
        if !others.isEmpty && others.allSatisfy({ !isReachable($0) }) {
            if let since = aloneSince {
                if now.timeIntervalSince(since) >= PlaceRules.leaveGrace {
                    await becomeMemento()
                    return
                }
            } else {
                aloneSince = now
            }
        } else {
            aloneSince = nil
        }

        // The host gone for a minute: the longest-present reachable member takes over.
        guard !isHost, let host = roster.host else { return }
        if isReachable(host) {
            hostGoneSince = nil
            return
        }
        guard let since = hostGoneSince else {
            hostGoneSince = now
            return
        }
        guard now.timeIntervalSince(since) >= PlaceRules.hostGrace,
              PlaceRules.successor(of: roster, unreachable: unreachableMembers(of: roster)) == me.deviceID
        else { return }
        let next = PlaceRules.handingOff(roster, to: me.deviceID, removingHost: true)
        apply(next)
        hostGoneSince = nil
        onNotice?("You're now hosting \(next.name)")
        await broadcast(.placeRoster, PlacePayload(roomID: next.roomID, roster: next), in: next)
        await advertise()
    }

    // MARK: - State

    private func enter(_ room: PlaceRoster, posts incoming: [PlacePost], hostName: String) {
        var record = archive.load(room.roomID)
            ?? PlaceRecord(roomID: room.roomID, name: room.name, hostName: hostName, joinedAt: clock(),
                           leftAt: nil, people: [], posts: [])
        record.leftAt = nil
        self.record = record
        roster = room
        posts = PlaceRules.merging(incoming, into: record.posts)
        knocks = []
        hostGoneSince = nil
        aloneSince = nil
        apply(room)
    }

    private func apply(_ next: PlaceRoster) {
        roster = next
        if var record {
            record.name = next.name
            for member in next.members where !record.people.contains(member.name) {
                record.people.append(member.name)
            }
            self.record = record
        }
        saveRecord()
    }

    private func saveRecord() {
        guard var record else { return }
        record.posts = posts
        self.record = record
        if record.keepMemento || record.leftAt == nil {
            archive.save(record)
        }
    }

    private func becomeMemento() async {
        if var record {
            record.posts = posts
            record.leftAt = clock()
            if record.keepMemento {
                archive.save(record)
            } else {
                archive.delete(record.roomID)
            }
        }
        record = nil
        roster = nil
        posts = []
        knocks = []
        hostGoneSince = nil
        aloneSince = nil
        reloadMementos()
        await advertise()
    }

    /// Bonjour advertises the Room while this Mac hosts it.
    private func advertise() async {
        let advert = roster.flatMap { roster in
            isHost ? PlaceAdvert(roomID: roster.roomID, name: roster.name, count: roster.members.count) : nil
        }
        guard advert != advertised else { return }
        advertised = advert
        await router.transport.advertisePlace(advert)
    }

    // MARK: - Sending

    private func session(for member: PlaceMember) -> SessionInfo? {
        router.sessions.values.first {
            $0.deviceID == member.deviceID && $0.publicKey == member.publicKey && $0.trust != .refused
        }
    }

    private func unreachableMembers(of roster: PlaceRoster) -> Set<String> {
        Set(roster.members.filter { !isReachable($0) }.map(\.deviceID))
    }

    @discardableResult
    private func send(_ kind: PayloadKind, _ place: PlacePayload, to member: PlaceMember) async -> Bool {
        guard member.deviceID != me.deviceID, let info = session(for: member), info.has(.place) else { return false }
        return await router.transport.send(SecurePayload(kind: kind, place: place), toPeer: info.peerID)
    }

    private func broadcast(_ kind: PayloadKind, _ place: PlacePayload, in roster: PlaceRoster,
                           except: Set<String> = []) async {
        for member in roster.members where member.deviceID != me.deviceID && !except.contains(member.deviceID) {
            await send(kind, place, to: member)
        }
    }
}
