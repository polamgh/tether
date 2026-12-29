import CoreImage.CIFilterBuiltins
import Perception
import SwiftUI
import TetherCore

/// The people added to Nearby, who is around, and adding someone.
struct NearbyView: View {
    /// The app's main screen (no Android phone): the name on top takes the place of the title.
    var isMain = false
    @State private var showCode = false
    @State private var scanning = false
    @State private var naming = false
    @State private var removing: NearbyFriend?
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let friends = nearby.data.friends
        let on = nearby.isOn || AppModel.shared.demoRunning
        List {
            Section {
                NearbyControl(turnOn: { if nearby.myName.isEmpty { naming = true } else { nearby.setOn(true) } },
                              scan: { scanning = true }, code: { showCode = true }, rename: { naming = true })
            }
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            if on {
                if nearby.networkDenied {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Nearby may not use the local network, so it cannot find anyone.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: url) }
                        }
                        .font(.subheadline)
                    }
                    .listRowBackground(Color("Card"))
                }
                Section {
                    if friends.isEmpty {
                        Text("Nobody yet. Add someone by scanning the code on their device, or let them scan yours.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(friends) { f in
                        NavigationLink { NearbyChatView(friend: f.id) } label: { row(f) }
                            .accessibilityIdentifier("nearby.friend")
                            .swipeActions(allowsFullSwipe: false) {
                                Button(role: .destructive) { removing = f } label: { Label("Remove", systemImage: "person.badge.minus") }
                            }
                    }
                } header: {
                    SectionTitle("People", "person.2.fill")
                } footer: {
                    Text("People show as nearby while both of you have the app open, on the same Wi-Fi or within about 30 metres with Wi-Fi on. Texts written while someone is away are sent when you meet again.")
                }
                .listRowBackground(Color("Card"))
            }
        }
        .onSurface()
        .navigationTitle("Nearby")
        .toolbar(isMain ? .hidden : .automatic, for: .navigationBar)
        .sheet(isPresented: $showCode) { NearbyCodeView() }
        .fullScreenCover(isPresented: $scanning) { NearbyScanView() }
        .sheet(isPresented: $naming) { NearbyNameView() }
        .confirmationDialog("Remove \(removing?.name ?? "") and delete the conversation?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let r = removing { nearby.remove(r.id) }; removing = nil }
        }
    }

    private func row(_ f: NearbyFriend) -> some View {
        WithPerceptionTracking {
            let on = nearby.online.contains(f.id), unread = nearby.unread(f)
            HStack(spacing: 12) {
                Avatar(name: f.name, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.name).font(.body.weight(.semibold)).lineLimit(1)
                    Text(nearby.messages(f.id).last?.text ?? String(localized: "No messages")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    NearbyPresence(online: on)
                    if unread > 0 {
                        Text("\(unread)").font(.caption2.bold()).foregroundStyle(Color("OnAccent"))
                            .padding(.horizontal, 7).padding(.vertical, 2).background(Color("AccentColor"), in: Capsule())
                    }
                }
            }
        }
    }
}

struct NearbyPresence: View {
    let online: Bool
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(online ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            Text(online ? "Nearby" : "Away").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The way to Nearby from Messages, when the Android phone's tabs are shown.
struct NearbyRow: View {
    private let nearby = NearbyService.shared
    var body: some View {
        WithPerceptionTracking {
            HStack {
                Label("Nearby, without internet", systemImage: "person.2.wave.2").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color("AccentColor"))
                Spacer()
                if nearby.unreadTotal > 0 { Text("\(nearby.unreadTotal)").font(.subheadline.bold()) }
                else if !nearby.online.isEmpty { Text("\(nearby.online.count) around").font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }
}

struct NearbyNameView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = NearbyService.shared.myName

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Your name", text: $name).textContentType(.name).accessibilityIdentifier("nearby.name")
                } footer: {
                    Text("The people you add see this name. iOS then asks to use the local network: that is how the devices find each other.")
                }
                .listRowBackground(Color("Card"))
            }
            .onSurface()
            .navigationTitle("My name").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        NearbyService.shared.myName = name
                        if !NearbyService.shared.isOn && !AppModel.shared.demoRunning { NearbyService.shared.setOn(true) }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("nearby.name.done")
                }
            }
        }
    }
}

