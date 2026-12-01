import XCTest

final class PeerAppearanceTests: XCTestCase {

    func testInitials() {
        XCTAssertEqual(PeerAppearance.initials("John's MacBook Pro"), "JM")
        XCTAssertEqual(PeerAppearance.initials("ana"), "A")
        XCTAssertEqual(PeerAppearance.initials("  Mac   mini "), "MM")
        XCTAssertEqual(PeerAppearance.initials("(work) laptop"), "WL")
        XCTAssertEqual(PeerAppearance.initials("🙂"), "🙂")
        XCTAssertEqual(PeerAppearance.initials(""), "?")
    }

    func testHueIsStableAndInRange() {
        let hue = PeerAppearance.hue(for: "ana-device")
        XCTAssertEqual(hue, PeerAppearance.hue(for: "ana-device"))
        XCTAssertGreaterThanOrEqual(hue, 0)
        XCTAssertLessThan(hue, 1)
        // FNV-1a of the empty string is the offset basis.
        let basis: UInt64 = 0xcbf2_9ce4_8422_2325
        XCTAssertEqual(PeerAppearance.hue(for: ""), Double(basis % 360) / 360)
        let hues = Set((0..<50).map { PeerAppearance.hue(for: "device-\($0)") })
        XCTAssertGreaterThan(hues.count, 20, "keys spread over the wheel")
    }

    // MARK: ChatLayout

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let noon = Date(timeIntervalSince1970: Double(1_700_000_000 - 1_700_000_000 % 86_400 + 43_200))

    private func entry(_ sender: String, _ offset: TimeInterval, system: Bool = false) -> ChatLayout.Entry {
        ChatLayout.Entry(senderID: sender, timestamp: noon.addingTimeInterval(offset), isSystem: system)
    }

    func testRunsBreakOnSenderGapAndSystemRows() {
        let rows = ChatLayout.rows([
            entry("a", 0), entry("a", 30), entry("b", 60),
            entry("b", 60 + ChatLayout.runGap + 1),
            entry("x", 500, system: true), entry("b", 510)
        ], calendar: calendar)
        XCTAssertEqual(rows.map(\.startsRun), [true, false, true, true, true, true])
        XCTAssertEqual(rows.map(\.endsRun), [false, true, true, true, true, true])
        XCTAssertNotNil(rows[0].dayHeader)
        XCTAssertEqual(rows.dropFirst().compactMap(\.dayHeader), [])
    }

    func testDayHeadersOnlyMoveForward() {
        let day: TimeInterval = 86_400
        let rows = ChatLayout.rows([
            entry("a", 0), entry("a", day), entry("b", 60), entry("b", 2 * day)
        ], calendar: calendar)
        XCTAssertEqual(rows.map { $0.dayHeader != nil }, [true, true, false, true])
        XCTAssertTrue(rows[1].startsRun, "a day header starts a run")
        XCTAssertTrue(rows[0].endsRun)
    }

    func testEmpty() {
        XCTAssertEqual(ChatLayout.rows([]), [])
    }
}
