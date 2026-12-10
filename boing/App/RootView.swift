import SwiftUI

struct RootView: View {
    var model: BoingModel

    @State private var isShowingSettings = false

    var body: some View {
        GeometryReader { proxy in
            let dotSize = min(max(proxy.size.width * 0.66, 190), 280)

            ZStack {
                BoingBackdrop()

                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    BoingDotButton(diameter: dotSize) {
                        model.send()
                    }
                    status
                        .padding(.top, 24)
                    Spacer(minLength: 0)
                    footer
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 18)

                if let incoming = model.incoming {
                    IncomingBoingCard(boing: incoming) {
                        model.openReply(for: incoming.id)
                    }
                        .padding(.horizontal, 20)
                        .padding(.top, 54)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(1)
                }
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.82), value: model.incoming)
            .sensoryFeedback(.impact(weight: .heavy), trigger: model.sentCount)
            .sensoryFeedback(.success, trigger: model.receivedCount)
            .onOpenURL { url in
                guard url.scheme == BoingLinks.scheme, url.host == "send" else { return }
                model.send()
            }
            .onAppear { model.viewAppeared() }
            .sheet(isPresented: $isShowingSettings) {
                BoingSettingsSheet(model: model)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            // Asked once, on the first start, until the user has a name.
            .fullScreenCover(isPresented: namePromptBinding, onDismiss: {
                model.namePromptDismissed()
            }) {
                BoingNamePrompt(model: model)
            }
        }
        .sheet(item: replyBinding) { boing in
            BoingReplySheet(boing: boing, model: model)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(BoingCopy.appName)
                .font(.system(size: 25, weight: .heavy, design: .rounded))
                .tracking(-0.8)
                .foregroundStyle(BoingPalette.ink)

            Spacer(minLength: 0)

            ConnectionPill(isConnected: model.isConnected, label: peerLabel)

            Button {
                isShowingSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(BoingPalette.inkMuted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(BoingPalette.pill))
                    .overlay(Circle().strokeBorder(BoingPalette.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Einstellungen")
            .accessibilityIdentifier("boing.settings.open")
        }
    }

    private var namePromptBinding: Binding<Bool> {
        Binding(get: { model.needsUserName }, set: { _ in })
    }

    /// The answer sheet closes when the model clears the boing.
    private var replyBinding: Binding<ReceivedBoing?> {
        Binding(
            get: { model.replyingTo },
            set: { if $0 == nil { model.endReply() } }
        )
    }

    private var peerLabel: String {
        let connected = model.connectedPeers
        if connected.count == 1, let name = connected.first?.name {
            return name
        }
        if connected.count > 1 {
            return "\(connected.count) Geräte"
        }
        return "Suche Gerät"
    }

    // MARK: - Status

    private var status: some View {
        VStack(spacing: 7) {
            deliveryCheck

            Text(model.isConnected ? "Tippe den Punkt." : "Noch kein Gerät im WLAN.")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(BoingPalette.ink)
                .accessibilityIdentifier("boing.status.headline")

            Text(statusDetail)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(BoingPalette.inkMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
                .accessibilityIdentifier("boing.status.detail")
        }
        .animation(.easeInOut(duration: 0.25), value: model.isConnected)
    }

    /// Appears when the other device confirms the boing. The slot is always
    /// there, so nothing on screen moves when the check comes or goes.
    private var deliveryCheck: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(BoingPalette.online)
            .opacity(model.isDelivered ? 1 : 0)
            .scaleEffect(model.isDelivered ? 1 : 0.6)
            .frame(height: 32)
            .padding(.top, 4)
            .accessibilityHidden(!model.isDelivered)
            .accessibilityElement()
            .accessibilityLabel("Huhu ist angekommen")
            .accessibilityIdentifier("boing.status.delivered")
    }

    private var statusDetail: String {
        if model.localNetworkDenied {
            return "boing. braucht Zugriff aufs lokale Netzwerk."
        }
        if model.isConnected {
            return "Das andere Gerät bekommt sofort ein Huhu."
        }
        if model.sentCount > 0 {
            return "Dein Huhu wartet und kommt an, sobald das andere iPhone wieder da ist."
        }
        return "Öffne boing. auf dem anderen iPhone – beide im selben WLAN."
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            if model.localNetworkDenied {
                Button {
                    openAppSettings()
                } label: {
                    footerButtonLabel("Lokales Netzwerk erlauben", systemImage: "wifi.exclamationmark")
                }
                .buttonStyle(.plain)
            }

            if !model.notificationsAllowed {
                Button {
                    openNotificationSettings()
                } label: {
                    footerButtonLabel("Mitteilungen einschalten", systemImage: "bell.slash.fill")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func footerButtonLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(BoingPalette.inkMuted)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(BoingPalette.pill))
            .overlay(Capsule().strokeBorder(BoingPalette.hairline, lineWidth: 1))
    }

    private func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Pieces

/// The name is what the other iPhone shows in its notifications, so the first
/// start asks for it before the dot is usable.
struct BoingNamePrompt: View {
    var model: BoingModel

    @State private var name = ""
    @FocusState private var isTyping: Bool

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ZStack {
            BoingBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)

                BoingDot(size: 78)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 34)
                    .accessibilityHidden(true)

                Text("Wie heißt du?")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .tracking(-0.9)
                    .foregroundStyle(BoingPalette.ink)

                Text("Dein Name steht auf dem anderen iPhone in jeder Mitteilung – statt „iPhone“.")
                    .font(.system(size: 14.5, weight: .medium, design: .rounded))
                    .foregroundStyle(BoingPalette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                TextField("Dein Name", text: $name)
                    .modifier(BoingNameFieldStyle())
                    .focused($isTyping)
                    .accessibilityIdentifier("boing.onboarding.nameField")
                    .padding(.top, 22)

                BoingActionButton(
                    title: "Weiter",
                    identifier: "boing.onboarding.continue",
                    isEnabled: !trimmed.isEmpty
                ) {
                    isTyping = false
                    model.setUserName(trimmed)
                }
                .padding(.top, 14)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .onAppear { isTyping = true }
    }
}

/// The name lives in Settings after the first start.
struct BoingSettingsSheet: View {
    var model: BoingModel

    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(model: BoingModel) {
        self.model = model
        _name = State(initialValue: model.userName)
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmed.isEmpty && trimmed != model.userName
    }

    var body: some View {
        ZStack {
            BoingBackdrop()

            VStack(alignment: .leading, spacing: 0) {
                Text("Einstellungen")
                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                    .tracking(-0.7)
                    .foregroundStyle(BoingPalette.ink)

                Text("Dein Name")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(BoingPalette.inkMuted)
                    .padding(.top, 22)

                TextField("Dein Name", text: $name)
                    .modifier(BoingNameFieldStyle())
                    .accessibilityIdentifier("boing.settings.nameField")
                    .padding(.top, 7)

                Text("Mitteilungen auf dem anderen iPhone zeigen „boing von \(trimmed.isEmpty ? BoingCopy.fallbackDeviceName : trimmed)“.")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(BoingPalette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                Spacer(minLength: 0)

                BoingActionButton(
                    title: "Speichern",
                    identifier: "boing.settings.save",
                    isEnabled: canSave
                ) {
                    model.setUserName(trimmed)
                    dismiss()
                }
                .padding(.bottom, 6)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 18)
        }
    }
}

/// The name field both places share.
private struct BoingNameFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(BoingPalette.ink)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(BoingPalette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(BoingPalette.hairline, lineWidth: 1)
            )
    }
}

/// Wide blue button for the name prompt and the settings sheet.
private struct BoingActionButton: View {
    var title: String
    var identifier: String
    var isEnabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(BoingPalette.dotMid.opacity(isEnabled ? 1 : 0.32))
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier)
    }
}

