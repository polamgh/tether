import CryptoKit
import Foundation
import TetherCore

// Nearby: texts and voice between two iPhones or iPads over the local network or Apple's peer-to-peer Wi-Fi, with no
// Android phone, internet, server or account. It reuses the link's handshake and sealed records (protocol §2–4) over
// TCP: the device that dials is the "central", the one that listens the "peripheral".

/// A person whose device was added by scanning its code.
struct NearbyFriend: Codable, Identifiable, Hashable {
    /// The other device's long-term public key (X9.63), learned from its QR code or from the paired handshake.
    let key: Data
    var name: String
    var added: Date
    /// Newest message seen, for the unread count.
    var readUpTo: Date = .distantPast

    var id: String { NearbyCode.fingerprint(key) }
}

struct NearbyMessage: Codable, Identifiable, Hashable {
    enum State: String, Codable { case waiting, delivered }
    let id: UUID
    let friend: String
    let mine: Bool
    let text: String
    let date: Date
    var state: State
}

/// What the QR code holds: the device's public key, a one-time token and its name.
enum NearbyCode {
    static let linkPrefix = "azadilink://add?c="
    /// How long a shown code can be used.
    static let lifetime: TimeInterval = 300

    static func link(_ code: PairingCode) -> String { linkPrefix + code.string.dropFirst(PairingCode.prefix.count) }

    static func isLink(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("azadilink://add")
    }

    static func parse(_ s: String) -> PairingCode? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.lowercased().hasPrefix(linkPrefix) else { return nil }
        return PairingCode.parse(PairingCode.prefix + t.dropFirst(linkPrefix.count))
    }

    static func fingerprint(_ key: Data) -> String { Data(SHA256.hash(data: key).prefix(16)).hex }
}

/// The Bonjour name a device advertises. It changes with every start and only means something to devices that hold
/// the public key (the ones added by QR code), so strangers on the network cannot recognise a device by it.
enum NearbyBeacon {
    static let serviceType = "_azadilink._tcp"

    static func name(for key: Data, nonce: Data = randomBytes(8)) -> String { nonce.hex + tag(key, nonce).hex }

    static func matches(_ name: String, key: Data) -> Bool {
        guard name.count == 32, let raw = Data(hex: name) else { return false }
        return tag(key, Data(raw.prefix(8))) == Data(raw.suffix(8))
    }

    private static func tag(_ key: Data, _ nonce: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: key)).prefix(8))
    }
}

/// The control messages between two devices (JSON inside sealed records). Unknown types are ignored.
struct NearbyWire: Codable, Equatable {
    enum Kind { static let hi = "hi", message = "msg", ack = "ack", ring = "ring", accept = "accept", end = "end" }
    static let maxText = 8000

    var t: String
    var name: String?
    var id: UUID?
    var text: String?
    /// Seconds since 1970.
    var at: Double?
    /// Why a call ended: "declined", "busy", "failed", "ended".
    var why: String?

    static func decode(_ d: Data) -> NearbyWire? { try? JSONDecoder().decode(NearbyWire.self, from: d) }
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
}

/// The handshake and the sealed records of one connection, without any networking (so it can be tested as bytes in,
/// bytes out). Not thread safe: the connection uses it from its queue.
final class NearbyChannel {
    enum Failure: Error, Equatable { case refused, protocolError }
    enum Event: Equatable {
        case ready(peerKey: Data, paired: Bool)
        case control(Data)
        case audio(Data)
    }

    private enum Phase { case hello, ack(CentralHandshake), finishCentral(SecureSession, SessionKeys), finishPeripheral, open(SecureSession) }
    private var phase: Phase = .hello
    private var reader = RecordReader()
    private let staticKey: P256.KeyAgreement.PrivateKey
    private let peripheral: PeripheralHandshake?
    private let peerKey: Data?
    private let token: Data?
    private let isFriend: (Data) -> Bool
    private let openToken: () -> Data?

    /// Dialing: the other side's key is known (a friend, or from its code with the token).
    init(dialing peerKey: Data, token: Data?, staticKey: P256.KeyAgreement.PrivateKey) {
        self.staticKey = staticKey; self.peerKey = peerKey; self.token = token
        peripheral = nil; isFriend = { _ in false }; openToken = { nil }
    }

