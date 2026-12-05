import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import ActivityKit
#endif

enum SettingsFooter {
    static let devices = "Each device has its own key, usable only from your tailnet."
    static let hostKeys = "Host keys are trusted on first connect."
}

struct GeneralRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var hosts = model.hosts
        @Bindable var prefs = model.prefs
        AppearancePicker()
        Picker("Default Host", selection: $hosts.defaultHostName) {
            ForEach(hosts.hosts) { Text($0.name).tag($0.name) }
        }
        Picker("Refresh Every", selection: $prefs.refreshInterval) {
            Text("3 seconds").tag(3.0)
            Text("6 seconds").tag(6.0)
            Text("15 seconds").tag(15.0)
            Text("30 seconds").tag(30.0)
        }
        #if os(macOS)
        EditorPicker()
        #endif
        PersonalDataToggle()
        FollowOpenSessionToggle()
    }
}

/// Opens the session opened last on another device, when you come back to this one.
private struct FollowOpenSessionToggle: View {
    @AppStorage(DefaultsKey.followOpenSession) private var on = true

    var body: some View {
        Toggle("Sync Open Session", isOn: $on)
            .help("Open the session you opened last on another device when you come back to this one.")
    }
}

/// Scans drafts for personal data on the device, with a shield beside the mic when it finds any.
private struct PersonalDataToggle: View {
    @AppStorage(DefaultsKey.checkPersonalData) private var on = true

    var body: some View {
        Toggle("Check for Personal Data", isOn: $on)
    }
}

/// What this device is told about. On iPhone and iPad that includes the pushes your machines
/// send while the app is away, and the Live Activity.
struct NotificationRows: View {
    @Bindable private var settings = NotifySettings.shared

