import XCTest

final class OrderingTests: XCTestCase {

    private func message(_ lamport: Int, _ sender: String, _ id: String) -> Message {
        Message(id: UUID(uuidString: id)!, conversationID: UUID(), senderID: sender, lamport: lamport,
                text: "\(lamport)\(sender)", status: .delivered)
    }

    func testSortsByLamportThenSenderThenID() {
        let a = message(2, "b", "00000000-0000-0000-0000-000000000001")
        let b = message(1, "z", "00000000-0000-0000-0000-000000000002")
        let c = message(2, "a", "00000000-0000-0000-0000-000000000003")
        let d = message(2, "a", "00000000-0000-0000-0000-000000000000")
        XCTAssertEqual(Ordering.sorted([a, b, c, d]).map(\.id), [b.id, d.id, c.id, a.id])
    }

    func testSameOrderRegardlessOfArrival() {
        let messages = (0..<30).map { i in
            message(i / 3, ["ana", "ben", "cy"][i % 3], String(format: "00000000-0000-0000-0000-%012d", i))
        }
        let reference = Ordering.sorted(messages).map(\.id)
        for _ in 0..<10 {
            XCTAssertEqual(Ordering.sorted(messages.shuffled()).map(\.id), reference)
        }
    }

    func testOrderKeyComparison() {
        let id = UUID()
        XCTAssertFalse(Ordering.key(lamport: 1, senderID: "a", id: id) < Ordering.key(lamport: 1, senderID: "a", id: id))
        XCTAssertTrue(Ordering.precedes(message(1, "a", "00000000-0000-0000-0000-000000000001"),
                                        message(1, "a", "00000000-0000-0000-0000-000000000002")))
    }
}
