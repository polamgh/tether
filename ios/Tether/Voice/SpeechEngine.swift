import CTinyASR
import Foundation

/// The language to listen for. Automatic: tinylid decides between the two from the voice.
enum DictationLanguage: String, CaseIterable {
    case automatic = "auto", persian = "fa", english = "en"
    static let key = "dictationLanguage"
    static var chosen: DictationLanguage { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .automatic }
}

/// What tinyasr returns, and how it becomes the text of a message.
enum DictationText {
    struct Word: Decodable, Equatable { var text: String; var join: Bool? }
    struct Event: Decodable { var type: String; var words: [Word]?; var open: [Word]?; var tail: [Word]? }

    static func join(_ words: [Word]) -> String {
        words.reduce(into: "") { s, w in s += (s.isEmpty || w.join == true ? "" : " ") + w.text }
    }

    static func words(_ json: String) -> [Word] { (try? JSONDecoder().decode([Word].self, from: Data(json.utf8))) ?? [] }

    /// Applies a session's events to the final words so far; returns the words that may still change.
    static func apply(_ json: String, to committed: inout [Word]) -> [Word]? {
        guard let events = try? JSONDecoder().decode([Event].self, from: Data(json.utf8)) else { return nil }
        var open: [Word]?
        for e in events {
            switch e.type {
            case "commit": committed += e.words ?? []; open = open ?? []
            case "replace": committed = e.words ?? []; open = []
            case "partial": open = (e.open ?? []) + (e.tail ?? [])
            default: break
            }
        }
        return open
    }

    /// The likelier language of speech tinylid is unsure about, from its reading in both.
    static func fuller(persian: [Word], english: [Word]) -> String { english.count > persian.count ? "en" : "fa" }

    /// Dictated words after what was already typed.
    static func append(_ spoken: String, to typed: String) -> String {
        guard !spoken.isEmpty else { return typed }
        guard let last = typed.last else { return spoken }
        return typed + (last.isWhitespace ? "" : " ") + spoken
    }
}

/// tinyasr on this device: speech in, text out, nothing sent anywhere. One dictation at a time; every call runs on `q`.
/// The models (about 45 MB of memory) are loaded for a dictation and let go a minute after it.
final class SpeechEngine: @unchecked Sendable {
    static let shared = SpeechEngine()
    static let rate = 16000.0
    /// Speech needed before the live text starts: enough for tinylid to tell the languages apart.
    private static let detectAfter = Int(rate * 2)
    private static let sureEnough: Float = 0.5

    private let q = DispatchQueue(label: "azadilink.speech", qos: .userInitiated)
    private var models: OpaquePointer?
    private var lid: OpaquePointer?
    private var session: OpaquePointer?
    private var audio: [Float] = []
    private var fed = 0
    private var checkedAt = 0
    private var committed: [DictationText.Word] = []
    private var language = DictationLanguage.automatic
    private var live: ((String) -> Void)?
    private var use = 0

    static var available: Bool { file("en-fa", "tzf") != nil }
    private static func file(_ name: String, _ ext: String) -> URL? { Bundle.main.url(forResource: name, withExtension: ext) }

    /// `live` gets the text so far, on the engine's queue; `ready(false)`: the models did not load.
    func start(_ language: DictationLanguage, live: @escaping (String) -> Void, ready: @escaping (Bool) -> Void) {
        q.async {
            self.use += 1
            self.reset()
            self.language = language
            self.live = live
            ready(self.load())
        }
    }

    func push(_ samples: [Float]) {
        q.async {
            guard self.live != nil, self.models != nil else { return }
            self.audio += samples
            if self.session == nil {
                guard self.audio.count - self.checkedAt >= Self.detectAfter else { return }
                self.checkedAt = self.audio.count
                guard let code = self.detect() else { return }
                self.session = tinyasr_session_new(self.models, code, nil, 0, 0, nil, 0)
            }
            guard let session = self.session else { return }
            let from = self.fed
            self.fed = self.audio.count
            let json = self.audio.withUnsafeBufferPointer { b in
                tinyasr_session_push(session, b.baseAddress! + from, b.count - from).map { String(cString: $0) }
            }
            if let json, let open = DictationText.apply(json, to: &self.committed) {
                self.live?(DictationText.join(self.committed + open))
            }
        }
    }

    /// The whole recording once more with full context: more accurate than the live text, and quick.
    func finish(_ done: @escaping (String) -> Void) {
        q.async {
            var words: [DictationText.Word] = []
            if self.live != nil, let code = self.detect() {
                words = self.transcribe(code)
                // Read as the wrong language, speech gives next to nothing.
                if words.isEmpty && self.language == .automatic { words = self.transcribe(code == "fa" ? "en" : "fa") }
            }
            self.reset()
            self.unloadLater()
            done(DictationText.join(words))
        }
    }

    func cancel() { q.async { self.reset(); self.unloadLater() } }

    private func reset() {
        if let session { tinyasr_session_free(session) }
        session = nil; audio = []; fed = 0; checkedAt = 0; committed = []; live = nil
    }

    /// nil: nobody spoke.
    private func detect() -> String? {
        guard !audio.isEmpty else { return nil }
        let candidates = language == .automatic ? "fa,en" : language.rawValue
        var code = [CChar](repeating: 0, count: 32)
        var sure: Float = 0
        let r = audio.withUnsafeBufferPointer { tinylid_detect(lid, $0.baseAddress, $0.count, candidates, &code, code.count, &sure) }
        guard r == 1 else { return nil }
        guard language == .automatic, sure < Self.sureEnough else { return String(cString: code) }
        // An unusual voice or accent: read it as both and take the one with more to say.
        return DictationText.fuller(persian: transcribe("fa"), english: transcribe("en"))
    }

    private func transcribe(_ code: String) -> [DictationText.Word] {
        guard let models, let file = tinyasr_file_new(models, code, 0, nil, 0) else { return [] }
        defer { tinyasr_file_free(file) }
        var words: [DictationText.Word] = []
        audio.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
        tinyasr_file_finish(file)
        while let json = tinyasr_file_next(file) { words += DictationText.words(String(cString: json)) }
        return words
    }

    private func load() -> Bool {
        if models != nil && lid != nil { return true }
        guard let asr = Self.file("en-fa", "tzf"), let vad = Self.file("silero_vad", "onnx"), let id = Self.file("tinylid", "bin"),
              let vadBytes = try? Data(contentsOf: vad), let idBytes = try? Data(contentsOf: id) else { return false }
        var err = [CChar](repeating: 0, count: 512)
        models = tinyasr_load_file(asr.path, vad.path, &err, err.count)
        lid = idBytes.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard let models, let lid else {
            NSLog("[dictation] models: %@", String(cString: err))
            unload()
            return false
        }
        _ = vadBytes.withUnsafeBytes { tinylid_set_vad(lid, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        tinyasr_set_threads(models, 2)
        return true
    }

    private func unloadLater() {
        let u = use
        q.asyncAfter(deadline: .now() + 60) { if self.use == u { self.unload() } }
    }

    private func unload() {
        if let models { tinyasr_free(models) }
        if let lid { tinylid_free(lid) }
        models = nil; lid = nil
    }
}