    var body: some View {
        Toggle(Self.mainSwitch, isOn: $settings.enabled)
        Group {
            Toggle("When a Session Needs You", isOn: $settings.needsYou)
            #if os(iOS)
            Picker("When a Session Finishes", selection: $settings.finished) {
                ForEach(NotifySettings.FinishedMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Not While You're Typing", isOn: $settings.quietWhileTyping)
                .help("No push for a session someone typed in during the last 45 seconds.")
            #endif
            Toggle("Sound", isOn: $settings.sound)
        }
        .disabled(!settings.enabled)
        #if os(iOS)
        Picker("Live Activity", selection: $settings.live) {
            ForEach(NotifySettings.LiveMode.allCases) { Text($0.title).tag($0) }
        }
        LiveActivityRow()
        PushStatusRow()
        #endif
    }
}

extension NotificationRows {
    /// The switch for everything on this device, named after it so it's clear what it covers.
    static var mainSwitch: String {
        #if os(macOS)
        "Notify on This Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "Notify on This iPad" : "Notify on This iPhone"
        #endif
    }
}

#if os(iOS)
/// Brings back a Live Activity you swiped away or closed, or says why there can't be one.
private struct LiveActivityRow: View {
    @Environment(\.scenePhase) private var phase
    @State private var allowed = ActivityAuthorizationInfo().areActivitiesEnabled
    private let live = LiveStatus.shared

    var body: some View {
        Group {
            if !allowed {
                Button("Live Activities Are Off in iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } else if live.canShow {
                Button("Show Live Activity", systemImage: "rectangle.badge.plus") { live.show() }
            }
        }
        .onChange(of: phase) { allowed = ActivityAuthorizationInfo().areActivitiesEnabled }
    }
}

/// Whether pushes reach this device: iOS's permission first, since Apple delivers pushes to a
/// phone that has notifications off and the phone just shows none, then the registration.
private struct PushStatusRow: View {
    @Environment(\.scenePhase) private var phase
    private let push = Push.shared

    var body: some View {
        Group {
            switch push.permission {
            case .denied:
                LabeledContent("Push", value: "Off in iOS Settings")
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
            case .notDetermined:
                LabeledContent("Push", value: "Not allowed yet")
                Button("Allow Notifications") { Task { await push.askPermission() } }
            default:
                LabeledContent("Push", value: registration)
            }
        }
        .task(id: phase) { await push.checkPermission() }
    }

    private var registration: String {
        switch push.status {
        case .starting: "Registering…"
        case .ready: "Ready"
        case .failed(let reason): reason
        }
    }
}
#endif

enum NotificationFooter {
    #if os(iOS)
    static let text = "Pushes come from your machines when Claude Code needs you or finishes, while Swarm is closed. Each session's menu can change this for that session. Setup is in the README."
    #else
    static let text = "Each session's menu can change this for that session."
    #endif
}

#if os(macOS)
/// The editor folders open in, among those installed.
private struct EditorPicker: View {
    @AppStorage(DefaultsKey.codeEditor) private var saved = ""

    var body: some View {
        let installed = CodeEditor.installed
        if !installed.isEmpty {
            Picker("Open Folders In", selection: Binding(
                get: { CodeEditor.chosen?.rawValue ?? "" },
                set: { saved = $0 })) {
                ForEach(installed) { Text($0.title).tag($0.rawValue) }
            }
        }
    }
}
#endif

/// The devices with access to your hosts: this one, the others, any asking to join, and
/// the old shared key while it's left.
struct DeviceRows: View {
    @Environment(AppModel.self) private var model
    @State private var revoking: DeviceAccess.Device?
    @State private var confirmOldKey = false
    @State private var error: String?

    var body: some View {
        let access = model.access
        ForEach(access.requests) { r in
            LabeledContent {
                HStack {
                    Button("Deny", role: .destructive) { Task { await access.deny(r) } }
                    Button("Allow") { act { try await access.allow(r) } }
                        .primaryAction()
                }
                .controlSize(.small)
            } label: {
                Text(r.name)
                Text("Requested")
            }
        }
        ForEach(access.devices) { d in
            LabeledContent {
                if d.isThisDevice {
                    Text("This Device")
                } else {
                    Button("Revoke…", role: .destructive) { revoking = d }
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                }
            } label: {
                Text(d.name)
                Text(([d.date].compactMap { $0 } + [d.hosts.joined(separator: ", ")]).joined(separator: " · "))
            }
        }
        if access.devices.isEmpty {
            LabeledContent("This Device", value: access.isRefreshing ? "Checking…" : "No access yet")
        }
        if let line = access.publicLine {
            Button { Pasteboard.string = line } label: { Label("Copy This Device's Key", systemImage: "doc.on.doc").foregroundStyle(.tint) }
        }
        if model.keys.credential() != nil {
            Button(role: .destructive) { confirmOldKey = true } label: {
                Label("Remove Shared Key…", systemImage: "key.slash").foregroundStyle(Theme.destructive)
            }
        }
        if let error {
            Text(error).foregroundStyle(Theme.attention)
        }
        EmptyView()
            .task { await access.refresh() }
            .confirmationDialog("Revoke \(revoking?.name ?? "")?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }), presenting: revoking) { d in
                Button("Revoke", role: .destructive) { act { try await access.revoke(d) } }
            } message: { d in
                Text("Removes its key from \(d.hosts.joined(separator: ", ")).")
            }
            .confirmationDialog("Remove the shared key?", isPresented: $confirmOldKey) {
                Button("Remove Shared Key", role: .destructive) { act { try await access.removeOldKey() } }
            } message: {
                Text("Removes the shared key from your hosts and devices.")
            }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }
}

/// Asks about a device waiting for access, from any window.
private struct DeviceRequestAlert: ViewModifier {
    let access: DeviceAccess

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { access.nextRequest },
            set: { if $0 == nil, let r = access.nextRequest { access.dismissed.insert(r.id) } })) { r in
            DeviceRequestSheet(request: r, access: access).leadingSheet()
        }
    }
}

/// The question itself: which device, what allowing it means, and the three answers.
private struct DeviceRequestSheet: View {
    let request: DeviceAccess.Request
    let access: DeviceAccess
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var working = false
    @State private var height: CGFloat = 330

    private var symbol: String {
        let name = request.name.lowercased()
        if name.contains("ipad") { return "ipad" }
        if name.contains("iphone") { return "iphone" }
        return "laptopcomputer"
    }

