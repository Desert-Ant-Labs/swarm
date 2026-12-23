import SwiftUI

/// A chat's settings in one sheet, for an agent that keeps them (Desert Ant), opened from the
/// model line under the composer. Its sections run in order of everyday use: the model, the
/// working folder, what the chat may do without asking, its context, and the reply's limits.
/// Each change goes to the chat as its slash command and shows at once; a chat too old to
/// report a setting doesn't offer it.
struct ChatSettingsSheet: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var choosingModel = false
    @State private var changingFolder = false
    /// Auto-edit's scope waiting for the go ahead, turned on from Off.
    @State private var confirmingAutoEdit: ChatSettings.AutoEdit?
    /// Auto-edit picked as the mode: asks first, and for this chat or the project.
    @State private var choosingAutoEdit = false
    @State private var advanced = false

    private var settings: ChatSettings { conversation.chatSettings }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                modelSection
                if conversation.workingFolder != nil { folderSection(folder) }
                if settings.web != nil || settings.autoEdit != nil { permissionsSection.id("permissions") }
                if let rules = settings.allowRules, folder != nil {
                    AllowListSection(conversation: conversation, rules: rules, folder: folderName, writing: settings.isWriting)
                        .id("allow")
                }
                if let paths = settings.protectedPaths, folder != nil {
                    ProtectedSection(conversation: conversation, paths: paths, writing: settings.isWriting)
                        .id("protect")
                }
                if folder != nil {
                    SkillsSection(conversation: conversation) { path in
                        dismiss()
                        model.files.open(file: path, for: conversation.session.id, host: conversation.host)
                    }
                    .id("skills")
                }
                contextSection.id("context")
                if hasAdvanced {
                    Section {
                        DisclosureGroup("Advanced", isExpanded: $advanced) {
                            AdvancedSettings(conversation: conversation, settings: settings)
                        }
                    }
                    .id("advanced")
                }
            }
            .formStyle(.grouped)
            .sheetForm()
            #if DEBUG
            .task {
                guard let to = DebugFlag.chatScroll.value else { return }
                try? await Task.sleep(for: .seconds(1))
                proxy.scrollTo(to, anchor: .top)
            }
            #endif
            }
            .navigationTitle("Chat Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { ConfirmButton("Done") { dismiss() } }
            }
            #if os(macOS)
            .onExitCommand { dismiss() }
            #endif
        }
        .animation(Motion.quick, value: settings)
        .sheet(isPresented: $choosingModel) { ModelSheet(conversation: conversation) }
        .sheet(isPresented: $changingFolder) {
            WorkingFolderSheet(conversation: conversation, host: conversation.host, home: home)
                #if os(iOS)
                .presentationDetents([.medium])
                #endif
        }
        .alert("Edit files without asking?", isPresented: Binding(
            get: { confirmingAutoEdit != nil }, set: { if !$0 { confirmingAutoEdit = nil } }
        ), presenting: confirmingAutoEdit) { scope in
            Button(scope == .project ? "Turn On for This Project" : "Turn On for This Chat") {
                Haptics.confirm()
                Task { await conversation.change(.autoEdit(scope)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            autoEditWarning
        }
        .alert("Edit files without asking?", isPresented: $choosingAutoEdit) {
            Button("For This Chat") {
                Haptics.confirm()
                Task { await conversation.change(.mode(.autoEdit)) }
            }
            Button("For This Project") {
                Haptics.confirm()
                Task { await conversation.change(.autoEdit(.project)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            autoEditWarning
        }
        #if DEBUG
        .onAppear { if DebugFlag.chatAdvanced.isSet { advanced = true } }
        #endif
        #if os(macOS)
        // A grouped form takes all the width it's offered, so the sheet's width is set outright.
        .frame(width: 560)
        .frame(minHeight: 520, idealHeight: 720, maxHeight: 860)
        .presentationSizing(.fitted)
        #else
        // Half height and drawn up on iPhone; a centered form on iPad.
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .phone ? [.medium, .large] : [.large])
        .presentationSizing(.form)
        #endif
    }

    // MARK: - Model and folder

    private var modelSection: some View {
        Section("Model") {
            OpensRow(action: conversation.catalog == nil ? nil : { choosingModel = true }) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(conversation.modelName ?? "Model")
                    if let edition = conversation.effortName {
                        Text(edition).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func folderSection(_ folder: String?) -> some View {
        Section("Working Folder") {
            OpensRow(action: { changingFolder = true }) {
                if let folder { folderRow(folder) } else { noFolderRow }
            }
        }
    }

    private var noFolderRow: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "folder.badge.plus")
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("No Folder Connected")
                Text("Choose a folder so the model can read and edit its files.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func folderRow(_ folder: String) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: kindSymbol)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.s) {
                    Text(folderName).lineLimit(1)
                    if let writable = settings.writable { AccessBadge(writable: writable) }
                }
                if let kind = kindTitle { Text(kind).font(.footnote).foregroundStyle(.secondary) }
                PathText(folder).font(.footnote).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Permissions

    private var permissionsSection: some View {
        Section("Permissions") {
            if let access = settings.webAccess { webRow(access) }
            if let mode = settings.mode {
                modeRow(mode)
                if mode == .autoEdit {
                    AutoEditBanner(scope: settings.autoEdit == .project ? .project : .chat, folder: folderName) { change(.mode(.ask)) }
                }
            } else if let scope = settings.autoEdit {
                autoEditRow(scope)
                if scope != .off { AutoEditBanner(scope: scope, folder: folderName) { change(.autoEdit(.off)) } }
            }
        }
    }

    private func webRow(_ access: ChatSettings.Web) -> some View {
        SettingRow(title: "Web", symbol: "globe", note: webNote(access)) {
            Picker("Web", selection: Binding(get: { access }, set: { change(.web($0)) })) {
                Text("Off").tag(ChatSettings.Web.off)
                if settings.webAlways == nil {
                    Text("On").tag(ChatSettings.Web.ask)
                } else {
                    Text("Ask").tag(ChatSettings.Web.ask)
                    Text("Always").tag(ChatSettings.Web.always)
                }
            }
        }
    }

    private func webNote(_ access: ChatSettings.Web) -> String {
        switch access {
        case .off: "The model can't search or read pages."
        case .ask: "Each search and page read asks first."
        case .always: "Public searches and page reads run without asking. Local and private addresses stay blocked."
        }
    }

    /// Plan, Ask or Auto-edit, for a chat that has modes; Auto-edit is left out while there's no
    /// folder it could write to.
    private func modeRow(_ mode: ChatSettings.Mode) -> some View {
        let blocked = autoEditBlocked != nil && mode != .autoEdit
        return SettingRow(title: "Mode", symbol: "slider.horizontal.3",
                          note: blocked ? autoEditBlocked : Self.modeNote(mode), noteIsWarning: false) {
            Picker("Mode", selection: Binding(get: { mode }, set: { next in
                if next == .autoEdit, mode != .autoEdit { choosingAutoEdit = true } else { change(.mode(next)) }
            })) {
                Text("Plan").tag(ChatSettings.Mode.plan)
                Text("Ask").tag(ChatSettings.Mode.ask)
                if !blocked { Text("Auto-edit").tag(ChatSettings.Mode.autoEdit) }
            }
        }
    }

    private static func modeNote(_ mode: ChatSettings.Mode) -> String? {
        switch mode {
        case .plan: "The model reads and plans. It edits nothing and runs nothing until you switch to Ask."
        case .ask: "Each edit and command asks first."
        case .autoEdit: nil
        }
    }

    private func autoEditRow(_ scope: ChatSettings.AutoEdit) -> some View {
        SettingRow(title: "Auto-edit", symbol: "pencil.line",
                   note: autoEditBlocked ?? (scope == .off ? "Each file edit asks first." : nil),
                   noteIsWarning: autoEditBlocked != nil) {
            Picker("Auto-edit", selection: Binding(get: { scope }, set: { next in
                if scope == .off, next != .off { confirmingAutoEdit = next } else { change(.autoEdit(next)) }
            })) {
                Text("Off").tag(ChatSettings.AutoEdit.off)
                Text("This Chat").tag(ChatSettings.AutoEdit.chat)
                Text("This Project").tag(ChatSettings.AutoEdit.project)
            }
            .disabled(autoEditBlocked != nil && scope == .off)
        }
    }

    /// Why auto-edit can't go on: no folder, or one connected read-only.
    private var autoEditBlocked: String? {
        if folder == nil { return "Connect a working folder to use auto-edit." }
        if settings.writable == false { return "\(folderName) is read-only. Connect it writable to use auto-edit." }
        return nil
    }

    // MARK: - Context

    private var contextSection: some View {
        Section {
            if let usage = conversation.usage, usage.contextPercent != nil || usage.contextTokens != nil {
                ContextDetail(usage: usage, title: "Used")
                    .padding(.vertical, Space.xxs)
            }
            if let mode = settings.contextMode {
                Picker("Context Size", selection: Binding(get: { mode }, set: { change(.context($0)) })) {
                    ForEach(settings.contextChoices, id: \.mode) { Text($0.label).tag($0.mode) }
                }
            }
            Button {
                Haptics.confirm()
                change(.compact)
            } label: {
                Label("Compact Now", systemImage: "rectangle.compress.vertical")
            }
            .disabled(conversation.working || conversation.items.isEmpty)
        } header: {
            Text("Context & Memory")
        } footer: {
            Text("Compact summarizes older turns to free context. The latest turns stay as they are.")
        }
    }

    private var hasAdvanced: Bool {
        settings.tools != nil || settings.temperature != nil || settings.isComplete
    }

    // MARK: - Helpers

    private func change(_ change: ChatSettingChange) {
        Haptics.selection()
        Task { await conversation.change(change) }
    }

    /// The folder the chat's file tools reach: none when it reports none connected, though its
    /// pane sits in one.
    private var folder: String? { settings.hasFolder == false ? nil : conversation.workingFolder }

    private var autoEditWarning: Text {
        Text(settings.isWriting
             ? "The model edits unlocked files in \(folderName) without asking. Locked lines and protected files still ask, and every edit saves a backup (/revert or /history)."
             : "The model edits unlocked files in \(folderName) without asking. Locked lines, protected files and Git actions still ask, and every edit saves a backup (/revert or /history).")
    }

    /// The folder as the chat reads it, for the words and icon that fit a writer or a coder.
    private var kindTitle: String? {
        switch settings.workspaceKind {
        case "writing": "Writing folder"
        case "code": "Code project"
        case "mixed": "Code and writing"
        default: nil
        }
    }

    private var kindSymbol: String {
        switch settings.workspaceKind {
        case "writing": "doc.text"
        case "code": "chevron.left.forwardslash.chevron.right"
        default: "folder"
        }
    }

    private var folderName: String {
        let name = ((folder ?? "") as NSString).lastPathComponent
        return name.isEmpty ? "the working folder" : name
    }

    /// The user's home on the session's machine, for a path typed with `~`.
    private var home: String {
        let parts = conversation.session.path.split(separator: "/")
        if parts.count >= 2, ["Users", "home"].contains(parts[0]) { return "/\(parts[0])/\(parts[1])" }
        return "/"
    }
}

/// A row that opens more, with a chevron; plain when there's nothing to open.
private struct OpensRow<Content: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        if let action {
            Button(action: action) {
                HStack(spacing: Space.m) {
                    content
                    Spacer(minLength: Space.s)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }
}

/// A setting with a title, its choices as a segmented control, and what the choice does: the
/// control under the title on iPhone and iPad, beside it on the Mac, as its settings show them.
private struct SettingRow<Choices: View>: View {
    let title: String
    let symbol: String
    var note: String?
    var noteIsWarning = false
    @ViewBuilder let choices: Choices

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            #if os(macOS)
            HStack {
                Label(title, systemImage: symbol)
                Spacer(minLength: Space.l)
                choices.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            #else
            Label(title, systemImage: symbol)
            choices
                .pickerStyle(.segmented)
                .labelsHidden()
            #endif
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(noteIsWarning ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
        }
        .padding(.vertical, Space.xxs)
    }
}

/// Whether the working folder takes edits, as a small badge beside its name.
private struct AccessBadge: View {
    let writable: Bool

    var body: some View {
        Text(writable ? "Writable" : "Read-only")
            .font(.caption.weight(.medium))
            .foregroundStyle(writable ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.warning))
            .padding(.horizontal, Space.s - Space.xxs)
            .padding(.vertical, Space.xxs)
            .background(writable ? AnyShapeStyle(Theme.fill) : AnyShapeStyle(Theme.warning.opacity(0.14)), in: Capsule())
    }
}

/// Says where auto-edit is on and what that means, with Turn Off at hand.
private struct AutoEditBanner: View {
    let scope: ChatSettings.AutoEdit
    let folder: String
    let turnOff: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: "pencil.line")
                .foregroundStyle(.secondary)
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(scope == .project ? "On for \(folder)" : "On for this chat")
                    .font(.subheadline.weight(.semibold))
                Text("Edits to unlocked files go through without asking. Every edit saves a backup.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s)
            Button("Turn Off", action: turnOff)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, Space.xs)
        .transition(.opacity)
    }
}

// MARK: - Allowlist

/// What the project allows without asking: a row per rule to remove, a field to add one, and
/// Clear All. Approvals add to it too, with Allow in Project.
private struct AllowListSection: View {
    let conversation: Conversation
    let rules: [String]
    let folder: String
    var writing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            if rules.isEmpty {
                Text("Nothing yet. Add a rule here, or choose Allow in Project on an approval.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(rules, id: \.self) { rule in ruleRow(rule) }
            #if os(iOS)
                .onDelete { offsets in offsets.map { rules[$0] }.forEach { remove($0) } }
            #endif
            addRow
            if let problem = typed.lazy.compactMap(ChatSettings.ruleProblem).first {
                Text(problem).font(.footnote).foregroundStyle(Theme.warning)
            }
            if !rules.isEmpty {
                Button("Clear All", role: .destructive) {
                    Haptics.selection()
                    Task { await conversation.change(.clearAllowList) }
                }
            }
        } header: {
            Text("Allowed in \(folder)")
        } footer: {
            Text(writing ? "Saved outside your folder. Locked lines and protected files always ask."
                         : "Saved outside your folder so Git stays clean. Locked lines, protected files and Git commits always ask.")
        }
    }

    private func ruleRow(_ rule: String) -> some View {
        let (kind, pattern) = Self.parts(of: rule)
        return HStack(spacing: Space.m) {
            Image(systemName: kind.symbol)
                .foregroundStyle(.secondary)
                .frame(width: Size.rowIcon)
            Text(verbatim: pattern)
                .font(.system(.subheadline, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Space.s)
            Text(kind.title).font(.footnote).foregroundStyle(.tertiary)
            Button {
                remove(rule)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(kind.title) \(pattern)")
        }
        .transition(.opacity)
    }

    private var addRow: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "plus")
                .foregroundStyle(.tertiary)
                .frame(width: Size.rowIcon)
            TextField("Add a rule", text: $draft, prompt: Text(verbatim: writing ? "chapters/*.md, notes/**, web:en.wikipedia.org" : "docs/*.md, src/**, run:swift test"))
                .font(.system(.subheadline, design: .monospaced))
                .labelsHidden()
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .submitLabel(.done)
                .onSubmit(add)
            Button("Add", action: add)
                .disabled(!canAdd)
        }
    }

    /// The rules typed, several at once as the placeholder shows them.
    private var typed: [String] {
        draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private var canAdd: Bool { !typed.isEmpty && typed.allSatisfy { ChatSettings.ruleProblem($0) == nil } }

    private func add() {
        guard canAdd else { return }
        let typed = typed
        draft = ""
        Haptics.confirm()
        Task { for rule in typed { await conversation.change(.allow(rule)) } }
    }

    private func remove(_ rule: String) {
        Haptics.selection()
        Task { await conversation.change(.disallow(rule)) }
    }

    enum Kind {
        case edit, git, web, run

        var symbol: String {
            switch self {
            case .edit: "pencil"
            case .git: "arrow.triangle.branch"
            case .web: "globe"
            case .run: "terminal"
            }
        }

        var title: String {
            switch self {
            case .edit: "Edit"
            case .git: "Git"
            case .web: "Web"
            case .run: "Command"
            }
        }
    }

    /// "edit:docs/*.md" as an edit of docs/*.md; "git:stage" stays whole, since its action is the rule.
    static func parts(of rule: String) -> (Kind, String) {
        if rule.hasPrefix("edit:") { return (.edit, String(rule.dropFirst(5))) }
        if rule.hasPrefix("web:") { return (.web, String(rule.dropFirst(4))) }
        if rule.hasPrefix("git:") { return (.git, rule) }
        if rule.hasPrefix("run:") { return (.run, String(rule.dropFirst(4))) }
        return (.edit, rule)
    }
}

// MARK: - Advanced

/// Local tools, the reply's token limit and the temperature.
private struct AdvancedSettings: View {
    let conversation: Conversation
    let settings: ChatSettings
    /// The temperature while its slider moves, sent when it's let go.
    @State private var dragging: Double?
    @State private var customLimit = ""
    @State private var typingLimit = false

    var body: some View {
        if let tools = settings.tools {
            Toggle(isOn: Binding(get: { tools }, set: { change(.tools($0)) })) {
                Text("Local Tools")
                Text("Read and edit files, use Git and the web.")
            }
        }
        if settings.isComplete { replyLimit }
        if let temperature = settings.temperature { temperatureRow(temperature) }
    }

    // MARK: Reply limit

    /// Auto, the presets, the limit set now when it's another, and Custom.
    private var replyLimit: some View {
        let limit = settings.replyLimit
        let options = ChatSettings.replyLimits + (limit.map { ChatSettings.replyLimits.contains($0) ? [] : [$0] } ?? [])
        return Group {
            Picker(selection: Binding(get: { typingLimit ? -1 : (limit ?? 0) }, set: { picked in
                if picked == -1 {
                    customLimit = limit.map(String.init) ?? ""
                    typingLimit = true
                } else {
                    typingLimit = false
                    change(.replyLimit(picked == 0 ? nil : picked))
                }
            })) {
                Text("Auto").tag(0)
                ForEach(options.sorted(), id: \.self) { Text(ChatSettings.tokens($0)).tag($0) }
                Text("Custom").tag(-1)
            } label: {
                Text("Reply Limit")
                Text("Tokens in one reply. Auto stops when the reply ends.")
            }
            if typingLimit {
                HStack(spacing: Space.s) {
                    TextField("Tokens", text: $customLimit, prompt: Text(verbatim: "6000"))
                        .labelsHidden()
                        .monospacedDigit()
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onSubmit(setCustom)
                    Button("Set", action: setCustom)
                        .disabled(Int(customLimit).map { $0 < 1 } ?? true)
                }
            }
        }
    }

    private func setCustom() {
        guard let n = Int(customLimit), n > 0 else { return }
        typingLimit = false
        change(.replyLimit(n))
    }

    // MARK: Temperature

    private static let presets: [(title: String, value: Double)] = [("Greedy", 0), ("Balanced", 0.6), ("Creative", 1)]

    private func temperatureRow(_ temperature: Double) -> some View {
        let shown = dragging ?? temperature
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("Temperature")
                Spacer()
                Text(String(format: "%.1f", shown))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: shown))
            }
            Slider(value: Binding(get: { shown }, set: { dragging = ($0 * 10).rounded() / 10 }), in: 0...2, step: 0.1) { editing in
                if !editing, let value = dragging {
                    change(.temperature(value))
                    dragging = nil
                }
            }
            .labelsHidden()
            .accessibilityValue(String(format: "%.1f", shown))
            HStack(spacing: Space.s) {
                ForEach(Self.presets, id: \.title) { preset in
                    let on = abs(shown - preset.value) < 0.05
                    Button {
                        change(.temperature(preset.value))
                    } label: {
                        Text("\(preset.title) \(String(format: "%.1f", preset.value))")
                            .font(.footnote.weight(on ? .semibold : .regular))
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xs)
                            .background(on ? AnyShapeStyle(Theme.accent.opacity(0.14)) : AnyShapeStyle(Theme.fill), in: Capsule())
                            .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Lower keeps replies focused and repeatable; higher varies them more.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, Space.xxs)
    }

    private func change(_ change: ChatSettingChange) {
        Haptics.selection()
        Task { await conversation.change(change) }
    }
}

/// The project's own files that always ask before an edit, which no rule or auto-edit passes,
/// with a field to add more and a note on the files that always do.
private struct ProtectedSection: View {
    let conversation: Conversation
    let paths: [String]
    var writing = false
    @State private var draft = ""

    var body: some View {
        Section {
            ForEach(paths, id: \.self) { path in
                HStack(spacing: Space.m) {
                    Image(systemName: "lock")
                        .foregroundStyle(.secondary)
                        .frame(width: Size.rowIcon)
                    Text(verbatim: path)
                        .font(.system(.subheadline, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Space.s)
                    Button {
                        remove(path)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop confirming \(path)")
                }
            }
            #if os(iOS)
            .onDelete { offsets in offsets.map { paths[$0] }.forEach { remove($0) } }
            #endif
            HStack(spacing: Space.m) {
                Image(systemName: "plus")
                    .foregroundStyle(.tertiary)
                    .frame(width: Size.rowIcon)
                TextField("Add a path", text: $draft, prompt: Text(verbatim: writing ? "chapters/final/**, contract.md" : "chapters/final/**, pricing.md"))
                    .font(.system(.subheadline, design: .monospaced))
                    .labelsHidden()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .submitLabel(.done)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(typed.isEmpty)
            }
            if paths.count > 1 {
                Button("Clear All", role: .destructive) {
                    Haptics.selection()
                    Task { await conversation.change(.clearProtected) }
                }
            }
        } header: {
            Text("Always Confirm")
        } footer: {
            Text(writing ? "Edits to these ask every time, even with auto-edit or a rule. AGENTS.md and your Obsidian settings always do."
                         : "Edits to these ask every time, even with auto-edit or a rule. AGENTS.md, package manifests and CI files always do.")
        }
    }

    private var typed: [String] {
        draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func add() {
        let typed = typed
        guard !typed.isEmpty else { return }
        draft = ""
        Haptics.confirm()
        Task { for path in typed { await conversation.change(.protect(path)) } }
    }

    private func remove(_ path: String) {
        Haptics.selection()
        Task { await conversation.change(.unprotect(path)) }
    }
}
