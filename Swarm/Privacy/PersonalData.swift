import SwiftUI
import Redact

/// Personal data in a draft, found on the device by Desert Ant's Redact model before the
/// draft goes to an agent.
enum PersonalData {
    /// What's checked. Links and IP addresses are left out: code talk is full of them.
    static let labels: Set<PersonalDataLabel> = PersonalDataLabel.defaultEnabled.subtracting([.url, .ipAddress])

    /// Finds that warrant red over yellow: what can move money or prove who someone is.
    static let sensitive: Set<PersonalDataLabel> = [.creditCard, .bankAccount, .routingNumber, .governmentID,
                                        .passport, .driversLicense, .taxID, .ssn]

    /// One model for the app. It downloads its weights (about 12 MB) on first use.
    private static let model = Redact()

    /// The draft with its personal data found, or nil when there's none or the check failed.
    static func scan(_ text: String) async -> Redaction? {
        let body = body(of: text)
        guard !body.isEmpty,
              let found = try? await model.redaction(of: body, options: Options(labels: labels)),
              !found.items.isEmpty else { return nil }
        return found
    }

    static func isSensitive(_ found: Redaction) -> Bool {
        found.items.contains { sensitive.contains($0.label) }
    }

    /// Amber for names, contacts and addresses; red for money and identity.
    static let cautionColor = PlatformColor.adaptive(light: 0xF29D0B, dark: 0xFFB43A)
    static let dangerColor = PlatformColor.adaptive(light: 0xD93025, dark: 0xFF6B60)
    static let caution = Color(platformColor: cautionColor)
    static let danger = Color(platformColor: dangerColor)

    /// The draft without trailing whitespace, which is what's scanned: a trailing line break
    /// makes the model take a lone word, like "Done", for a name.
    static func body(of text: String) -> String {
        String(text[..<(text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? text.startIndex)])
    }

    /// Where the found items sit in the text that was scanned.
    static func ranges(_ found: Redaction, in text: String) -> [NSRange] {
        let body = body(of: text)
        return found.items.map { NSRange($0.range, in: body) }
    }

    /// The draft with placeholders in, keeping its trailing whitespace.
    static func redacted(_ found: Redaction, in text: String) -> String {
        found.redactedText + text.dropFirst(body(of: text).count)
    }
}

/// Beside the mic when the draft holds personal data: amber, or red for cards, accounts and
/// IDs. Tapping it puts placeholders in the draft for what was found; tapping again puts it back.
struct PersonalDataButton: View {
    let found: Redaction
    let redacted: Bool
    var size: CGFloat = 36
    let toggle: () -> Void

    var body: some View {
        let tint = PersonalData.isSensitive(found) ? PersonalData.danger : PersonalData.caution
        Button(action: toggle) {
            Image(systemName: redacted ? "checkmark.shield.fill" : "exclamationmark.shield")
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(redacted ? Color.white : tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(redacted ? AnyShapeStyle(tint) : AnyShapeStyle(ChatStyle.controlFill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(redacted ? "Personal data replaced. Click to put it back." : "Personal data: \(kinds). Click to replace it with placeholders.")
        .accessibilityLabel(redacted ? "Personal data replaced" : "Personal data found")
        .accessibilityValue(kinds)
        .accessibilityHint(redacted ? "Puts the original text back" : "Replaces it with placeholders")
        .contextMenu {
            Section(redacted ? "Replaced" : "Found") {
                ForEach(found.items) { item in
                    Text(redacted ? "\(item.placeholder) · \(item.original)" : "\(item.original) · \(item.label.displayName)")
                }
            }
            Button(redacted ? "Put Back" : "Replace with Placeholders",
                   systemImage: redacted ? "arrow.uturn.backward" : "checkmark.shield", action: toggle)
        }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private var kinds: String {
        var seen: [String] = []
        for item in found.items where !seen.contains(item.label.displayName) { seen.append(item.label.displayName) }
        return seen.joined(separator: ", ")
    }
}

/// Check for Personal Data in the View menu.
struct PersonalDataCommands: Commands {
    @AppStorage(DefaultsKey.checkPersonalData) private var on = true

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Toggle("Check for Personal Data", isOn: $on)
            Divider()
        }
    }
}
