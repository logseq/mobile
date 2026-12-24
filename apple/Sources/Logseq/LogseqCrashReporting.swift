#if os(iOS)
#if LOGSEQ_ENABLE_SENTRY
import Foundation
import SentrySwift
#endif

enum LogseqCrashReporting {
    enum RuntimeState: String {
        case start, started, drainBegin = "drain_begin", drainEnd = "drain_end"
    }

    enum Screen: String {
        case unknown, authentication, journals, tasks, page, search, settings, pdf, graphs, flashcards, notifications
    }

    enum PresentationKind: String {
        case closed = "none"
        case unknown, settings, auth, calendar, attachment
        case runtimeLog = "runtime-log", syncDetails = "sync-details"
        case createGraph = "create-graph", unlockGraph = "unlock-graph"
        case signOut = "sign-out", deleteNode = "delete-node", deleteGraph = "delete-graph"
        case graphDownload = "graph-download", taskDate = "task-date"
        case shortcutCamera = "shortcut-camera", deleteBlock = "delete-block"
    }

    enum PresentationSource: Hashable { case core, platform }

    #if LOGSEQ_ENABLE_SENTRY
    nonisolated static func start(dsn: String? = nil) {
        var endpoint = dsn ?? Bundle.main.object(forInfoDictionaryKey: "LogseqSentryDSN") as? String
        #if DEBUG
        guard ProcessInfo.processInfo.environment["LOGSEQ_SENTRY_DEBUG"] == "1" else { return }
        endpoint = endpoint ?? ProcessInfo.processInfo.environment["SENTRY_DSN_IOS"]
        let environment = "development"
        #else
        let environment = "production"
        #endif
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["LOGSEQ_SENTRY_STARTUP_CHECK"] == "1" {
            endpoint = "https://public@127.0.0.1:9/0"
        }
        #endif
        guard let dsn = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines), !dsn.isEmpty else { return }

