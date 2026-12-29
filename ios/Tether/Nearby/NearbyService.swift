import AudioToolbox
import AVFoundation
import CryptoKit
import Foundation
import Network
import Perception
import TetherCore
import UIKit

struct NearbyCall: Equatable, Identifiable {
    enum Phase: Equatable { case calling, ringing, active, ended(String) }
    let id: UUID
    let friend: String
    let name: String
    let incoming: Bool
    var phase: Phase
    var since: Date?
    var muted = false
    var speaker = false
}

/// Nearby: who is around, their messages and calls. Works only while the app is open (or a call is running): iOS lets
/// no app listen for peers in the background.
@MainActor @Perceptible
final class NearbyService {
    static let shared = NearbyService(
        store: NearbyStore(url: AppModel.demoMode || AppModel.runningTests ? nil : NearbyStore.defaultURL),
        key: AppModel.demoMode || AppModel.runningTests ? P256.KeyAgreement.PrivateKey() : NearbyKey.load())

    private(set) var data: NearbyData
    /// Friends connected right now.
    private(set) var online: Set<String> = []
    private(set) var call: NearbyCall?
    var showCall = false
    /// The local network is not allowed for the app (Settings › Privacy & Security › Local Network).
    private(set) var networkDenied = false
    private(set) var running = false
    /// The friend added last, so the open code or scan screen can close and say so.
    private(set) var justAdded: NearbyFriend?
    private(set) var pairingError: String?
    /// The conversation on screen: its messages count as read.
    var openChat: String? { didSet { if let openChat { markRead(openChat) } } }

    @PerceptionIgnored private let store: NearbyStore
    @PerceptionIgnored let key: P256.KeyAgreement.PrivateKey
    @PerceptionIgnored private var listener: NWListener?
    @PerceptionIgnored private var browser: NWBrowser?
    @PerceptionIgnored private var found: [String: NWEndpoint] = [:]
    @PerceptionIgnored private var pending: [UUID: NearbyConnection] = [:]
    @PerceptionIgnored private var links: [String: NearbyConnection] = [:]
    @PerceptionIgnored private var dialing: Set<String> = []
    @PerceptionIgnored private var failures: [String: Int] = [:]
    @PerceptionIgnored private var retry: Task<Void, Never>?
    @PerceptionIgnored private var token: (value: Data, until: Date)?
    /// A scanned code whose device has not been found on the network yet.
    @PerceptionIgnored private var wanted: (code: PairingCode, until: Date)?
    @PerceptionIgnored private var ringer: Task<Void, Never>?
    @PerceptionIgnored private var ringtone: AVAudioPlayer?
    @PerceptionIgnored private let audio = NearbyAudio()
    @PerceptionIgnored private var interruption: NSObjectProtocol?
    /// The made-up friend of the demo, who answers by itself.
    @PerceptionIgnored private var demoFriend: String?

