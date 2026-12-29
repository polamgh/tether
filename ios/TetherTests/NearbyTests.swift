import CryptoKit
import XCTest
@testable import TetherCore
@testable import Tether

/// Nearby without the network: codes, the handshake as bytes between two sides, and what received messages do.
@MainActor
final class NearbyTests: XCTestCase {
    typealias Key = P256.KeyAgreement.PrivateKey
    private func pub(_ k: Key) -> Data { k.publicKey.x963Representation }

    /// Carries bytes between the two sides until both are quiet; returns what happened on each.
    private func run(_ a: NearbyChannel, _ b: NearbyChannel) throws -> ([NearbyChannel.Event], [NearbyChannel.Event]) {
        var toB = a.start() ?? Data(), toA = Data(), ea: [NearbyChannel.Event] = [], eb: [NearbyChannel.Event] = []
        while !toB.isEmpty || !toA.isEmpty {
            if !toB.isEmpty { let r = try b.receive(toB); toB = Data(); toA += r.reply; eb += r.events }
            if !toA.isEmpty { let r = try a.receive(toA); toA = Data(); toB += r.reply; ea += r.events }
        }
        return (ea, eb)
    }

    private func listener(_ k: Key, friends: [Data] = [], token: Data? = nil) -> NearbyChannel {
        NearbyChannel(listeningWith: k, isFriend: { friends.contains($0) }, openToken: { token })
    }

    func testPairingWithTheCodeThenTalking() throws {
        let me = Key(), other = Key(), token = randomBytes(16)
        let a = NearbyChannel(dialing: pub(other), token: token, staticKey: me), b = listener(other, token: token)
        let (ea, eb) = try run(a, b)
        XCTAssertEqual(ea, [.ready(peerKey: pub(other), paired: true)])
        XCTAssertEqual(eb, [.ready(peerKey: pub(me), paired: true)])
        let m = NearbyWire(t: NearbyWire.Kind.message, id: UUID(), text: "سلام").data   // once: JSON key order differs per encoding
        let sealed = try XCTUnwrap(try a.seal(Proto.channelControl, m))
        XCTAssertNil(sealed.range(of: Data("سلام".utf8)), "the text is readable on the network")
        XCTAssertEqual(try b.receive(sealed).events, [.control(m)])
        let voice = try XCTUnwrap(try b.seal(Proto.channelAudio, Data([1, 2, 3])))
        XCTAssertEqual(try a.receive(voice).events, [.audio(Data([1, 2, 3]))])
    }

    /// A chunk may hold the end of the handshake and the first messages together.
    func testMessagesRightBehindTheHandshake() throws {
        let me = Key(), other = Key()
        let a = NearbyChannel(dialing: pub(other), token: nil, staticKey: me), b = listener(other, friends: [pub(me)])
        let ack = try b.receive(XCTUnwrap(a.start())).reply
        let fin = try b.receive(a.receive(ack).reply).reply
        let big = NearbyWire(t: NearbyWire.Kind.message, id: UUID(), text: String(repeating: "x", count: 8000)).data
        let all = fin + (try XCTUnwrap(try b.seal(Proto.channelControl, big)))
        var got: [NearbyChannel.Event] = []
        for i in stride(from: 0, to: all.count, by: 700) { got += try a.receive(all.subdata(in: i..<min(i + 700, all.count))).events }
        XCTAssertEqual(got, [.ready(peerKey: pub(other), paired: false), .control(big)])
    }

    func testStrangerIsRefused() throws {
        let other = Key(), b = listener(other), a = NearbyChannel(dialing: pub(other), token: nil, staticKey: Key())
        XCTAssertThrowsError(try b.receive(XCTUnwrap(a.start())))
        XCTAssertThrowsError(try a.receive(XCTUnwrap(b.refusal))) { XCTAssertEqual($0 as? NearbyChannel.Failure, .refused) }
    }

    func testWrongTokenOrNoOpenCodeFails() throws {
        let other = Key()
        XCTAssertThrowsError(try run(NearbyChannel(dialing: pub(other), token: randomBytes(16), staticKey: Key()), listener(other, token: randomBytes(16))))
        XCTAssertThrowsError(try run(NearbyChannel(dialing: pub(other), token: randomBytes(16), staticKey: Key()), listener(other)))
    }

    /// Someone who only knows a friend's public key cannot pass as them.
    func testImpostorWithoutThePrivateKeyFails() throws {
        let me = Key(), impostor = Key(), friend = Key()
        XCTAssertThrowsError(try run(NearbyChannel(dialing: pub(friend), token: nil, staticKey: me), listener(impostor, friends: [pub(me)])))
    }

