import StoreKit
import SwiftUI

/// Who makes the app, how to reach them, privacy in plain words and the licences, in the style of AzadiTunnel's page.
struct AboutView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
    @State private var appeared = false

    private enum Links {
        static let website = URL(string: "https://debugsy.com")!
        static let x = URL(string: "https://x.com/alighanavatidev")!
        static let source = URL(string: "https://github.com/polamgh/tether")!
        static let email = URL(string: "mailto:alighanavati@debugsy.com")!
    }

    private static func info(_ key: String) -> String { Bundle.main.infoDictionary?[key] as? String ?? "" }
    private var version: String { Self.info("CFBundleShortVersionString") }
    private var build: String { Self.info("CFBundleVersion") }
    private var turning: Bool { !reduceMotion && !Motion.quiet }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                hero.modifier(Appear(index: 0, appeared: appeared))
                tiles.modifier(Appear(index: 1, appeared: appeared))
                notices.modifier(Appear(index: 2, appeared: appeared))
                contact.modifier(Appear(index: 3, appeared: appeared))
                legal.modifier(Appear(index: 4, appeared: appeared))
                Text(verbatim: "© 2026 Debugsy Inc.").font(.caption).foregroundStyle(.secondary)
                    .modifier(Appear(index: 5, appeared: appeared))
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 36)
        }
        .background { AppSurface() }
        .navigationTitle("About").navigationBarTitleDisplayMode(.inline)
        .onAppear { appeared = true }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            ZStack {
                AboutHalo(turning: turning).frame(width: 164, height: 164)
                Image("AppLogo").resizable().frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Color("FlagGreen").opacity(0.35), radius: 20, y: 8)
                    .accessibilityHidden(true)
            }
            Wordmark(size: 46, lionDelay: 1).padding(.top, 8)
            Text(verbatim: "v\(version) (\(build))")
                .font(.caption.monospaced().weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .environment(\.layoutDirection, .leftToRight)
            Text("Free conversation between people who are near each other, even when there is no internet.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.top, 4)
            FlagBand()
                .frame(width: 120).clipShape(Capsule())
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            InfoTile(icon: "building.2.fill", tint: .blue, label: "Company", value: Text(verbatim: "Debugsy Inc."))
            InfoTile(icon: "lock.fill", tint: Color("FlagGreen"), label: "Encryption", value: Text("End-to-end"))
            InfoTile(icon: "server.rack", tint: .orange, label: "Servers", value: Text("None"))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var notices: some View {
        VStack(alignment: .leading, spacing: 12) {
            notice("checkmark.shield.fill", Color("FlagGreen"), Text("The app collects nothing: no analytics, no ads, no tracking."))
            Divider()
            notice("chevron.left.forwardslash.chevron.right", .indigo,
                   Text("AzadiLink is based on Tether, an open-source project by Tether's authors (MIT License). It is not made or endorsed by them."))
            Divider()
            notice("mic.fill", Color("FlagRed"),
                   Text("Dictation uses tinyasr and works only on this device. AzadiLink is free software: its source code is open under the GNU GPL, version 3."))
        }
        .padding(16).glassCard(20)
    }

    private func notice(_ icon: String, _ tint: Color, _ text: Text) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(icon: icon, tint: tint)
            text.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var contact: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            link("star.fill", .yellow, Text("Rate the app")) { requestReview() }
            link("globe", .blue, Text(verbatim: "debugsy.com")) { openURL(Links.website) }
            link("at", .gray, Text("Follow on X")) { openURL(Links.x) }
            link("envelope.fill", Color("FlagGreen"), Text("Contact us")) { openURL(Links.email) }
        }
    }

    private func link(_ icon: String, _ tint: Color, _ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(icon: icon, tint: tint)
                title.font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2).minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 58).glassCard(20)
        }
        .buttonStyle(PressStyle())
    }

    private var legal: some View {
        VStack(spacing: 0) {
            NavigationLink { PrivacyView() } label: { row("hand.raised.fill", .purple, "Privacy") }
                .buttonStyle(PressStyle()).accessibilityIdentifier("about.privacy")
            Divider().padding(.leading, 58)
            NavigationLink { LicencesView() } label: { row("doc.text.fill", .orange, "Licences") }
                .buttonStyle(PressStyle()).accessibilityIdentifier("about.licences")
            Divider().padding(.leading, 58)
            Button { openURL(Links.source) } label: { row("curlybraces", .indigo, "Source code") }
                .buttonStyle(PressStyle()).accessibilityIdentifier("about.source")
        }
        .glassCard(20)
    }

    private func row(_ icon: String, _ tint: Color, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            IconTile(icon: icon, tint: tint)
            Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Text("There is no server and no account. Messages, calls and contacts go only between your devices, end-to-end encrypted, and are stored only on them.")
            Text("The app collects nothing: no analytics, no ads, no tracking.")
            Text("Dictated messages are turned into text on this device. The recording is not kept or sent.")
        }
        .onSurface()
        .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicencesView: View {
    private var licences: String {
        Bundle.main.url(forResource: "Licences", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    var body: some View {
        ScrollView {
            Text(verbatim: licences).font(.caption2.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                .environment(\.layoutDirection, .leftToRight)
        }
        .onSurface()
        .navigationTitle("Licences").navigationBarTitleDisplayMode(.inline)
    }
}

/// The flag's colours, turning slowly around the icon.
private struct AboutHalo: View {
    let turning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !turning)) { line in
            let time = turning ? line.date.timeIntervalSinceReferenceDate : 0
            ZStack {
                Circle().fill(RadialGradient(colors: [Color("FlagGreen").opacity(0.22), .clear], center: .center, startRadius: 30, endRadius: 82))
                Circle().stroke(AngularGradient(colors: [Color("FlagGreen"), Color("FlagWhite"), Color("FlagRed"),
                                                         Color("FlagGreen").opacity(0.1), Color("FlagGreen")],
                                                center: .center, angle: .radians((time * 0.6).truncatingRemainder(dividingBy: 2 * .pi))),
                                lineWidth: 2.5)
                    .shadow(color: .primary.opacity(0.2), radius: 0.5)
                    .padding(10)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct InfoTile: View {
    let icon: String
    let tint: Color
    let label: LocalizedStringKey
    let value: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            IconTile(icon: icon, tint: tint)
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            value.font(.footnote.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard(20)
        .accessibilityElement(children: .combine)
    }
}

private struct Appear: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let appeared: Bool

    func body(content: Content) -> some View {
        content.opacity(appeared ? 1 : 0).offset(y: appeared || reduceMotion ? 0 : 16)
            .animation(.spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.06), value: appeared)
    }
}
