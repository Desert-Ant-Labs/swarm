import Foundation

/// Something to start a new chat with, for an agent with skills: a skill's command, ready for
/// its file. A skill tells the model what to do step by step, which a small one needs most.
struct ChatStarter: Identifiable, Equatable, Sendable {
    let skill: String
    let title: String
    let detail: String
    let symbol: String
    var id: String { skill }

    private static let all = [
        ChatStarter(skill: "summarize", title: "Summarize a file", detail: "Key points, decisions and open questions", symbol: "text.append"),
        ChatStarter(skill: "proofread", title: "Proofread a draft", detail: "Fixes mistakes, keeps your voice", symbol: "text.badge.checkmark"),
        ChatStarter(skill: "tighten", title: "Tighten a draft", detail: "Shorter and clearer, with nothing lost", symbol: "arrow.down.right.and.arrow.up.left"),
        ChatStarter(skill: "outline", title: "Outline an idea", detail: "Headings to write from", symbol: "list.bullet.indent"),
        ChatStarter(skill: "explain", title: "Explain a file", detail: "How it works, in plain English", symbol: "questionmark.text.page"),
        ChatStarter(skill: "review", title: "Review recent changes", detail: "Looks for bugs and unclear code", symbol: "checklist"),
    ]

    /// The starters for a chat, by what its folder holds and the skills its CLI has.
    static func starters(skills: Set<String>, settings: ChatSettings) -> [ChatStarter] {
        let names = switch settings.workspaceKind {
        case _ where settings.hasFolder == false: ["outline"]
        case "writing": ["summarize", "proofread", "tighten", "outline"]
        case "code": ["explain", "review", "summarize"]
        default: ["summarize", "explain", "proofread", "outline"]
        }
        return names.compactMap { name in all.first { $0.skill == name && skills.contains(name) } }
    }

    /// The draft it leaves in the composer. Ending in `@`, it lists the folder's files to pick from.
    var draft: String {
        switch skill {
        case "outline", "review": "/\(skill) "
        default: "/\(skill) @"
        }
    }
}
