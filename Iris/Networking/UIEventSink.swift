import Foundation

/// The only way network-side events reach the UI. `IrisViewModel`
/// conforms; tests use a recording fake.
@MainActor
protocol UIEventSink: AnyObject {
    func presenceChanged(_ peers: [PeerPresence])
    /// Unread count and Pop sound; ignored for requests.
    func incomingMessage(in conversationID: UUID, isRequest: Bool)
    /// Tink, Dock bounce, banner.
    func nudgeReceived(from deviceID: String, in conversationID: UUID)
    func typingChanged(deviceID: String, in conversationID: UUID, isTyping: Bool)
    /// Live typing in a direct chat: whether the peer has Live on (`nil`:
    /// unchanged) and their draft (`nil`: none sent).
    func liveChanged(deviceID: String, in conversationID: UUID, on: Bool?, draft: String?)
    func pendingKeyChanged(deviceID: String)
    /// Opens VerifyView, Dock bounce.
    func verifyRequested(peerID: String)
    func fileProgress(messageID: UUID, fraction: Double)
    func showError(_ text: String)
}
