import Combine
import Foundation
import OSLog
import SwiftUI
import LogseqModel
import LUIAppleBackend

@preconcurrency import BackgroundTasks
import EventKit
import UIKit

struct LogseqAppLogger {
    private let systemLogger = os.Logger(subsystem: "com.logseq.logseq", category: "Logseq")

    func backgroundSync(_ message: String, level: LogseqRuntimeLogLevel = .info) {
        LogseqRuntimeLog.shared.append(level: level, source: .ui, message: message, persistForBackgroundSync: true)
        systemLogger.log(level: level == .error ? .error : .info, "\(message, privacy: .public)")
    }

    func debug(_ message: String) {
        systemLogger.debug("\(message, privacy: .public)")
    }

    func info(_ message: String) {
        LogseqRuntimeLog.shared.append(level: .info, source: .ui, message: message)
        systemLogger.info("\(message, privacy: .public)")
    }

    func error(_ message: String) {
        LogseqRuntimeLog.shared.append(level: .error, source: .ui, message: message)
        systemLogger.error("\(message, privacy: .public)")
    }
}

let logger = LogseqAppLogger()

@MainActor
private final class LGCoreResponseRelay {
    var apply: ((String) -> Void)?

    func send(_ response: String) {
        if let apply {
            apply(response)
        }
    }
}

/// The shared top-level view for the app, loaded from the platform-specific App delegates below.
public struct LogseqRootView : View {
    @AppStorage("logseq.appearance") private var appearance = "system"
    @AppStorage(LogseqDarkTheme.storageKey) private var darkTheme = LogseqDarkTheme.defaultTheme
    @AppStorage("logseq.language") private var language = "system"
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var returnsToSettingsAfterAppleReminders = false

    private let runtime = LogseqLogseqRuntime.shared
    @State private var errorFeedback = LogseqErrorFeedback.shared
    @State private var accountProfile = AccountProfilePresentation.shared

    public init() {
    }

    public var body: some View {
        appContent
        .environment(\.logseqDarkTheme, darkTheme)
        .preferredColorScheme(
            appearance == "light" ? .light : (appearance == "dark" ? .dark : nil)
        )
        .environment(\.locale, preferredLocale)
        .tint(LogseqThemePolicy.accent)
        .foregroundStyle(themePalette.primaryText)
        // Semantic colors inside the LUI tree come from the `theme` prop the
        // OCaml view emits (adaptive light/dark tokens), not a host-side
        // dictionary — the shell keeps its palette for chrome below.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(themePalette.background.ignoresSafeArea())
        .sheet(isPresented: $accountProfile.isPresented, onDismiss: {
            try? runtime.lgRuntime.applyHostUpdate(kind: "resume-settings", payload: "null")
        }) {
            LGAccountProfile(readProfile: runtime.authentication.readProfile) { name, photo in
                try await runtime.authentication.updateProfile(fullName: name, photo: photo)
                if let token = try? await runtime.authentication.apiToken() {
                    await runtime.store.updateAccessToken(token)
                    await runtime.syncCoordinator.kickForeground()
                }
            }
        }
        .alert("Error", isPresented: Binding(
            get: { runtime.widgetTaskError != nil || errorFeedback.message != nil },
            set: { presented in
                if !presented {
                    runtime.widgetTaskError = nil
                    errorFeedback.dismiss()
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(runtime.widgetTaskError ?? errorFeedback.message ?? "") }
    }

    private var appContent: some View {
        Group {
            if runtime.isOpeningInitialWidgetBlock {
                ProgressView()
            } else {
                LGRendererRoot(renderer: runtime.lgRuntime.renderer)
                    .onAppear {
                        runtime.logStartupStage("ui.renderer_root.on_appear")
                    }
            }
        }
            .task {
                await runtime.runLGApplication()
                logger.info("App logs are viewable in the Xcode console on Apple platforms")
            }
            .task {
                for await available in NetworkAvailabilityStream.values() {
                    await runtime.setNetworkAvailable(available)
                }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                runtime.publishBackgroundRefreshStatus()
                await runtime.refreshTaskNotificationPermission()
                runtime.requestTaskReminderRefresh()
                while !Task.isCancelled {
                    await runtime.refreshLocalJournalDay()
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
            }
            .onChange(of: runtime.authentication.state) { previousState, state in
                runtime.publishAuthenticationState()
                guard state == .signedIn, previousState != .restoring else { return }
                Task { await runtime.resumeLGApplication() }
            }
            .onOpenURL { url in
                runtime.acceptSharedCaptureURL(url)
            }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                runtime.appleReminders.refresh()
            }
            #if os(iOS)
            .onReceive(
                NotificationCenter.default.publisher(for: UIApplication.backgroundRefreshStatusDidChangeNotification)
                    .merge(with: NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange))
                    .receive(on: DispatchQueue.main)
            ) { _ in
                runtime.publishBackgroundRefreshStatus()
            }
            #endif
            .sheet(item: Binding(
                get: { runtime.presentationCoordinator.appleRemindersRequest },
                set: { runtime.presentationCoordinator.appleRemindersRequest = $0 }
            ), onDismiss: {
                if returnsToSettingsAfterAppleReminders {
                    returnsToSettingsAfterAppleReminders = false
                    try? runtime.lgRuntime.applyHostUpdate(kind: "resume-settings", payload: "null")
                }
            }) { request in
                AppleRemindersSettings(request: request, sync: runtime.appleReminders)
                    .onAppear { returnsToSettingsAfterAppleReminders = request.task == nil }
            }
            .modifier(LGPlatformPresentationHost(
                coordinator: runtime.presentationCoordinator,
                confirmOutlinerDelete: {
                    try? runtime.lgRuntime.applyHostUpdate(kind: "confirm-outliner-delete", payload: "null")
                },
                stageAsset: { payload in
                    try runtime.lgRuntime.applyHostUpdate(kind: "composer-asset", payload: payload)
                },
                saveOutlinerAsset: { payload in
                    await runtime.store.addOutlinerAsset(payload)
                },
                openJournal: { day in
                    let json = await LogseqCore.callAsync(LogseqRPCRequest(method: "dispatch",
                        params: LogseqRPCParams(action: "ensureJournal", payload: String(day))))
                    let response = try JSONDecoder().decode(LGJournalCalendarResponse.self, from: Data(json.utf8))
                    guard response.ok, let uuid = response.result?.uuid else {
                        throw NSError(domain: "LogseqJournal", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: response.error?.message ?? "Could not open journal"])
                    }
                    let encoded = String(decoding: try JSONEncoder().encode(uuid), as: UTF8.self)
                    try runtime.lgRuntime.applyHostUpdate(kind: "open-node", payload: encoded)
                }
            ))
    }

    private var preferredLocale: Locale {
        let identifier = LogseqSettingsPolicy.normalizedLanguageID(language)
        return identifier == "system" ? Locale.current : Locale(identifier: identifier)
    }

    private var themePalette: LogseqThemePalette {
        LogseqThemePolicy.palette(
            mode: LogseqThemeMode(rawValue: appearance) ?? .system,
            systemIsDark: colorScheme == .dark,
            darkTheme: darkTheme
        )
    }

}

@MainActor @Observable private final class WidgetLaunchPresentation {
    var isOpeningBlock = false
}

@MainActor public final class LogseqLogseqRuntime {
    public static let shared = LogseqLogseqRuntime()