struct ConnectionPill: View {
    var isConnected: Bool
    var label: String

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(isConnected ? BoingPalette.online : BoingPalette.inkMuted.opacity(0.45))
                .frame(width: 7, height: 7)

            Text(label)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(BoingPalette.inkMuted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(BoingPalette.pill))
        .overlay(Capsule().strokeBorder(BoingPalette.hairline, lineWidth: 1))
        .frame(maxWidth: 180, alignment: .trailing)
        .animation(.easeInOut(duration: 0.25), value: isConnected)
        .animation(.easeInOut(duration: 0.25), value: label)
    }
}

/// Soft two-tone backdrop with a blue glow behind the dot.
struct BoingBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [BoingPalette.backdropTop, BoingPalette.backdropBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [BoingPalette.glow, .clear],
                center: UnitPoint(x: 0.5, y: 0.44),
                startRadius: 8,
                endRadius: 340
            )
        }
        .ignoresSafeArea()
    }
}

/// Asks when the user will boing back. Opens by itself when a boing
/// notification is tapped; the incoming card opens it too.
struct BoingReplySheet: View {
    var boing: ReceivedBoing
    var model: BoingModel

    @Environment(\.dismiss) private var dismiss
    @State private var customMinutes = ""
    @State private var clock = BoingReplySheet.defaultClock
    @FocusState private var isTypingMinutes: Bool

