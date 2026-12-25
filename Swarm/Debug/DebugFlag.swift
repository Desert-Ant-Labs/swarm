import Foundation

#if DEBUG
/// Debug-only launch environment switches for tests, screenshots and reproducing problems.
enum DebugFlag: String, CaseIterable {
    case open = "SWARM_OPEN"
    case openFile = "SWARM_OPEN_FILE"
    case noRestore = "SWARM_NO_RESTORE"
    case newSession = "SWARM_NEW_SESSION"
    case screen = "SWARM_SCREEN"
    case screenPanel = "SWARM_SCREEN_PANEL"
    case files = "SWARM_FILES"
    case filesClose = "SWARM_FILES_CLOSE"
    case notice = "SWARM_NOTICE"
    case switchTo = "SWARM_SWITCH"
    case switchFile = "SWARM_SWITCH_FILE"
    case forceConversation = "SWARM_FORCE_CONVERSATION"
    case hideKeyboard = "SWARM_HIDE_KEYBOARD"
    /// Opens the conversation's mode, model and effort sheet.
    case agentSheet = "SWARM_AGENT_SHEET"
    /// Opens Settings, on the page named (general, notifications, hosts, devices, terminal) if given.
    case settings = "SWARM_SETTINGS"
    /// Plays out sending this message in the demo conversation, as a live session would.
    case demoSend = "SWARM_DEMO_SEND"
    /// With demo send: queues this message while the reply's step runs.
    case demoQueue = "SWARM_DEMO_QUEUE"
    /// With demo send: taps Stop while the agent thinks.
    case demoStop = "SWARM_DEMO_STOP"
    /// With demo: messages arrive in the open session after a few seconds, none of them sent from here.
    case demoArrive = "SWARM_DEMO_ARRIVE"
    /// Opens the open session's info sheet.
    case sessionInfo = "SWARM_SESSION_INFO"
    case sidebarHidden = "SWARM_SIDEBAR_HIDDEN"
    case listOpen = "SWARM_LIST_OPEN"
    case toggleSidebar = "SWARM_TOGGLE_SIDEBAR"
    case listScroll = "SWARM_LIST_SCROLL"
    case scrollTop = "SWARM_SCROLL_TOP"
    /// Pulls in earlier messages once the conversation loads, as pull to refresh does.
    case loadEarlier = "SWARM_LOAD_EARLIER"
    /// Opens text files scrolled to the middle, to see what sits under a pane's bar.
    case fileMiddle = "SWARM_FILE_MIDDLE"
    /// "text": types it into the composer and focuses it; "expand:text" opens the expanded editor. With hide keyboard, unfocuses it after.
    case draft = "SWARM_DRAFT"
    /// "text": opens the files panel's search with it.
    case fileSearch = "SWARM_FILE_SEARCH"
    /// "a.md,b.png": on iOS, picks those files in the files panel, as Select in a row's menu does.
    case fileSelect = "SWARM_FILE_SELECT"
    /// Opens the usage popover under the composer.
    case usageOpen = "SWARM_USAGE_OPEN"
    /// Opens the Files pane's Working Folder sheet, for a chat that has one.
    case workingFolderSheet = "SWARM_WORKING_FOLDER_SHEET"
    /// Demo mode: the Desert Ant chat edits without asking, saved for its project.
    case demoAutoEdit = "SWARM_DEMO_AUTO_EDIT"
    /// Demo mode: the Desert Ant chat's web goes without asking.
    case demoWebAlways = "SWARM_DEMO_WEB_ALWAYS"
    /// Demo mode: the Desert Ant chat's mode, "plan", "ask" or "auto-edit"; Ask by default.
    case demoMode = "SWARM_DEMO_MODE"
    /// Opens Chat Settings' Advanced section.
    case chatAdvanced = "SWARM_CHAT_ADVANCED"
    /// Scrolls Chat Settings to a section: allow, protect, skills, context or advanced;
    /// "model" opens the Model sheet over it.
    case chatScroll = "SWARM_CHAT_SCROLL"
    /// Mac: draws each window, sheets included, to `window-<n>.png` after 12s, in a folder of
    /// this name in the sandbox's tmp (`~/Library/Containers/<bundle id>/Data/tmp/<name>`), for a
    /// check where screencapture lacks Screen Recording, such as from a launchd job.
    case snapshot = "SWARM_SNAPSHOT"
    /// "light" or "dark": shows the app that way without changing the Appearance setting.
    case appearance = "SWARM_APPEARANCE"
    /// Mac, a live chat: makes each Chat Settings change in the open session in turn, and writes
    /// whether the chat reported it made to `roundtrip.txt`, in a folder of this name in the
    /// sandbox's tmp.
    case chatRoundTrip = "SWARM_CHAT_ROUNDTRIP"
    /// "key[,delay]": Mac, a live chat: once the open session asks for approval, draws the
    /// window to the round trip's folder (or `answer`), then answers with that key as the card does.
    case answer = "SWARM_ANSWER"
    /// Demo mode: the Desert Ant chat asks to edit a file, with the choices v1.2 offers, or
    /// with "lock" only yes and no, as for a locked line.
    case demoApproval = "SWARM_DEMO_APPROVAL"
    /// Demo mode: opens the Desert Ant chat's sheet: pastChats or schedules.
    case demoChatSheet = "SWARM_DEMO_CHAT_SHEET"
    /// Demo mode: the page Scheduled Tasks opens on: new, or a task's id.
    case demoSchedulePage = "SWARM_DEMO_SCHEDULE_PAGE"
    /// Rows of steps start open.
    case demoOpenSteps = "SWARM_DEMO_OPEN_STEPS"
    /// Demo mode: the Desert Ant chat is new, "nofolder" without a working folder.
    case demoNewChat = "SWARM_DEMO_NEW_CHAT"
    /// Demo mode: the Desert Ant chat's last reply stopped: interrupted, thinking, limit or full.
    case demoTurnStop = "SWARM_DEMO_TURN_STOP"
    /// "path|path": drops these files on the chat SWARM_OPEN names, and with SWARM_DRAFT sends them.
    case dropFiles = "SWARM_DROP_FILES"
    /// Demo mode: the chat looks as it does with an image dragged over it.
    case demoDrop = "SWARM_DEMO_DROP"
    /// Demo mode: Model Location is open in the Model sheet, or in New Session. With `list`, the
    /// models are, with one to download picked in New Session; with `delete`, deleting one asks.
    case demoModelLocation = "SWARM_DEMO_MODEL_LOCATION"
    /// An image file on this device, open as an image in the conversation is.
    case openImage = "SWARM_OPEN_IMAGE"
    /// Opens text files in the editor.
    case fileEdit = "SWARM_FILE_EDIT"
    /// Shows the open file as if its chat had just changed it, or with `conflict` the
    /// lines you changed, with `undone` as if you had taken that back out, or with `step` as
    /// opened from the chat's last edit of it.
    case fileChange = "SWARM_FILE_CHANGE"
    /// Opens the file's versions, on the one with this id if there is one.
    case fileVersions = "SWARM_FILE_VERSIONS"
    /// Made-up sessions and a conversation for screenshots, with no SSH (see DemoMode).
    case demo = "SWARM_DEMO"
    /// With demo: a local video file that the demo's walkthrough.mp4 plays.
    case demoVideo = "SWARM_DEMO_VIDEO"
    /// With demo: Claude's suggested next message, shown in the empty composer.
    case demoSuggestion = "SWARM_DEMO_SUGGESTION"
    /// With demo: the chat ends with answered questions and a question card open.
    case demoQuestions = "SWARM_DEMO_QUESTIONS"
    /// With demo: a report from another session, read from this file, ends the chat, to see how it renders.
    case demoReply = "SWARM_DEMO_REPLY"
    /// The demo's main session opens with the unread line halfway down.
    case demoUnread = "SWARM_DEMO_UNREAD"
    /// Turns an iPad to landscape at launch, for screenshots.
    case landscape = "SWARM_LANDSCAPE"
    case showLoader = "SWARM_SHOW_LOADER"
    case allUnread = "SWARM_ALL_UNREAD"
    case screenPort = "SWARM_SCREEN_PORT"
    case screenInput = "SWARM_SCREEN_INPUT"
    case printScan = "SWARM_PRINT_SCAN"
    case offscreen = "SWARM_OFFSCREEN"
    case width = "SWARM_W"
    case height = "SWARM_H"
    /// With SWARM_OFFSCREEN, the window's left edge; on screen for a screenshot of the app in focus.
    case x = "SWARM_X"
    case activate = "SWARM_ACTIVATE"
    /// Logs each change of the key window's first responder for two minutes.
    case traceFocus = "SWARM_TRACE_FOCUS"
    /// "x,y[,delay]": clicks that window point (from the top left) after the delay, 12s by default.
    case click = "SWARM_CLICK"
    /// "text": clicks the first link whose accessibility label contains the text.
    case clickLink = "SWARM_CLICK_LINK"
    case clickDelay = "SWARM_CLICK_DELAY"

    var value: String? { ProcessInfo.processInfo.environment[rawValue] }
    var isSet: Bool { value != nil }

    /// Any SWARM_ variable is set, so a test or script launched the app.
    static var anySet: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("SWARM_") }
    }
}
#endif
