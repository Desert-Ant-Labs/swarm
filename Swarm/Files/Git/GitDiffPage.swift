import SwiftUI

/// Which two versions of a file to compare.
enum GitDiffSource: Hashable {
    /// The working copy against the last commit.
    case working(root: String, file: GitFileChange)
    /// A commit against its parent.
    case commit(root: String, hash: String, file: GitFileChange)
    /// The working copy against the commit its branch forked from.
    case branch(root: String, fork: String, file: GitFileChange)

    var file: GitFileChange {
        switch self {
        case .working(_, let f), .commit(_, _, let f), .branch(_, _, let f): f
        }
    }
}

/// One file's changes, as git computes them: line numbers, hunks named by function,
/// the changed words picked out, in one column or old beside new.
struct GitDiffPage: View {
    let host: Host
    let source: GitDiffSource
    @State private var patch: GitPatch?
    @State private var wholeFile = false
    @AppStorage(DefaultsKey.gitSplit) private var split = false
    @AppStorage(DefaultsKey.gitWrap) private var wrap = PatchLayout.wrapsByDefault
    @State private var width: CGFloat = 0

    private var file: GitFileChange { source.file }

    var body: some View {
        Group {
            if let patch {
                if let f = patch.files.first {
                    if f.isBinary {
                        EmptyState("Binary file", symbol: "doc", message: kindLabel)
                    } else if f.hunks.isEmpty {
                        EmptyState(f.oldPath != nil ? "Moved, no changes" : "No text changes", symbol: "equal")
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: Space.m) {
                                HStack {
                                    if let old = f.oldPath { Text("Moved from \(old)").font(.caption).foregroundStyle(.secondary) }
                                    Spacer()
                                    PatchStats(file: f)
                                }
                                PatchView(file: f, layout: layout)
                            }
                            .padding(Space.l)
                        }
                    }
                } else {
                    EmptyState("No changes", symbol: "equal")
                }
            } else {
                Loading()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.canvas.ignoresSafeArea())
        .navigationTitle(file.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
        }
        #else
        .navigationSubtitle(file.folder.isEmpty ? kindLabel : PathText.homeAbbreviated(file.folder))
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PatchOptionsMenu(split: $split, wrap: $wrap, wholeFile: $wholeFile, canSplit: canSplit)
            }
        }
        .task(id: "\(source.hashValue)-\(wholeFile)") {
            patch = await GitStatus.patch(source, context: wholeFile ? nil : 3, on: host)
        }
    }

    private var canSplit: Bool { width >= PatchLayout.splitWidth }
    private var layout: PatchLayout { PatchLayout(split: split && canSplit, wrap: wrap) }

    private var header: some View {
        VStack(spacing: 0) {
            Text(file.name).font(.headline).lineLimit(1)
            HStack(spacing: Space.xs) {
                if !file.folder.isEmpty { PathText(file.folder) }
                GitBadge(change: file.change)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var kindLabel: String {
        switch file.change.kind {
        case .new: "Added"
        case .modified: "Changed"
        case .deleted: "Removed"
        }
    }
}

/// How diffs show: side by side when there's room, wrapped, and with the whole file around the changes.
struct PatchOptionsMenu: View {
    @Binding var split: Bool
    @Binding var wrap: Bool
    @Binding var wholeFile: Bool
    var canSplit: Bool
    var showsWholeFile = true

    var body: some View {
        Menu {
            Picker("Layout", selection: $split) {
                Label("Unified", systemImage: "rectangle").tag(false)
                Label("Side by Side", systemImage: "rectangle.split.2x1").tag(true)
            }
            .pickerStyle(.inline)
            .disabled(!canSplit)
            Toggle("Wrap Lines", systemImage: "text.word.spacing", isOn: $wrap)
                .disabled(split && canSplit)
            if showsWholeFile {
                Toggle("Whole File", systemImage: "doc.text", isOn: $wholeFile)
            }
        } label: {
            Label("Diff Options", systemImage: "slider.horizontal.3")
        }
        .menuIndicator(.hidden)
        .help("Diff options")
    }
}

extension PatchLayout {
    /// Below this, old beside new is too cramped to read.
    static let splitWidth: CGFloat = 760
    #if os(iOS)
    static let wrapsByDefault = true
    #else
    static let wrapsByDefault = false
    #endif
}

/// A change in brief: lines added and removed, or that the file is new or removed.
struct GitBadge: View {
    let change: GitChange

    var body: some View {
        HStack(spacing: Space.xs) {
            let added = change.added ?? 0, removed = change.removed ?? 0
            if added == 0 && removed == 0 {
                switch change.kind {
                case .new: Text("New").foregroundStyle(CodeHighlighter.string)
                case .deleted: Text("Removed").foregroundStyle(CodeHighlighter.number)
                case .modified: EmptyView()
                }
            } else {
                if added > 0 { Text("+\(added)").foregroundStyle(CodeHighlighter.string) }
                if removed > 0 { Text("−\(removed)").foregroundStyle(CodeHighlighter.number) }
            }
        }
        .font(.caption.monospacedDigit())
    }
}

/// A folder's changes in brief: lines added and removed, else how many files are new
/// or removed, else a dot.
struct GitFolderBadge: View {
    let summary: GitFolderSummary

    var body: some View {
        HStack(spacing: Space.xs) {
            if summary.added > 0 || summary.removed > 0 {
                if summary.added > 0 { Text("+\(summary.added)").foregroundStyle(CodeHighlighter.string) }
                if summary.removed > 0 { Text("−\(summary.removed)").foregroundStyle(CodeHighlighter.number) }
            } else if summary.newFiles > 0 {
                Text("\(summary.newFiles) new").foregroundStyle(CodeHighlighter.string)
            } else if summary.deletedFiles > 0 {
                Text("\(summary.deletedFiles) removed").foregroundStyle(CodeHighlighter.number)
            } else {
                Circle().fill(Theme.attention).frame(width: 6, height: 6)
            }
        }
        .font(.caption.monospacedDigit())
        .accessibilityLabel("Has changes")
    }
}

extension GitChange {
    /// The color a file's name takes in a list.
    var color: Color {
        switch kind {
        case .new: CodeHighlighter.string
        case .modified: Theme.attention
        case .deleted: .secondary
        }
    }
}

/// A sheet for git pages on iOS: its own navigation and Done. The Mac opens a window instead.
struct GitSheet<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .leadingSheet()
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 820, minHeight: 480, idealHeight: 680)
        #endif
    }
}