    public let store: LogseqStore
    public let lgRuntime: LGRuntime
    public let authentication: LogseqAuthenticationStore
    public let presentationCoordinator: LGPlatformPresentationCoordinator
    private let widgetContent = WidgetContentPublisher()
    private let taskReminders: TaskReminderCoordinator
    let appleReminders = AppleRemindersSync()
    private var taskReminderRefresh: Task<Void, Never>?
    private var pendingTaskReminder: (graph: String, task: String)?
    private let widgetLaunchPresentation = WidgetLaunchPresentation()
    private var initialWidgetURL: URL?
    private var initialWidgetURLAwaitingDelivery: URL?
    var isOpeningInitialWidgetBlock: Bool { widgetLaunchPresentation.isOpeningBlock }

    var widgetTaskError: String? {
        get { widgetContent.linkError }
        set { widgetContent.linkError = newValue }
    }
    let syncCoordinator: GraphSyncCoordinator
    private struct LocalLaunchResult: Sendable {
        let catalogResponse: String
        let catalogGraphIDs: [String]
        let graphResponse: String?
        let isEncrypted: Bool?
    }
    private var localLaunchResult: LocalLaunchResult?
    private var didApplyLocalLaunchResult = false
    private var sharedCaptureTask: Task<Void, Never>?
    private var authenticationRestoreTask: Task<Void, Never>?
    private var didStartLGRenderer = false
    private var didStartLGApplication = false
    private var isLGApplicationReady = false
    private var didFinishLaunchWork = false
    private var isResumingLGApplication = false
    private var didResumeCurrentActivation = false
    private var refreshedJournalDay: String?
    private var pendingDiscussionPush: Data?
    private let graphLifecycle: LGGraphLifecycle
    private let platformCommandRouter: LGPlatformCommandRouter

    private struct SettingsHostPayload: Encodable {
        let appearance: String
        let darkTheme: String
        let language: String
        let systemLanguage: String
        let spellCheck: Bool
        let autoCorrection: Bool
        let automaticTaskReminders: Bool
        let sidebarTabs: [String]
        let baseURL: String
        let version: String
        let revision: String
    }

    private struct AuthenticationHostPayload: Encodable {
        let state: String
        let errorMessage: String?
    }

    private init() {
        #if DEBUG
        NSSetUncaughtExceptionHandler { exception in
            NSLog(
                "LUICRASH %@: %@\n%@",
                exception.name.rawValue,
                exception.reason ?? "",
                exception.callStackSymbols.joined(separator: "\n")
            )
        }
        #endif
        try? FileManager.default.removeItem(
            at: URL.documentsDirectory.appendingPathComponent("cached-home-snapshot.json")
        )
        let responseRelay = LGCoreResponseRelay()
        let store = LogseqStore(
            call: { request in LogseqCore.shared.logseq_call(request) },
            responseObserver: responseRelay.send
        )
        let configuration = LogseqCognitoConfiguration.load()
        let authentication = LogseqAuthenticationStore(
            provider: CognitoAuthProvider(
                region: configuration.region,
                userPoolId: configuration.userPoolId,
                appClientId: configuration.appClientId
            )
        )
        let syncCoordinator = GraphSyncCoordinator()
        let taskReminders = TaskReminderCoordinator()
        self.taskReminders = taskReminders
        let presentationCoordinator = LGPlatformPresentationCoordinator()
        let databasePath = URL.documentsDirectory
            .appendingPathComponent("logseq.sqlite")
            .path
        let graphLifecycle = LGGraphLifecycle(
            store: store,
            authentication: authentication,
            syncCoordinator: syncCoordinator,
            databasePath: databasePath
        )
        let platformHandler = LGPlatformEffectHandler(
            saveSettings: { settings in
                let defaults = UserDefaults.standard
                let previousBaseURL = LogseqSettingsPolicy.storedBaseURL(in: defaults)
                defaults.set(settings.appearance, forKey: "logseq.appearance")
                if let darkTheme = settings.darkTheme {
                    defaults.set(LogseqDarkTheme(storedValue: darkTheme).rawValue, forKey: LogseqDarkTheme.storageKey)
                }
                defaults.set(
                    LogseqSettingsPolicy.normalizedLanguageID(settings.language),
                    forKey: "logseq.language"
                )
                defaults.set(settings.spellCheck, forKey: "logseq.editor.spellCheck")
                defaults.set(
                    settings.autoCorrection,
                    forKey: "logseq.editor.autoCorrection"
                )
                defaults.set(
                    settings.sidebarTabs.joined(separator: ","),
                    forKey: "logseq.mobile.sidebarTabs"
                )
                defaults.set(settings.baseURL, forKey: "logseq.baseURL")
                if LogseqSettingsPolicy.storedBaseURL(in: defaults) != previousBaseURL {
                    try await graphLifecycle.reconfigureAPI()
                }
                if let enabled = settings.automaticTaskReminders,
                   enabled != defaults.bool(forKey: TaskReminderCoordinator.automaticSetting) {
                    defaults.set(enabled, forKey: TaskReminderCoordinator.automaticSetting)
                    if enabled {
                        // Preserve the preference while publishing the system state even after denial.
                        _ = try? await taskReminders.requestPermission()
                    }
                    if !enabled { await taskReminders.clear(automaticOnly: true).value }
                    if let graph = store.snapshot.selectedGraphId {
                        await taskReminders.refresh(graphID: graph, automatic: enabled).value
                    }
                }
            },
            persistComposerDraft: { draft in
                UserDefaults.standard.set(draft, forKey: "logseq.composerDraft")
            },
            runtimeLog: .shared,
            presentFile: { url, onDismiss in
                #if os(iOS)
                return presentationCoordinator.presentFile(url, onDismiss: onDismiss)
                #else
                return false
                #endif
            },
            signIn: { request in try await authentication.authenticate(request) },
            signOut: {
                await syncCoordinator.cancelBackground()
                await syncCoordinator.stopForeground()
                var preference = LGDiscussionPush.shared.preferences
                if preference.enabled, let token = try? await authentication.apiToken() {
                    preference.enabled = false
                    try? await LGDiscussionPush.shared.setPreferences(preference, sessionToken: token)
                }
                await authentication.signOut()
                await store.configureAndSelectGraph(
                    baseURL: LogseqSettingsPolicy.storedBaseURL(),
                    token: "",
                    selectedGraphID: store.snapshot.selectedGraphId
                )
            },
            pushPreference: { value in
                let token = value.enabled || LGDiscussionPush.shared.preferences.enabled
                    ? try await authentication.apiToken() : nil
                try await LGDiscussionPush.shared.setPreferences(value, sessionToken: token)
            },
            openExternalURL: { url in
                let destination = url.absoluteString == "app-settings:"
                    ? URL(string: UIApplication.openSettingsURLString) ?? url : url
                return await UIApplication.shared.open(destination)
            },
            exportGraphDatabase: {
                guard let graphID = store.snapshot.selectedGraphId,
                      !graphID.isEmpty
                else { return false }
                let databaseURL = LogseqGraphLocalStorage.directoryURL(
                    databasePath: databasePath,
                    graphID: graphID
                ).appendingPathComponent("graph.sqlite")
                #if os(iOS)
                return presentationCoordinator.presentFile(databaseURL)
                #else
                return false
                #endif
            },
            graphEffect: { effect in
                let result = await graphLifecycle.execute(effect)
                if effect.kind == "delete-local-graph", result.succeeded {
                    await taskReminders.clear(graphID: effect.text).value
                }
                return result
            },
            presentJournalCalendar: { presentationCoordinator.presentJournalCalendar() },
            presentAppleReminders: { payload in
                guard let graphID = store.snapshot.selectedGraphId else { return false }
                let graphName = store.snapshot.graphs?.first(where: { $0.id == graphID })?.name ?? graphID
                let task = payload.flatMap { try? JSONDecoder().decode(AppleRemindersRequest.TaskContext.self, from: Data($0.utf8)) }
                presentationCoordinator.appleRemindersRequest = AppleRemindersRequest(graphName: graphName, task: task?.task, taskTitle: task?.title)
                return true
            },
            presentAttachment: { kind in
                presentationCoordinator.presentAttachment(kind)
            },
            // Asset preview is presented by the file-preview node on iOS; the
            // effect reports the resolved file URL back to the core so the
            // preview only mounts for a path that exists on disk.
            presentAsset: { asset in
                LocalAssetPath.resolve(
                    asset.localPath,
                    title: asset.title,
                    assetType: asset.assetType
                )
            },
            presentPageShare: { payload in
                return presentationCoordinator.presentPageShare(payload)
            },
            syncPending: { store.syncPending() },
            syncNow: {
                store.syncPending()
                Task { await syncCoordinator.kickForeground() }
            }
        )
        let platformCommandRouter = LGPlatformCommandRouter(
            setClipboardText: { text in Self.copyText(text) },
            performHaptic: { style in Self.performHaptic(style) },
            present: { presentation in
                switch presentation {
                case .confirmDelete(let blockIDs):
                    presentationCoordinator.confirmDeletion(of: blockIDs)
                case .pickAttachment(let blockID):
                    _ = presentationCoordinator.presentAttachment(
                        "files",
                        targetBlockID: blockID
                    )
                case .takePhoto(let blockID):
                    _ = presentationCoordinator.presentAttachment(
                        "camera",
                        targetBlockID: blockID
                    )
                case .recordAudio(let blockID):
                    _ = presentationCoordinator.presentAttachment(
                        "audio",
                        targetBlockID: blockID
                    )
                case .focusBlock:
                    break
                }
            }
        )
        let effectExecutor = LGCoreEffectExecutor(
            remoteGraphDeleted: { graphID in
                if store.snapshot.selectedGraphId == graphID {
                    await syncCoordinator.cancelBackground()
                    await syncCoordinator.stopForeground()
                }
            },
            platformEffect: { effect in await platformHandler.execute(effect) },
            authorizeReminder: { try await taskReminders.requestPermission() },
            refreshReminder: { graph in
                await taskReminders.refresh(
                    graphID: graph,
                    automatic: UserDefaults.standard.bool(forKey: TaskReminderCoordinator.automaticSetting),
                    coalescing: false
                ).value
            }
        )
        self.store = store
        self.authentication = authentication
        self.presentationCoordinator = presentationCoordinator
        self.syncCoordinator = syncCoordinator
        self.graphLifecycle = graphLifecycle
        self.platformCommandRouter = platformCommandRouter
        let lgRuntime = LGRuntime(
            native: LGCoreNativeCaller(),
            effectExecutor: effectExecutor,
            platformCommandHandler: platformCommandRouter
        )
        self.lgRuntime = lgRuntime
        taskReminders.permissionChanged = { [weak lgRuntime] blocked in
            try? lgRuntime?.applyHostUpdate(kind: "task-notifications-blocked", payload: blocked ? "true" : "false")
        }
        lgRuntime.didSaveOutlinerEditing = { [weak self] in
            self?.widgetContent.requestBackgroundRefresh()
        }
        lgRuntime.didChangeTasks = { [weak self] in self?.requestTaskReminderRefresh() }
        responseRelay.apply = { [weak self, weak lgRuntime] response in
            self?.requestTaskReminderRefresh()
            do {
                try lgRuntime?.applyCoreResponse(response)
            } catch {
                logger.error(
                    "Could not relay a platform core response into LG: "
                        + String(describing: error)
                )
                #if DEBUG
                print("LOGSEQ_LG_PATCH_ERROR source=core-response error=\(error)")
                #endif
            }
        }
        store.graphDownloadProgressChanged = { [weak presentationCoordinator] progress in
            presentationCoordinator?.graphDownloadProgress = progress
        }
        graphLifecycle.localGraphIDsChanged = { [weak lgRuntime] graphIDs in
            guard let data = try? JSONEncoder().encode(graphIDs),
                  let payload = String(data: data, encoding: .utf8)
            else { return }
            do {
                try lgRuntime?.applyHostUpdate(kind: "local-graph-ids", payload: payload)
            } catch {
                logger.error(
                    "Could not relay local graph identifiers into LG: "
                        + String(describing: error)
                )
                #if DEBUG
                print("LOGSEQ_LG_PATCH_ERROR source=local-graph-ids error=\(error)")
                #endif
            }
        }
    }