        SentrySDK.start { options in
            options.dsn = dsn
            options.environment = environment
            options.sendDefaultPii = false
            options.enableAutoSessionTracking = false
            options.enableAutoBreadcrumbTracking = true
            options.enableNetworkBreadcrumbs = true
            options.maxBreadcrumbs = 50
            options.beforeBreadcrumb = { breadcrumb in safeBreadcrumb(breadcrumb) }
            options.beforeSend = scrub
        }
        if let revision = Bundle.main.object(forInfoDictionaryKey: "LogseqRevision") as? String {
            SentrySDK.configureScope { $0.setTag(value: revision, key: "git_revision") }
        }
    }

    nonisolated static func safeBreadcrumb(_ breadcrumb: Breadcrumb) -> Breadcrumb? {
        let data = breadcrumb.data ?? [:]
        var safe: [String: Any] = [:]
        switch breadcrumb.category {
        case "app.lifecycle":
            guard let state = data["state"] as? String,
                  ["foreground", "background", "active", "inactive"].contains(state) else { return nil }
            safe["state"] = state
        case "device.event":
            guard data["action"] as? String == "LOW_MEMORY" else { return nil }
            safe["action"] = "LOW_MEMORY"
        case "device.connectivity":
            guard let state = data["connectivity"] as? String,
                  ["wifi", "cellular", "ethernet", "none", "offline"].contains(state) else { return nil }
            safe["connectivity"] = state
        case "ui.lifecycle":
            guard let screen = data["screen"] as? String,
                  !screen.isEmpty, screen.count < 200,
                  screen.range(of: "^[A-Za-z_][A-Za-z0-9_.]*(?:<[A-Za-z0-9_., <>]+>)?$", options: .regularExpression) != nil else { return nil }
            safe["screen"] = screen
        case "http":
            guard let method = data["method"] as? String,
                  ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"].contains(method),
                  let rawURL = data["url"] as? String,
                  let url = URLComponents(string: rawURL),
                  let scheme = url.scheme, ["https", "http"].contains(scheme),
                  let host = url.host else { return nil }
            safe["method"] = method
            safe["host"] = host
            if let status = data["status_code"] as? Int, (100...599).contains(status) {
                safe["status_code"] = status
            }
        case "runtime":
            guard let state = data["state"] as? String,
                  ["start", "started", "drain_begin", "drain_end"].contains(state) else { return nil }
            safe["state"] = state
        case "ui.state":
            guard let screen = data["screen"] as? String, Screen(rawValue: screen) != nil else { return nil }
            safe["screen"] = screen
            for key in ["native_search_active", "editor_active", "popover_open", "capture_rail_visible"] {
                guard let value = data[key] as? Bool else { return nil }
                safe[key] = value
            }
            if let value = data["presentation"] {
                guard let kind = value as? String, PresentationKind(rawValue: kind) != nil else { return nil }
                safe["presentation"] = kind
            }
        default:
            return nil
        }
        let result = Breadcrumb(level: breadcrumb.level, category: breadcrumb.category)
        result.timestamp = breadcrumb.timestamp
        result.data = safe
        return result
    }

    nonisolated static func runtime(_ state: RuntimeState, at timestamp: Date? = nil) {
        let breadcrumb = Breadcrumb(level: .info, category: "runtime")
        breadcrumb.data = ["state": state.rawValue]
        if let timestamp { breadcrumb.timestamp = timestamp }
        SentrySDK.addBreadcrumb(breadcrumb)
    }

    struct RuntimeDrain {
        private let start: ContinuousClock.Instant
        private let timestamp = Date()
        private var began = false

        init(start: ContinuousClock.Instant = .now) {
            self.start = start
        }

        mutating func recordWork() {
            guard !began else { return }
            began = true
            LogseqCrashReporting.runtime(.drainBegin, at: timestamp)
        }

        mutating func finish(at end: ContinuousClock.Instant = .now) {
            guard began || start.duration(to: end) >= .milliseconds(100) else { return }
            recordWork()
            LogseqCrashReporting.runtime(.drainEnd)
        }
    }

    private struct UIState: Equatable {
        var screen = Screen.unknown
        var nativeSearchActive = false
        var editorActive = false
        var popoverOpen = false
        var presentation = PresentationKind.closed
        var captureRailVisible = false
    }

    @MainActor private static var lastUIState: UIState?
    @MainActor private static var presentations: [PresentationSource: PresentationKind] = [:]

    @MainActor static func presentation(
        _ source: PresentationSource, kind: PresentationKind?, screen: Screen? = nil, editorActive: Bool? = nil
    ) {
        presentations[source] = kind
        uiState(screen: screen, editorActive: editorActive)
    }

    @MainActor static func uiState(
        screen: Screen? = nil, nativeSearchActive: Bool? = nil, editorActive: Bool? = nil,
        captureRailVisible: Bool? = nil
    ) {
        var state = lastUIState ?? UIState()
        if let screen { state.screen = screen }
        if let nativeSearchActive { state.nativeSearchActive = nativeSearchActive }
        if let editorActive { state.editorActive = editorActive }
        state.popoverOpen = !presentations.isEmpty
        state.presentation = presentations[.core] ?? presentations[.platform] ?? .closed
        if let captureRailVisible { state.captureRailVisible = captureRailVisible }
        guard state != lastUIState else { return }
        lastUIState = state
        recordUIState([
            "screen": state.screen.rawValue,
            "native_search_active": state.nativeSearchActive,
            "editor_active": state.editorActive,
            "popover_open": state.popoverOpen,
            "presentation": state.presentation.rawValue,
            "capture_rail_visible": state.captureRailVisible,
        ])
    }

    nonisolated private static func recordUIState(_ data: [String: Any]) {
        SentrySDK.configureScope { $0.setContext(value: data, key: "ui_state") }
        let breadcrumb = Breadcrumb(level: .info, category: "ui.state")
        breadcrumb.data = data
        SentrySDK.addBreadcrumb(breadcrumb)
    }

    nonisolated static func scrub(_ event: Event) -> Event? {
        // Exception reasons can contain graph names, paths, or user content.
        event.exceptions?.forEach { exception in
            if exception.type != nil { exception.value = nil }
        }
        event.user = nil
        event.request = nil
        return event
    }
    #else
    nonisolated static func start() {}
    nonisolated static func runtime(_ state: RuntimeState) {}
    @MainActor static func presentation(
        _ source: PresentationSource, kind: PresentationKind?, screen: Screen? = nil, editorActive: Bool? = nil
    ) {}
    @MainActor static func uiState(
        screen: Screen? = nil, nativeSearchActive: Bool? = nil, editorActive: Bool? = nil,
        captureRailVisible: Bool? = nil
    ) {}
    #endif
}
#endif
