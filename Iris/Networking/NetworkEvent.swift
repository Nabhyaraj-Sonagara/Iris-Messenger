import Foundation

/// Everything the transport reports, delivered through one
/// `AsyncStream<NetworkEvent>` whose single consumer is `MessageRouter`.
enum NetworkEvent: Sendable {
    case presence([PeerPresence])
    /// `address` is the host passed to `connect(toHost:port:)` for sessions
    /// from that call, else the resolved remote IP, or `nil`.
    case sessionOpened(peerID: String, deviceID: String, name: String,
                       publicKey: Data, caps: [String], address: String?,
                       transcript: Data)
    case sessionClosed(peerID: String)
    case payload(peerID: String, SecurePayload)
    case fileProgress(id: UUID, fraction: Double)
    case fileComplete(peerID: String, id: UUID, url: URL)
    case fileFailed(id: UUID)
}

/// The router's answer to an incoming `fileStart`.
enum FileDecision: Sendable, Equatable {
    case accept(maxBytes: Int)
    case refuse
    case alreadyHave
}

protocol FileApprover: AnyObject, Sendable {
    func decide(fileStart: SecurePayload, from peerID: String) async -> FileDecision
}

enum FileSendResult: Sendable, Equatable {
    case delivered, alreadyHad, refused, failed
}

/// The transport `MessageRouter` depends on, so tests use a fake.
protocol SessionTransport: AnyObject, Sendable {
    var events: AsyncStream<NetworkEvent> { get }
    func send(_ payload: SecurePayload, toPeer peerID: String) async -> Bool
    func caps(of peerID: String) async -> [String]?
    func dial(peerID: String) async
    func connect(toHost host: String, port: UInt16) async
    func sendFile(at url: URL, id: UUID, name: String, toPeer peerID: String,
                  payloadTemplate: SecurePayload) async -> FileSendResult
    func close(peerID: String) async
    func setFileApprover(_ approver: FileApprover) async
    /// Adds the hosted Room to this Mac's Bonjour TXT record, or removes it.
    func advertisePlace(_ place: PlaceAdvert?) async
}