    public var databasePath: String {
        Self.localDatabasePath
    }

    fileprivate nonisolated static var localDatabasePath: String {
        URL.documentsDirectory
            .appendingPathComponent("logseq.sqlite")
            .path
    }

    private static let startupLogger = os.Logger(subsystem: "com.logseq.logseq", category: "startup")
    private var launchOriginUptime: TimeInterval = ProcessInfo.processInfo.systemUptime

    func markStartupOrigin(_ origin: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        launchOriginUptime = origin
    }

    func logStartupStage(_ stage: String, since stageStart: TimeInterval? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        let sinceLaunchMs = Int(((now - launchOriginUptime) * 1000.0).rounded())
        if let stageStart {
            let elapsedMs = Int(((now - stageStart) * 1000.0).rounded())
            Self.startupLogger.info("LOGSEQ_STARTUP_METRIC stage=\(stage, privacy: .public) elapsed_ms=\(elapsedMs) since_launch_ms=\(sinceLaunchMs)")
        } else {
            Self.startupLogger.info("LOGSEQ_STARTUP_METRIC stage=\(stage, privacy: .public) since_launch_ms=\(sinceLaunchMs)")
        }
    }

    public func startLGRenderer() {
        guard !didStartLGRenderer else { return }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            // Queue initial host updates before starting LGRuntime so they are
            // applied synchronously while coalescesCommits is disabled instead
            // of triggering four separate async patch cycles during first mount.
            try lgRuntime.applyHostUpdate(
                kind: "graph-loading",
                payload: !didApplyLocalLaunchResult ? "true" : "false"
            )
            try lgRuntime.applyHostUpdate(
                kind: "settings",
                payload: try Self.settingsHostPayload()
            )
            let persistedDraft = UserDefaults.standard.string(
                forKey: "logseq.composerDraft"
            ) ?? ""
            if !persistedDraft.isEmpty {
                let persistedDraftData = try JSONEncoder().encode(persistedDraft)
                try lgRuntime.applyHostUpdate(
                    kind: "composer-draft",
                    payload: String(data: persistedDraftData, encoding: .utf8) ?? "\"\""
                )
            }
            try lgRuntime.start(
                platformCode: Self.lgPlatformCode,
                authenticationCode: Self.authenticationCode(authentication.state)
            )
            didStartLGRenderer = true
            logStartupStage("renderer.lg_start.done", since: started)
        } catch {
            logger.error("Could not start LG renderer: \(String(describing: error))")
            #if DEBUG
            print("LOGSEQ_LG_PATCH_ERROR source=start error=\(error)")
            #endif
        }
    }

