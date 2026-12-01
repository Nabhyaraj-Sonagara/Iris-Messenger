import XCTest
import CryptoKit

final class SealerTests: XCTestCase {
    private func pair() -> (Sealer, Sealer) {
        let a = SymmetricKey(size: .bits256), b = SymmetricKey(size: .bits256)
        return (Sealer(keys: .init(send: a, recv: b)), Sealer(keys: .init(send: b, recv: a)))
    }

    func testRoundTripBothDirections() throws {
        let (x, y) = pair()
        for i in 0..<5 {
            XCTAssertEqual(try y.open(x.seal(Data("m\(i)".utf8))), Data("m\(i)".utf8))
            XCTAssertEqual(try x.open(y.seal(Data("r\(i)".utf8))), Data("r\(i)".utf8))
        }
    }

    func testReorderedFramesFail() throws {
        let (x, y) = pair()
        let first = try x.seal(Data("1".utf8))
        let second = try x.seal(Data("2".utf8))
        XCTAssertThrowsError(try y.open(second)) { XCTAssertEqual($0 as? SealerError, .authenticationFailed) }
        XCTAssertEqual(try y.open(first), Data("1".utf8))
    }

    func testRepeatedFrameFails() throws {
        let (x, y) = pair()
        let frame = try x.seal(Data("1".utf8))
        _ = try y.open(frame)
        XCTAssertThrowsError(try y.open(frame))
    }

    func testSkippedFrameFails() throws {
        let (x, y) = pair()
        _ = try x.seal(Data("1".utf8))
        XCTAssertThrowsError(try y.open(x.seal(Data("2".utf8))))
    }

    func testTamperedAndShortCiphertextFail() throws {
        let (x, y) = pair()
        var frame = try x.seal(Data("hello".utf8))
        frame[0] ^= 0xFF
        XCTAssertThrowsError(try y.open(frame))
        XCTAssertThrowsError(try y.open(Data([1, 2, 3])))
    }

    func testCounterExhaustionThrows() {
        let key = SymmetricKey(size: .bits256)
        let sealer = Sealer(keys: .init(send: key, recv: key), sendCounter: .max, recvCounter: .max)
        XCTAssertThrowsError(try sealer.seal(Data())) { XCTAssertEqual($0 as? SealerError, .counterExhausted) }
        XCTAssertThrowsError(try sealer.open(Data(repeating: 0, count: 32))) {
            XCTAssertEqual($0 as? SealerError, .counterExhausted)
        }
    }

    func testNonceLayout() throws {
        let nonce = try Sealer.nonce(0x0102)
        let bytes = nonce.withUnsafeBytes { Data($0) }
        XCTAssertEqual(bytes, Data([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2]))
    }
}
