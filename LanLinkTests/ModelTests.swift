import XCTest

final class ModelTests: XCTestCase {

    func testDirectIDVectorAndSymmetry() {
        let expected = UUID(uuidString: "803A4BF7-E15A-43E1-94F2-C148A3D608F9")
        XCTAssertEqual(Conversation.directID("aaaa", "bbbb"), expected)
        XCTAssertEqual(Conversation.directID("bbbb", "aaaa"), expected)
        XCTAssertNotEqual(Conversation.directID("aaaa", "cccc"), expected)
    }

    func testEnumRawValuesRoundTrip() {
        for status in MessageStatus.allCases {
            XCTAssertEqual(MessageStatus(rawValue: status.rawValue), status)
        }
        for state in OutboxState.allCases {
            XCTAssertEqual(OutboxState(rawValue: state.rawValue), state)
        }
        XCTAssertEqual(ConversationKind(rawValue: "group"), .group)
        XCTAssertEqual(ContactTrust(rawValue: "verified"), .verified)
        XCTAssertEqual(OutboxKind(rawValue: "file"), .file)
    }

    func testTypedAccessorsAndDefaults() {
        let message = Message(conversationID: UUID(), senderID: "s", lamport: 1, text: "x", status: .queued)
        message.status = .refused
        XCTAssertEqual(message.statusRaw, "refused")
        message.statusRaw = "garbage"
        XCTAssertEqual(message.status, .sent)
        message.attachmentName = "photo.JPG"
        XCTAssertTrue(message.isImageAttachment)
        message.attachmentName = "notes"
        XCTAssertFalse(message.isImageAttachment)

        let contact = Contact(deviceID: "d", publicKey: Data(repeating: 1, count: 32))
        XCTAssertEqual(contact.peerID, "72cd6e8422c407fb6d098690f1130b7d")
        XCTAssertEqual(contact.trust, .unverified)
        XCTAssertEqual(contact.displayName, "Unnamed Mac")
        contact.deviceName = "Ana's Mac"
        XCTAssertEqual(contact.displayName, "Ana's Mac")
        contact.alias = "Ana"
        XCTAssertEqual(contact.displayName, "Ana")
        for i in 0..<15 { contact.reject(Data([UInt8(i)])) }
        XCTAssertEqual(contact.rejectedKeys.count, Contact.maxRejectedKeys)
        XCTAssertEqual(contact.rejectedKeys.last, Data([14]))
        XCTAssertFalse(contact.rejectedKeys.contains(Data([0])))

        let row = OutboxItem(messageID: nil, conversationID: nil, recipientID: "r", kind: .roster, payload: Data())
        XCTAssertEqual(row.state, .waiting)
        XCTAssertEqual(row.kind, .roster)
        XCTAssertNil(row.decodedPayload)
        XCTAssertTrue(OutboxState.blocked.isOpen)
        XCTAssertFalse(OutboxState.acked.isOpen)
    }

    func testPresenceSignalLevels() {
        var peer = PeerPresence(peerID: "p", name: nil, state: .connected, latency: nil)
        XCTAssertEqual(peer.signalLevel, 0.33)
        peer.latency = 0.01
        XCTAssertEqual(peer.signalLevel, 1.0)
        peer.latency = 0.1
        XCTAssertEqual(peer.signalLevel, 0.66)
        peer.latency = 0.5
        XCTAssertEqual(peer.signalLevel, 0.33)
    }

    func testAttachmentNames() {
        XCTAssertEqual(AttachmentStore.sanitized("../../evil"), "_.._evil")
        XCTAssertEqual(AttachmentStore.sanitized(".hidden"), "hidden")
        XCTAssertEqual(AttachmentStore.sanitized("..."), "file")
        let id = UUID(uuidString: "12345678-0000-0000-0000-000000000000")!
        XCTAssertEqual(AttachmentStore.finalName(id: id, preferredName: "a.png"), "12345678-a.png")
    }
}