    public func runLGApplication() async {
        guard !didStartLGApplication else { return }
        didStartLGApplication = true
        logStartupStage("app.run.start")
        startLGRenderer()
        let opensWidgetBlock = initialWidgetURL != nil
        // A cached widget target can render while authentication restores.
        if !opensWidgetBlock {
            let authStart = ProcessInfo.processInfo.systemUptime
            await waitForAuthenticationRestore()
            logStartupStage("app.auth_restore.done", since: authStart)
            publishAuthenticationState()
        }
        await waitForLocalLaunchLoad()
        logStartupStage("app.local_launch.applied")
        if let session = LGUISessionStore.load() {
            do {
                try lgRuntime.applyHostUpdate(kind: "restore-ui-session", payload: session)
                await lgRuntime.waitForQueuedPatches()
            } catch {
                logger.error("Could not restore UI session: \(error)")
            }
        }
        if let url = initialWidgetURL {
            let opened = await openSharedLink(SharedDeepLink(url), id: UUID().uuidString.lowercased())
            await lgRuntime.waitForQueuedPatches()
            initialWidgetURL = nil
            widgetLaunchPresentation.isOpeningBlock = false
            if !opened {
                widgetTaskError = String(localized: "The linked block could not be opened.")
            }
        }
        isLGApplicationReady = true
        presentPendingQuickAction()
        if opensWidgetBlock {
            await waitForAuthenticationRestore()
            publishAuthenticationState()
        }
        await resumeLGApplication()
        // A successful graph bootstrap loads the sidebar as part of its projection.
        if !didResumeCurrentActivation, let graphID = store.snapshot.selectedGraphId {
            let sidebarStart = ProcessInfo.processInfo.systemUptime
            await store.loadLaunchSidebar(graphID: graphID)
            logStartupStage("app.load_sidebar.done", since: sidebarStart)
        }
        didFinishLaunchWork = true
        logStartupStage("app.launch_work.done")
        if pendingTaskReminder != nil { requestTaskReminderRefresh() }
        deliverPendingDiscussionPush()
        await store.runPendingSyncLoop()
    }

    public func startAuthenticationRestore() {
        guard authenticationRestoreTask == nil else { return }
        authenticationRestoreTask = Task { [weak self] in
            guard let self else { return }
            await authentication.restore()
        }
    }

    private func waitForAuthenticationRestore() async {
        startAuthenticationRestore()
        await authenticationRestoreTask?.value
    }

    private static func authenticationCode(_ state: LogseqAuthenticationState) -> Int {
        switch state {
        case .restoring: 0
        case .signedOut: 1
        case .signingIn: 2
        case .signedIn: 3
        case .signingOut: 4
        }
    }

    public func resumeLGApplication() async {
        guard isLGApplicationReady, !isResumingLGApplication else { return }
        processSharedCaptures()
        guard authentication.state == .signedIn else { return }
        guard !didResumeCurrentActivation else { return }
        isResumingLGApplication = true
        defer { isResumingLGApplication = false }
        if (store.snapshot.selectedGraphId ?? "").isEmpty && (store.snapshot.graphs ?? []).isEmpty {
            try? lgRuntime.applyHostUpdate(kind: "graph-loading", payload: "true")
            await lgRuntime.waitForQueuedPatches()
        }
        let connected = await graphLifecycle.connectStoredGraph()
        try? lgRuntime.applyHostUpdate(kind: "push-preference", payload: LGDiscussionPush.shared.preferencePayload)
        if LGDiscussionPush.shared.preferences.enabled {
            Task {
                if let token = try? await authentication.apiToken() {
                    try? await LGDiscussionPush.shared.refresh(sessionToken: token)
                }
                try? lgRuntime.applyHostUpdate(kind: "push-preference", payload: LGDiscussionPush.shared.preferencePayload)
            }
        }
        do {
            try lgRuntime.applyHostUpdate(kind: "graph-loading", payload: "false")
        } catch {
            logger.error(
                "Could not finish LG graph catalog loading: "
                    + String(describing: error)
            )
        }
        if !connected {
            logger.error("Could not restore the stored graph connection")
        } else {
            didResumeCurrentActivation = true
        }
    }

    public func openDiscussionPush(graphID: String, eventID: String) {
        guard UUID(uuidString: graphID) != nil, UUID(uuidString: eventID) != nil else { return }
        pendingDiscussionPush = try? JSONEncoder().encode(["graphId": graphID, "eventId": eventID])
        deliverPendingDiscussionPush()
    }

    func refreshTaskNotificationPermission() async {
        let blocked = await taskReminders.notificationsBlocked()
        try? lgRuntime.applyHostUpdate(kind: "task-notifications-blocked", payload: blocked ? "true" : "false")
    }

    func publishBackgroundRefreshStatus() {
        #if os(iOS)
        let status = UIApplication.shared.backgroundRefreshStatus
        let payload: String
        if status == .restricted {
            payload = "restricted"
        } else if ProcessInfo.processInfo.isLowPowerModeEnabled {
            payload = "low-power"
        } else if status == .denied {
            payload = "denied"
        } else {
            payload = "available"
        }
        try? lgRuntime.applyHostUpdate(kind: "background-refresh", payload: payload)
        #endif
    }

    func requestTaskReminderRefresh() {
        guard taskReminderRefresh == nil else { return }
        taskReminderRefresh = Task {
            try? await Task.sleep(for: .milliseconds(300))
            taskReminderRefresh = nil
            await refreshTaskReminders()
            await deliverPendingTaskReminder()
        }
    }

    private func refreshTaskReminders() async {
        guard authentication.state != .signedOut,
              let graph = store.snapshot.selectedGraphId,
              store.snapshot.isGraphUnlocked != false else {
            appleReminders.useGraph(nil, applyResponse: { _ in })
            return
        }
        appleReminders.useGraph(graph) { [weak self] response in
            try self?.lgRuntime.applyCoreResponse(response)
            self?.requestTaskReminderRefresh()
        }
        await taskReminders.refresh(
            graphID: graph, automatic: UserDefaults.standard.bool(forKey: TaskReminderCoordinator.automaticSetting)
        ).value
    }

    public func openTaskReminder(graphID: String, taskID: String) {
        guard UUID(uuidString: graphID) != nil, UUID(uuidString: taskID) != nil else { return }
        pendingTaskReminder = (graphID, taskID)
        requestTaskReminderRefresh()
    }

    private func deliverPendingTaskReminder() async {
        guard didFinishLaunchWork, authentication.state != .signedOut,
              let reminder = pendingTaskReminder else { return }
        if store.snapshot.selectedGraphId != reminder.graph {
            pendingTaskReminder = nil
            guard LogseqGraphLocalStorage.isDownloaded(databasePath: databasePath, graphID: reminder.graph) else { return }
            let opened = await graphLifecycle.execute(LGEffect(id: 0, kind: "open-graph", text: reminder.graph))
            guard opened.succeeded, pendingTaskReminder == nil else { return }
            pendingTaskReminder = reminder
        }
        guard store.snapshot.selectedGraphId == reminder.graph,
              let projection = await TaskReminderCoordinator.projection(graphID: reminder.graph) else { return }
        guard store.snapshot.selectedGraphId == reminder.graph,
              pendingTaskReminder?.graph == reminder.graph, pendingTaskReminder?.task == reminder.task else { return }
        pendingTaskReminder = nil
        guard projection.tasks.contains(where: { $0.uuid == reminder.task }),
              let data = try? JSONEncoder().encode(reminder.task) else { return }
        try? lgRuntime.applyHostUpdate(kind: "open-node", payload: String(decoding: data, as: UTF8.self))
    }

