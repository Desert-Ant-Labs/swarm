import SwiftUI

/// The model and effort under the composer. Opens what can be changed from here: the mode
/// (Claude's Shift-Tab cycle), the model and the effort, done the way each agent takes them.
struct AgentSettingsButton: View {
    let conversation: Conversation
    @State private var showing = false

    /// How far the tap area reaches past the text, which is small: taken back from the layout,
    /// so the row under the composer keeps its size.
    #if os(iOS)
    private static let reach = (h: Space.s, v: Space.m)
    #else
    private static let reach = (h: Space.xs, v: Space.xs)
    #endif

    var body: some View {
        button.task(id: conversation.session.id) { await conversation.loadModels() }
    }

    @ViewBuilder private var button: some View {
        #if os(iOS)
        Button { conversation.sheet = .settings } label: { label }
        .buttonStyle(.plain)
        .padding(.horizontal, -Self.reach.h)
        .padding(.vertical, -Self.reach.v)
        .accessibilityLabel(conversation.hasChatSettings ? "Chat settings" : "Model and effort")
        #else
        Button { showing = true } label: { label }
        .buttonStyle(.plain)
        .padding(.horizontal, -Self.reach.h)
        .padding(.vertical, -Self.reach.v)
        .help(conversation.hasChatSettings ? "Chat settings" : conversation.catalog == nil ? "Mode, model and effort" : "Models")
        .popover(isPresented: Binding(get: { showing && opens == .panel }, set: { showing = $0 }),
                 arrowEdge: .bottom) {
            AgentSettingsPanel(conversation: conversation)
                .presentationCompactAdaptation(.popover)
        }
        // An agent that downloads its models lists them in a sheet, with room for each download.
        .sheet(isPresented: Binding(get: { showing && opens == .models }, set: { showing = $0 })) {
            ModelSheet(conversation: conversation)
        }
        .sheet(isPresented: Binding(get: { showing && opens == .chatSettings }, set: { showing = $0 })) {
            ChatSettingsSheet(conversation: conversation)
        }
        #if DEBUG
        .task { if DebugFlag.agentSheet.isSet { try? await Task.sleep(for: .seconds(3)); showing = true } }
        #endif
        #endif
    }

    #if os(macOS)
    private enum Opens { case panel, models, chatSettings }

    /// Chat Settings for an agent that keeps them, else its models in a sheet for one that
    /// downloads them, else the mode, model and effort in a popover.
    private var opens: Opens {
        conversation.hasChatSettings ? .chatSettings : conversation.catalog != nil ? .models : .panel
    }
    #endif

    /// The model, then its effort or edition, then for a chat with modes how freely it works:
    /// Plan, Ask or Edit. The web and the rest are in Chat Settings.
    private var label: some View {
            HStack(spacing: Space.xs) {
                if let model = conversation.modelName { Text(model).foregroundStyle(.secondary) }
                if let effort = conversation.effortName { dot; Text(effort).foregroundStyle(.tertiary) }
                if conversation.hasChatSettings {
                    let settings = conversation.chatSettings
                    if let mode = settings.shownMode {
                        dot
                        // Never the part cut short: it says whether edits go through unasked.
                        Text(Self.word(mode)).foregroundStyle(.secondary).fixedSize().layoutPriority(1)
                    }
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(ChatStyle.font(9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(ChatStyle.font(13))
            .lineLimit(1)
            .padding(.vertical, Space.xs)
            .padding(.horizontal, Self.reach.h)
            .padding(.vertical, Self.reach.v)
            .contentShape(Rectangle())
    }

    private var dot: some View { Text("·").foregroundStyle(.tertiary) }

    static func word(_ mode: ChatSettings.Mode) -> String {
        switch mode {
        case .plan: "Plan"
        case .ask: "Ask"
        case .autoEdit: "Edit"
        }
    }
}

#if os(iOS)
/// The same choices as a sheet: a short form with a picker each for mode, model and effort.
struct AgentSettingsSheet: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                // The model first, so all of them fit in the half-height sheet without scrolling.
                if !conversation.models.isEmpty || conversation.canCycleModel { modelSection }
                if !conversation.effortLevels.isEmpty { effortSection }
                if conversation.canSwitchMode { modeSection }
                if let permissions = conversation.permissions {
                    Section("Permissions") { Text(permissions).foregroundStyle(.secondary) }
                }
            }
            .sheetForm()
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var modes: [AgentMode] {
        AgentMode.allCases.filter { $0 != .bypass || conversation.mode == .bypass }
    }

    private var modeSection: some View {
        Section("Mode") {
            Picker("Mode", selection: Binding(
                get: { conversation.mode ?? .standard },
                set: { mode in Task { await conversation.setMode(mode) } })) {
                ForEach(modes, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var currentModel: String {
        conversation.models.first { conversation.isCurrent($0) }?.name ?? ""
    }

    private var modelSection: some View {
        Section("Model") {
            if !conversation.models.isEmpty {
                Picker("Model", selection: Binding(
                    get: { currentModel },
                    set: { name in Task { await conversation.setModel(name) } })) {
                    ForEach(conversation.models, id: \.name) { model in
                        Text(model.title).tag(model.name)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if conversation.canCycleModel {
                Button("Next Model", systemImage: "arrow.forward") { Task { await conversation.nextModel() } }
            }
        }
    }

    private var effortSection: some View {
        Section(conversation.effortTitle) {
            Picker(conversation.effortTitle, selection: Binding(
                get: { conversation.effortName?.lowercased() ?? "" },
                set: { level in Task { await conversation.setEffort(level) } })) {
                ForEach(conversation.effortLevels, id: \.self) { level in
                    Text(level.capitalized).tag(level)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}
#endif

private struct AgentSettingsPanel: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if conversation.canSwitchMode {
                section("Mode") {
                    ForEach(AgentMode.allCases.filter { $0 != .bypass || conversation.mode == .bypass }, id: \.self) { mode in
                        choice(mode.title, symbol: mode.symbol, selected: conversation.mode == mode) {
                            Task { await conversation.setMode(mode) }
                        }
                    }
                }
            }
            if !conversation.models.isEmpty || conversation.canCycleModel || conversation.modelName != nil {
                section("Model") {
                    if conversation.models.isEmpty {
                        if let model = conversation.modelName { Text(model).foregroundStyle(.secondary) }
                    }
                    ForEach(conversation.models, id: \.name) { model in
                        choice(model.title, selected: conversation.isCurrent(model)) {
                            Task { await conversation.setModel(model.name) }
                        }
                    }
                    if conversation.canCycleModel {
                        choice("Next Model", symbol: "arrow.forward", selected: false) {
                            Task { await conversation.nextModel() }
                        }
                    }
                }
            }
            if !conversation.effortLevels.isEmpty {
                section(conversation.effortTitle) {
                    ForEach(conversation.effortLevels, id: \.self) { level in
                        choice(level.capitalized, selected: conversation.effortName?.lowercased() == level) {
                            Task { await conversation.setEffort(level) }
                        }
                    }
                }
            } else if let effort = conversation.effortName {
                section(conversation.effortTitle) { Text(effort).foregroundStyle(.secondary) }
            }
            if let permissions = conversation.permissions {
                section("Permissions") { Text(permissions).foregroundStyle(.secondary) }
            }
        }
        .padding(Space.l)
        .frame(width: 260, alignment: .leading)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func choice(_ title: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: selected ? "checkmark" : (symbol ?? "circle"))
                    .foregroundStyle(selected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .frame(width: Size.stepIcon)
                Text(title)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
