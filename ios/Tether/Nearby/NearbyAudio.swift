import AVFoundation
import Foundation
@_spi(TetherApp) import TetherCore

/// The voice of a Nearby call: microphone → Opus → the other device, and back through the jitter buffer the Android
/// calls use. Only runs while a call is connected.
final class NearbyAudio: @unchecked Sendable {
    private let q = DispatchQueue(label: "azadilink.nearby.audio", qos: .userInteractive)
    private let rate = 16000.0
    private var engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var sink: AVAudioSinkNode?
    private var pump: DispatchSourceTimer?
    private var encoder: LibOpusEncoder?
    private var decoder: LibOpusDecoder?
    private var playout = PlayoutBuffer(rate: 16000)
    private var captureRing = SampleRing(capacity: 48000)
    private var converter: AVAudioConverter?
    private var pending: [Int16] = []
    private var muted = false
    private var running = false
    private var send: ((Data) -> Void)?
    private var failed: (@MainActor () -> Void)?
    private var heard = false
    private var rebuilds: [UInt64] = []
    private var observer: NSObjectProtocol?
    /// 20 ms frames each way and the loudest received sample, logged when a call ends: tells silence from no audio.
    private var sent = 0, received = 0, loudest = 0
    #if DEBUG
    /// Sends a quiet tone instead of the microphone, to check the whole path on simulators.
    private let tone = ProcessInfo.processInfo.arguments.contains("-NearbyTone")
    #endif

    /// Starts the session and the engine. `send` gets each encoded 20 ms frame, on the audio queue.
    func start(speaker: Bool, send: @escaping (Data) -> Void, failed: @escaping @MainActor () -> Void) {
        q.async {
            self.send = send
            CallAudio.configureSession()
            do {
                let s = AVAudioSession.sharedInstance()
                try s.setActive(true)
                try s.overrideOutputAudioPort(speaker ? .speaker : .none)
            } catch { NSLog("[nearby] session: %@", "\(error)") }
            self.encoder = LibOpusEncoder(rate: 16000)
            self.decoder = LibOpusDecoder(rate: 16000)
            self.playout = PlayoutBuffer(rate: self.rate)
            self.sent = 0; self.received = 0; self.loudest = 0
            self.failed = failed
            self.rebuild(voiceProcessing: true)
        }
    }