    /// 1, 5, 10, 15, 30 Minuten und eine Stunde.
    private static let presets = [1, 5, 10, 15, 30, 60]

    private static var defaultClock: Date {
        Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now
    }

    private var customValue: Int? {
        let text = customMinutes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(text), (1...1440).contains(value) else { return nil }
        return value
    }

    var body: some View {
        ZStack {
            BoingBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        BoingDot(size: 28)
                        Text(boing.text)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(BoingPalette.inkMuted)
                            .lineLimit(1)
                    }
                    .accessibilityHidden(true)

                    Text("Wann boingst du?")
                        .font(.system(size: 27, weight: .heavy, design: .rounded))
                        .tracking(-0.8)
                        .foregroundStyle(BoingPalette.ink)
                        .padding(.top, 18)
                        .accessibilityIdentifier("boing.reply.title")

                    Text("Deine Antwort geht an \(boing.senderName).")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(BoingPalette.inkMuted)
                        .padding(.top, 6)

                    presetGrid
                        .padding(.top, 22)

                    sectionTitle("Eigene Minuten")
                        .padding(.top, 26)

                    HStack(spacing: 10) {
                        TextField("z. B. 45", text: $customMinutes)
                            .keyboardType(.numberPad)
                            .focused($isTypingMinutes)
                            .modifier(BoingNameFieldStyle())
                            .accessibilityIdentifier("boing.reply.customField")

                        BoingSendChip(title: "Senden", isEnabled: customValue != nil) {
                            guard let minutes = customValue else { return }
                            send(.inMinutes(minutes))
                        }
                        .accessibilityIdentifier("boing.reply.customSend")
                    }
                    .padding(.top, 8)

                    sectionTitle("Bis Uhrzeit")
                        .padding(.top, 24)

                    HStack(spacing: 10) {
                        DatePicker("Uhrzeit", selection: $clock, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.compact)
                            .labelsHidden()
                            .environment(\.locale, Locale(identifier: "de_DE"))
                            .accessibilityIdentifier("boing.reply.clock")

                        Spacer(minLength: 0)

                        BoingSendChip(title: "Senden", isEnabled: true) {
                            send(clockPlan())
                        }
                        .accessibilityIdentifier("boing.reply.clockSend")
                    }
                    .padding(.top, 8)

                    Text("Dann bekommt \(boing.senderName) „\(BoingCopy.planText(clockPlan()))“.")
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .foregroundStyle(BoingPalette.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)

                    if isClockTomorrow {
                        Text("Die Uhrzeit ist heute vorbei.")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(BoingPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                            .accessibilityIdentifier("boing.reply.tomorrow")
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var presetGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
            ForEach(Self.presets, id: \.self) { minutes in
                Button {
                    send(.inMinutes(minutes))
                } label: {
                    Text(minutes == 60 ? "1 h" : "\(minutes) min")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                        .foregroundStyle(BoingPalette.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(BoingPalette.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(BoingPalette.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("boing.reply.minutes.\(minutes)")
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11.5, weight: .bold, design: .rounded))
            .tracking(0.6)
            .foregroundStyle(BoingPalette.inkMuted)
    }

    /// The picked clock time counts for today. Only a time that already passed
    /// belongs to tomorrow: the running minute means now, not tomorrow.
    private func clockPlan() -> BoingPlan {
        let calendar = Calendar.current
        let now = Date()
        let hour = calendar.component(.hour, from: clock)
        let minute = calendar.component(.minute, from: clock)
        let picked = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) ?? clock
        let startOfMinute = calendar.dateInterval(of: .minute, for: now)?.start ?? now

        if picked >= startOfMinute {
            // Two seconds of room, so the reminder can still be scheduled.
            return .until(max(picked, now.addingTimeInterval(2)))
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: picked) ?? picked
        return .until(tomorrow)
    }

    /// True when the picked time has passed today, so the answer belongs to
    /// tomorrow. The sheet says so before the answer goes out.
    private var isClockTomorrow: Bool {
        Calendar.current.isDateInTomorrow(clockPlan().dueAt)
    }

    private func send(_ plan: BoingPlan) {
        isTypingMinutes = false
        model.sendPlan(plan)
        dismiss()
    }
}

/// Small blue capsule that sends a pick from the answer sheet.
private struct BoingSendChip: View {
    var title: String
    var isEnabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(Capsule().fill(BoingPalette.dotMid.opacity(isEnabled ? 1 : 0.32)))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}
