import Foundation
@testable import Logseq
import LogseqModel

@main struct SyncSubscriptionStabilityCheck {
    @MainActor static func main() async throws {
        let coordinator = GraphSyncCoordinator()
        var starts = 0
        var pendingRequests = 0
        await coordinator.startForeground(graphID: "work") { _ in
            starts += 1
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
        }
        let handler = LGPlatformEffectHandler(
            saveSettings: { _ in }, runtimeLog: LogseqRuntimeLog(capacity: 1),
            signOut: {},
            syncPending: { pendingRequests += 1 },
            syncNow: { Task { await coordinator.kickForeground() } }
        )
        let executor = LGCoreEffectExecutor(platformEffect: { await handler.execute($0) })
        let runtime = LGRuntime(native: LGCoreNativeCaller(), effectExecutor: executor)
        try runtime.start(platformCode: 2, hostCode: 2, authenticationCode: 3)
        for connected in [false, true, true, false, true, true] {
            let snapshot = """
            {"apiVersion":1,"ok":true,"result":{"revision":1,"blocks":[],
            "graphName":"Work","selectedGraphId":"work","outlinerRows":[],
            "outlinerState":{"selectedBlockIds":[]},"syncConnected":\(connected),
            "hasPendingSemanticOperations":true}}
            """
            try runtime.applyCoreResponse(snapshot)
            await runtime.drainEffectsForTesting()
            try await Task.sleep(for: .milliseconds(30))
        }
        let automaticStarts = starts
        print("Automatic sync: subscriptions=\(automaticStarts), pending requests=\(pendingRequests)")
        guard automaticStarts == 1, pendingRequests > 0 else {
            await coordinator.stopForeground()
            throw failure("Automatic pending projections restarted the foreground subscription")
        }
        _ = await handler.execute(LGEffect(id: 99, kind: "sync-now", text: ""))
        try await Task.sleep(for: .milliseconds(30))
        await coordinator.stopForeground()
        guard starts == 2 else { throw failure("Explicit Sync now must still recover the subscription") }
        print("PASS: automatic pending sync preserves the subscription; manual Sync now can restart it")
        try await checkGraphCatalogLifecycle()
    }