/// This device's code for the other person to scan. New each time, valid for five minutes and for one person.
struct NearbyCodeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var expired = false
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let added = nearby.justAdded
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let added {
                        NearbyAdded(friend: added)
                    } else {
                        if let img = Self.qr(link), !expired {
                            Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                                .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 20))
                                .frame(maxWidth: 300)
                                .accessibilityLabel(Text("My Nearby code"))
                                .accessibilityIdentifier("nearby.qr")
                        }
                        Text(expired ? "This code has expired." : "On the other device, open Nearby and tap Scan someone's code.")
                            .multilineTextAlignment(.center)
                        if expired { Button("New code") { renew() }.buttonStyle(.bordered) }
                        else {
                            Text("Valid for five minutes and for one person. Show it only to someone you want to add.")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button { UIPasteboard.general.string = link } label: { Label("Copy code", systemImage: "doc.on.doc") }
                                .font(.footnote).accessibilityIdentifier("nearby.copy")
                        }
                    }
                }
                .padding(24).frame(maxWidth: .infinity)
            }
            .onSurface()
            .navigationTitle("My code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { renew() }
        .task(id: link) {
            guard !link.isEmpty else { return }
            try? await Task.sleep(for: .seconds(NearbyCode.lifetime))
            if !Task.isCancelled { expired = true }
        }
        .onDisappear { nearby.closeCode() }
    }

    private func renew() {
        link = NearbyCode.link(nearby.newCode())
        expired = false
    }

    static func qr(_ text: String) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct NearbyAdded: View {
    let friend: NearbyFriend
    var body: some View {
        VStack(spacing: 12) {
            Avatar(name: friend.name, size: 88)
            Label("\(friend.name) was added", systemImage: "checkmark.circle.fill").font(.headline)
                .accessibilityIdentifier("nearby.added")
        }
        .padding(.top, 40)
    }
}

struct NearbyScanView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var camera: QRScanner.State = .starting
    @State private var wrong = false
    @State private var looking = false
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let added = nearby.justAdded, error = nearby.pairingError
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let added {
                        NearbyAdded(friend: added)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20).fill(Color("Bubble"))
                            if camera == .unavailable || camera == .permissionDenied {
                                Text(camera == .unavailable ? "No camera here. Paste the code instead." : "Allow the camera in Settings, or paste the code instead.")
                                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                            } else {
                                QRScanner(onCode: use, onStateChange: { camera = $0 }).clipShape(RoundedRectangle(cornerRadius: 20))
                            }
                        }
                        .frame(height: 320)
                        if let error { Text(error).foregroundStyle(.orange).multilineTextAlignment(.center) }
                        else if looking { ProgressView("Looking for the other device…") }
                        else if wrong { Text("That is not a Nearby code.").foregroundStyle(.orange) }
                        else { Text("On the other device, open Nearby and tap Show my code.").foregroundStyle(.secondary).multilineTextAlignment(.center) }
                        // No permission question, unlike reading the clipboard ourselves.
                        PasteButton(payloadType: String.self) { s in
                            DispatchQueue.main.async { use(s.first ?? "") }
                        }
                        .accessibilityIdentifier("nearby.paste")
                        #if DEBUG
                        if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "-NearbyAdd"), i + 1 < ProcessInfo.processInfo.arguments.count {
                            Button("Use launch code") { use(ProcessInfo.processInfo.arguments[i + 1]) }.accessibilityIdentifier("nearby.launchCode")
                        }
                        #endif
                    }
                }
                .padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .onSurface()
            .navigationTitle("Scan a code").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(added == nil ? "Cancel" : "Done") { dismiss() }.accessibilityIdentifier("nearby.scan.close")
                }
            }
        }
        .onAppear { nearby.cancelAdding() }
        .onDisappear { nearby.cancelAdding() }
        .onChangeCompat(of: error) { if $0 != nil { looking = false } }
    }

    private func use(_ s: String) {
        guard let code = NearbyCode.parse(s) else { wrong = true; return }
        wrong = false; looking = true
        nearby.add(code)
    }
}

