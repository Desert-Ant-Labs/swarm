import SwiftUI

/// Your own skills in Chat Settings: each opens in the editor, and a new one starts from a template.
struct SkillsSection: View {
    let conversation: Conversation
    /// Opens a skill's file beside the chat.
    let open: (String) -> Void
    @State private var skills: [ChatSkill] = []
    @State private var naming = false
    @State private var typed = ""
    @State private var failed = false

    var body: some View {
        Section {
            ForEach(skills) { skill in
                Button { open(skill.path) } label: {
                    LabeledContent {
                        Text(skill.inProject ? "This project" : "All projects")
                    } label: {
                        Text(verbatim: "/" + skill.name)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button("New Skill…", systemImage: "plus") {
                typed = ""
                naming = true
            }
        } header: {
            Text("Skills")
        } footer: {
            Text(failed ? "Couldn't make the skill on \(conversation.host.name)." : "A skill is a Markdown file with instructions. Type / and its name to use it.")
        }
        .task { skills = await conversation.skills() ?? [] }
        .alert("New Skill", isPresented: $naming) {
            TextField("release-bullets", text: $typed)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            Button("For This Project") { make(inProject: true) }.disabled(DesertAntSkills.name(typed) == nil)
            Button("For All Projects") { make(inProject: false) }.disabled(DesertAntSkills.name(typed) == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its name is its command: letters, digits and dashes, starting with a letter.")
        }
    }

    private func make(inProject: Bool) {
        guard let name = DesertAntSkills.name(typed) else { return }
        Task {
            guard let path = try? await conversation.makeSkill(name, inProject: inProject) else { failed = true; return }
            failed = false
            open(path)
        }
    }
}
