import Foundation

#if DEBUG
/// Checks Chat Settings against a live chat: makes each change as the sheet does, waits for the
/// chat's report, and logs whether the report showed it made, how long that took, and whether
/// the shown value ever fell back before it did (SWARM_CHAT_ROUNDTRIP, SWARM_ANSWER).
@MainActor enum ChatSettingsRoundTrip {
    static func run(_ conversation: Conversation, folder: String) async {
        if folder.hasSuffix("-watch") { return await watch(conversation, folder: folder) }
        let log = Log(folder: folder)
        for _ in 0..<240 where !conversation.reportedSettings.isComplete {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let start = conversation.reportedSettings
        log.write("start \(describe(start))")
        guard start.isComplete else { log.write("EXIT the chat reported no settings"); return }
        var failures = 0
        let trace = folder.hasSuffix("-trace")

        func step(_ change: ChatSettingChange, made expected: Bool = true) async {
            let before = conversation.reportedSettings
            let began = Date.now
            await conversation.change(change)
            var shown = conversation.chatSettings
            var target = shown
            change.apply(to: &target)
            let showsAtOnce = target == shown || change.isRule
            var fellBack = false
            var traced = 0
            while conversation.hasPendingSettings, Date.now.timeIntervalSince(began) < 45 {
                try? await Task.sleep(for: .milliseconds(50))
                let waited = Int(Date.now.timeIntervalSince(began))
                if trace, waited >= 2, waited > traced {
                    traced = waited
                    log.write("  \(waited)s working=\(conversation.working) reported \(describe(conversation.reportedSettings))")
                }
                shown = conversation.chatSettings
                var again = shown
                change.apply(to: &again)
                if !change.isRule, again != shown, conversation.hasPendingSettings { fellBack = true }
            }
            let after = conversation.reportedSettings
            let made = change.isMade(in: after, before: before)
            let ms = Int(Date.now.timeIntervalSince(began) * 1000)
            let ok = made == expected && showsAtOnce && !fellBack
            if !ok { failures += 1 }
            var notes = ["\(ms)ms"]
            if !showsAtOnce { notes.append("not shown at once") }
            if fellBack { notes.append("fell back while waiting") }
            if made != expected { notes.append(expected ? "never reported" : "reported, though the chat should refuse it") }
            log.write("\(ok ? "ok  " : "FAIL") \(label(change)) \(notes.joined(separator: ", ")) → \(describe(after))")
            try? await Task.sleep(for: .milliseconds(300))
        }

        if trace {
            for change: ChatSettingChange in [.context("64k"), .mode(.plan), .context("64k"), .mode(.ask), .context("auto"),
                                              .mode(.plan), .context("64k"), .mode(.ask), .context("auto")] { await step(change) }
            log.write("EXIT \(failures) failed")
            return
        }
        for web: ChatSettings.Web in [.off, .ask, .always, .ask, .off, .always, .off] { await step(.web(web)) }
        for scope: ChatSettings.AutoEdit in [.chat, .project, .chat, .off] { await step(.autoEdit(scope)) }
        for on in [false, true] { await step(.thinking(on)) }
        let rulesBefore = conversation.reportedSettings.allowRules ?? []
        await step(.allow("docs/*.md"))
        if let added = (conversation.reportedSettings.allowRules ?? []).first(where: { !rulesBefore.contains($0) }) {
            await step(.disallow(added))
        } else {
            failures += 1
            log.write("FAIL the new rule isn't in the report, so it can't be removed")
        }
        await step(.allow("src/**"))
        await step(.allow("web:docs.swift.org"))
        await step(.allow("git:commit"), made: false)
        await step(.clearAllowList)
        await step(.tools(!(start.tools ?? false)))
        await step(.tools(start.tools ?? false))
        await step(.replyLimit(4096))
        await step(.replyLimit(nil))
        await step(.temperature(0.1 * 3))
        await step(.temperature(0.2))
        await step(.temperature(start.temperature ?? 0.6))
        await step(.context("64k"))
        await step(.context(start.contextMode ?? "auto"))
        // Harness steps 2 to 5: modes, protected paths, command rules and skills.
        if start.mode != nil {
            for mode: ChatSettings.Mode in [.plan, .ask, .autoEdit, .ask, .plan, .autoEdit, .plan, .ask] { await step(.mode(mode)) }
        } else {
            log.write("skip modes: the chat reports no mode")
        }
        if start.protectedPaths != nil {
            await step(.protect("pricing.md"))
            await step(.protect("chapters/final/**"))
            await step(.unprotect("pricing.md"))
            await step(.clearProtected)
        } else {
            log.write("skip protected paths: the chat reports none")
        }
        await step(.allow("run:swift test"))
        await step(.clearAllowList)
        for _ in 0..<40 where !conversation.slashCommands.contains(where: { $0.tag != nil }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
        let skills = conversation.slashCommands.filter { $0.tag != nil }
        if skills.isEmpty { failures += 1 }
        log.write("\(skills.isEmpty ? "FAIL no skills in the slash menu" : "ok   skills")"
            + " \(skills.map { "/\($0.name) [\($0.tag ?? "")]" }.joined(separator: " "))")
        if let web = start.webAccess, web != .off { await step(.web(web)) }
        log.write("EXIT \(failures) failed, ended at \(describe(conversation.reportedSettings))")
    }

    /// Logs the settings as they arrive for 40s after the chat opens, and what the session held before.
    static func watch(_ conversation: Conversation, folder: String) async {
        let log = Log(folder: folder)
        log.write("saved \(conversation.session.screen.settings.map(describe) ?? "-")")
        let began = Date.now
        var last = ""
        while Date.now.timeIntervalSince(began) < 40 {
            let now = describe(conversation.reportedSettings)
            if now != last { log.write("\(Int(Date.now.timeIntervalSince(began) * 1000))ms \(now)"); last = now }
            try? await Task.sleep(for: .milliseconds(100))
        }
        log.write("EXIT")
    }

    /// Waits for an approval, draws the window, and answers with `spec`'s key ("p" or "p,90" to
    /// wait 90s), as the card's button does.
    static func answer(_ conversation: Conversation, with spec: String) async {
        let parts = spec.split(separator: ",")
        let key = String(parts.first ?? "y")
        let wait = parts.count > 1 ? Double(parts[1]) ?? 180 : 180
        let folder = DebugFlag.chatRoundTrip.value ?? "answer"
        let log = Log(folder: folder, file: "answer.txt")
        let began = Date.now
        while conversation.prompt == nil, Date.now.timeIntervalSince(began) < wait {
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let prompt = conversation.prompt else { log.write("EXIT no approval in \(Int(wait))s"); return }
        log.write("prompt scoped=\(prompt.isScopedApproval) \(prompt.question.debugDescription)")
        for option in prompt.options { log.write("  \(option.key): \(option.label)") }
        try? await Task.sleep(for: .seconds(2))
        #if os(macOS)
        DebugLaunch.snapshot(to: folder, name: "approval")
        #endif
        guard let option = prompt.options.first(where: { $0.key == key }) else { log.write("EXIT no \(key) choice"); return }
        let rules = conversation.reportedSettings.allowRules ?? []
        await conversation.choose(option)
        try? await Task.sleep(for: .seconds(4))
        log.write("answered \(key); prompt now \(conversation.prompt == nil ? "gone" : "still shown"); "
            + "rules \(rules) → \(conversation.reportedSettings.allowRules ?? [])")
        log.write("EXIT")
    }

    private static func label(_ change: ChatSettingChange) -> String {
        switch change {
        case .web(let w): "web \(w.rawValue)"
        case .autoEdit(let a): "auto-edit \(a.rawValue)"
        case .mode(let m): "mode \(m.rawValue)"
        case .allow(let r): "allow \(r)"
        case .disallow(let r): "remove \(r)"
        case .clearAllowList: "clear rules"
        case .protect(let p): "protect \(p)"
        case .unprotect(let p): "unprotect \(p)"
        case .clearProtected: "clear protected"
        case .context(let m): "context \(m)"
        case .compact: "compact"
        case .tools(let on): "tools \(on ? "on" : "off")"
        case .thinking(let on): "thinking \(on ? "on" : "off")"
        case .replyLimit(let n): "reply limit \(n.map(String.init) ?? "auto")"
        case .temperature(let t): "temperature \(t)"
        }
    }

    private static func describe(_ s: ChatSettings) -> String {
        func v<T>(_ x: T?) -> String { x.map { "\($0)" } ?? "-" }
        return "web=\(v(s.webAccess?.rawValue)) autoEdit=\(v(s.autoEdit?.rawValue)) rules=\(s.allowRules.map { "\($0)" } ?? "-") "
            + "context=\(v(s.contextMode)) tools=\(v(s.tools)) limit=\(v(s.replyLimit)) temp=\(v(s.temperature)) writable=\(v(s.writable)) "
            + "mode=\(v(s.mode?.rawValue)) protected=\(s.protectedPaths.map { "\($0)" } ?? "-") kind=\(v(s.workspaceKind))"
    }

    private final class Log {
        let url: URL
        var text = ""
        init(folder: String, file: String = "roundtrip.txt") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(folder)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            url = dir.appendingPathComponent(file)
        }
        func write(_ line: String) {
            text += line + "\n"
            NSLog("SWARMDEBUG %@", line)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private extension ChatSettingChange {
    var isRule: Bool {
        switch self {
        case .allow, .disallow, .clearAllowList: true
        default: false
        }
    }
}
#endif
