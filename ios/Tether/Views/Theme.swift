import SwiftUI

// The look AzadiLink shares with AzadiTunnel: a night-blue (or pale) surface with a green glow, glass cards, tinted icon
// tiles, the flag's ribbon and one big round button.

/// Behind every screen. Drawn from the top of the window wherever the view starts, so neighbouring parts meet without a seam.
struct AppSurface: View {
    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            ZStack {
                LinearGradient(colors: [Color("SurfaceTop"), Color("SurfaceBottom")], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color("FlagGreen").opacity(0.13), .clear], center: .top, startRadius: 10, endRadius: 440)
            }
            .frame(width: g.size.width, height: max(f.maxY, g.size.height))
            .offset(y: -max(0, f.minY))
        }
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// A list, form or scroll view on the app's surface.
    func onSurface() -> some View { scrollContentBackground(.hidden).background { AppSurface() } }

    /// A glass card with a hairline edge.
    func glassCard(_ radius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background { shape.fill(Color("Card")) }
            .overlay { shape.strokeBorder(Color("CardEdge"), lineWidth: 1) }
    }
}

/// The flag's colours in a line, never mirrored.
struct FlagBand: View {
    var height: CGFloat = 3
    var body: some View {
        HStack(spacing: 0) { Color("FlagGreen"); Color("FlagWhite"); Color("FlagRed") }
            .frame(height: height)
            .shadow(color: .primary.opacity(0.3), radius: 0.5)   // the white part on a pale card
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}

/// A white symbol on a tinted square.
struct IconTile: View {
    let icon: String
    var tint = Color("FlagGreen")
    var body: some View { Image(systemName: icon).tiled(tint).accessibilityHidden(true) }
}

private extension View {
    func tiled(_ tint: Color) -> some View {
        font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)   // theme: ok on a coloured tile in both appearances
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.gradient))
    }
}

/// Rows of a settings list: the label's symbol becomes a tile.
struct TileLabelStyle: LabelStyle {
    var tint = Color("FlagGreen")
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.tiled(tint).accessibilityHidden(true)
            configuration.title
        }
    }
}

extension LabelStyle where Self == TileLabelStyle {
    static func tile(_ tint: Color) -> TileLabelStyle { TileLabelStyle(tint: tint) }
}

/// "Battery … 82%" with a tile.
struct TileValue: View {
    let title: LocalizedStringKey
    let icon: String
    let tint: Color
    let value: String
    init(_ title: LocalizedStringKey, _ icon: String, _ tint: Color, value: String) {
        self.title = title; self.icon = icon; self.tint = tint; self.value = value
    }
    var body: some View {
        LabeledContent { Text(value) } label: { Label(title, systemImage: icon).labelStyle(.tile(tint)) }
            .accessibilityElement(children: .combine)   // one element, as LabeledContent's own label would be
    }
}

/// A list section's title with a small green glyph.
struct SectionTitle: View {
    let title: LocalizedStringKey
    let icon: String
    init(_ title: LocalizedStringKey, _ icon: String) { self.title = title; self.icon = icon }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color("AccentColor")).accessibilityHidden(true)
            Text(title)
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(nil)
    }
}

/// A small fact in a capsule.
struct Pill: View {
    let icon: String
    let text: Text
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.bold)).foregroundStyle(Color("AccentColor")).accessibilityHidden(true)
            text.font(.caption.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

/// On top of the Link screen: who the app is and how it is connected.
struct HeroCard: View {
    let state: String

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Image("AppLogo").resizable().frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: Color("FlagGreen").opacity(0.3), radius: 10, y: 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Wordmark(size: 34, lionDelay: 0.8)
                    Text(verbatim: "v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                        .font(.caption.monospaced()).foregroundStyle(.secondary).padding(.leading, 4)
                }
                Spacer(minLength: 0)
            }
            .environment(\.layoutDirection, .leftToRight)
            HStack(spacing: 8) {
                Pill(icon: "lock.fill", text: Text("End-to-end"))
                Pill(icon: "antenna.radiowaves.left.and.right", text: Text(state))
                Spacer(minLength: 0)
            }
            FlagBand().clipShape(Capsule())
        }
        .padding(.top, 16).padding(.bottom, 6)
    }
}

/// Endless animations stop with Reduce Motion, and in UI tests, which wait for the app to be idle.
enum Motion {
    static let quiet = ProcessInfo.processInfo.arguments.contains("-TetherDemoQuiet")
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1).opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Behind the call screens, dark in both appearances: the night surface with a stronger glow around the caller.
struct CallSurface: View {
    var body: some View {
        ZStack {
            Color("SurfaceBottom")
            LinearGradient(colors: [Color("SurfaceTop"), .clear], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color("FlagGreen").opacity(0.4), .clear], center: UnitPoint(x: 0.5, y: 0.22), startRadius: 10, endRadius: 380)
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