    func stop() {
        q.async {
            NSLog("[nearby] audio: sent %d, received %d frames, loudest %d", self.sent, self.received, self.loudest)
            self.tearDown()
            self.send = nil; self.failed = nil; self.encoder = nil; self.decoder = nil; self.muted = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func setMuted(_ on: Bool) { q.async { self.muted = on } }

    func setSpeaker(_ on: Bool) {
        q.async { try? AVAudioSession.sharedInstance().overrideOutputAudioPort(on ? .speaker : .none) }
    }

    /// One received frame, from the connection's queue.
    func receive(_ packet: Data) {
        let now = DispatchTime.now().uptimeNanoseconds
        q.async {
            guard self.running, let pcm = self.decoder?.decode(packet), !pcm.isEmpty else { return }
            self.received += 1
            self.loudest = max(self.loudest, pcm.reduce(0) { max($0, abs(Int($1))) })
            self.playout.push(pcm, at: now)
        }
    }

    private func build(voiceProcessing: Bool) -> Bool {
        tearDown()
        engine = AVAudioEngine()
        let input = engine.inputNode
        do { try input.setVoiceProcessingEnabled(voiceProcessing) } catch { if voiceProcessing { return false } }
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let play = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let mono = AVAudioFormat(standardFormatWithSampleRate: inFormat.sampleRate, channels: 1),
              let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true) else { return false }
        converter = AVAudioConverter(from: mono, to: pcm)
        captureRing = SampleRing(capacity: Int(inFormat.sampleRate))
        let buffer = playout, ring = captureRing
        let stride = inFormat.isInterleaved ? Int(inFormat.channelCount) : 1
        let src = AVAudioSourceNode(format: play) { _, _, frames, list -> OSStatus in
            guard let out = UnsafeMutableAudioBufferListPointer(list).first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            _ = buffer.pull(into: out, count: Int(frames))
            return noErr
        }
        let snk = AVAudioSinkNode { _, frames, list -> OSStatus in
            guard let data = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list)).first?.mData?
                .assumingMemoryBound(to: Float.self) else { return noErr }
            ring.write(data, Int(frames), stride: stride)
            return noErr
        }
        engine.attach(src); engine.attach(snk)
        engine.connect(input, to: snk, format: inFormat)
        engine.connect(src, to: engine.mainMixerNode, format: play)
        source = src; sink = snk
        engine.prepare()
        do { try engine.start() } catch {
            NSLog("[nearby] engine (voice processing %@): %@", voiceProcessing ? "on" : "off", "\(error)")
            tearDown()
            return false
        }
        running = true
        NSLog("[nearby] engine started (voice processing %@), input %.0f Hz, %d ch", voiceProcessing ? "on" : "off", inFormat.sampleRate, Int(inFormat.channelCount))
        let started = DispatchTime.now().uptimeNanoseconds
        heard = false
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 0.01, repeating: 0.01, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.capture()
            // Started, yet the microphone delivers nothing: once more without echo cancellation.
            if voiceProcessing, !self.heard, DispatchTime.now().uptimeNanoseconds - started > 1_500_000_000 {
                NSLog("[nearby] no microphone samples with voice processing, trying without")
                self.rebuild(voiceProcessing: false)
            }
        }
        t.resume()
        pump = t
        // The engine stopped: a headset came or went, or voice processing itself settled just after the start (it does
        // on every start, so building a new engine each time would never end).
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.q.async { self?.configurationChanged(built: inFormat, voiceProcessing: voiceProcessing) }
        }
        return true
    }

    private func configurationChanged(built: AVAudioFormat, voiceProcessing: Bool) {
        guard running, !engine.isRunning else { return }
        let now = engine.inputNode.outputFormat(forBus: 0)
        if now.sampleRate == built.sampleRate && now.channelCount == built.channelCount, (try? engine.start()) != nil {
            NSLog("[nearby] same formats: engine started again")
            return
        }
        NSLog("[nearby] input now %.0f Hz, %d ch: new engine", now.sampleRate, Int(now.channelCount))
        let t = DispatchTime.now().uptimeNanoseconds
        rebuilds = rebuilds.filter { t - $0 < 3_000_000_000 } + [t]
        // Loop guard: after three in three seconds, without voice processing.
        rebuild(voiceProcessing: voiceProcessing && rebuilds.count < 3)
    }

    /// A new engine during the call; tells the owner when none starts.
    private func rebuild(voiceProcessing: Bool) {
        if voiceProcessing && build(voiceProcessing: true) { return }
        if build(voiceProcessing: false) { return }
        let failed = failed
        DispatchQueue.main.async { MainActor.assumeIsolatedCompat { failed?() } }
    }

    private func capture() {
        guard running, let converter, let encoder else { return }
        let n = captureRing.available
        if n > 0 { heard = true }
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(n)) else { return }
        buf.frameLength = AVAudioFrameCount(captureRing.read(into: buf.floatChannelData![0], n))
        let room = AVAudioFrameCount(Double(buf.frameLength) * rate / converter.inputFormat.sampleRate) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: room) else { return }
        var fed = false
        var err: NSError?
        _ = converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buf
        }
        pending.append(contentsOf: UnsafeBufferPointer(start: out.int16ChannelData![0], count: Int(out.frameLength)))
        while pending.count >= 320 {
            var frame = muted ? [Int16](repeating: 0, count: 320) : Array(pending.prefix(320))
            pending.removeFirst(320)
            #if DEBUG
            if tone && !muted { frame = (0..<320).map { Int16(400 * sin(Double(sent * 320 + $0) * 2 * .pi * 440 / rate)) } }
            #endif
            let packet = encoder.encode(frame)
            if !packet.isEmpty { sent += 1; send?(packet) }
        }
    }

    private func tearDown() {
        running = false
        pump?.cancel(); pump = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
        if let source { engine.detach(source) }
        if let sink { engine.detach(sink) }
        source = nil; sink = nil; pending = []
    }
}
