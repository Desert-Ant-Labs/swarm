import SwiftUI

/// The composer's mic button: on-device Voz dictation appended to `text` as you speak,
/// with revised words changing in place.
struct DictationButton: View {
    @Binding var text: String
    var size: CGFloat = 36

    @State private var voice = VoiceInput()
    @State private var showsProblem = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(action: tap) {
            ZStack {
                if voice.isListening || voice.phase == .finishing {
                    Circle()
                        .fill(Theme.accent.opacity(0.22))
                        .scaleEffect(1 + 0.35 * voice.level)
                        .animation(Motion.quick, value: voice.level)
                    Circle().fill(Theme.accent)
                }
                glyph
                if case .downloading(let fraction) = voice.phase {
                    Circle()
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                        .padding(1.5)
                    Circle()
                        .trim(from: 0, to: max(0.02, fraction))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                        .animation(Motion.gentle, value: fraction)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .disabled(voice.phase == .finishing)
        .animation(Motion.quick, value: voice.phase)
        .sensoryFeedback(trigger: voice.isListening) { _, listening in
            listening ? .start : .stop
        }
        .accessibilityLabel(accessibilityLabel)
        .popover(isPresented: $showsProblem) { problemView }
        .onChange(of: voice.problem) { _, problem in
            showsProblem = problem != nil
        }
        .onChange(of: showsProblem) { _, shown in
            if !shown { voice.problem = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { voice.stop() }
        }
        .onDisappear { voice.stop() }
    }

    @ViewBuilder
    private var glyph: some View {
        switch voice.phase {
        case .idle:
            Image(systemName: "mic")
                .font(.system(size: size * 0.45, weight: .medium))
        case .downloading:
            Image(systemName: "arrow.down")
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.secondary)
        case .preparing:
            ProgressView().controlSize(.small)
        case .listening, .finishing:
            Image(systemName: "stop.fill")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .opacity(voice.phase == .finishing ? 0.5 : 1)
        }
    }

    private var problemView: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(problemMessage)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if voice.problem == .microphoneDenied {
                Button("Open Settings") {
                    if let url = Platform.microphoneSettingsURL { openURL(url) }
                    showsProblem = false
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(Space.l)
        .frame(maxWidth: 280, alignment: .leading)
        .presentationCompactAdaptation(.popover)
    }

    private var problemMessage: String {
        switch voice.problem {
        case .microphoneDenied: "Dictation needs the microphone. You can allow it in Settings."
        case .noMicrophone: "No microphone is available."
        case .offline: "Voz downloads once, then works offline. Connect to the internet and try again."
        case .failed, nil: "Dictation could not start. Try again."
        }
    }

    private var accessibilityLabel: String {
        switch voice.phase {
        case .idle: "Dictate"
        case .downloading(let fraction): "Downloading Voz, \(Int(fraction * 100)) percent"
        case .preparing: "Getting Voz ready"
        case .listening: "Stop dictation"
        case .finishing: "Finishing dictation"
        }
    }

    /// Starts or stops dictation; text edited mid-dictation is kept and only later words are added.
    private func tap() {
        let binding = $text
        var base = text
        var written = text
        var skip = 0
        var heard: [Substring] = []
        voice.toggle { transcript in
            let words = transcript.split(separator: " ")
            if binding.wrappedValue != written {
                base = binding.wrappedValue
                skip = heard.count
            }
            heard = words
            let next = Self.join(base, words.dropFirst(skip).joined(separator: " "))
            guard next != binding.wrappedValue else { return }
            binding.wrappedValue = next
            written = next
        }
    }

    private static func join(_ base: String, _ spoken: String) -> String {
        guard !spoken.isEmpty else { return base }
        guard let last = base.last, !last.isWhitespace else { return base + spoken }
        return base + " " + spoken
    }
}
