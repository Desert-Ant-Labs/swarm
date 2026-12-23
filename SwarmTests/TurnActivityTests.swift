import Foundation
import Testing
@testable import Swarm

struct StepWordsTests {
    @Test func aRunningStepSaysWhatItDoes() {
        #expect(StepWords.ongoing("Run the kernel eval suite") == "Running the kernel eval suite")
        #expect(StepWords.ongoing("Read main.swift") == "Reading main.swift")
        #expect(StepWords.ongoing("Write notes.md") == "Writing notes.md")
        #expect(StepWords.ongoing("Use /swarm") == "Using /swarm")
        #expect(StepWords.ongoing("Search for TODO") == "Searching for TODO")
        #expect(StepWords.ongoing("Stop the server") == "Stopping the server")
        #expect(StepWords.ongoing("Check CI") == "Checking CI")
    }

    @Test func aFinishedStepSaysWhatItDid() {
        #expect(StepWords.done("Run the kernel eval suite") == "Ran the kernel eval suite")
        #expect(StepWords.done("Read main.swift") == "Read main.swift")
        #expect(StepWords.done("Check CI") == "Checked CI")
        #expect(StepWords.done("Stop the server") == "Stopped the server")
        #expect(StepWords.done("Copy the build") == "Copied the build")
        #expect(StepWords.done("Create a branch") == "Created a branch")
        #expect(StepWords.done("Find large files") == "Found large files")
        #expect(StepWords.done("Re-run the build") == "Re-ran the build")
        #expect(StepWords.done("Make a brand worktree and check versions and skill lists") == "Made a brand worktree and checked versions and skill lists")
        #expect(StepWords.ongoing("Add the skill, bump the version, update lists and changelog, run checks")
                == "Adding the skill, bumping the version, updating lists and changelog, running checks")
        #expect(StepWords.ongoing("Regenerate the project") == "Regenerating the project")
    }

    @Test func aSummaryNotStartingWithAVerbStays() {
        #expect(StepWords.ongoing("ls -la") == nil)
        #expect(StepWords.ongoing("Kernel tests") == nil)
        #expect(StepWords.done("git status") == nil)
    }
}

struct ClaudeThoughtTests {
    @Test func aThoughtWithWordsIsKeptAndASignatureAloneIsNot() {
        let lines = [
            #"{"type":"assistant","uuid":"a1","isSidechain":false,"message":{"role":"assistant","content":[{"type":"thinking","thinking":"Run the suite first.","signature":"x"}]}}"#,
            #"{"type":"assistant","uuid":"a2","isSidechain":false,"message":{"role":"assistant","content":[{"type":"thinking","thinking":"","signature":"x"}]}}"#,
        ]
        let thoughts = transcriptEvents(lines, parser: ClaudeTranscripts().makeParser()).compactMap { event -> String? in
            if case .thinking(let text, _) = event { text } else { nil }
        }
        #expect(thoughts == ["Run the suite first."])
    }
}