struct NearbyChatView: View {
    let friend: String
    @State private var text = ""
    @State private var renaming = false
    @State private var newName = ""
    @FocusState private var focused: Bool
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        let messages = nearby.messages(friend), online = nearby.online.contains(friend)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(messages) { m in bubble(m).id(m.id) }
                }
                .padding(12)
            }
            .bottomAnchoredCompat(proxy, last: messages.last?.id)
            .onChangeCompat(of: messages.count) { _ in if let last = messages.last?.id { withAnimation { proxy.scrollTo(last, anchor: .bottom) } } }
        }
        .overlay {
            if messages.isEmpty { EmptyStateView("No messages", systemImage: "bubble.left.and.bubble.right", description: Text("Say hello. It works without internet.")) }
        }
        .safeAreaInset(edge: .bottom) { composer(online) }
        .onSurface()
        .navigationTitle(nearby.friend(friend)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { focused = false; nearby.startCall(friend) } label: { Image(systemName: "phone").accessibilityLabel(Text("Call")) }
                    .disabled(!online).accessibilityIdentifier("nearby.call")
                Button { newName = nearby.friend(friend)?.name ?? ""; renaming = true } label: {
                    Image(systemName: "pencil").accessibilityLabel(Text("Rename"))
                }
            }
        }
        .alert("Name", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { nearby.rename(friend, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { nearby.openChat = friend }
        .onDisappear { if nearby.openChat == friend { nearby.openChat = nil } }
    }

    private func bubble(_ m: NearbyMessage) -> some View {
        VStack(alignment: m.mine ? .trailing : .leading, spacing: 2) {
            Text(m.text)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .foregroundStyle(m.mine ? Color("OnSent") : .primary)
                .background(m.mine ? Color("SentBubble") : Color("Bubble"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contextMenu {
                    Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                    Button(role: .destructive) { nearby.deleteMessage(m.id) } label: { Label("Delete", systemImage: "trash") }
                }
                .accessibilityIdentifier(m.mine ? "nearby.mine" : "nearby.theirs")
            HStack(spacing: 4) {
                Text(m.date.formatted(date: .omitted, time: .shortened))
                if m.mine {
                    Image(systemName: m.state == .delivered ? "checkmark" : "clock")
                        .accessibilityLabel(Text(m.state == .delivered ? "Delivered" : "Waiting until you are near each other"))
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(m.mine ? .leading : .trailing, 60)
        .frame(maxWidth: .infinity, alignment: m.mine ? .trailing : .leading)
    }

    private func composer(_ online: Bool) -> some View {
        VStack(spacing: 6) {
            if !online {
                Text("Away. Your messages are sent when you are near each other again.").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                HStack(alignment: .bottom, spacing: 4) {
                    TextField("Message", text: $text, axis: .vertical).lineLimit(1...5).focused($focused)
                        .accessibilityIdentifier("nearby.text").disabled(Dictation.shared.owner == "nearby")
                        .padding(.vertical, 9)
                    DictationButton(id: "nearby", text: $text).padding(.bottom, 5)
                }
                    .padding(.leading, 14).padding(.trailing, 6)
                    .background(Color("Bubble"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Button { nearby.send(text, to: friend); text = "" } label: {
                    Image(systemName: "paperplane.fill").foregroundStyle(Color("OnAccent"))
                        .frame(width: 40, height: 40)
                        .background(Color("AccentColor"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel(Text("Send"))
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || Dictation.shared.owner == "nearby")
                .accessibilityIdentifier("nearby.send")
            }
        }
        .padding(10).background(.bar)
    }
}

/// Presents the call screen from its own place in the view tree (one full-screen cover per view).
struct NearbyCallPresenter: View {
    private let nearby = NearbyService.shared
    var body: some View {
        WithPerceptionTracking {
            let show = nearby.showCall && nearby.call != nil
            Color.clear.fullScreenCover(isPresented: Binding(get: { show }, set: { nearby.showCall = $0 })) { NearbyCallView() }
        }
    }
}

/// A strip on top of the app while a Nearby call runs with its screen hidden.
struct NearbyCallBanner: View {
    private let nearby = NearbyService.shared
    var body: some View {
        WithPerceptionTracking {
            if let c = nearby.call, !nearby.showCall {
                Button { nearby.showCall = true } label: {
                    HStack { Image(systemName: "phone.fill"); Text("Return to the call with \(c.name)").fontWeight(.semibold); Spacer() }
                        .font(.footnote).foregroundStyle(Color("OnAccent"))
                        .padding(.horizontal, 14).padding(.vertical, 8).background(Color("AccentColor"))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct NearbyCallView: View {
    private let nearby = NearbyService.shared

    var body: some View { WithPerceptionTracking { bodyContent } }

    @ViewBuilder private var bodyContent: some View {
        if let c = nearby.call {
            VStack(spacing: 14) {
                HStack {
                    Button { nearby.showCall = false } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)).padding(10) }
                        .accessibilityLabel(Text("Hide call screen"))
                    Spacer()
                    Label("Without internet", systemImage: "wifi.slash").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Avatar(name: c.name, size: 132)
                Text(c.name).font(.largeTitle.weight(.semibold)).multilineTextAlignment(.center)
                status(c).foregroundStyle(.secondary).accessibilityIdentifier("nearby.call.status")
                Spacer()
                switch c.phase {
                case .ringing:
                    HStack(spacing: 60) {
                        CallButton(color: .red, icon: "xmark") { nearby.endCall() }.accessibilityIdentifier("nearby.decline")
                        CallButton(color: .green, icon: "phone.fill") { nearby.answer() }.accessibilityIdentifier("nearby.answer")
                    }
                case .ended: EmptyView()
                default:
                    HStack(spacing: 24) {
                        RoundControl(icon: "mic.slash.fill", label: "Mute", on: c.muted) { nearby.setMuted(!c.muted) }
                        RoundControl(icon: "speaker.wave.2.fill", label: "Speaker", on: c.speaker) { nearby.setSpeaker(!c.speaker) }
                    }
                    CallButton(color: .red, icon: "phone.down.fill") { nearby.endCall() }.padding(.top, 24)
                        .accessibilityIdentifier("nearby.end")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background { CallSurface() }
            .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private func status(_ c: NearbyCall) -> some View {
        switch c.phase {
        case .calling: Text("Calling…")
        case .ringing: Text("Incoming Nearby call")
        case .active: if let since = c.since { Text(since, style: .timer).monospacedDigit() }
        case .ended(let why): Text(why)
        }
    }
}