    func testCodeAndBeacon() throws {
        let k = pub(Key())
        let code = PairingCode(peripheralKey: k, token: randomBytes(16), deviceName: "علی")
        let link = NearbyCode.link(code)
        XCTAssertEqual(NearbyCode.parse(" \(link)\n"), code)
        XCTAssertNotNil(URL(string: link))
        XCTAssertNil(NearbyCode.parse(code.link), "an Android phone's code is no Nearby code")
        XCTAssertNil(NearbyCode.parse("azadilink://add?c=abc"))
        let name = NearbyBeacon.name(for: k)
        XCTAssertTrue(NearbyBeacon.matches(name, key: k))
        XCTAssertFalse(NearbyBeacon.matches(name, key: pub(Key())))
        XCTAssertNotEqual(name, NearbyBeacon.name(for: k), "the advertised name does not change")
        XCTAssertLessThanOrEqual(name.utf8.count, 63)
    }

    // MARK: the service

    private func service() -> (NearbyService, NearbyFriend, NearbyFriend) {
        let store = NearbyStore(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json"))
        let a = NearbyFriend(key: pub(Key()), name: "Sara", added: Date()), b = NearbyFriend(key: pub(Key()), name: "Nima", added: Date())
        store.save(NearbyData(friends: [a, b])); store.flush()
        return (NearbyService(store: store, key: Key()), a, b)
    }

    func testReceivedOnceUnreadAndRead() {
        let (s, a, _) = service()
        let m = NearbyWire(t: NearbyWire.Kind.message, id: UUID(), text: "hi")
        s.received(m, from: a.id, on: nil)
        s.received(m, from: a.id, on: nil)   // sent again after a lost answer
        XCTAssertEqual(s.messages(a.id).map(\.text), ["hi"])
        XCTAssertEqual(s.unreadTotal, 1)
        s.openChat = a.id
        XCTAssertEqual(s.unreadTotal, 0)
    }

    func testWaitingUntilAcknowledgedByThatFriend() throws {
        let (s, a, b) = service()
        s.send("  hello ", to: a.id)
        let m = try XCTUnwrap(s.messages(a.id).first)
        XCTAssertEqual(m.text, "hello"); XCTAssertEqual(m.state, .waiting)
        s.received(NearbyWire(t: NearbyWire.Kind.ack, id: m.id), from: b.id, on: nil)
        XCTAssertEqual(s.messages(a.id).first?.state, .waiting, "another person confirmed it")
        s.received(NearbyWire(t: NearbyWire.Kind.ack, id: m.id), from: a.id, on: nil)
        XCTAssertEqual(s.messages(a.id).first?.state, .delivered)
    }

    func testCallRingsAndOnlyTheCallerEndsIt() {
        let (s, a, b) = service()
        let id = UUID()
        s.received(NearbyWire(t: NearbyWire.Kind.ring, id: id), from: a.id, on: nil)
        XCTAssertEqual(s.call?.phase, .ringing)
        s.received(NearbyWire(t: NearbyWire.Kind.ring, id: UUID()), from: b.id, on: nil)
        XCTAssertEqual(s.call?.id, id, "a second call replaced the first")
        s.received(NearbyWire(t: NearbyWire.Kind.end, id: id), from: b.id, on: nil)
        XCTAssertEqual(s.call?.phase, .ringing)
        s.received(NearbyWire(t: NearbyWire.Kind.end, id: id), from: a.id, on: nil)
        if case .ended = s.call?.phase {} else { XCTFail("the caller hung up") }
    }

    func testRemoveForgetsThePersonAndTheMessages() {
        let (s, a, b) = service()
        s.send("one", to: a.id); s.send("two", to: b.id)
        s.remove(a.id)
        XCTAssertNil(s.friend(a.id))
        XCTAssertTrue(s.messages(a.id).isEmpty)
        XCTAssertEqual(s.messages(b.id).count, 1)
    }

    func testDemoIsNotSavedAndGoesAway() {
        let (s, a, _) = service()
        s.send("kept", to: a.id)
        s.startDemo()
        XCTAssertEqual(s.data.friends.count, 1)
        XCTAssertNil(s.friend(a.id))
        s.stopDemo()
        XCTAssertEqual(s.messages(a.id).map(\.text), ["kept"])
    }
}

/// "Try the demo": made-up data on every screen, and the owner's own state back afterwards.
@MainActor
final class OwnerDemoTests: XCTestCase {
    override func setUp() async throws { await MainActor.run { AppModel.shared.resetForTests() } }

    func testStartAndLeave() {
        let m = AppModel.shared
        XCTAssertFalse(m.isPaired)
        m.startDemo()
        XCTAssertTrue(m.isPaired)
        XCTAssertFalse(m.conversations.isEmpty)
        XCTAssertFalse(m.data.sms.contains { $0.body.contains("Mellat") || $0.body.contains("shaparak") })
        m.stopDemo()
        XCTAssertFalse(m.isPaired)
        XCTAssertFalse(AppModel.demoMode)
        XCTAssertFalse(m.linkState.isConnected)
        XCTAssertEqual(Router.shared.tab, .nearby)
        m.resetForTests()
    }
}
