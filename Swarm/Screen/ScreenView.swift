import SwiftUI

/// A host's live screen through macOS Screen Sharing over its SSH connection:
/// full screen, in the side panel, or in a Mac window.
struct ScreenView: View {
    enum Presentation { case fullScreen, panel, window }

    let host: Host
    var presentation: Presentation = .fullScreen
    var onClose: () -> Void = {}
    /// Moves between the side panel and full screen, where there's room for the panel.
    var onResize: (() -> Void)? = nil

    @Environment(AppModel.self) private var model
    @State private var keyboard = false
    @AppStorage(DefaultsKey.screenCursorMode) private var cursorMode = false
    /// Uses a password keyboard, for typing into a password field on the remote Mac.
    @AppStorage(DefaultsKey.screenSecureKeys) private var secureKeys = false
    @AppStorage(DefaultsKey.showKeyBar) private var showKeyBar = false
    @Environment(\.scenePhase) private var scenePhase

    private var session: ScreenSession { model.screens.screen(for: host) }
    private var fullScreen: Bool { presentation == .fullScreen }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            screen
                .toolbar { controls }
                .navigationTitle(fullScreen ? "" : host.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
        .statusBarHidden(fullScreen)
        #else
        screen
        #endif
    }

    private var screen: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch session.phase {
            case .live:
                ScreenCanvas(session: session, cursorMode: cursorMode, showsKeyBar: showKeyBar, secureKeys: secureKeys, keyboard: $keyboard)
            case .connecting:
                Loading(size: .large)
                    .environment(\.colorScheme, .dark)
            case .signIn:
                ScreenSignIn(session: session, onCancel: close)
            case .ended(let error):
                ended(error)
            }
        }
        #if os(macOS)
        .navigationTitle(host.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Reconnect", systemImage: "arrow.clockwise") { session.connect() }
            }
        }
        #endif
        .animation(Motion.gentle, value: session.phase)
        .onAppear {
            model.screens.screenViewer(of: host, added: true)
            if !session.started { session.connect() }
        }
        #if DEBUG && targetEnvironment(simulator)
        .onChange(of: session.phase) { _, phase in
            guard phase == .live, DebugFlag.screenInput.isSet else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                session.click(at: CGPoint(x: 400, y: 300))
                session.type("Hi!\n")
            }
        }
        #endif
        .onDisappear { model.screens.screenViewer(of: host, added: false) }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: session.suspend()
            case .active: session.resume()
            default: break
            }
        }
        #endif
    }

    private func close() {
        onClose()
    }

    #if os(iOS)
    @ToolbarContentBuilder private var controls: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close Screen", systemImage: "xmark", action: close)
        }
        if session.phase == .live {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    cursorMode.toggle()
                    Haptics.selection()
                } label: {
                    Image(systemName: cursorMode ? "cursorarrow.rays" : "hand.point.up.left")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(cursorMode ? "Cursor Mode" : "Touch Mode")
                .accessibilityHint("Switches between tapping where you point and moving a cursor")
                Button {
                    keyboard.toggle()
                } label: {
                    Image(systemName: keyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(keyboard ? "Hide Keyboard" : "Show Keyboard")
                if keyboard {
                    Button {
                        secureKeys.toggle()
                        Haptics.selection()
                    } label: {
                        Image(systemName: secureKeys ? "lock.fill" : "lock.open")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(secureKeys ? "Password Keys" : "Regular Keys")
                    .accessibilityHint("Switches between a password keyboard and the regular one")
                }
                if let onResize {
                    Button(action: onResize) {
                        Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityLabel(fullScreen ? "Exit Full Screen" : "Full Screen")
                }
            }
        }
    }
    #endif

    private func ended(_ error: String?) -> some View {
        VStack(spacing: Space.m) {
            Image(systemName: error == nil ? "display" : "wifi.exclamationmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(error == nil ? "Screen closed" : "Couldn't show the screen").font(.headline)
            if error != nil {
                Text("Check that Screen Sharing is on for \(host.name), in System Settings › General › Sharing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer().frame(height: Space.xs)
            Button {
                session.connect()
            } label: {
                Label("Reconnect", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Theme.onAccent)
            .tint(Theme.accent)
            .keyboardShortcut(.return, modifiers: [])
        }
        .padding(Space.xxl)
        .frame(maxWidth: 360)
        .glassEffect(in: .rect(cornerRadius: Radius.l))
        .environment(\.colorScheme, .dark)
    }
}

private struct FieldBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s + 2)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: Radius.s))
    }
}

/// The Mac's own user and password, asked once and kept in iCloud Keychain.
private struct ScreenSignIn: View {
    let session: ScreenSession
    var onCancel: () -> Void
    @State private var user = ""
    @State private var password = ""
    @FocusState private var focus: Field?
    private enum Field { case user, password }

    var body: some View {
        VStack(spacing: Space.l) {
            VStack(spacing: Space.xs) {
                Text("Sign in to \(session.host.name)").font(.headline)
                Text(session.signInFailed
                     ? "That user and password didn't work. Try again."
                     : "Your login on that Mac, the one Screen Sharing asks for.")
                    .font(.subheadline)
                    .foregroundStyle(session.signInFailed ? Theme.attention : .secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: Space.s) {
                TextField("User", text: $user)
                    .textContentType(.username)
                    .focused($focus, equals: .user)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .modifier(FieldBox())
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .modifier(FieldBox())
            }
            .textFieldStyle(.plain)
            HStack(spacing: Space.m) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.glass)
                Button("Connect", action: submit)
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Theme.onAccent)
                    .tint(Theme.accent)
                    .disabled(user.isEmpty || password.isEmpty)
            }
        }
        .padding(Space.xxl)
        .frame(maxWidth: 360)
        .glassEffect(in: .rect(cornerRadius: Radius.l))
        .environment(\.colorScheme, .dark)
        .onAppear {
            user = session.username
            focus = user.isEmpty ? .user : .password
        }
    }

    private func submit() {
        guard !user.isEmpty, !password.isEmpty else { return }
        session.signIn(user: user, password: password)
        password = ""
    }
}