    var body: some View {
        VStack(spacing: Space.l) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(.fill.tertiary, in: Circle())
            VStack(spacing: Space.xs) {
                Text("Allow \(request.name)?").font(.headline)
                Text("It gets its own key, usable only from your tailnet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(request.fingerprint)
                    .font(Theme.mono(11))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.attention).multilineTextAlignment(.center)
                }
            }
            buttons
        }
        .padding(Space.xl)
        #if os(macOS)
        .frame(width: 340)
        #else
        // Measured, so a fold or a rotation that rewraps the text resizes the sheet with it.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        #endif
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private var buttons: some View {
        #if os(macOS)
        HStack {
            Button("Deny", role: .destructive, action: deny)
            Spacer()
            Button("Not Now") { access.dismissed.insert(request.id); dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Allow", action: allow)
                .primaryAction()
        }
        .controlSize(.large)
        .disabled(working)
        #else
        VStack(spacing: Space.s) {
            Button(action: allow) { Text("Allow").frame(maxWidth: .infinity) }
                .primaryAction()
            HStack(spacing: Space.s) {
                Button(role: .destructive, action: deny) { Text("Deny").frame(maxWidth: .infinity) }
                Button { access.dismissed.insert(request.id); dismiss() } label: { Text("Not Now").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(working)
        #endif
    }

    private func allow() {
        working = true
        Task {
            do { try await access.allow(request); dismiss() } catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func deny() {
        Task { await access.deny(request); dismiss() }
    }
}

extension View {
    func deviceRequests(_ access: DeviceAccess) -> some View { modifier(DeviceRequestAlert(access: access)) }
}

/// Forget Host Keys and Reset Hosts; they confirm through `hostKeyConfirmations` on the holding view, so they work from a menu too.
struct HostKeyActions: View {
    @Binding var confirmForget: Bool
    @Binding var confirmReset: Bool

    var body: some View {
        Button(role: .destructive) { confirmForget = true } label: { Label("Forget Host Keys…", systemImage: "lock.rotation").foregroundStyle(Theme.destructive) }
        Button(role: .destructive) { confirmReset = true } label: { Label("Reset Hosts…", systemImage: "arrow.counterclockwise").foregroundStyle(Theme.destructive) }
    }
}

extension View {
    func hostKeyConfirmations(forget: Binding<Bool>, reset: Binding<Bool>, model: AppModel) -> some View {
        self
            .confirmationDialog("Forget all host keys?", isPresented: forget) {
                Button("Forget Host Keys", role: .destructive) { model.forgetHostKeys() }
            } message: {
                Text("Each host's key is trusted again on its next connect.")
            }
            .confirmationDialog("Reset hosts to defaults?", isPresented: reset) {
                Button("Reset Hosts", role: .destructive) { model.hosts.resetToDefaults() }
            } message: {
                Text("Replaces your hosts with the defaults.")
            }
    }
}

struct TerminalRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let prefs = model.prefs
        let palette = Theme.terminalPalette(dark: scheme == .dark)
        LabeledContent("Font", value: "\(MonoFont.shared.family), \(Int(prefs.fontSize)) pt")
        Text("❯ tmux attach -t swarm")
            .mono(prefs.fontSize)
            .foregroundStyle(Color(platformColor: palette.foreground))
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(platformColor: palette.background), in: .rounded(Radius.s))
            .overlay(RoundedRectangle.rounded(Radius.s).strokeBorder(.separator))
            .accessibilityLabel("Preview")
        #if os(iOS)
        Toggle("Key Bar", isOn: Binding(
            get: { prefs.showKeyBar },
            set: { prefs.showKeyBar = $0; model.terminals.showKeyBar = $0 }))
        #endif
    }
}

/// Settings on iPhone and iPad: one form in a sheet. The Mac's Settings window shows the same rows in tabs.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var addingHost = false
    @State private var confirmForget = false
    @State private var confirmReset = false

    var body: some View {
        let hosts = model.hosts
        NavigationStack {
            Form {
                Section("General") { GeneralRows() }

                Section("Hosts") {
                    ForEach(hosts.hosts) { h in
                        NavigationLink { HostEditor(original: h) } label: { row(h) }
                            .swipeActions {
                                Button("Delete", role: .destructive) { model.removeHost(h) }
                                    .tint(Theme.destructive)
                                if h.name != hosts.defaultHostName {
                                    Button("Default") { hosts.defaultHostName = h.name }
                                }
                            }
                    }
                    .onMove { hosts.hosts.move(fromOffsets: $0, toOffset: $1) }
                    Button { addingHost = true } label: { Label("Add Host", systemImage: "plus").foregroundStyle(.tint) }
                }

                Section {
                    HostKeyActions(confirmForget: $confirmForget, confirmReset: $confirmReset)
                } footer: {
                    Text(SettingsFooter.hostKeys)
                }

                Section {
                    DeviceRows()
                } header: {
                    Text("Devices")
                } footer: {
                    Text(SettingsFooter.devices)
                }

                Section {
                    NotificationRows()
                } header: {
                    Text("Notifications")
                } footer: {
                    Text(NotificationFooter.text)
                }

                Section("Terminal") { TerminalRows() }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { ConfirmButton("Done") { dismiss() } }
            }
            .sheet(isPresented: $addingHost) {
                NavigationStack { HostEditor(original: nil) }
            }
            .hostKeyConfirmations(forget: $confirmForget, reset: $confirmReset, model: model)
        }
    }

    private func row(_ h: Host) -> some View {
        LabeledContent {
            if h.name == model.hosts.defaultHostName { Text("Default") }
        } label: {
            Text(h.name)
            Text(verbatim: "\(h.user)@\(h.address)")
        }
    }
}
