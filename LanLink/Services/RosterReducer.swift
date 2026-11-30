import Foundation

enum RosterRejection: Error, Equatable {
    case senderNotContact, senderNotAdmin, adminChanged,
         wrongAdminKey, staleEpoch, tooManyMembers, localDeviceMissing
}

struct RosterContext {
    let senderDeviceID: String
    let senderSessionKey: Data
    let senderIsContact: Bool
    /// `nil` for a new group.
    let pinnedAdminKey: Data?
    let current: (epoch: Int, adminID: String, memberIDs: [String])?
    let localDeviceID: String
}

enum RosterDecision: Equatable {
    case reject(RosterRejection)
    case create
    case update(added: [String], removed: [String])
    case removedSelf
}

/// Pure roster rules (Technical Plan §7), checked in a fixed order.
enum RosterReducer {
    static let maxMembers = 8

    static func apply(_ roster: RosterPayload, _ ctx: RosterContext) -> RosterDecision {
        guard ctx.senderIsContact else { return .reject(.senderNotContact) }
        guard roster.adminID == ctx.senderDeviceID else { return .reject(.senderNotAdmin) }
        if let current = ctx.current {
            guard current.adminID == roster.adminID else { return .reject(.adminChanged) }
            guard let pinned = ctx.pinnedAdminKey, pinned == ctx.senderSessionKey else {
                return .reject(.wrongAdminKey)
            }
            guard roster.epoch > current.epoch else { return .reject(.staleEpoch) }
        }
        guard roster.members.count <= maxMembers else { return .reject(.tooManyMembers) }
        let memberIDs = roster.members.map(\.deviceID)
        guard let current = ctx.current else {
            guard memberIDs.contains(ctx.localDeviceID) else { return .reject(.localDeviceMissing) }
            return .create
        }
        guard memberIDs.contains(ctx.localDeviceID) else { return .removedSelf }
        let old = Set(current.memberIDs)
        let new = Set(memberIDs)
        return .update(added: memberIDs.filter { !old.contains($0) },
                       removed: current.memberIDs.filter { !new.contains($0) })
    }
}
