import XCTest
import CryptoKit

final class HandshakeV2Tests: XCTestCase {

    struct Side {
        let identity: Identity
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        var hello: HandshakeV2.HelloFields {
            HandshakeV2.HelloFields(proto: 2, caps: Capability.advertisedRaw, peerID: identity.peerID,
                                    staticKey: identity.publicKey, ephemeralKey: ephemeral.publicKey.rawRepresentation)
        }
        init(_ name: String) {
            identity = Identity(privateKey: .init(), deviceID: name, displayName: name)
        }
    }

    private func keys(_ i: Side, _ r: Side, transcript: Data) throws -> (HandshakeV2.SessionKeys, HandshakeV2.SessionKeys) {
        (try HandshakeV2.deriveKeys(local: i.identity, localEphemeral: i.ephemeral, remote: r.hello,
                                    isInitiator: true, transcript: transcript),
         try HandshakeV2.deriveKeys(local: r.identity, localEphemeral: r.ephemeral, remote: i.hello,
                                    isInitiator: false, transcript: transcript))
    }

    private func bytes(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    func testBothSidesDeriveTheSameKeys() throws {
        let i = Side("i"), r = Side("r")
        let transcript = HandshakeV2.transcript(helloBytes: Data("hello".utf8), helloAckBytes: Data("ack".utf8))
        let (ki, kr) = try keys(i, r, transcript: transcript)
        XCTAssertEqual(bytes(ki.send), bytes(kr.recv))
        XCTAssertEqual(bytes(ki.recv), bytes(kr.send))
        XCTAssertNotEqual(bytes(ki.send), bytes(ki.recv))
        let sealer = Sealer(keys: ki), opener = Sealer(keys: kr)
        XCTAssertEqual(try opener.open(sealer.seal(Data("hi".utf8))), Data("hi".utf8))
    }

    func testTwoSessionsDiffer() throws {
        let i1 = Side("i"), r1 = Side("r")
        let i2 = Side("i2"), r2 = Side("r2")
        let t = Data(repeating: 1, count: 32)
        XCTAssertNotEqual(bytes(try keys(i1, r1, transcript: t).0.send), bytes(try keys(i2, r2, transcript: t).0.send))
    }

    func testTranscriptBindsBytesAndOrder() {
        let a = HandshakeV2.transcript(helloBytes: Data("a".utf8), helloAckBytes: Data("b".utf8))
        let b = HandshakeV2.transcript(helloBytes: Data("a ".utf8), helloAckBytes: Data("b".utf8))
        let c = HandshakeV2.transcript(helloBytes: Data("b".utf8), helloAckBytes: Data("a".utf8))
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a.count, 32)
    }

    func testChangedHelloByteChangesKeys() throws {
        let i = Side("i"), r = Side("r")
        let t1 = HandshakeV2.transcript(helloBytes: Data("hello".utf8), helloAckBytes: Data("ack".utf8))
        let t2 = HandshakeV2.transcript(helloBytes: Data("hellp".utf8), helloAckBytes: Data("ack".utf8))
        let ki = try HandshakeV2.deriveKeys(local: i.identity, localEphemeral: i.ephemeral, remote: r.hello,
                                            isInitiator: true, transcript: t1)
        let kr = try HandshakeV2.deriveKeys(local: r.identity, localEphemeral: r.ephemeral, remote: i.hello,
                                            isInitiator: false, transcript: t2)
        XCTAssertThrowsError(try Sealer(keys: kr).open(Sealer(keys: ki).seal(Data("x".utf8))))
    }

    func testValidateRejectsForgedPeerIDAndBadKeys() {
        let i = Side("i")
        XCTAssertTrue(HandshakeV2.validate(i.hello))
        let forged = HandshakeV2.HelloFields(proto: 2, caps: [], peerID: Side("x").identity.peerID,
                                             staticKey: i.identity.publicKey, ephemeralKey: i.hello.ephemeralKey)
        XCTAssertFalse(HandshakeV2.validate(forged))
        let short = HandshakeV2.HelloFields(proto: 2, caps: [], peerID: Identity.fingerprint(Data([1])),
                                            staticKey: Data([1]), ephemeralKey: i.hello.ephemeralKey)
        XCTAssertFalse(HandshakeV2.validate(short))
        let badEphemeral = HandshakeV2.HelloFields(proto: 2, caps: [], peerID: i.identity.peerID,
                                                   staticKey: i.identity.publicKey, ephemeralKey: Data([2]))
        XCTAssertFalse(HandshakeV2.validate(badEphemeral))
        XCTAssertThrowsError(try HandshakeV2.deriveKeys(local: i.identity, localEphemeral: i.ephemeral,
                                                        remote: badEphemeral, isInitiator: true, transcript: Data()))
    }

    func testImpostorWithoutStaticPrivateKeyGetsDifferentKeys() throws {
        // The impostor sends the victim's static public key but holds a different private key.
        let victim = Side("victim"), responder = Side("r")
        let impostorIdentity = Identity(privateKey: .init(), deviceID: "victim", displayName: "victim")
        let impostorEphemeral = Curve25519.KeyAgreement.PrivateKey()
        let impostorHello = HandshakeV2.HelloFields(proto: 2, caps: [], peerID: victim.identity.peerID,
                                                    staticKey: victim.identity.publicKey,
                                                    ephemeralKey: impostorEphemeral.publicKey.rawRepresentation)
        XCTAssertTrue(HandshakeV2.validate(impostorHello))
        let t = Data(repeating: 3, count: 32)
        let impostorKeys = try HandshakeV2.deriveKeys(local: impostorIdentity, localEphemeral: impostorEphemeral,
                                                      remote: responder.hello, isInitiator: true, transcript: t)
        let responderKeys = try HandshakeV2.deriveKeys(local: responder.identity, localEphemeral: responder.ephemeral,
                                                       remote: impostorHello, isInitiator: false, transcript: t)
        XCTAssertNotEqual(bytes(impostorKeys.send), bytes(responderKeys.recv))
    }

    func testReplayedOldHelloGivesNewKeys() throws {
        let i = Side("i")
        let r1 = Side("r"), r2 = Side("r")
        let t = Data(repeating: 4, count: 32)
        let old = try keys(i, r1, transcript: t).0
        let replay = try HandshakeV2.deriveKeys(local: r2.identity, localEphemeral: r2.ephemeral, remote: i.hello,
                                                isInitiator: false, transcript: t)
        XCTAssertThrowsError(try Sealer(keys: replay).open(Sealer(keys: old).seal(Data("old".utf8))))
    }
}
