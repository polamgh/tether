import Foundation
import Network
import TetherCore

/// One TCP connection to another device, on its own queue; events arrive on the main actor, audio on the queue.
final class NearbyConnection: @unchecked Sendable {
    enum Event { case ready(peerKey: Data, paired: Bool), message(NearbyWire), closed(refused: Bool) }

    let id = UUID()
    private let connection: NWConnection
    private let channel: NearbyChannel
    private let queue = DispatchQueue(label: "azadilink.nearby.connection", qos: .userInitiated)
    private var onEvent: (@MainActor (Event) -> Void)?
    private var closed = false
    private var audioInFlight = 0
    /// Received audio payloads, on the connection's queue.
    private var audioSink: ((Data) -> Void)?

    init(_ connection: NWConnection, channel: NearbyChannel) {
        self.connection = connection
        self.channel = channel
    }

    /// TCP without Nagle's delay, also over Apple's peer-to-peer Wi-Fi (no network needed), noticing a lost device in
    /// about ten seconds.
    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 10
        let p = NWParameters(tls: nil, tcp: tcp)
        p.includePeerToPeer = true
        p.serviceClass = .interactiveVoice
        return p
    }

    func start(_ onEvent: @escaping @MainActor (Event) -> Void) {
        queue.async { self.onEvent = onEvent }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let hello = self.channel.start() { self.write(hello) }
                self.read()
            case .failed, .cancelled: self.finish(refused: false)
            default: break
            }
        }
        connection.start(queue: queue)
        // A connection that never finishes its handshake must not stay open.
        queue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !self.channel.isOpen else { return }
            self.finish(refused: false)
        }
    }

    func setAudioSink(_ sink: ((Data) -> Void)?) { queue.async { self.audioSink = sink } }

    func send(_ m: NearbyWire) {
        queue.async {
            guard !self.closed, let d = try? self.channel.seal(Proto.channelControl, m.data) else { return }
            self.write(d)
        }
    }

    /// Voice is dropped rather than queued when the network cannot keep up (a late voice is worse than a gap).
    func sendAudio(_ payload: Data) {
        queue.async {
            guard !self.closed, self.audioInFlight < 12,
                  let d = try? self.channel.seal(Proto.channelAudio, payload) else { return }
            self.audioInFlight += 1
            self.connection.send(content: d, completion: .contentProcessed { [weak self] _ in self?.audioInFlight -= 1 })
        }
    }

    func close() { queue.async { self.finish(refused: false) } }

    private func write(_ d: Data) {
        connection.send(content: d, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.finish(refused: false) }
        })
    }

    private func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                do {
                    let (reply, events) = try self.channel.receive(data)
                    if !reply.isEmpty { self.write(reply) }
                    for e in events { self.deliver(e) }
                } catch {
                    if let refusal = self.channel.refusal {
                        self.connection.send(content: refusal, completion: .contentProcessed { [weak self] _ in self?.finish(refused: true) })
                    } else {
                        self.finish(refused: error as? NearbyChannel.Failure == .refused)
                    }
                    return
                }
            }
            if done || error != nil { self.finish(refused: false) } else { self.read() }
        }
    }

    private func deliver(_ e: NearbyChannel.Event) {
        switch e {
        case .ready(let key, let paired): post(.ready(peerKey: key, paired: paired))
        case .control(let d): if let m = NearbyWire.decode(d) { post(.message(m)) }
        case .audio(let d): audioSink?(d)
        }
    }

    private func post(_ e: Event) {
        guard let onEvent else { return }
        DispatchQueue.main.async { MainActor.assumeIsolatedCompat { onEvent(e) } }
    }

    private func finish(refused: Bool) {
        guard !closed else { return }
        closed = true
        audioSink = nil
        connection.cancel()
        post(.closed(refused: refused))
        onEvent = nil
    }
}