    private func deliverPendingDiscussionPush() {
        guard didFinishLaunchWork, authentication.state == .signedIn,
              let pendingDiscussionPush else { return }
        self.pendingDiscussionPush = nil
        try? lgRuntime.applyHostUpdate(kind: "open-pushed-discussion",
            payload: String(decoding: pendingDiscussionPush, as: UTF8.self))
    }

    func refreshLocalJournalDay() async {
        guard isLGApplicationReady, let graphID = store.snapshot.selectedGraphId,
              store.snapshot.isGraphUnlocked != false else { return }
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let key = graphID + ":" + TimeZone.current.identifier + ":" + String(day)
        guard refreshedJournalDay != key else { return }
        let response = await LogseqCore.callAsync(LogseqRPCRequest(method: "snapshot", params: LogseqRPCParams(action: nil)))
        do {
            let envelope = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
            guard envelope?["ok"] as? Bool == true else { return }
            try lgRuntime.applyCoreResponse(response)
            refreshedJournalDay = key
        } catch { logger.error("Could not refresh today's journal: " + String(describing: error)) }
    }

    public func pauseLGApplication() {
        if isLGApplicationReady {
            initialWidgetURLAwaitingDelivery = nil
            do {
                try lgRuntime.applyHostUpdate(kind: "save-ui-session", payload: "null")
            } catch {
                logger.error("Could not preserve UI session: \(error)")
            }
        }
        didResumeCurrentActivation = false
    }

    public func setNetworkAvailable(_ available: Bool) async {
        await syncCoordinator.setNetworkAvailable(available)
    }

    public func publishAuthenticationState() {
        if authentication.state == .signedOut {
            didResumeCurrentActivation = false
            taskReminders.clear()
        }
        do {
            try lgRuntime.applyHostUpdate(
                kind: "authentication",
                payload: try authenticationHostPayload()
            )
        } catch {
            logger.error(
                "Could not publish authentication state to LG: "
                    + String(describing: error)
            )
        }
    }

    private func authenticationHostPayload() throws -> String {
        let payload = AuthenticationHostPayload(
            state: authentication.state.rawValue,
            errorMessage: authentication.errorMessage
        )
        return String(data: try JSONEncoder().encode(payload), encoding: .utf8) ?? "{}"
    }

    private static func settingsHostPayload() throws -> String {
        let defaults = UserDefaults.standard
        let rawTabs = defaults.string(forKey: "logseq.mobile.sidebarTabs") ?? ""
        let payload = SettingsHostPayload(
            appearance: defaults.string(forKey: "logseq.appearance") ?? "system",
            darkTheme: LogseqDarkTheme(storedValue: defaults.string(forKey: LogseqDarkTheme.storageKey)).rawValue,
            language: LogseqSettingsPolicy.normalizedLanguageID(
                defaults.string(forKey: "logseq.language") ?? "system"
            ),
            systemLanguage: Locale.preferredLanguages.first ?? "en",
            spellCheck: defaults.object(forKey: "logseq.editor.spellCheck") as? Bool ?? true,
            autoCorrection: defaults.object(forKey: "logseq.editor.autoCorrection") as? Bool
                ?? true,
            automaticTaskReminders: defaults.bool(forKey: TaskReminderCoordinator.automaticSetting),
            sidebarTabs: rawTabs.isEmpty
                ? []
                : rawTabs.split(separator: ",").map { value in String(value) },
            baseURL: LogseqSettingsPolicy.storedBaseURL(in: defaults),
            version: LogseqSettingsPolicy.version,
            revision: LogseqSettingsPolicy.revision
        )
        return String(data: try JSONEncoder().encode(payload), encoding: .utf8) ?? "{}"
    }

    private static func copyText(_ text: String) {
        UIPasteboard.general.string = text
    }