    init(store: NearbyStore, key: P256.KeyAgreement.PrivateKey) {
        self.store = store
        self.key = key
        data = store.load()
        // A phone call (or Siri) took the microphone: the Nearby call cannot go on.
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let began = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolatedCompat { if began, self?.call?.phase == .active { self?.endCall() } }
        }
    }

    // MARK: the owner's choices

    private static let onKey = "nearbyOn", nameKey = "nearbyName"
    private(set) var isOn = UserDefaults.standard.bool(forKey: NearbyService.onKey)
    var myName: String = UserDefaults.standard.string(forKey: NearbyService.nameKey) ?? "" {
        didSet {
            UserDefaults.standard.set(myName, forKey: Self.nameKey)
            for l in links.values { l.send(NearbyWire(t: NearbyWire.Kind.hi, name: shownName)) }
        }
    }
    /// The name others see until they are told another.
    var shownName: String {
        let n = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? UIDevice.current.name : String(n.prefix(40))
    }

    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.onKey)
        if on { start() } else { stop() }
    }

    /// The app came to the front or went to the background.
    func appActive(_ active: Bool) {
        guard demoFriend == nil else { return }
        if active { if isOn { start() } } else if call == nil { stop() }
    }

    // MARK: conversations

    func messages(_ friend: String) -> [NearbyMessage] { data.messages.filter { $0.friend == friend } }
    func friend(_ id: String) -> NearbyFriend? { data.friends.first { $0.id == id } }
    func unread(_ f: NearbyFriend) -> Int { data.messages.filter { $0.friend == f.id && !$0.mine && $0.date > f.readUpTo }.count }
    var unreadTotal: Int { data.friends.reduce(0) { $0 + unread($1) } }

    func markRead(_ friend: String) {
        guard let i = data.friends.firstIndex(where: { $0.id == friend }),
              let last = data.messages.last(where: { $0.friend == friend && !$0.mine })?.date, data.friends[i].readUpTo < last else { return }
        data.friends[i].readUpTo = last
        store.save(data)
    }

    /// Sent now when the friend is around, else kept and sent when they are.
    func send(_ text: String, to friend: String) {
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(NearbyWire.maxText))
        guard !t.isEmpty, self.friend(friend) != nil else { return }
        let m = NearbyMessage(id: UUID(), friend: friend, mine: true, text: t, date: Date(), state: .waiting)
        append(m)
        if friend == demoFriend { demoAnswer(m) } else { links[friend]?.send(Self.wire(m)) }
    }

    func rename(_ friend: String, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = data.friends.firstIndex(where: { $0.id == friend }) else { return }
        data.friends[i].name = String(n.prefix(40))
        store.save(data)
    }

    /// Forgets a person and the conversation: their device can no longer connect or write.
    func remove(_ friend: String) {
        if call?.friend == friend { endCall() }
        links.removeValue(forKey: friend)?.close()
        online.remove(friend)
        data.friends.removeAll { $0.id == friend }
        data.messages.removeAll { $0.friend == friend }
        store.save(data)
    }

    func deleteMessage(_ id: UUID) {
        data.messages.removeAll { $0.id == id }
        store.save(data)
    }

    private static func wire(_ m: NearbyMessage) -> NearbyWire {
        NearbyWire(t: NearbyWire.Kind.message, id: m.id, text: m.text, at: m.date.timeIntervalSince1970)
    }

    private func append(_ m: NearbyMessage) {
        data.messages.append(m)
        let mine = data.messages.filter { $0.friend == m.friend }
        if mine.count > NearbyData.keep, let oldest = mine.first { data.messages.removeAll { $0.id == oldest.id } }
        store.save(data)
    }

    // MARK: adding a person

    /// A fresh code for the QR screen; the one before stops working.
    func newCode() -> PairingCode {
        let t = randomBytes(16)
        token = (t, Date().addingTimeInterval(NearbyCode.lifetime))
        justAdded = nil; pairingError = nil
        return PairingCode(peripheralKey: key.publicKey.x963Representation, token: t, deviceName: shownName)
    }

    func closeCode() { token = nil }

    /// A scanned or pasted code: looks for that device and adds it.
    func add(_ code: PairingCode) {
        justAdded = nil; pairingError = nil
        guard code.peripheralKey != key.publicKey.x963Representation else {
            pairingError = String(localized: "This is your own code. Scan it with the other device."); return
        }
        if !isOn { setOn(true) }
        let until = Date().addingTimeInterval(25)
        wanted = (code, until)
        dialKnown()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard let self, self.wanted?.until == until else { return }
            self.wanted = nil
            self.pairingError = String(localized: "The other device was not found. Keep its code on screen and both devices close, with Wi-Fi on.")
        }
    }

    func cancelAdding() { wanted = nil; pairingError = nil; justAdded = nil }

    private func paired(_ peerKey: Data, name: String) {
        let id = NearbyCode.fingerprint(peerKey)
        if let i = data.friends.firstIndex(where: { $0.id == id }) {
            justAdded = data.friends[i]
        } else {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let f = NearbyFriend(key: peerKey, name: clean.isEmpty ? String(localized: "New friend") : String(clean.prefix(40)), added: Date())
            data.friends.append(f)
            justAdded = f
        }
        store.save(data)
    }

    // MARK: the network

    func start() {
        guard !running, demoFriend == nil, !AppModel.runningTests else { return }
        running = true
        startListener()
        startBrowser()
    }

    func stop() {
        running = false
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        retry?.cancel(); retry = nil
        found = [:]; dialing = []; failures = [:]
        for c in pending.values { c.close() }
        for c in links.values { c.close() }
        pending = [:]; links = [:]; online = []
    }

    private func startListener() {
        guard let l = try? NWListener(using: NearbyConnection.parameters) else { return }
        l.service = NWListener.Service(name: NearbyBeacon.name(for: key.publicKey.x963Representation), type: NearbyBeacon.serviceType)
        l.newConnectionLimit = 16
        l.newConnectionHandler = { [weak self] c in
            DispatchQueue.main.async { MainActor.assumeIsolatedCompat { self?.accept(c) } }
        }
        l.stateUpdateHandler = { [weak self, weak l] s in
            DispatchQueue.main.async { MainActor.assumeIsolatedCompat { if let l { self?.listenerChanged(l, s) } } }
        }
        l.start(queue: .main)
        listener = l
    }

    private func listenerChanged(_ l: NWListener, _ s: NWListener.State) {
        guard l === listener else { return }
        if case .ready = s { networkDenied = false }
        if case .waiting(let e) = s { noteDenied(e) }
        if case .failed(let e) = s {
            noteDenied(e)
            l.cancel()
            restartLater { $0.startListener() }
        }
    }

    private func startBrowser() {
        let b = NWBrowser(for: .bonjour(type: NearbyBeacon.serviceType, domain: nil), using: NearbyConnection.parameters)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async { MainActor.assumeIsolatedCompat { self?.foundChanged(results) } }
        }
        b.stateUpdateHandler = { [weak self, weak b] s in
            DispatchQueue.main.async {
                MainActor.assumeIsolatedCompat {
                    guard let self, let b, b === self.browser else { return }
                    if case .waiting(let e) = s { self.noteDenied(e) }
                    if case .ready = s { self.networkDenied = false }
                    if case .failed(let e) = s { self.noteDenied(e); b.cancel(); self.restartLater { $0.startBrowser() } }
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func restartLater(_ what: @escaping @MainActor (NearbyService) -> Void) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.running else { return }
            what(self)
        }
    }

    private func noteDenied(_ e: NWError) {
        // kDNSServiceErr_PolicyDenied: the owner refused the local network.
        if case .dns(let code) = e, code == -65570 { networkDenied = true }
    }

    private func foundChanged(_ results: Set<NWBrowser.Result>) {
        found = [:]
        for r in results { if case .service(let name, _, _, _) = r.endpoint { found[name] = r.endpoint } }
        dialKnown()
    }

    private func endpoint(for key: Data) -> NWEndpoint? { found.first { NearbyBeacon.matches($0.key, key: key) }?.value }

    /// Dials the scanned device, and every friend around that this side is the one to dial (the lower id dials, so
    /// two devices never open two connections).
    private func dialKnown() {
        guard running else { return }
        if let w = wanted, let e = endpoint(for: w.code.peripheralKey) {
            wanted = nil
            dial(e, key: w.code.peripheralKey, code: w.code)
        }
        let me = NearbyCode.fingerprint(key.publicKey.x963Representation)
        for f in data.friends where links[f.id] == nil && !dialing.contains(f.id) && me < f.id {
            if let e = endpoint(for: f.key) { dial(e, key: f.key, code: nil) }
        }
    }

    private func dial(_ endpoint: NWEndpoint, key peer: Data, code: PairingCode?) {
        let id = NearbyCode.fingerprint(peer)
        dialing.insert(id)
        let c = NearbyConnection(NWConnection(to: endpoint, using: NearbyConnection.parameters),
                                 channel: NearbyChannel(dialing: peer, token: code?.token, staticKey: key))
        pending[c.id] = c
        c.start { [weak self] e in self?.event(e, on: c, dialed: id, code: code) }
    }

    private func accept(_ connection: NWConnection) {
        guard running, pending.count < 16 else { connection.cancel(); return }
        let known = Set(data.friends.map(\.key))
        let open = token.flatMap { $0.until > Date() ? $0.value : nil }
        let c = NearbyConnection(connection, channel: NearbyChannel(listeningWith: key, isFriend: { known.contains($0) }, openToken: { open }))
        pending[c.id] = c
        c.start { [weak self] e in self?.event(e, on: c, dialed: nil, code: nil) }
    }

    private func event(_ e: NearbyConnection.Event, on c: NearbyConnection, dialed: String?, code: PairingCode?) {
        switch e {
        case .ready(let peer, let isPairing):
            pending[c.id] = nil
            if let dialed { dialing.remove(dialed); failures[dialed] = nil }
            let id = NearbyCode.fingerprint(peer)
            if isPairing {
                if dialed == nil {
                    // The code works once.
                    guard token != nil else { c.close(); return }
                    token = nil
                }
                paired(peer, name: code?.deviceName ?? "")
            }
            guard friend(id) != nil else { c.close(); return }   // removed while connecting
            let old = links[id]
            links[id] = c
            old?.close()
            online.insert(id)
            c.send(NearbyWire(t: NearbyWire.Kind.hi, name: shownName))
            for m in data.messages where m.friend == id && m.mine && m.state == .waiting { c.send(Self.wire(m)) }
        case .message(let m):
            guard let id = links.first(where: { $0.value === c })?.key else { return }
            received(m, from: id, on: c)
        case .closed(let refused):
            pending[c.id] = nil
            if let dialed {
                dialing.remove(dialed)
                if links[dialed] !== c {
                    failures[dialed, default: 0] += refused ? 4 : 1
                    if code != nil { pairingError = String(localized: "The code is no longer valid. Show a new one on the other device and scan it again.") }
                }
            }
            if let id = links.first(where: { $0.value === c })?.key {
                links[id] = nil
                online.remove(id)
                if call?.friend == id { finishCall(String(localized: "Connection lost")) }
            }
            retryLater(dialed)
        }
    }

    /// A friend still around after a failed or lost connection: again after 2, 4, 8 … 60 seconds.
    private func retryLater(_ id: String?) {
        guard running else { return }
        let wait = min(60, 1 << min(6, id.flatMap { failures[$0] } ?? 1))
        retry?.cancel()
        retry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.dialKnown() }
        }
    }

    // MARK: received

    func received(_ m: NearbyWire, from id: String, on c: NearbyConnection?) {
        switch m.t {
        case NearbyWire.Kind.hi:
            // Only names the person until the owner has: a name chosen here is not overwritten.
            if let n = m.name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty,
               let i = data.friends.firstIndex(where: { $0.id == id }), data.friends[i].name == String(localized: "New friend") {
                data.friends[i].name = String(n.prefix(40))
                if justAdded?.id == id { justAdded = data.friends[i] }
                store.save(data)
            }
        case NearbyWire.Kind.message:
            guard let mid = m.id, let text = m.text, !text.isEmpty, text.count <= NearbyWire.maxText else { return }
            // Sent again after a lost answer: acknowledged, not shown twice.
            if !data.messages.contains(where: { $0.id == mid }) {
                append(NearbyMessage(id: mid, friend: id, mine: false, text: text, date: Date(), state: .delivered))
                if openChat == id { markRead(id) } else { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
            }
            c?.send(NearbyWire(t: NearbyWire.Kind.ack, id: mid))
        case NearbyWire.Kind.ack:
            if let i = data.messages.firstIndex(where: { $0.id == m.id && $0.mine && $0.friend == id }) {
                data.messages[i].state = .delivered
                store.save(data)
            }
        case NearbyWire.Kind.ring:
            guard let cid = m.id, let f = friend(id) else { return }
            if call != nil || AppModel.shared.callScreen != nil {
                c?.send(NearbyWire(t: NearbyWire.Kind.end, id: cid, why: "busy")); return
            }
            call = NearbyCall(id: cid, friend: id, name: f.name, incoming: true, phase: .ringing)
            showCall = true
            ring()
        case NearbyWire.Kind.accept:
            guard let k = call, k.id == m.id, k.friend == id, k.phase == .calling else { return }
            connected()
        case NearbyWire.Kind.end:
            guard let k = call, k.id == m.id, k.friend == id else { return }
            switch m.why {
            case "busy": finishCall(String(localized: "Busy"))
            case "declined": finishCall(String(localized: "Declined"))
            default: finishCall(String(localized: "Call ended"))
            }
        default: break
        }
    }

    // MARK: calls

    func startCall(_ id: String) {
        guard call == nil, AppModel.shared.callScreen == nil, let f = friend(id), online.contains(id) else { return }
        call = NearbyCall(id: UUID(), friend: id, name: f.name, incoming: false, phase: .calling)
        showCall = true
        if id == demoFriend { demoCall(); return }
        withMicrophone { [weak self] in
            guard let self, let k = self.call, k.phase == .calling else { return }
            self.links[id]?.send(NearbyWire(t: NearbyWire.Kind.ring, id: k.id))
            self.noAnswer(k.id)
        }
    }

    func answer() {
        guard let k = call, k.phase == .ringing else { return }
        withMicrophone { [weak self] in
            guard let self, self.call?.id == k.id, self.call?.phase == .ringing else { return }
            self.links[k.friend]?.send(NearbyWire(t: NearbyWire.Kind.accept, id: k.id))
            self.connected()
        }
    }

    func endCall() {
        guard let k = call else { return }
        if case .ended = k.phase { call = nil; showCall = false; return }
        links[k.friend]?.send(NearbyWire(t: NearbyWire.Kind.end, id: k.id, why: k.phase == .ringing ? "declined" : "ended"))
        finishCall(String(localized: "Call ended"))
    }

    func setMuted(_ on: Bool) { call?.muted = on; audio.setMuted(on) }
    func setSpeaker(_ on: Bool) { call?.speaker = on; if demoFriend == nil { audio.setSpeaker(on) } }

    private func connected() {
        guard let k = call else { return }
        stopRinging()
        call?.phase = .active
        call?.since = Date()
        guard let link = links[k.friend] else { return }
        let audio = audio
        link.setAudioSink { audio.receive($0) }
        audio.start(speaker: k.speaker, send: { [weak link] in link?.sendAudio($0) }) { [weak self] in
            self?.links[k.friend]?.send(NearbyWire(t: NearbyWire.Kind.end, id: k.id, why: "failed"))
            self?.finishCall(String(localized: "The microphone or speaker could not start"))
        }
    }

    private func finishCall(_ why: String) {
        guard let k = call else { return }
        if case .ended = k.phase { return }
        stopRinging()
        links[k.friend]?.setAudioSink(nil)
        if k.phase == .active && demoFriend == nil { audio.stop() }
        call?.phase = .ended(why)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.call?.id == k.id else { return }
            self.call = nil
            self.showCall = false
            if UIApplication.shared.applicationState == .background { self.appActive(false) }
        }
    }

    private func noAnswer(_ id: UUID) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(40))
            guard let self, let k = self.call, k.id == id, k.phase == .calling else { return }
            self.links[k.friend]?.send(NearbyWire(t: NearbyWire.Kind.end, id: k.id, why: "ended"))
            self.finishCall(String(localized: "No answer"))
        }
    }

    /// Rings with the app's own melody (tools/make-ringtone.py) and vibrates, until answered, declined or 40 s passed.
    /// As a phone does, it stays quiet when the iPhone is on silent.
    private func ring() {
        stopRinging()
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient)
        try? AVAudioSession.sharedInstance().setActive(true)
        if let url = Bundle.main.url(forResource: "Ringtone", withExtension: "m4a") {
            ringtone = try? AVAudioPlayer(contentsOf: url)
            ringtone?.numberOfLoops = -1
            ringtone?.play()
        }
        ringer = Task { @MainActor [weak self] in
            for _ in 0..<20 where !Task.isCancelled {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                try? await Task.sleep(for: .seconds(2))
            }
            if !Task.isCancelled { self?.stopRinging() }
        }
    }

    private func stopRinging() {
        ringer?.cancel(); ringer = nil
        guard let r = ringtone else { return }
        ringtone = nil
        r.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func withMicrophone(_ then: @escaping @MainActor () -> Void) {
        let done: @Sendable (Bool) -> Void = { ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolatedCompat {
                    if !ok { AppModel.shared.lastError = String(localized: "The microphone is off for this app: the other side cannot hear you. Allow it in Settings.") }
                    then()
                }
            }
        }
        if #available(iOS 17, *) { AVAudioApplication.requestRecordPermission(completionHandler: done) }
        else { AVAudioSession.sharedInstance().requestRecordPermission(done) }
    }

    // MARK: demo

    @PerceptionIgnored private var beforeDemo: NearbyData?

    /// A made-up friend who answers, so Nearby can be tried with one device. Nothing is sent or saved.
    func startDemo() {
        guard demoFriend == nil else { return }
        stop()
        beforeDemo = data
        store.paused = true
        let f = NearbyFriend(key: P256.KeyAgreement.PrivateKey().publicKey.x963Representation, name: String(localized: "Demo friend"), added: Date())
        let now = Date()
        data = NearbyData(friends: [f], messages: [
            NearbyMessage(id: UUID(), friend: f.id, mine: false, text: String(localized: "Hi! No internet up here, but this works 😄"), date: now.addingTimeInterval(-240), state: .delivered),
            NearbyMessage(id: UUID(), friend: f.id, mine: true, text: String(localized: "Great! I am two tents away."), date: now.addingTimeInterval(-180), state: .delivered),
            NearbyMessage(id: UUID(), friend: f.id, mine: false, text: String(localized: "Write something, I will answer."), date: now.addingTimeInterval(-60), state: .delivered),
        ])
        demoFriend = f.id
        online = [f.id]
    }

    func stopDemo() {
        guard demoFriend != nil else { return }
        call = nil; showCall = false; openChat = nil
        demoFriend = nil
        online = []
        data = beforeDemo ?? NearbyData()
        beforeDemo = nil
        store.paused = false
        if isOn { start() }
    }

    private func demoAnswer(_ m: NearbyMessage) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.received(NearbyWire(t: NearbyWire.Kind.ack, id: m.id), from: m.friend, on: nil)
            try? await Task.sleep(for: .seconds(1))
            guard self?.demoFriend == m.friend else { return }
            self?.received(NearbyWire(t: NearbyWire.Kind.message, id: UUID(), text: String(localized: "Got it: “\(m.text)”")), from: m.friend, on: nil)
        }
    }

    private func demoCall() {
        let id = call?.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.call?.id == id, self.call?.phase == .calling else { return }
            self.call?.phase = .active
            self.call?.since = Date()
        }
    }
}