struct TurnActivityTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func user(_ at: TimeInterval) -> ChatBlock { ChatBlock(id: "u\(at)", content: .user("What is the status of our evals?", []), date: t0 + at) }

    func call(_ summary: String, command: String = "", category: ToolCall.Category = .command,
              started: TimeInterval, finished: TimeInterval? = nil) -> ToolCall {
        var call = ToolCall(id: "c\(started)", name: "Bash", category: category, summary: summary, detail: command)
        call.startedAt = t0 + started
        if let finished {
            call.finishedAt = t0 + finished
            call.result = "ok"
        }
        return call
    }

    func thought(_ text: String, at: TimeInterval) -> ToolCall {
        var call = ToolCall(id: "t\(at)", name: "thinking", category: .thinking, summary: "", detail: text, detailIsProse: true)
        call.finishedAt = t0 + at
        return call
    }

    @Test func aRunningCommandShowsItsDescriptionAndCommand() {
        let blocks = [user(0), ChatBlock(id: "s", content: .tools([
            call("Read README.md", category: .read, started: 1, finished: 2),
            call("Run the kernel eval suite", command: "uv run evals --suite kernels\necho done", started: 5),
        ]), date: t0 + 1)]
        let activity = TurnActivity.make(blocks: blocks, status: "Hatching… 1m 3s · ↓ 2.7k tokens")
        #expect(activity.phase == .step(.command))
        #expect(activity.title == "Running the kernel eval suite")
        #expect(activity.detail == .command("uv run evals --suite kernels"))
        #expect(activity.since == t0 + 5)
        #expect(activity.turnStart == t0)
        #expect(activity.steps == 2)
        #expect(activity.tokens == "2.7k tokens")
    }

    @Test func aCommandNamedByItsOwnLineIsJustACommand() {
        let blocks = [user(0), ChatBlock(id: "s", content: .tools([call("ls -la results/", command: "ls -la results/", started: 1)]), date: t0 + 1)]
        let activity = TurnActivity.make(blocks: blocks, status: nil)
        #expect(activity.title == "Running a command")
        #expect(activity.detail == .command("ls -la results/"))
    }

    /// A stop belongs to one turn: more steps keep it, the next message ends it.
    @Test func aTurnIsKnownByTheMessageItAnswers() {
        let first = user(0), step = ChatBlock(id: "s", content: .tools([thought("Reading.", at: 9)]), date: t0 + 9)
        #expect(TurnActivity.turn(in: [first]) == TurnActivity.turn(in: [first, step]))
        let next = ChatBlock(id: "next", content: first.content, date: t0 + 20)
        #expect(TurnActivity.turn(in: [first, step, next]) == "next")
        #expect(TurnActivity.turn(in: [step]) == "")
    }

    @Test func aThoughtShowsTheLastSentenceItFinished() {
        let blocks = [user(0), ChatBlock(id: "s", content: .tools([thought("The flags are missing. So run the suite first. Then I", at: 9)]), date: t0 + 9)]
        let activity = TurnActivity.make(blocks: blocks, status: nil)
        #expect(activity.phase == .thinking && activity.since == t0 + 9)
        #expect(activity.thought?.latest == "So run the suite first.")
        // Growing word by word, it stays the same until the next sentence is done.
        #expect(TurnActivity.latest(of: "Maybe it is a typo. Actually, let me") == "Maybe it is a typo.")
        #expect(TurnActivity.latest(of: "Maybe it is a typo. Actually, let me check. Hmm.") == "Actually, let me check.")
        // Nothing finished yet, and nothing at all.
        #expect(TurnActivity.latest(of: "The user wants") == "The user wants")
        #expect(TurnActivity.latest(of: " \n") == nil)
    }

    @Test func afterAStepEndsItThinksFromTheResult() {
        let blocks = [user(0), ChatBlock(id: "s", content: .tools([call("Run tests", started: 1, finished: 30)]), date: t0 + 1)]
        let activity = TurnActivity.make(blocks: blocks, status: nil)
        #expect(activity.phase == .thinking)
        #expect(activity.detail == nil)
        #expect(activity.since == t0 + 30)
        #expect(activity.steps == 1)
    }

    @Test func aReplyIsBeingWritten() {
        let blocks = [user(0), ChatBlock(id: "a", content: .assistant("All 81 pass"), date: t0 + 12)]
        let activity = TurnActivity.make(blocks: blocks, status: nil)
        #expect(activity.phase == .writing)
        #expect(activity.since == t0 + 12)
    }

    @Test func tokensComeFromEachAgentsStatusLine() {
        #expect(TurnActivity.tokens(in: "Flummoxing… 12s · ↓ 1.2k tokens · thinking with high effort") == "1.2k tokens")
        #expect(TurnActivity.tokens(in: "Thinking… (4s, 241 tokens)") == "241 tokens")
        #expect(TurnActivity.tokens(in: "Running command… 19s") == nil)
    }

    @Test func aTickingSpinnerIsNoNewsButTokensAre() {
        let a = TurnActivity.progress(in: "Hatching… 42s · ↓ 2.7k tokens")
        #expect(a == TurnActivity.progress(in: "Hatching… 43s · ↓ 2.7k tokens"))
        #expect(a == TurnActivity.progress(in: "Hatching… 1m 3s · ↓ 2.7k tokens"))
        #expect(a != TurnActivity.progress(in: "Hatching… 44s · ↓ 2.8k tokens"))
    }

    @Test func timesReadShort() {
        #expect(TurnActivity.elapsed(36) == "36s")
        #expect(TurnActivity.elapsed(72) == "1m 12s")
        #expect(TurnActivity.elapsed(3_840) == "1h 4m")
    }

    @Test func aThoughtStartsWhereTheStepBeforeItEnded() {
        var step = ToolCall(id: "c", name: "Bash", category: .command, summary: "Run", detail: "x")
        step.startedAt = t0 + 1
        step.finishedAt = t0 + 4
        step.result = "ok"
        let items = [
            ChatItem(id: "u", kind: .user("hi"), date: t0),
            ChatItem(id: "c", kind: .tool(step), date: t0 + 1),
            ChatItem(id: "t", kind: .thinking("Next, compare."), date: t0 + 12),
        ]
        let blocks = ChatBlock.group(items)
        guard case .tools(let calls) = blocks.last?.content, let thought = calls.last else { Issue.record("no steps"); return }
        #expect(thought.startedAt == t0 + 4)
        #expect(thought.finishedAt == t0 + 12)
        // Regrouping from the step's block gives the same thought.
        var regrouped = ChatBlocks()
        regrouped.regroup(items, from: 0)
        regrouped.regroup(items, from: 2)
        #expect(regrouped.all == blocks)
    }

    @Test func aStepKeepsTheThoughtThatCameWithIt() {
        let thought = thought("The buffers lack transfer flags. Check the Vulkan setup.", at: 4)
        let step = call("Check the buffer flags", command: "grep -n VK_BUFFER src/vk.c", started: 4)
        let activity = TurnActivity.make(blocks: [user(0), ChatBlock(id: "s", content: .tools([thought, step]), date: t0 + 4)], status: nil)
        #expect(activity.title == "Checking the buffer flags")
        #expect(activity.thought?.full.contains("transfer flags") == true)
    }

    @Test func betweenStepsItKeepsTheThoughtAndTakesTheStepFromTheScreen() {
        let blocks = [user(0), ChatBlock(id: "s", content: .tools([
            thought("Buffers need transfer flags.", at: 2),
            call("Check the flags", command: "grep -n VK src/vk.c", started: 2, finished: 4),
            call("Read vk.c", category: .read, started: 4, finished: 5),
            call("Run the build", command: "make", started: 5, finished: 9),
            call("Run the tests", command: "make test", started: 9, finished: 12),
        ]), date: t0 + 2)]
        let activity = TurnActivity.make(blocks: blocks, status: "Reading file… (3s, 120 tokens)")
        #expect(activity.title == "Reading file")
        #expect(activity.thought?.full == "Buffers need transfer flags.")
        #expect(activity.steps == 4)
    }

    @Test func onlyAStatusThatNamesAStepBecomesTheTitle() {
        #expect(TurnActivity.action(in: "Running command… 19s") == "Running command")
        #expect(TurnActivity.action(in: "Flummoxing… 12s · ↓ 1.2k tokens") == nil)
        #expect(TurnActivity.action(in: "Thinking… (4s, 241 tokens)") == nil)
    }

    @Test func aTurnOlderThanTheThreadCountsNoSteps() {
        let blocks = [ChatBlock(id: "s", content: .tools([call("Run", started: 1, finished: 2)]), date: t0 + 1)]
        #expect(TurnActivity.make(blocks: blocks, status: nil).steps == 0)
    }

    @Test func theLiveRowLeavesTheRunningStepAndItsThoughtToTheNowRow() {
        let t = thought("Check the flags.", at: 1)
        let done = call("Read vk.c", category: .read, started: 0, finished: 1)
        let running = call("Run the build", command: "make", started: 1)
        #expect(StepsRow.settled([done, t, running]).map(\.id) == [done.id])
        #expect(StepsRow.settled([done, t]).map(\.id) == [done.id])
        #expect(StepsRow.settled([t, done]).map(\.id) == [t.id, done.id])
    }

    @Test func aThoughtsFirstSentenceSkipsListNumbersAndMarkdown() {
        func sentence(_ text: String) -> String? { StepsRow.thoughtSentence([thought(text, at: 1)]) }
        #expect(sentence("The user wants improvements 1, 2, and 5 implemented:\n1. Cache the list.") == "The user wants improvements 1, 2, and 5 implemented")
        #expect(sentence("The user wants 1 and 2 done: 1. Cache. 2. Sizes.") == "The user wants 1 and 2 done")
        #expect(sentence("Use a cache, e.g. in `AgentInstalls`. Then the sizes.") == "Use a cache, e.g. in AgentInstalls.")
        #expect(sentence("**Plan.** Read the file first") == "Plan.")
        #expect(sentence("Version 1.1.8 is out. Next.") == "Version 1.1.8 is out.")
    }

    @Test func aThoughtsLastLineReadsWithoutItsListMark() {
        #expect(TurnActivity.latest(of: "Now implement:\n\n- Make the cache Codable\n- And st") == "Make the cache Codable")
        #expect(TurnActivity.latest(of: "First idea is this\n\nSecond") == "First idea is this")
    }

    @Test func aLongThoughtReadsAsTheTimeItTook() {
        var long = thought(String(repeating: "A step in the reasoning. ", count: 40), at: 0)
        long.startedAt = t0
        long.finishedAt = t0 + 209
        #expect(StepsRow.longThought([long]) == "3m 29s")
        // A short one reads as its first sentence.
        var short = thought("Check the cache. Then the flags.", at: 0)
        short.startedAt = t0
        short.finishedAt = t0 + 30
        #expect(StepsRow.longThought([short]) == nil)
        #expect(StepsRow.thoughtSentence([short]) == "Check the cache.")
    }
}