    private static func performHaptic(_ style: String?) {
        if style == "selection" {
            UISelectionFeedbackGenerator().selectionChanged()
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private static var lgPlatformCode: Int {
        2
    }

    public func startLocalLaunchLoad() {
        guard localLaunchResult == nil else { return }
        let graphID = UserDefaults.standard.string(forKey: "logseq.selectedGraphId") ?? ""
        let databasePath = databasePath
        let baseURL = LogseqSettingsPolicy.storedBaseURL()
        localLaunchResult = {
            func configureGraph() {
                let payloadObject: [String: Any] = [
                    "baseUrl": baseURL,
                    "graphId": graphID,
                    "token": ""
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: payloadObject),
                      let payload = String(data: data, encoding: .utf8) else { return }
                _ = LogseqStore.callForLaunch(
                    LogseqRPCRequest(
                        method: "dispatch",
                        params: LogseqRPCParams(action: "configure", payload: payload)
                    )
                )
            }

            func openGraph(isEncrypted: Bool, graphName: String) -> String? {
                guard !graphID.isEmpty else { return nil }
                guard let graphDirectory = try? LogseqGraphLocalStorage.prepareDirectoryURL(
                    databasePath: databasePath,
                    graphID: graphID,
                    graphName: graphName
                ) else { return nil }
                let payloadObject: [String: Any] = [
                    "graphId": graphID,
                    "activePath": graphDirectory.appendingPathComponent("graph.sqlite").path,
                    "checkpointPath": graphDirectory.appendingPathComponent("sync.checkpoint").path,
                    "isEncrypted": isEncrypted
                ]
                guard let payloadData = try? JSONSerialization.data(withJSONObject: payloadObject),
                      let payload = String(data: payloadData, encoding: .utf8) else { return nil }
                let response = LogseqStore.callForLaunch(
                    LogseqRPCRequest(
                        method: "dispatch",
                        params: LogseqRPCParams(action: "openGraph", payload: payload)
                    )
                )
                return response
            }

            let catalogResponse = LogseqStore.callForLaunch(
                LogseqRPCRequest(
                    method: "open",
                    params: LogseqRPCParams(action: nil, path: databasePath)
                )
            )
            configureGraph()
            let catalog = catalogResponse.data(using: .utf8).flatMap {
                try? JSONDecoder().decode(LogseqRPCResponse.self, from: $0)
            }
            let catalogGraphs = catalog?.result?.graphs ?? []
            let catalogGraphIDs = catalogGraphs.map(\.id)
            guard !graphID.isEmpty, catalog != nil else {
                return LocalLaunchResult(
                    catalogResponse: catalogResponse,
                    catalogGraphIDs: catalogGraphIDs,
                    graphResponse: nil,
                    isEncrypted: nil
                )
            }
            let selectedGraph = catalogGraphs.first(where: { $0.id == graphID })
            let isEncrypted = selectedGraph?.isEncrypted ?? false
            let graphResponse = openGraph(isEncrypted: isEncrypted, graphName: selectedGraph?.name ?? "Graph")
            return LocalLaunchResult(
                catalogResponse: catalogResponse,
                catalogGraphIDs: catalogGraphIDs,
                graphResponse: graphResponse,
                isEncrypted: isEncrypted
            )
        }()
        applyLocalLaunchResultWhenReady()
    }

    public func waitForLocalLaunchLoad() async {
        startLocalLaunchLoad()
        applyLocalLaunchResultWhenReady()
    }

    private func applyLocalLaunchResultWhenReady() {
        guard let result = localLaunchResult,
              !didApplyLocalLaunchResult else { return }
        didApplyLocalLaunchResult = true
        applyLocalGraphIDsToLG(from: result.catalogGraphIDs)
        if let isEncrypted = result.isEncrypted {
            UserDefaults.standard.set(isEncrypted, forKey: "logseq.selectedGraphEncrypted")
        }
        if let graphResponse = result.graphResponse {
            store.applyLaunchResponse(
                graphResponse,
                actionName: "openGraph",
                databasePath: databasePath,
                loadSidebar: false
            )
        } else {
            store.applyLaunchResponse(
                result.catalogResponse,
                actionName: "open",
                databasePath: databasePath
            )
        }
        if lgRuntime.isStarted, result.graphResponse != nil {
            do {
                try lgRuntime.applyHostUpdate(kind: "graph-loading", payload: "false")
            } catch {
                logger.error(
                    "Could not finish LG graph loading: " + String(describing: error)
                )
            }
        }
        drainSharedCapturesIfReady()
    }

    private func applyLocalGraphIDsToLG(from catalogGraphIDs: [String]) {
        let graphIDs = catalogGraphIDs.filter { graphID in
            LogseqGraphLocalStorage.isDownloaded(
                databasePath: databasePath,
                graphID: graphID
            )
        }
        guard let payloadData = try? JSONEncoder().encode(graphIDs),
              let payload = String(data: payloadData, encoding: .utf8)
        else { return }
        do {
            try lgRuntime.applyHostUpdate(kind: "local-graph-ids", payload: payload)
        } catch {
            logger.error("Could not project local graphs into LG: \(String(describing: error))")
        }
    }

    private var pendingQuickAction: String?

    private func presentPendingQuickAction() {
        guard isLGApplicationReady, let action = pendingQuickAction else { return }
        pendingQuickAction = nil
        do {
            let data = try JSONEncoder().encode(action)
            try lgRuntime.applyHostUpdate(kind: "open-quick-action", payload: String(decoding: data, as: UTF8.self))
        } catch {
            logger.error("Could not open quick action: \(error)")
        }
    }

    public func prepareInitialWidgetLink(_ url: URL) {
        guard !isLGApplicationReady, initialWidgetURL == nil,
              SharedDeepLink(url).opensWidgetBlock else { return }
        initialWidgetURL = url
        initialWidgetURLAwaitingDelivery = url
        widgetLaunchPresentation.isOpeningBlock = true
    }

    public func acceptSharedCaptureURL(_ url: URL) {
        prepareInitialWidgetLink(url)
        // SwiftUI can forward the scene's launch URL after the initial route is visible.
        if url == initialWidgetURL || url == initialWidgetURLAwaitingDelivery {
            initialWidgetURLAwaitingDelivery = nil
            return
        }
        // The lock-screen activity brings the existing recording back into view.
        if url.scheme == "logseq", url.host == "audio", presentationCoordinator.attachmentService == .audio {
            return
        }
        SharedCaptureInbox.shared.enqueue(SharedCaptureItem(
            id: UUID().uuidString.lowercased(), kind: .deepLink, captureLink: SharedDeepLink(url)
        ))
        drainSharedCapturesIfReady()
    }

    public func acceptSharedText(_ text: String) {
        SharedCaptureInbox.shared.enqueueText(text)
        drainSharedCapturesIfReady()
    }

    public func acceptSharedAsset(
        title: String,
        assetType: String,
        size: Int,
        checksum: String,
        stagedFileName: String
    ) {
        let asset = SharedCaptureAsset(
            title: title,
            assetType: assetType,
            size: size,
            checksum: checksum,
            stagedFileName: stagedFileName
        )
        SharedCaptureInbox.shared.enqueue(.asset(
            id: UUID().uuidString.lowercased(),
            asset: asset
        ))
        drainSharedCapturesIfReady()
    }

    public func processSharedCaptures() {
        drainSharedCapturesIfReady()
    }

    public func setWidgetTaskStatus(
        graphId: String,
        uuid: String,
        expectedStatusUuid: String,
        statusUuid: String
    ) async -> Bool {
        await waitForLocalLaunchLoad()
        let saved = await store.setWidgetTaskStatus(
            graphId: graphId, uuid: uuid, expectedStatusUuid: expectedStatusUuid, statusUuid: statusUuid
        )
        await widgetContent.refresh()
        if saved { LogseqBackgroundRefresh.syncNow(trigger: .widget) }
        return saved
    }

    public func refreshRandomBlocksWidget() async {
        await waitForLocalLaunchLoad()
        await widgetContent.refresh(forceRandomReload: true)
    }

    public func resumePendingWidgetRefresh() {
        widgetContent.protectedDataDidBecomeAvailable()
    }

    private func drainSharedCapturesIfReady() {
        guard didApplyLocalLaunchResult, isLGApplicationReady, !isOpeningInitialWidgetBlock,
              sharedCaptureTask == nil else { return }
        sharedCaptureTask = Task { [weak self] in
            guard let self else { return }
            await SharedCaptureProcessor.process(inbox: SharedCaptureInbox.shared) { item in
                switch item.kind {
                case .text:
                    guard let text = item.captureText else { return true }
                    return await self.store.captureSharedText(text, id: item.id)
                case .payload:
                    guard let payload = item.capturePayload else { return true }
                    return await self.store.captureShared(text: payload.text, title: payload.title, url: payload.url, id: item.id)
                case .deepLink:
                    guard let link = item.captureLink else { return true }
                    return await self.openSharedLink(link, id: item.id)
                case .asset:
                    guard let asset = item.captureAsset else { return true }
                    guard let graphID = self.store.snapshot.selectedGraphId, !graphID.isEmpty else { return false }
                    return await self.captureSharedAsset(asset, id: item.id, graphID: graphID)
                }
            }
            self.sharedCaptureTask = nil
        }
    }

    private func captureSharedAsset(
        _ asset: SharedCaptureAsset, id: String, graphID: String
    ) async -> Bool {
        let graphDirectory = LogseqGraphLocalStorage.directoryURL(databasePath: databasePath, graphID: graphID)
        guard let imported = try? SharedCaptureAssetImporter.importAsset(
            asset,
            sharedDirectory: SharedCaptureStorage.sharedDirectory,
            documentsDirectory: graphDirectory
        ) else { return false }
        let file = graphDirectory.appendingPathComponent(imported.localPath)
        let dimensions = AssetPresentationPolicy.kind(assetType: imported.assetType, localPath: file.path) == .image
            ? LGImageDimensions.read(at: file) : nil
        return await store.captureSharedAsset(
            id: id,
            title: imported.title,
            assetType: imported.assetType,
            assetSize: imported.size,
            assetChecksum: imported.checksum,
            localPath: imported.localPath,
            imageDimensions: dimensions,
            graphID: graphID
        )
    }

    private func openSharedLink(_ original: SharedDeepLink, id: String) async -> Bool {
        var link = original
        link.uuid = id
        guard let data = try? JSONEncoder().encode(link) else { return false }
        let payload = String(decoding: data, as: UTF8.self)
        guard await store.handleDeepLink(payload) else {
            return acknowledgeRejectedWidgetLink(link.opensWidgetBlock)
        }
        if let graphID = store.deepLinkGraphId {
            if isOpeningInitialWidgetBlock { await waitForAuthenticationRestore() }
            let opened = await graphLifecycle.execute(LGEffect(id: 0, kind: "open-graph", text: graphID))
            guard opened.succeeded else { return false }
            guard await store.handleDeepLink(payload) else {
                return acknowledgeRejectedWidgetLink(link.opensWidgetBlock)
            }
            guard store.deepLinkGraphId == nil else { return false }
        }
        if let uuid = store.deepLinkNodeUuid {
            guard let encoded = try? JSONEncoder().encode(uuid) else { return false }
            do { try lgRuntime.applyHostUpdate(kind: "open-node", payload: String(decoding: encoded, as: UTF8.self)) }
            catch { return false }
        }
        if let action = store.deepLinkQuickAction {
            pendingQuickAction = action
            presentPendingQuickAction()
        }
        return true
    }

    private func acknowledgeRejectedWidgetLink(_ isWidgetLink: Bool) -> Bool {
        guard isWidgetLink, let error = store.lastError else { return false }
        switch error.code {
        case "invalid_deep_link", "outliner_effect_failed", "outliner_command_failed":
            widgetTaskError = error.message
            return true
        default:
            return false
        }
    }

    public func openStore() {
        store.open(path: databasePath)
    }

    public func syncFromStoredConnection() async -> Bool {
        await waitForLocalLaunchLoad()
        let defaults = UserDefaults.standard
        let baseURL = LogseqSettingsPolicy.storedBaseURL(in: defaults)
        guard let graphID = defaults.string(forKey: "logseq.selectedGraphId"), !graphID.isEmpty else {
            logger.backgroundSync("Background sync skipped reason=no-selected-graph")
            return false
        }
        let token: String
        do {
            token = try await authentication.apiToken()
        } catch LogseqAuthenticationError.notSignedIn {
            logger.backgroundSync("Background sync skipped reason=no-access-token")
            return false
        } catch {
            if !Task.isCancelled {
                logger.backgroundSync("Background sync failed stage=refresh-access-token code=\((error as NSError).code)")
            }
            return false
        }
        await store.configureAndSelectGraph(
            baseURL: baseURL,
            token: token,
            selectedGraphID: graphID,
            refreshGraphCatalog: false
        )
        guard store.lastError == nil else {
            logger.backgroundSync("Background sync failed stage=configure-graph")
            return false
        }
        let isEncrypted = store.snapshot.graphs?.first(where: { $0.id == graphID })?.isEncrypted ?? false
        if isEncrypted && store.snapshot.isGraphUnlocked != true {
            logger.backgroundSync("Background sync skipped reason=graph-locked")
            return false
        }
        guard await store.bootstrapSelectedGraph(
            graphID: graphID,
            baseURL: baseURL,
            accessToken: token,
            allowSnapshotDownload: false,
            isEncrypted: isEncrypted
        ) else {
            logger.backgroundSync("Background sync failed stage=open-local-graph")
            return false
        }
        guard store.graphSyncAllowed else { return false }
        _ = await store.runGraphEventsOnce(
            graphID: graphID,
            baseURL: baseURL,
            accessToken: token,
            stopAfterFirstFrame: true
        )
        return store.lastError == nil && store.syncError == nil
    }

    public func runExclusiveBackgroundSync() async -> Bool {
        await syncCoordinator.runBackground { [self] in
            await waitForLocalLaunchLoad()
            guard !Task.isCancelled else { return false }
            widgetContent.requestBackgroundRefresh()
            let synced = await syncFromStoredConnection()
            guard !Task.isCancelled else { return false }
            // The persisted projection can change without a new server cursor.
            // The core reuses the widget snapshot if its database is unchanged.
            widgetContent.requestBackgroundRefresh()
            await widgetContent.waitForPendingRefresh()
            if synced && !Task.isCancelled { await refreshTaskReminders() }
            return synced
        }
    }

    public func cancelBackgroundSync() async {
        await syncCoordinator.cancelBackground()
    }
}

struct LogseqCognitoConfiguration: Decodable {
    let region: String
    let userPoolId: String
    let appClientId: String

    static func load() -> LogseqCognitoConfiguration {
        guard
            let url = Bundle.module.url(forResource: "logseq-auth", withExtension: "json"),
            let data = try? Data(contentsOf: url),
            let configuration = try? JSONDecoder().decode(LogseqCognitoConfiguration.self, from: data)
        else {
            return LogseqCognitoConfiguration(
                region: "",
                userPoolId: "",
                appClientId: ""
            )
        }
        return configuration
    }
}

@MainActor public enum LogseqJournalShortcutCapture {
    public struct Graph: Decodable, Identifiable, Sendable {
        public let id: String
        public let name: String
    }

    private struct Response<Value: Decodable>: Decodable {
        let ok: Bool
        let result: Value?
    }

    private static let lastGraphKey = "logseq.lastShortcutCaptureGraphId"
    private static let selectedGraphKey = "logseq.selectedGraphId"

    public static func availableGraphs() async -> [Graph] {
        let catalogPath = LogseqLogseqRuntime.localDatabasePath
        let response = await call("shortcutGraphs", ["catalogPath": catalogPath])
        let graphs = (try? JSONDecoder().decode(Response<[Graph]>.self, from: response))?.result ?? []
        return graphs.filter { LogseqGraphLocalStorage.isDownloaded(databasePath: catalogPath, graphID: $0.id) }
    }

    public static func defaultGraph(in graphs: [Graph]) -> Graph? {
        let defaults = UserDefaults.standard
        for key in [lastGraphKey, selectedGraphKey] {
            if let id = defaults.string(forKey: key), let graph = graphs.first(where: { $0.id == id }) {
                return graph
            }
        }
        return graphs.count == 1 ? graphs.first : nil
    }

    public static func captureText(_ text: String, task: Bool, graphID: String?) async -> Bool {
        await capture("captureLocalShortcutText", graphID: graphID, fields: ["text": text, "task": task])
    }

    #if os(iOS)
    public static func openCamera(graphID: String?) async -> Bool {
        guard let target = await targetGraph(graphID) else { return false }
        let coordinator = LogseqLogseqRuntime.shared.presentationCoordinator
        guard coordinator.shortcutCameraGraph == nil else { return false }
        coordinator.shortcutCameraGraph = target
        return true
    }
    #endif

    public static func capturePhoto(
        _ data: Data, title: String, contentType: String, graphID: String?
    ) async -> Bool {
        let directory = SharedCaptureStorage.sharedDirectory
        guard let asset = try? SharedCaptureAssetStager.stage(
            data: data, title: title, contentType: contentType, sharedDirectory: directory
        ) else { return false }
        let file = directory.appendingPathComponent(asset.stagedFileName)
        defer { try? FileManager.default.removeItem(at: file) }
        var fields: [String: Any] = [
            "title": asset.title, "assetType": asset.assetType, "assetSize": asset.size,
            "assetChecksum": asset.checksum, "localPath": file.path
        ]
        if let dimensions = LGImageDimensions.read(at: file) {
            fields["imageDimensions"] = ["width": dimensions.width, "height": dimensions.height]
        }
        return await capture("captureLocalShortcutPhoto", graphID: graphID, fields: fields)
    }

    private static func targetGraph(_ graphID: String?) async -> Graph? {
        let graphs = await availableGraphs()
        if let graphID {
            return graphs.first { $0.id == graphID }
        }
        return defaultGraph(in: graphs)
    }

    private static func capture(_ action: String, graphID: String?, fields: [String: Any]) async -> Bool {
        guard let target = await targetGraph(graphID) else { return false }
        let catalogPath = LogseqLogseqRuntime.localDatabasePath
        let directory = LogseqGraphLocalStorage.directoryURL(
            databasePath: catalogPath, graphID: target.id, graphName: target.name
        )
        var payload = fields
        payload["uuid"] = UUID().uuidString.lowercased()
        payload["graphId"] = target.id
        payload["catalogPath"] = catalogPath
        payload["baseUrl"] = LogseqSettingsPolicy.storedBaseURL()
        payload["token"] = try? await CognitoTokenStore().load()?.idToken
        payload["activePath"] = directory.appendingPathComponent("graph.sqlite").path
        payload["checkpointPath"] = directory.appendingPathComponent("sync.checkpoint").path
        let response = await call(action, payload)
        struct Outcome: Decodable { let ok: Bool }
        guard (try? JSONDecoder().decode(Outcome.self, from: response))?.ok == true else { return false }
        let defaults = UserDefaults.standard
        defaults.set(target.id, forKey: lastGraphKey)
        if target.id == defaults.string(forKey: selectedGraphKey) { LogseqBackgroundRefresh.syncNow(trigger: .widget) }
        return true
    }

    private static func call(_ action: String, _ fields: [String: Any]) async -> Data {
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return Data() }
        let response = await LogseqCore.callAsync(LogseqRPCRequest(
            method: "dispatch",
            params: LogseqRPCParams(action: action, payload: String(decoding: data, as: UTF8.self))
        ))
        return Data(response.utf8)
    }
}

public enum LogseqBackgroundRefresh {
    public static let identifier = "com.logseq.logseq.refresh"

