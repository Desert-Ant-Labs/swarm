import Foundation

/// Messages sent from the app that the transcript doesn't show yet, and how the messages that
/// arrive in it settle them. An agent records a message typed while it works only when it
/// takes it up, so a message can stay pending for minutes.
struct PendingMessages {
    private enum Timing {
        static let expiry: TimeInterval = 30 * 60
        static let stuckAfter: TimeInterval = 15
    }

    private(set) var all: [PendingMessage] = []
    /// Messages that arrived in place of a pending one: they take its place as it goes, without
    /// an entrance of their own.
    private(set) var tookPlace: Set<String> = []
    /// The agent's own wrapping of a sent message, undone before matching.
    private let textForMatching: @Sendable (String) -> String

    init(textForMatching: @escaping @Sendable (String) -> String = { $0 }) {
        self.textForMatching = textForMatching
    }

    var isEmpty: Bool { all.isEmpty }

    func contains(_ id: PendingMessage.ID) -> Bool { all.contains { $0.id == id } }

    mutating func add(_ message: PendingMessage) { all.append(message) }

    mutating func remove(_ id: PendingMessage.ID) { all.removeAll { $0.id == id } }

    mutating func removeAll() { all.removeAll() }

    /// Marks `id` as sending now and moves it ahead of any remaining queued messages, keeping the
    /// remaining queued messages in their original order.
    mutating func promote(_ id: PendingMessage.ID) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        var item = all.remove(at: index)
        item.queued = false
        let target = all.firstIndex(where: \.queued) ?? all.endIndex
        all.insert(item, at: target)
    }

    /// Forgets everything, for a transcript that started over.
    mutating func reset(keepingMessages: Bool) {
        tookPlace = []
        if !keepingMessages { all = [] }
    }

    /// One sent a while ago that the agent hasn't taken up although it idles: a terminal menu
    /// may have taken the keys.
    func hasStuck(now: Date) -> Bool {
        all.contains { now.timeIntervalSince($0.sentAt) > Timing.stuckAfter }
    }

    /// Whether any arrival in `arrivals` matches a currently pending message, so the UI can swap
    /// the pending bubble for its transcript row without animating both in the stack at once.
    func wouldSettle(_ arrivals: [TranscriptArrival]) -> Bool {
        guard !all.isEmpty else { return false }
        return arrivals.contains { arrival in
            switch arrival {
            case .message(_, let text, let images):
                guard !text.isEmpty || images > 0 else { return false }
                let arrived = normalized(text)
                return all.contains { Self.matches(sent: normalized($0.text), arrived: arrived, images: images) }
            case .answer(let text):
                guard !text.isEmpty else { return false }
                let arrived = normalized(text)
                return all.contains { Self.matches(sent: normalized($0.text), arrived: arrived, images: 0) }
            case .imageSource(let path):
                guard !path.isEmpty else { return false }
                return all.contains { $0.text.contains(path) }
            }
        }
    }

    /// Settles what an arrival shows came through.
    mutating func settle(with arrival: TranscriptArrival, now: Date = .now) {
        guard !all.isEmpty else { return }
        switch arrival {
        case .message(let id, let text, let images):
            guard !text.isEmpty || images > 0 else { return }
            let arrived = normalized(text)
            if all.contains(where: { Self.matches(sent: normalized($0.text), arrived: arrived, images: images) }) {
                tookPlace.insert(id)
            }
            settle(arrived, images: images, now: now)
        case .answer(let text):
            guard !text.isEmpty else { return }
            settle(normalized(text), images: 0, now: now)
        case .imageSource(let path):
            guard !path.isEmpty else { return }
            all.removeAll { $0.text.contains(path) }
        }
    }

    /// Drops pending copies of a message that arrived, and ones too old to still come. Matches
    /// either way round, since an agent may fold several queued messages into one.
    private mutating func settle(_ arrived: String, images: Int, now: Date) {
        let normalized = self.normalized
        all.removeAll { p in
            Self.matches(sent: normalized(p.text), arrived: arrived, images: images)
                || now.timeIntervalSince(p.sentAt) > Timing.expiry
        }
    }

    /// Whether a message that arrived as `arrived` with `images` is the one sent as `sent`, both
    /// normalized. A message of only images matches one that arrives with images and no text,
    /// since an agent may turn the uploaded paths into inline images and drop the paths.
    static func matches(sent: String, arrived: String, images: Int) -> Bool {
        if sent.isEmpty || arrived.isEmpty { return sent.isEmpty && arrived.isEmpty && images > 0 }
        return arrived.contains(sent) || sent.contains(arrived)
    }

    /// The paths of images the app uploaded with a message, which arrive as images instead.
    private static let uploadedImage = NSRegularExpression.fixed(#"\S*/\.cache/swarm/image-\S+"#)

    /// Text for matching sent against arrived, ignoring case, spacing, the agent's wrapping and
    /// uploaded image paths.
    func normalized(_ s: String) -> String {
        Self.uploadedImage.replacing(in: textForMatching(s), with: " ")
            .lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Something in newly read lines that may settle a pending message.
enum TranscriptArrival: Equatable, Sendable {
    /// A user message, with how many images came with it.
    case message(id: String, text: String, images: Int)
    /// The result of a question the agent asked, when the agent records a message typed while
    /// it asked as the answer.
    case answer(String)
    /// The file a pasted image came from. An image sent alone arrives with no text to match,
    /// so its path is what settles the pending copy.
    case imageSource(String)
}
