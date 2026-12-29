import SwiftUI

/// Light, dark, or as iOS is set (the default). Chosen in Link › Appearance.
enum Appearance: String, CaseIterable, Identifiable {
    static let key = "appearance"
    case system, light, dark

    var id: String { rawValue }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var title: LocalizedStringKey {
        switch self {
        case .system: "As the device"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// The app's name in the script AzadiTunnel uses, with the lion that lives behind the letters.
struct Wordmark: View {
    var size: CGFloat = 32
    var lionDelay = 1.5
    var lionRepeats = true
    /// How much of the name is written so far, 0…1 (the splash writes it like a pen).
    var written: CGFloat = 1

    var body: some View {
        Text(verbatim: "AzadiLink")
            .font(.custom("GrandHotel-Regular", fixedSize: size))
            .foregroundStyle(.primary)
            .padding(.horizontal, 4)
            .mask(LinearGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: .white, location: min(1, max(0, written * 1.08 - 0.08))),
                .init(color: written >= 1 ? .white : .clear, location: min(1, written * 1.08)),
            ], startPoint: .leading, endPoint: .trailing))
            .background(alignment: .topLeading) {
                GeometryReader { g in
                    // As large as the letters: the lion is drawn for 32-point ones.
                    let k = size / 32
                    PeekingLion(trackWidth: g.size.width / k, startDelay: lionDelay, repeats: lionRepeats)
                        .scaleEffect(k, anchor: .topLeading)
                        .offset(y: -PeekingLion.windowHeight * k + g.size.height * 0.47)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "AzadiLink"))
            .accessibilityAddTraits(.isHeader)
    }
}

/// On top of the main screen.
struct BrandHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            Image("AppLogo").resizable().frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Wordmark()
            Spacer()
        }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityIdentifier("brand.header")
    }
}

/// AzadiTunnel's lion: pops up behind the name, looks around, runs to another spot, hides. Not shown with Reduce Motion.
struct PeekingLion: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trackWidth: CGFloat
    var startDelay = 1.5
    /// One visit only (the splash).
    var repeats = true

    /// The lion is cut off at the bottom of this window, which lies inside the letters: it rises from behind them.
    static let windowHeight: CGFloat = 42
    private static let size: CGFloat = 26

    private enum Pose {
        case hidden, ears, peek, hop
        var top: CGFloat {
            switch self {
            case .hidden: PeekingLion.windowHeight + 2
            case .ears: PeekingLion.windowHeight - 9
            case .peek: PeekingLion.windowHeight - 25
            case .hop: PeekingLion.windowHeight - 34
            }
        }
    }

    @State private var pose = Pose.hidden
    @State private var spot: CGFloat = 0.7
    @State private var tilt = 0.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: pose == .hidden)) { line in
            let breath = pose == .peek ? sin(line.date.timeIntervalSinceReferenceDate * 5.5) : 0
            Text(verbatim: "🦁")
                .font(.system(size: 22))
                .scaleEffect(x: 1 - 0.02 * breath, y: 1 + 0.04 * breath, anchor: .bottom)
                .rotationEffect(.degrees(tilt), anchor: .bottom)
                .offset(x: max(0, trackWidth - Self.size) * spot, y: pose.top + breath)
        }
        .frame(width: max(trackWidth, Self.size), height: Self.windowHeight, alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task { try? await live() }
    }

    private func live() async throws {
        guard !reduceMotion else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LionPeek") { pose = .peek; return }
        // An endless animation keeps UI tests waiting for the app to be idle.
        if ProcessInfo.processInfo.arguments.contains("-TetherDemoQuiet") { return }
        #endif
        try await wait(startDelay)
        while true {
            spot = .random(in: 0.05...0.95)
            try await popUp()
            for _ in 0..<(repeats ? Int.random(in: 1...2) : 0) {
                let next = CGFloat.random(in: 0.05...0.95)
                withAnimation(.easeIn(duration: 0.22)) { pose = .ears }
                try await wait(0.22)
                let travel = Double(abs(next - spot)) * 1.1 + 0.35
                withAnimation(.easeInOut(duration: travel)) { tilt = next > spot ? 14 : -14; spot = next }
                try await wait(travel)
                try await popUp()
            }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.9)) { pose = .hidden; tilt = 0 }
            guard repeats else { return }
            try await wait(.random(in: 2.5...5))
        }
    }

    private func popUp() async throws {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { pose = .peek; tilt = 0 }
        try await wait(0.45)
        if repeats && Bool.random() {
            withAnimation(.easeOut(duration: 0.16)) { pose = .hop }
            try await wait(0.16)
            withAnimation(.spring(response: 0.32, dampingFraction: 0.45)) { pose = .peek }
            try await wait(0.35)
        }
        for _ in 0..<(repeats ? Int.random(in: 1...3) : 1) {
            withAnimation(.easeInOut(duration: 0.26)) { tilt = .random(in: -16...16) }
            try await wait(.random(in: 0.35...0.6))
        }
        withAnimation(.easeInOut(duration: 0.2)) { tilt = 0 }
        try await wait(0.25)
    }

    private func wait(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }
}