    fileprivate enum Trigger: String {
        case appBackground = "app-background"
        case widget
    }

    @MainActor public static func syncNow() {
        syncNow(trigger: .appBackground)
    }

    @MainActor fileprivate static func syncNow(trigger: Trigger) {
        #if os(iOS)
        BackgroundSyncExecution(trigger: trigger).start()
        #endif
    }

    @MainActor private static func runOnce() async -> Bool {
        await LogseqLogseqRuntime.shared.runExclusiveBackgroundSync()
    }

    public static func register() {
        #if os(iOS)
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            handle(task)
        }
        logger.backgroundSync("Background sync registration trigger=scheduled-refresh accepted=\(registered)")
        #endif
    }

    public static func schedule(after seconds: TimeInterval = 300) {
        #if os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: seconds)
        do {
            try BGTaskScheduler.shared.submit(request)
            logger.backgroundSync("Background sync scheduled trigger=scheduled-refresh earliestDelaySeconds=\(seconds)")
        } catch let error as BGTaskScheduler.Error where error.code == .unavailable {
            logger.backgroundSync("Background sync scheduling unavailable trigger=scheduled-refresh")
        } catch {
            logger.backgroundSync("Background sync scheduling failed trigger=scheduled-refresh code=\((error as NSError).code)", level: .error)
        }
        #endif
    }

