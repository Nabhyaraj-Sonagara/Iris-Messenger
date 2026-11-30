import XCTest

final class SmokeTests: XCTestCase {
    func testFingerprintVector() {
        XCTAssertEqual(Identity.fingerprint(Data(repeating: 1, count: 32)), "72cd6e8422c407fb6d098690f1130b7d")
    }
}
