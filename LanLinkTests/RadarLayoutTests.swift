import XCTest

final class RadarLayoutTests: XCTestCase {

    func testAngleFromFirstFourHex() {
        XCTAssertEqual(RadarLayout.angle(peerID: "0000abcdef"), 0)
        XCTAssertEqual(RadarLayout.angle(peerID: "8000abcdef"), 180)
        XCTAssertEqual(RadarLayout.angle(peerID: "4000"), 90)
        XCTAssertEqual(RadarLayout.angle(peerID: "ffff"), 65535.0 / 65536 * 360, accuracy: 1e-9)
        XCTAssertEqual(RadarLayout.angle(peerID: "zz"), 0)
        XCTAssertEqual(RadarLayout.angle(peerID: "72cd6e84"), RadarLayout.angle(peerID: "72cd0000"), "stable: only 4 hex")
    }

    func testPositions() {
        let top = RadarLayout.position(peerID: "0000", ring: .connected, size: 200)
        XCTAssertEqual(top.x, 100, accuracy: 0.001)
        XCTAssertLessThan(top.y, 100)
        let right = RadarLayout.position(peerID: "4000", ring: .visible, size: 200)
        XCTAssertGreaterThan(right.x, 100)
        XCTAssertEqual(right.y, 100, accuracy: 0.001)
        let inner = hypot(top.x - 100, top.y - 100)
        let outer = hypot(RadarLayout.position(peerID: "0000", ring: .recent, size: 200).y - 100, 0)
        XCTAssertLessThan(inner, outer, "distance means connection state")
        XCTAssertLessThanOrEqual(outer, 100)
    }

    func testRingSelection() {
        let now = Date()
        XCTAssertEqual(RadarLayout.ring(state: .connected, lastSeen: nil, now: now), .connected)
        XCTAssertEqual(RadarLayout.ring(state: .visible, lastSeen: nil, now: now), .visible)
        XCTAssertEqual(RadarLayout.ring(state: nil, lastSeen: now.addingTimeInterval(-3600), now: now), .recent)
        XCTAssertNil(RadarLayout.ring(state: nil, lastSeen: now.addingTimeInterval(-25 * 3600), now: now))
        XCTAssertNil(RadarLayout.ring(state: nil, lastSeen: nil, now: now))
    }
}
