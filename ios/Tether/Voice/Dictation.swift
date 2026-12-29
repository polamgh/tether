import AVFoundation
import Perception
import SwiftUI

/// The microphone while dictating: 16 kHz mono pieces and their loudness (0…1), on an audio thread.
final class DictationMic: @unchecked Sendable {
    private let q = DispatchQueue(label: "azadilink.dictation.mic", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var feed: DispatchSourceTimer?

    func start(_ sound: @escaping @Sendable ([Float], Float) -> Void, done: @escaping @Sendable (Bool) -> Void) {
        q.async {
            #if DEBUG
            if let path = Self.testFile { return self.play(path, sound, done) }
            #endif
            do {
                let s = AVAudioSession.sharedInstance()
                try s.setCategory(.record, mode: .default)
                try s.setActive(true)
                let e = AVAudioEngine()
                let format = e.inputNode.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0,
                      let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechEngine.rate, channels: 1, interleaved: false),
                      let converter = AVAudioConverter(from: format, to: out) else { throw CocoaError(.featureUnsupported) }
                e.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
                    let samples = Self.convert(buffer, converter, out)
                    if !samples.isEmpty { sound(samples, Self.loudness(samples)) }
                }
                e.prepare()
                try e.start()
                self.engine = e
                done(true)
            } catch {
                NSLog("[dictation] microphone: %@", "\(error)")
                self.end(release: true)
                done(false)
            }
        }
    }

    /// `release`: gives the audio session back; not when a call has taken it over.
    func stop(release: Bool, then: @escaping @Sendable () -> Void = {}) {
        q.async { self.end(release: release); then() }
    }

    private func end(release: Bool) {
        feed?.cancel(); feed = nil
        guard let e = engine else { return }
        e.inputNode.removeTap(onBus: 0)
        e.stop()
        engine = nil
        if release { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter, _ format: AVAudioFormat) -> [Float] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return [] }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard let data = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
    }

    static func loudness(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let rms = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
        return min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 40))
    }

    #if DEBUG
    /// `-DictationFile <path>` (raw 16 kHz mono float) in place of the microphone, for simulators.
    static var testFile: String? { UserDefaults.standard.string(forKey: "DictationFile") }

    private func play(_ path: String, _ sound: @escaping @Sendable ([Float], Float) -> Void, _ done: @escaping @Sendable (Bool) -> Void) {
        guard let d = FileManager.default.contents(atPath: path) else { return done(false) }
        let all = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        var at = 0
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: 0.1)
        t.setEventHandler {
            let piece = at < all.count ? Array(all[at..<min(at + 1600, all.count)]) : [Float](repeating: 0, count: 1600)
            at += 1600
            sound(piece, Self.loudness(piece))
        }
        feed = t
        t.resume()
        done(true)
    }
    #endif
}

/// Speaking a message instead of typing it. The words appear as they are said and are never sent by themselves.
@MainActor @Perceptible
final class Dictation {
    static let shared = Dictation()
    enum Phase { case idle, starting, listening, finishing }
    enum Problem { case denied, call, failed, silence }

    private(set) var phase = Phase.idle
    /// The text field that is being dictated into.
    private(set) var owner: String?
    private(set) var level: Float = 0
    var problem: Problem?
    private(set) var problemOwner: String?

    @PerceptionIgnored private let mic = DictationMic()
    @PerceptionIgnored private var write: ((String) -> Void)?
    @PerceptionIgnored private var typed = ""
    @PerceptionIgnored private var turn = 0
    @PerceptionIgnored private var began = Date.distantPast
    @PerceptionIgnored private var changed = Date.distantPast
    @PerceptionIgnored private var watching = false
    /// A forgotten microphone turns itself off: after this long without a new word, and at the latest after `longest`.
    private static let quiet = 15.0, longest = 180.0