    /// Listening: friends resume, anyone else needs the token of the code on screen.
    init(listeningWith staticKey: P256.KeyAgreement.PrivateKey, isFriend: @escaping (Data) -> Bool, openToken: @escaping () -> Data?) {
        self.staticKey = staticKey; peerKey = nil; token = nil
        peripheral = PeripheralHandshake(staticKey: staticKey); self.isFriend = isFriend; self.openToken = openToken
    }

    var isOpen: Bool { if case .open = phase { return true } else { return false } }

    /// The first bytes to send (the dialing side only).
    func start() -> Data? {
        guard let peerKey else { return nil }
        let h = CentralHandshake(staticKey: staticKey, peerStatic: peerKey, token: token)
        let hello = h.hello()
        phase = .ack(h)
        return hello.encoded()
    }

    /// The refusal to send before closing, when `receive` threw because this side does not know the other.
    private(set) var refusal: Data?

    /// Takes received bytes; returns the bytes to answer with and what happened. Throws when the connection must close.
    func receive(_ bytes: Data) throws -> (reply: Data, events: [Event]) {
        reader.append(bytes)
        var reply = Data(), events: [Event] = []
        while let r = try reader.next() {
            switch phase {
            case .hello:
                guard let peripheral else { throw Failure.protocolError }
                let known = (try? HelloMessage.parse(r.body))?.staticKey
                let ack = try peripheral.receiveHello(r, paired: known.flatMap { isFriend($0) ? $0 : nil }, token: openToken())
                if ack.kind == RecordKind.reject.rawValue { refusal = ack.encoded(); throw Failure.refused }
                reply += ack.encoded()
                phase = .finishPeripheral
            case .ack(let h):
                let session: SecureSession, fin: Record
                do { (session, fin) = try h.receive(r) } catch HandshakeError.rejected { throw Failure.refused }
                reply += fin.encoded()
                guard let keys = h.keys else { throw Failure.protocolError }
                phase = .finishCentral(session, keys)
            case .finishCentral(let session, let keys):
                try CentralHandshake.verifyFinish(session, keys: keys, record: r)
                phase = .open(session)
                events.append(.ready(peerKey: peerKey ?? Data(), paired: token != nil))
            case .finishPeripheral:
                guard let peripheral, let hello = peripheral.hello else { throw Failure.protocolError }
                let (session, fin) = try peripheral.receiveFinish(r)
                reply += fin.encoded()
                phase = .open(session)
                events.append(.ready(peerKey: hello.staticKey, paired: hello.mode == .pair))
            case .open(let session):
                let (channel, payload) = try session.open(r)
                switch channel {
                case Proto.channelControl: events.append(.control(payload))
                case Proto.channelAudio: events.append(.audio(payload))
                default: break
                }
            }
        }
        return (reply, events)
    }

    func seal(_ channel: UInt8, _ payload: Data) throws -> Data? {
        guard case .open(let session) = phase else { return nil }
        return try session.seal(channel: channel, payload).encoded()
    }
}

/// Friends and messages on this device only (a JSON file with file protection).
struct NearbyData: Codable {
    var friends: [NearbyFriend] = []
    var messages: [NearbyMessage] = []
    /// Kept per friend; older ones are dropped.
    static let keep = 5000
}

final class NearbyStore {
    private let url: URL?
    private let queue = DispatchQueue(label: "azadilink.nearby.store")

    /// The demo runs: nothing is written.
    var paused = false

    /// `url` nil: nothing is read or written (demo, unit tests).
    init(url: URL?) { self.url = url }

    static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("nearby.json")
    }

    func load() -> NearbyData {
        guard let url, let d = try? Data(contentsOf: url) else { return NearbyData() }
        if let v = try? JSONDecoder().decode(NearbyData.self, from: d) { return v }
        // Damaged: keep it aside instead of overwriting it.
        let aside = url.deletingPathExtension().appendingPathExtension("corrupt.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        return NearbyData()
    }

    func save(_ v: NearbyData) {
        guard let url, !paused else { return }
        queue.async {
            guard let d = try? JSONEncoder().encode(v) else { return }
            try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func flush() { queue.sync {} }
}

/// This device's own Nearby key, apart from the Android link's identity.
enum NearbyKey {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "azadilink.nearby", kSecAttrAccount as String: "static"]

    static func load() -> P256.KeyAgreement.PrivateKey {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
           let k = try? P256.KeyAgreement.PrivateKey(rawRepresentation: d) { return k }
        let k = P256.KeyAgreement.PrivateKey()
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = k.rawRepresentation
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        return k
    }
}