/// The opening, about two and a half seconds: the name writes itself, the flag's line grows, the lion looks out. A tap skips it.
struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let done: () -> Void

    @State private var halo: CGFloat = 0
    @State private var written: CGFloat = 0
    @State private var line: CGFloat = 0
    @State private var tagline = false
    @State private var leaving = false

    /// Shown on an ordinary start only: never in front of a call, nor in tests and demo launches.
    @MainActor static var wanted: Bool {
        !AppModel.demoMode && !ProcessInfo.processInfo.arguments.contains("-TetherDemoQuiet")
            && AppModel.shared.callScreen == nil && NearbyService.shared.call == nil
    }

    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            RadialGradient(colors: [Color("FlagGreen").opacity(0.2), .clear], center: .center, startRadius: 10, endRadius: 360)
                .ignoresSafeArea().opacity(halo)
            VStack(spacing: 14) {
                if let icon = UIImage(named: "AppLogo") {
                    ZStack {
                        Circle().trim(from: 0, to: halo)
                            .stroke(AngularGradient(colors: [Color("FlagGreen"), Color("FlagWhite"), Color("FlagRed"), Color("FlagGreen")], center: .center),
                                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 156, height: 156)
                        Image(uiImage: icon).resizable().frame(width: 104, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .scaleEffect(0.5 + 0.5 * halo).opacity(halo)
                    }
                    .padding(.bottom, 20)
                }
                Wordmark(size: 60, lionDelay: 0.75, lionRepeats: false, written: written)
                HStack(spacing: 0) { Color("FlagGreen"); Color("FlagWhite"); Color("FlagRed") }
                    .frame(width: 150, height: 3).clipShape(Capsule())
                    .shadow(color: .primary.opacity(0.25), radius: 0.5)
                    .scaleEffect(x: line, anchor: .center)
                    .environment(\.layoutDirection, .leftToRight)
                Text("Talk nearby, without internet").font(.subheadline).foregroundStyle(.secondary).opacity(tagline ? 1 : 0)
            }
            .padding(32)
        }
        .scaleEffect(leaving ? 1.06 : 1).opacity(leaving ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { done() }
        .accessibilityElement(children: .combine)
        .task {
            if reduceMotion { halo = 1; written = 1; line = 1; tagline = true }
            withAnimation(.easeOut(duration: 0.6)) { halo = 1 }
            withAnimation(.easeInOut(duration: 0.75)) { written = 1 }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8).delay(0.55)) { line = 1 }
            withAnimation(.easeOut(duration: 0.4).delay(0.7)) { tagline = true }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.9 : 2.3))
            withAnimation(.easeIn(duration: 0.3)) { leaving = true }
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled { done() }
        }
    }
}