    func start(_ id: String, typed: String, write: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        guard !inCall else { return fail(.call, id) }
        turn += 1
        let t = turn
        phase = .starting; owner = id; self.typed = typed; self.write = write
        watch()
        Microphone.allow { ok in
            guard self.turn == t, self.phase == .starting else { return }
            guard ok else { return self.fail(.denied, id) }
            SpeechEngine.shared.start(DictationLanguage.chosen, live: { text in
                DispatchQueue.main.async { MainActor.assumeIsolatedCompat { self.heard(text, t) } }
            }, ready: { ok in
                if !ok { DispatchQueue.main.async { MainActor.assumeIsolatedCompat { if self.turn == t { self.fail(.failed, id) } } } }
            })
            self.mic.start({ samples, loud in
                SpeechEngine.shared.push(samples)
                DispatchQueue.main.async { MainActor.assumeIsolatedCompat { self.tick(loud, t) } }
            }, done: { ok in
                DispatchQueue.main.async {
                    MainActor.assumeIsolatedCompat {
                        guard self.turn == t, self.phase == .starting else { return }
                        guard ok else { return self.fail(self.inCall ? .call : .failed, id) }
                        self.began = Date(); self.changed = Date()
                        self.phase = .listening
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            })
        }
    }

    /// Ends listening and replaces the live words by the more accurate reading of the whole recording.
    func stop() {
        guard phase == .listening, let id = owner else { if phase == .starting { cancel() }; return }
        phase = .finishing; level = 0
        let t = turn
        mic.stop(release: !inCall) {
            SpeechEngine.shared.finish { text in
                DispatchQueue.main.async {
                    MainActor.assumeIsolatedCompat {
                        guard self.turn == t else { return }
                        if text.isEmpty { self.write?(self.typed); self.fail(.silence, id) }
                        else { self.write?(DictationText.append(text, to: self.typed)); self.end() }
                    }
                }
            }
        }
    }

    /// Leaves the words that are there. `id`: only if that field is the one listening.
    func cancel(_ id: String? = nil) {
        guard phase != .idle, id == nil || id == owner else { return }
        mic.stop(release: !inCall)
        SpeechEngine.shared.cancel()
        end()
    }

    private var inCall: Bool {
        AppModel.shared.callScreen != nil || NearbyService.shared.call != nil || (!AppModel.demoMode && AppModel.shared.calls.hasCalls)
    }

    private func heard(_ text: String, _ t: Int) {
        guard turn == t, phase == .listening else { return }
        changed = Date()
        write?(DictationText.append(text, to: typed))
    }

    private func tick(_ loud: Float, _ t: Int) {
        guard turn == t, phase == .listening else { return }
        level = level * 0.6 + loud * 0.4
        if inCall { cancel() }
        else if Date().timeIntervalSince(changed) > Self.quiet || Date().timeIntervalSince(began) > Self.longest { stop() }
    }

    private func fail(_ p: Problem, _ id: String) {
        if phase == .starting { mic.stop(release: !inCall); SpeechEngine.shared.cancel() }
        end()
        problemOwner = id; problem = p
    }

    private func end() { turn += 1; phase = .idle; owner = nil; write = nil; level = 0 }

    /// A call, Siri or a changed headset ends the recording, and so does leaving the app; what was said is kept.
    private func watch() {
        guard !watching else { return }
        watching = true
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolatedCompat { if self.phase == .listening { self.stop() } }
            }
        }
    }
}

/// The microphone beside a message's text. Tap: speak, tap again: done. Hold: which language.
struct DictationButton: View {
    let id: String
    @Binding var text: String
    var size: CGFloat = 30
    @AppStorage(DictationLanguage.key) private var language = DictationLanguage.automatic.rawValue
    @Environment(\.openURL) private var openURL
    private let dictation = Dictation.shared

    var body: some View { WithPerceptionTracking { content } }

    @ViewBuilder private var content: some View {
        if SpeechEngine.available {
            let mine = dictation.owner == id, phase = dictation.phase
            Button {
                if mine { dictation.stop() } else { dictation.start(id, typed: text) { text = $0 } }
            } label: {
                ZStack {
                    if mine && phase == .listening {
                        Circle().fill(Color("FlagRed").opacity(0.22)).scaleEffect(1 + CGFloat(dictation.level) * 0.5)
                        Circle().fill(Color("FlagRed"))
                        Image(systemName: "stop.fill").font(.system(size: size * 0.38, weight: .bold))
                            .foregroundStyle(.white)   // theme: ok on the red circle in both appearances
                    } else if mine {
                        ProgressView()
                    } else {
                        Image(systemName: "mic.fill").font(.system(size: size * 0.56)).foregroundStyle(Color("AccentColor"))
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.12), value: dictation.level)
            }
            .buttonStyle(.plain)
            .disabled(phase == .finishing || (phase != .idle && !mine))
            .contextMenu {
                Picker("Dictation language", selection: $language) {
                    Text("Automatic").tag(DictationLanguage.automatic.rawValue)
                    Text(verbatim: "فارسی").tag(DictationLanguage.persian.rawValue)
                    Text(verbatim: "English").tag(DictationLanguage.english.rawValue)
                }
            }
            .accessibilityLabel(mine ? Text("Stop dictation") : Text("Dictate"))
            .accessibilityHint(Text("Hold to choose the language"))
            .accessibilityIdentifier("dictate.\(id)")
            .onDisappear { dictation.cancel(id) }
            .alert(message, isPresented: Binding(get: { dictation.problem != nil && dictation.problemOwner == id }, set: { if !$0 { dictation.problem = nil } })) {
                if dictation.problem == .denied {
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            }
        }
    }

    private var message: Text {
        switch dictation.problem {
        case .denied: return Text("Allow the microphone in Settings to dictate messages.")
        case .call: return Text("Dictation is not possible during a call.")
        case .silence: return Text("No speech was heard.")
        case .failed, nil: return Text("Dictation could not start.")
        }
    }
}