    #if os(iOS)
    private static func handle(_ task: BGTask) {
        logger.backgroundSync("Background sync started trigger=scheduled-refresh")
        schedule()
        let completion = BackgroundTaskCompletion()
        let refreshTask = Task {
            let success = await runOnce()
            await completion.finish(success: success) { result in
                logger.backgroundSync("Background sync finished trigger=scheduled-refresh reportedSuccess=\(result)")
                task.setTaskCompleted(success: result)
            }
        }
        task.expirationHandler = {
            Task { @MainActor in
                refreshTask.cancel()
                completion.finish(success: false) { result in
                    logger.backgroundSync("Background sync expired trigger=scheduled-refresh")
                    task.setTaskCompleted(success: result)
                }
                await LogseqLogseqRuntime.shared.cancelBackgroundSync()
            }
        }
    }
    #endif
}

#if os(iOS)
@MainActor private final class BackgroundSyncExecution {
    private let trigger: LogseqBackgroundRefresh.Trigger
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var syncTask: Task<Void, Never>?

    init(trigger: LogseqBackgroundRefresh.Trigger) {
        self.trigger = trigger
    }

    func start() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Logseq graph sync") { [weak self] in
            self?.expire()
        }
        logger.backgroundSync("Background sync started trigger=\(trigger.rawValue) assertionGranted=\(identifier != .invalid)")
        syncTask = Task { [self] in
            let success = await LogseqLogseqRuntime.shared.runExclusiveBackgroundSync()
            if !Task.isCancelled {
                logger.backgroundSync("Background sync finished trigger=\(trigger.rawValue) reportedSuccess=\(success)")
            }
            finish()
        }
    }

    private func expire() {
        logger.backgroundSync("Background sync expired trigger=\(trigger.rawValue)")
        syncTask?.cancel()
        // Relinquish the iOS assertion before awaiting potentially slow network cleanup.
        finish()
        Task {
            await LogseqLogseqRuntime.shared.cancelBackgroundSync()
        }
    }

    private func finish() {
        syncTask = nil
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
#endif

/// Global application delegate functions.
///
/// These functions can update a shared observable object to communicate app state changes to interested views.
public final class LogseqAppDelegate : Sendable {
    public static let shared = LogseqAppDelegate()

    private init() {
    }

    @MainActor public func onInit() {
        let initStart = ProcessInfo.processInfo.systemUptime
        LogseqCore.shared.warmUp()
        #if os(iOS)
        LogseqCrashReporting.start()
        Task { @MainActor in
            RecordingLiveActivity.dismissStaleActivities()
        }
        #endif
        let runtime = LogseqLogseqRuntime.shared
        runtime.markStartupOrigin(initStart)
        runtime.logStartupStage("init.crash_and_runtime.done", since: initStart)
        let localStart = ProcessInfo.processInfo.systemUptime
        runtime.startLocalLaunchLoad()
        runtime.logStartupStage("init.local_launch_load.done", since: localStart)
        runtime.startAuthenticationRestore()
        let rendererStart = ProcessInfo.processInfo.systemUptime
        runtime.startLGRenderer()
        runtime.logStartupStage("init.start_lg_renderer.done", since: rendererStart)
        runtime.logStartupStage("init.total.done", since: initStart)
        logger.debug("onInit")
    }

    public func onLaunch() {
        logger.debug("onLaunch")
    }

    @MainActor public func onResume() {
        LogseqLogseqRuntime.shared.processSharedCaptures()
        Task { await LogseqLogseqRuntime.shared.resumeLGApplication() }
        logger.debug("onResume")
    }

    public func onPause() {
        Task { @MainActor in LogseqLogseqRuntime.shared.pauseLGApplication() }
        logger.debug("onPause")
    }

    public func onStop() {
        logger.debug("onStop")
    }

    public func onDestroy() {
        logger.debug("onDestroy")
    }

    public func onLowMemory() {
        logger.debug("onLowMemory")
    }
}

private struct LGJournalCalendarResponse: Decodable {
    struct Result: Decodable { let uuid: String }
    let ok: Bool
    let result: Result?
    let error: LogseqCoreError?
}
