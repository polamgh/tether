import Perception
import SwiftUI

/// The control card on top of Nearby: the state, you with the people around you, and the ways to add someone.
struct NearbyControl: View {
    let turnOn: () -> Void
    let scan: () -> Void
    let code: () -> Void
    let rename: () -> Void
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let demo = AppModel.shared.demoRunning, on = nearby.isOn || demo
        let friends = nearby.data.friends, online = nearby.online
        let around = friends.filter { online.contains($0.id) }.count
        VStack(spacing: 14) {
            status(on: on, demo: demo, around: around, people: friends.count)
            ZStack {
                NearbyRadar(on: on)
                if on {
                    ForEach(Array(friends.prefix(8).enumerated()), id: \.element.id) { i, f in
                        let here = online.contains(f.id)
                        let a = Double(i) * 2.4 - 0.9, r: CGFloat = here ? 104 : 126
                        Avatar(name: f.name, size: here ? 42 : 34)
                            .overlay { RoundedRectangle(cornerRadius: here ? 13.4 : 10.9, style: .continuous).strokeBorder(here ? Color("FlagGreen") : Color("CardEdge"), lineWidth: here ? 2 : 1) }
                            .opacity(here ? 1 : 0.55)
                            .offset(x: r * CGFloat(cos(a)), y: r * CGFloat(sin(a)))
                            .animation(.spring(response: 0.6, dampingFraction: 0.75), value: here)
                            .accessibilityHidden(true)
                    }
                }
                me(on: on)
            }
            .frame(height: 276)
            .environment(\.layoutDirection, .leftToRight)
            if on {
                HStack(spacing: 8) {
                    chip("Add a person", "qrcode.viewfinder", Text("Scan"), id: "nearby.scan", action: scan)
                    chip("My code", "qrcode", Text("Show"), id: "nearby.code", action: code)
                    chip("My name", "person.fill", Text(nearby.shownName), id: "nearby.myName", action: rename)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    Text("Talk without internet").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Text("Text and call people close to you, iPhone to iPhone or iPad: on a plane, in the mountains, at a crowded concert or when the network is down.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button(action: turnOn) {
                    Text("Turn on Nearby").font(.body.weight(.semibold)).foregroundStyle(Color("OnAccent"))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Color("AccentColor").gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(PressStyle()).accessibilityIdentifier("nearby.turnOn")
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.shield").accessibilityHidden(true)
                Text("Only people you added with a code can reach you.").multilineTextAlignment(.center)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 16)
        .frame(maxWidth: 560)
        .overlay(alignment: .top) { FlagBand(height: 4) }
        .glassCard(28)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.top, 8)
        .frame(maxWidth: .infinity)
    }

    private func status(on: Bool, demo: Bool, around: Int, people: Int) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint(on).opacity(0.18)).frame(width: 40, height: 40)
                Circle().fill(tint(on)).frame(width: 12, height: 12)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(on ? "Nearby is on" : "Nearby is off").font(.title3.weight(.bold)).foregroundStyle(on ? Color("AccentColor") : .secondary)
                    .accessibilityIdentifier("nearby.state")
                if on {
                    (people == 0 ? Text("Add someone to start") : Text("\(around) around"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if on && !demo {
                Toggle("Nearby", isOn: Binding(get: { on }, set: { nearby.setOn($0) }))
                    .labelsHidden().tint(Color("FlagGreen")).accessibilityIdentifier("nearby.toggle")
            }
        }
    }

    /// This device's owner in the middle of the radar.
    private func me(on: Bool) -> some View {
        ZStack {
            Circle().fill(Color("FlagGreen").gradient)
            if let text = AvatarImage.initials(nearby.myName) {
                Text(text).font(.system(size: 34, weight: .bold, design: .rounded))
            } else {
                Image(systemName: "person.fill").font(.system(size: 36, weight: .semibold))
            }
        }
        .foregroundStyle(.white)   // theme: ok on the green circle in both appearances
        .frame(width: 88, height: 88)
        .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 2) }
        .shadow(color: Color("FlagGreen").opacity(on ? 0.5 : 0.2), radius: 18, y: 6)
        .saturation(on ? 1 : 0.35)
        .animation(.easeInOut(duration: 0.4), value: on)
        .accessibilityHidden(true)
    }

    private func tint(_ on: Bool) -> Color { on ? Color("FlagGreen") : .secondary }

    private func chip(_ title: LocalizedStringKey, _ icon: String, _ value: Text, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: icon).accessibilityHidden(true)
                    Text(title).lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                value.font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier(id)
    }
}

/// Rings around the owner; waves go out while Nearby looks for people.
private struct NearbyRadar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let on: Bool

    var body: some View {
        let still = reduceMotion || Motion.quiet
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { line in
            let time = still ? 0.6 : line.date.timeIntervalSinceReferenceDate
            Canvas { c, size in draw(&c, CGPoint(x: size.width / 2, y: size.height / 2), time) }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ c: inout GraphicsContext, _ center: CGPoint, _ time: Double) {
        let color = on ? Color("FlagGreen") : Color.secondary
        func ring(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)) }
        c.fill(ring(140), with: .radialGradient(Gradient(colors: [color.opacity(on ? 0.3 : 0.12), color.opacity(0.05), .clear]),
                                                center: center, startRadius: 40, endRadius: 140))
        for r in [70.0, 104, 126] { c.stroke(ring(r), with: .color(color.opacity(0.16)), lineWidth: 1) }
        // A light that runs along the inner ring.
        let sweep = Gradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color.opacity(0.9), location: 0.18),
                                     .init(color: .white.opacity(0.7), location: 0.24), .init(color: color.opacity(0), location: 0.5),
                                     .init(color: color.opacity(0), location: 1)])
        c.stroke(ring(70), with: .conicGradient(sweep, center: center, angle: .radians((time * (on ? 1.2 : 0.4)).truncatingRemainder(dividingBy: 2 * .pi))), lineWidth: 2.4)
        guard on else { return }
        for i in 0..<3 {
            let phase = (time * 0.26 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            c.stroke(ring(46 + phase * 92), with: .color(color.opacity(0.5 * (1 - phase))), lineWidth: 2.2 * (1 - phase) + 0.3)
        }
    }
}
