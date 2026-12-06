import SwiftUI
import Testing
import MarkdownUI
@testable import Swarm

/// Draws a sample reply with the chat theme to /tmp/swarm-markdown-<width>.png, to look at the
/// typography. Off unless the run sets TEST_RUNNER_SWARM_RENDER=1.
@MainActor
struct MarkdownRenderTests {
    static let sample = """
    The scan reads each pane once a second, so a busy host costs one SSH round trip per tick. Three things changed:

    1. **Batching.** Panes on one server share a single `tmux` call.
    2. **Caching.** A pane that didn't change since the last tick isn't parsed again.
       - Hashes are kept per pane.
       - A resize clears them.
    3. **Backoff.** An idle host is read every 5 seconds.

    ## What it costs

    | Host | Before | After |
    |------|-------:|------:|
    | studio | 42 ms | 9 ms |
    | laptop | 51 ms | 11 ms |
    | server | 120 ms | 30 ms |

    The numbers are the median of 50 ticks. Run it yourself:

    ```sh
    scripts/bench.sh --host studio --ticks 50
    ```

    > A host behind a slow link still waits on its first read; the cache only helps from the second.

    ### Next

    - Read the screen only for panes on show.
    - Move the hash into the host tool.

    That's all for now.
    """

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWARM_RENDER"] == "1"))
    func renderSample() throws {
        for width in [390.0, 700.0] {
            let view = Markdown(Self.sample)
                .markdownTheme(.chat)
                .markdownCodeSyntaxHighlighter(.swarm)
                .frame(width: width - 40, alignment: .leading)
                .padding(20)
                .background(Theme.canvas)
                .environment(\.colorScheme, .light)
            // Through a window, since ImageRenderer leaves scroll views (tables, code) blank.
            let host = UIHostingController(rootView: view)
            host.safeAreaRegions = []
            let size = host.sizeThatFits(in: CGSize(width: width, height: 10_000))
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try #require(image.pngData()).write(to: URL(fileURLWithPath: "/tmp/swarm-markdown-\(Int(width)).png"))
            window.isHidden = true
        }
    }
}