    @MainActor static func checkGraphCatalogLifecycle() async throws {
        let field = "11111111-1111-4111-8111-111111111111"
        let other = "22222222-2222-4222-8222-222222222222"
        let tempDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lifecycle-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let defaults = UserDefaults.standard
        let previousSelected = defaults.object(forKey: "logseq.selectedGraphId")
        let previousBaseURL = defaults.object(forKey: "logseq.baseURL")
        defer {
            if let previousSelected { defaults.set(previousSelected, forKey: "logseq.selectedGraphId") }
            else { defaults.removeObject(forKey: "logseq.selectedGraphId") }
            if let previousBaseURL { defaults.set(previousBaseURL, forKey: "logseq.baseURL") }
            else { defaults.removeObject(forKey: "logseq.baseURL") }
        }
        let core = FakeLifecycleCore(graphID: field)
        let store = LogseqStore(call: { core.handle($0) })
        await store.openAndWait(path: tempDirectory.appendingPathComponent("logseq.sqlite").path)
        guard store.lastError == nil else { throw failure("first store open failed") }
        let neverCore = FakeLifecycleCore(graphID: field)
        let neverStore = LogseqStore(call: { neverCore.handle($0) })
        await neverStore.openAndWait(path: tempDirectory.appendingPathComponent("never-logseq.sqlite").path)
        guard neverStore.lastError == nil else { throw failure("second store open failed") }
        let provider = LifecycleAuthProvider(token: "synthetic-token")
        let authentication = LogseqAuthenticationStore(provider: provider)
        await authentication.restore()
        let coordinator = GraphSyncCoordinator()
        let lifecycle = LGGraphLifecycle(
            store: store, authentication: authentication,
            syncCoordinator: coordinator, databasePath: tempDirectory.appendingPathComponent("logseq.sqlite").path
        )
        let refresh = LGEffect(id: 1, kind: "refresh-graphs", text: "")
        func waitForBegins(_ core: FakeLifecycleCore, _ expected: Int) async -> Bool {
            for _ in 0..<100 {
                if core.begins == expected { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return core.begins == expected
        }

        // Direct control: opening starts one foreground operation; routine remote refresh does not restart or fetch a token.
        core.bootstrapAllowed = true
        let opened = await lifecycle.execute(LGEffect(id: 2, kind: "open-graph", text: field))
        guard opened.succeeded, await waitForBegins(core, 1) else { throw failure("open did not register foreground sync") }
        let remote = catalogPatch(selected: field, localOnly: false, unlocked: true, role: "manager")
        let tokenCallsBeforeRefresh = provider.tokenCalls
        await lifecycle.observeGraphCatalog(refresh, response: remote)
        try await Task.sleep(for: .milliseconds(20))
        guard core.begins == 1, provider.tokenCalls == tokenCallsBeforeRefresh else {
            throw failure("routine refresh restarted sync or fetched token")
        }

        // Failed and unrelated selected patches cannot alter the open graph.
        await lifecycle.observeGraphCatalog(refresh, response: failureResponse())
        await lifecycle.observeGraphCatalog(refresh, response: catalogPatch(selected: other, localOnly: true, unlocked: true, role: nil))
        try await Task.sleep(for: .milliseconds(20))
        guard core.begins == 1 else { throw failure("failed or unrelated patch changed sync") }

        // Omission cancels and awaits the open graph operation, cancels background, and stays stopped while local.
        let local = catalogPatch(selected: field, localOnly: true, unlocked: true, role: nil)
        await lifecycle.observeGraphCatalog(refresh, response: local)
        await coordinator.kickForeground()
        await coordinator.setNetworkAvailable(false)
        await coordinator.setNetworkAvailable(true)
        try await Task.sleep(for: .milliseconds(20))
        guard core.begins == 1 else { throw failure("local-only graph revived after omission") }

        // Regrant registers foreground sync again without reopening or rebooting the graph.
        await lifecycle.observeGraphCatalog(refresh, response: remote)
        guard await waitForBegins(core, 2) else { throw failure("regrant did not restart foreground sync") }

        // A locked patch stops the active subscription and blocks kick/connectivity revival.
        await lifecycle.observeGraphCatalog(
            refresh, response: catalogPatch(selected: field, localOnly: false, unlocked: false, role: "manager")
        )
        await coordinator.kickForeground()
        await coordinator.setNetworkAvailable(false)
        await coordinator.setNetworkAvailable(true)
        try await Task.sleep(for: .milliseconds(20))
        guard core.begins == 2 else { throw failure("locked graph stayed subscribed or revived") }

        // Regrant after locked unlock authority can register again; manual kick still works.
        await lifecycle.observeGraphCatalog(refresh, response: remote)
        guard await waitForBegins(core, 3) else { throw failure("unlocked regrant did not restart foreground sync") }
        await coordinator.kickForeground()
        guard await waitForBegins(core, 4) else { throw failure("manual kick stopped working after regrant") }

        // Explicit remote deletion still clears registration before waits and does not revive on a later catalog patch.
        await lifecycle.observeGraphCatalog(
            LGEffect(id: 3, kind: "delete-remote-graph", text: field), response: local
        )
        await lifecycle.observeGraphCatalog(refresh, response: remote)
        await coordinator.kickForeground()
        try await Task.sleep(for: .milliseconds(20))
        guard core.begins == 4 else { throw failure("deleted graph revived foreground sync") }
        await coordinator.stopForeground()

        // Never-registered local-only graph: opening has no foreground registration; regrant must register one.
        let neverCoordinator = GraphSyncCoordinator()
        let neverLifecycle = LGGraphLifecycle(
            store: neverStore, authentication: authentication,
            syncCoordinator: neverCoordinator, databasePath: tempDirectory.appendingPathComponent("never-logseq.sqlite").path
        )
        neverCore.bootstrapAllowed = false
        let localOpen = await neverLifecycle.execute(LGEffect(id: 4, kind: "open-graph", text: field))
        guard localOpen.succeeded, neverCore.begins == 0 else { throw failure("local-only open registered sync") }
        await neverLifecycle.observeGraphCatalog(
            refresh, response: catalogPatch(selected: field, localOnly: false, unlocked: false, role: nil)
        )
        guard neverCore.begins == 0 else { throw failure("locked regrant started sync") }
        await neverLifecycle.observeGraphCatalog(
            refresh, response: catalogPatch(selected: field, localOnly: false, unlocked: true, role: nil, member: false)
        )
        try await Task.sleep(for: .milliseconds(20))
        guard neverCore.begins == 0 else { throw failure("missing membership id registered sync") }
        let roleless = catalogPatch(selected: field, localOnly: false, unlocked: true, role: nil)
        await neverLifecycle.observeGraphCatalog(refresh, response: roleless)
        for _ in 0..<100 where neverCore.begins < 1 { try? await Task.sleep(for: .milliseconds(10)) }
        guard neverCore.begins == 1 else { throw failure("role-less regrant of never-registered local graph did not register") }
        await neverLifecycle.observeGraphCatalog(refresh, response: roleless)
        try await Task.sleep(for: .milliseconds(20))
        guard neverCore.begins == 1 else { throw failure("role-less refresh restarted healthy registration") }
        await neverCoordinator.kickForeground()
        for _ in 0..<100 where neverCore.begins < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        guard neverCore.begins == 2 else { throw failure("role-less refresh lost registration") }
        await neverCoordinator.stopForeground()

        // Signed-out auth never registers foreground sync, even if a catalog patch says the graph is eligible.
        let signedOutCore = FakeLifecycleCore(graphID: field)
        let signedOutStore = LogseqStore(call: { signedOutCore.handle($0) })
        await signedOutStore.openAndWait(path: tempDirectory.appendingPathComponent("signed-out.sqlite").path)
        guard signedOutStore.lastError == nil else { throw failure("signed-out store open failed") }
        let signedOutAuth = LogseqAuthenticationStore(provider: LifecycleAuthProvider(token: nil))
        await signedOutAuth.restore()
        let signedOutCoordinator = GraphSyncCoordinator()
        let signedOutLifecycle = LGGraphLifecycle(
            store: signedOutStore, authentication: signedOutAuth,
            syncCoordinator: signedOutCoordinator, databasePath: tempDirectory.appendingPathComponent("signed-out.sqlite").path
        )
        signedOutCore.bootstrapAllowed = true
        let signedOutOpen = await signedOutLifecycle.execute(LGEffect(id: 5, kind: "open-graph", text: field))
        guard signedOutOpen.succeeded else { throw failure("signed-out open failed") }
        await signedOutLifecycle.observeGraphCatalog(refresh, response: remote)
        await signedOutCoordinator.kickForeground()
        try await Task.sleep(for: .milliseconds(20))
        guard signedOutCore.begins == 0 else { throw failure("signed-out graph registered sync") }
        await signedOutCoordinator.stopForeground()
        print("PASS: catalog omission cancels, local-only stays stopped, regrant registers once, locked stops, delete clears, signed-out does not register")
    }

    static func catalogPatch(
        selected: String, localOnly: Bool, unlocked: Bool, role: String?, member: Bool = true
    ) -> String {
        let graph: [String: Any] = {
            var value: [String: Any] = ["id": selected, "name": "Field", "isEncrypted": false, "isReady": true]
            if let role { value["role"] = role }
            return value
        }()
        let graphs: [[String: Any]] = member ? [graph] : [
            ["id": "33333333-3333-4333-8333-333333333333", "name": "Other", "isEncrypted": false, "isReady": true]
        ]
        return json([
            "apiVersion": 1, "ok": true,
            "result": [
                "graphName": "Field", "journalTitleFormat": NSNull(),
                "selectedGraphId": selected, "graphs": graphs,
                "isGraphCatalogPatch": true, "isGraphLocalOnly": localOnly,
                "isGraphUnlocked": unlocked, "isGraphEncrypted": false
            ]
        ])
    }

    static func failureResponse() -> String {
        json(["apiVersion": 1, "ok": false, "error": ["code": "stale", "message": "stale"]])
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "SyncSubscriptionStability", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func json(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    static func snapshot(selected: String, transport: [String: Any]? = nil, bootstrap: [String: Any]? = nil) -> String {
        var result: [String: Any] = [
            "revision": 1, "blocks": [], "graphName": "Field", "selectedGraphId": selected,
            "graphs": [[
                "id": selected, "name": "Field", "schemaVersion": NSNull(),
                "isEncrypted": false, "isReady": true, "role": "manager"
            ]]
        ]
        if let transport { result["syncTransport"] = transport }
        if let bootstrap { result["graphBootstrap"] = bootstrap }
        return json(["apiVersion": 1, "ok": true, "result": result])
    }

}

private final class LifecycleAuthProvider: @unchecked Sendable {
    let token: String?
    private let lock = NSLock()
    private var calls = 0
    var tokenCalls: Int { lock.withLock { calls } }

    init(token: String?) { self.token = token }

    func apiToken() async throws -> String? {
        lock.withLock { calls += 1 }
        return token
    }
    func authenticate(_ request: String) async throws -> String { throw LogseqAuthenticationError.notSignedIn }
    func signOut() async throws {}
}

extension LifecycleAuthProvider: LogseqCognitoProviding {}

private final class FakeLifecycleCore: @unchecked Sendable {
    let graphID: String
    private let lock = NSLock()
    private var generation = 0
    private var beginsValue = 0
    private var selected = ""
    private var allowed = false
    var bootstrapAllowed: Bool {
        get { lock.withLock { allowed } }
        set { lock.withLock { allowed = newValue } }
    }
    var begins: Int { lock.withLock { beginsValue } }

    init(graphID: String) { self.graphID = graphID }

    func handle(_ requestJSON: String) -> String {
        let request = (try? JSONSerialization.jsonObject(with: Data(requestJSON.utf8))) as? [String: Any]
        let params = request?["params"] as? [String: Any]
        let action = params?["action"] as? String ?? request?["method"] as? String ?? ""
        switch action {
        case "selectGraph":
            lock.withLock { selected = graphID }
            return SyncSubscriptionStabilityCheck.snapshot(selected: graphID)
        case "bootstrapGraph":
            let allowed = lock.withLock { self.allowed }
            lock.withLock { selected = graphID }
            return SyncSubscriptionStabilityCheck.snapshot(
                selected: graphID,
                bootstrap: ["kind": "ready", "generation": 1, "syncAllowed": allowed, "isEncrypted": false]
            )
        case "beginSyncTransport":
            let gen: Int = lock.withLock {
                beginsValue += 1
                generation += 1
                return generation
            }
            return SyncSubscriptionStabilityCheck.snapshot(
                selected: graphID,
                transport: [
                    "generation": gen, "graphId": graphID,
                    "commands": [["type": "retry", "delayMs": 60000]]
                ]
            )
        default:
            let selected = lock.withLock { self.selected.isEmpty ? graphID : self.selected }
            return SyncSubscriptionStabilityCheck.snapshot(selected: selected)
        }
    }
}
