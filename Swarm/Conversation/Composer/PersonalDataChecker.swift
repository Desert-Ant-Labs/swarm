import SwiftUI
import Redact

/// Watches the draft for personal data: scans it once typing pauses, marks what it found as
/// the draft changes, swaps it for placeholders and back, and holds back a send for a red find.
@MainActor
@Observable
final class PersonalDataChecker {
    /// Personal data in the draft, from the last scan.
    private(set) var found: Redaction?
    /// The text the last scan read.
    private var scannedText = ""
    /// The scanned text without its trailing space, kept so a keystroke trims only the draft.
    private var scannedBody = ""
    /// The draft before its personal data was replaced, to put back while it's unchanged.
    private var replaced: (original: String, redacted: String, found: Redaction)?
    /// The draft a send was held back for, for a red find, so sending it again goes through.
    private var heldBack: String?
    private var checkingSend = false

    enum Verdict { case send, hold }

    func isReplaced(_ draft: String) -> Bool { replaced.map { $0.redacted == draft } ?? false }

    /// What the button shows: the finds, and whether they're replaced in the draft.
    func shown(for draft: String) -> (found: Redaction, redacted: Bool)? {
        let redacted = isReplaced(draft)
        guard let found = redacted ? replaced?.found : found else { return nil }
        return (found, redacted)
    }

    /// The found items, marked in the field and moved along as the draft changes until the next scan.
    func marks(in draft: String) -> [NSRange] {
        guard !isReplaced(draft), let found else { return [] }
        return PersonalData.ranges(found, scanned: scannedText, in: draft).map(\.range)
    }

    var markColor: PlatformColor {
        found.map(PersonalData.isSensitive) == true ? PersonalData.dangerColor : PersonalData.cautionColor
    }

    /// Scans the draft after a short pause, so the model runs once per pause, not once per key.
    func follow(_ draft: String, enabled: Bool) async {
        if let replaced, replaced.redacted != draft { self.replaced = nil }
        guard enabled, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { found = nil; return }
        guard !isReplaced(draft), PersonalData.body(of: draft) != scannedBody else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let result = await PersonalData.scan(draft)
        guard !Task.isCancelled else { return }
        take(result, for: draft)
    }

    /// Placeholders into the draft for what was found, or the original back; nil when nothing changes.
    func toggle(_ draft: String) -> String? {
        if let replaced, isReplaced(draft) {
            self.replaced = nil
            return replaced.original
        }
        guard let found else { return nil }
        let redacted = PersonalData.redacted(found, scanned: scannedText, in: draft)
        guard redacted != draft else { return nil }
        replaced = (draft, redacted, found)
        return redacted
    }

    /// Whether the draft goes without another look: just checked, replaced, or sent once already as written.
    func cleared(_ draft: String) -> Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isReplaced(draft) || heldBack == draft
    }

    /// Checks the draft once more before it goes, unless the last scan read it: a card number,
    /// account or ID not yet replaced holds the send back once. Nil when the draft changed meanwhile
    /// or a check already runs.
    func check(_ text: String, current: () -> String) async -> Verdict? {
        guard !checkingSend else { return nil }
        checkingSend = true
        defer { checkingSend = false }
        if PersonalData.body(of: text) != scannedBody {
            guard let result = await PersonalData.scan(text, within: .seconds(1)) else {
                return current() == text ? .send : nil
            }
            guard current() == text else { return nil }
            take(result, for: text)
        }
        if let found, PersonalData.ranges(found, scanned: scannedText, in: text)
            .contains(where: { PersonalData.sensitive.contains($0.item.label) }) {
            heldBack = text
            return .hold
        }
        return .send
    }

    /// Forgets the sent draft's finds.
    func reset() {
        replaced = nil
        found = nil
        heldBack = nil
    }

    private func take(_ result: Redaction?, for text: String) {
        found = result
        scannedText = text
        scannedBody = PersonalData.body(of: text)
    }
}
