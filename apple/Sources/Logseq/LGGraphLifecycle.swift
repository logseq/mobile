import Foundation
import LogseqModel

struct LGGraphSnapshotEnvelope: Codable {
    let apiVersion: Int
    let ok: Bool
    let result: LogseqSnapshot
}

enum LGGraphEffectResolution {
    static func make(
        succeeded: Bool,
        snapshot: LogseqSnapshot,
        errorMessage: String?
    ) -> LGEffectResolution {
        guard succeeded else {
            return LGEffectResolution(
                succeeded: false,
                message: errorMessage ?? "The graph operation failed",
                output: .discard
            )
        }
        do {
            let data = try JSONEncoder().encode(LGGraphSnapshotEnvelope(
                apiVersion: 1,
                ok: true,
                result: snapshot
            ))
            guard let message = String(data: data, encoding: .utf8) else {
                throw LGGraphSnapshotEncodingError.invalidUTF8
            }
            return LGEffectResolution(
                succeeded: true,
                message: message,
                output: .coreResponse
            )
        } catch {
            return LGEffectResolution(
                succeeded: false,
                message: "Could not encode the graph snapshot: \(error)",
                output: .discard
            )
        }
    }
}

private enum LGGraphSnapshotEncodingError: Error {
    case invalidUTF8
}

private struct LGCatalogPatchEnvelope: Decodable {
    struct Result: Decodable {
        struct Graph: Decodable {
            let id: String
            let role: String?
        }
        let selectedGraphId: String?
        let isGraphCatalogPatch: Bool?
        let isGraphLocalOnly: Bool?
        let isGraphUnlocked: Bool?
        let graphs: [Graph]?
    }
    let ok: Bool
    let result: Result?
}

@MainActor
final class LGGraphLifecycle {
    var localGraphIDsChanged: (([String]) -> Void)?

    private let store: LogseqStore
    private let authentication: LogseqAuthenticationStore
    private let syncCoordinator: GraphSyncCoordinator
    private let databasePath: String
    private let openCreatedGraph: (@MainActor (String) async -> LGEffectResolution)?
    private var openedGraphID: String?

    init(
        store: LogseqStore,
        authentication: LogseqAuthenticationStore,
        syncCoordinator: GraphSyncCoordinator,
        databasePath: String,
        openCreatedGraph: (@MainActor (String) async -> LGEffectResolution)? = nil
    ) {
        self.store = store
        self.authentication = authentication
        self.syncCoordinator = syncCoordinator
        self.databasePath = databasePath
        self.openCreatedGraph = openCreatedGraph
    }

    func execute(_ effect: LGEffect) async -> LGEffectResolution {
        switch effect.kind {
        case "open-graph":
            return await openGraph(effect.text)
        case "unlock-graph":
            return await unlockGraph(effect.text)
        case "create-graph":
            guard await store.createSyncGraph(
                name: effect.text,
                isEncrypted: effect.value == 1,
                password: effect.metadata
            ), let graphID = store.snapshot.selectedGraphId, !graphID.isEmpty else {
                return resolution(succeeded: false)
            }
            let openResolution = if let openCreatedGraph {
                await openCreatedGraph(graphID)
            } else {
                await openGraph(graphID, persistSelection: false)
            }
            guard openResolution.succeeded else { return openResolution }
            UserDefaults.standard.set(graphID, forKey: "logseq.selectedGraphId")
            return openResolution
        case "delete-local-graph":
            return await deleteLocalGraph(effect.text)
        default:
            return LGEffectResolution(
                succeeded: false,
                message: "Unsupported graph platform effect: \(effect.kind)",
                output: .discard
            )
        }
    }

    func reconfigureAPI() async throws {
        let token = authentication.state == .signedIn
            ? try await authentication.apiToken() : ""
        openedGraphID = nil
        await syncCoordinator.cancelBackground()
        await syncCoordinator.stopForeground()
        let defaults = UserDefaults.standard
        try LGUISessionStore.resetGraphNavigation()
        defaults.set("", forKey: "logseq.selectedGraphId")
        await store.openAndWait(path: databasePath)
        await store.configureAndSelectGraph(
            baseURL: LogseqSettingsPolicy.storedBaseURL(in: defaults),
            token: token,
            selectedGraphID: nil
        )
    }

    func connectStoredGraph() async -> Bool {
        let defaults = UserDefaults.standard
        let baseURL = LogseqSettingsPolicy.storedBaseURL(in: defaults)
        let storedGraphID = defaults.string(forKey: "logseq.selectedGraphId") ?? ""
        let graphID = storedGraphID.isEmpty ? nil : storedGraphID
        let accessToken = (try? await authentication.apiToken()) ?? ""
        await store.configureAndSelectGraph(
            baseURL: baseURL,
            token: accessToken,
            selectedGraphID: graphID
        )
        guard store.lastError == nil else { return false }
        guard let graphID else { return true }
        return await finishOpening(graphID: graphID, baseURL: baseURL, accessToken: accessToken)
    }

    private func finishOpening(
        graphID: String,
        baseURL: String,
        accessToken: String
    ) async -> Bool {
        guard await store.bootstrapSelectedGraph(
            graphID: graphID,
            baseURL: baseURL,
            accessToken: accessToken,
            allowSnapshotDownload: !accessToken.isEmpty
        ) else { return false }
        let previousGraphID = openedGraphID
        openedGraphID = graphID
        if store.graphSyncAllowed {
            await startSync(graphID: graphID, baseURL: baseURL)
        } else {
            if let previousGraphID, previousGraphID != graphID {
                await syncCoordinator.stopForeground(graphID: previousGraphID)
            }
            await syncCoordinator.stopForeground(graphID: graphID)
        }
        return true
    }

    private func openGraph(
        _ graphID: String,
        persistSelection: Bool = true
    ) async -> LGEffectResolution {
        guard await store.selectGraphAndWait(graphID) else {
            return resolution(succeeded: false)
        }

        let baseURL = LogseqSettingsPolicy.storedBaseURL()
        let accessToken = (try? await authentication.apiToken()) ?? ""
        guard await finishOpening(graphID: graphID, baseURL: baseURL, accessToken: accessToken) else {
            return resolution(succeeded: false)
        }
        if persistSelection {
            UserDefaults.standard.set(graphID, forKey: "logseq.selectedGraphId")
        }
        publishLocalGraphIDs()
        return resolution(succeeded: true)
    }

    private func unlockGraph(_ password: String) async -> LGEffectResolution {
        await store.unlockGraph(password)
        guard store.lastError == nil else {
            return LGEffectResolution(
                succeeded: false,
                message: store.lastError?.message ?? "The graph is still locked",
                output: .discard
            )
        }

        guard let graphID = store.snapshot.selectedGraphId,
              !graphID.isEmpty
        else {
            return LGEffectResolution(
                succeeded: false,
                message: "The unlocked graph has no selected identifier",
                output: .discard
            )
        }
        let baseURL = LogseqSettingsPolicy.storedBaseURL()
        let accessToken = (try? await authentication.apiToken()) ?? ""
        guard await finishOpening(graphID: graphID, baseURL: baseURL, accessToken: accessToken) else {
            return resolution(succeeded: false)
        }
        return resolution(succeeded: true)
    }

    private func deleteLocalGraph(_ graphID: String) async -> LGEffectResolution {
        let defaults = UserDefaults.standard
        let deletingSelected = defaults.string(forKey: "logseq.selectedGraphId") == graphID
            || store.snapshot.selectedGraphId == graphID
        if deletingSelected {
            openedGraphID = nil
            await syncCoordinator.stopForeground()
            await store.resetToCatalog(applyResponse: false)
        }
        do {
            try LogseqGraphLocalStorage.delete(databasePath: databasePath, graphID: graphID)
        } catch {
            return LGEffectResolution(
                succeeded: false,
                message: error.localizedDescription,
                output: .discard
            )
        }
        if deletingSelected {
            defaults.set("", forKey: "logseq.selectedGraphId")
            let accessToken = (try? await authentication.apiToken()) ?? ""
            await store.configureAndSelectGraph(
                baseURL: LogseqSettingsPolicy.storedBaseURL(in: defaults),
                token: accessToken,
                selectedGraphID: nil
            )
        }
        await store.forgetLocalGraph(graphID)
        publishLocalGraphIDs()
        return resolution(succeeded: true)
    }

    private func publishLocalGraphIDs() {
        let graphIDs = (store.snapshot.graphs ?? []).compactMap { graph in
            LogseqGraphLocalStorage.isDownloaded(
                databasePath: databasePath,
                graphID: graph.id
            ) ? graph.id : nil
        }
        localGraphIDsChanged?(graphIDs)
    }

    private func resolution(succeeded: Bool) -> LGEffectResolution {
        LGGraphEffectResolution.make(
            succeeded: succeeded,
            snapshot: store.snapshot,
            errorMessage: store.lastError.map { $0.code + "\n" + $0.message }
        )
    }

    func observeGraphCatalog(_ effect: LGEffect, response: String) async {
        guard effect.kind == "refresh-graphs" || effect.kind == "delete-remote-graph" else { return }
        if effect.kind == "delete-remote-graph" {
            let target = effect.text
            if store.snapshot.selectedGraphId == target || openedGraphID == target {
                openedGraphID = nil
                await syncCoordinator.stopForeground(graphID: target)
                await syncCoordinator.cancelBackground()
            }
        }
        guard let data = response.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(LGCatalogPatchEnvelope.self, from: data),
              envelope.ok,
              let patch = envelope.result,
              patch.isGraphCatalogPatch == true,
              let selected = patch.selectedGraphId,
              !selected.isEmpty,
              selected == openedGraphID
        else { return }

        if patch.isGraphLocalOnly == true {
            await syncCoordinator.stopForeground(graphID: selected)
            await syncCoordinator.cancelBackground()
            return
        }
        guard patch.isGraphLocalOnly == false else { return }
        let isRemoteMember = patch.graphs?.contains { $0.id == selected && $0.role != nil } == true
        guard isRemoteMember, patch.isGraphUnlocked == true else {
            await syncCoordinator.stopForeground(graphID: selected)
            return
        }
        guard store.snapshot.selectedGraphId == selected,
              openedGraphID == selected,
              authentication.state == .signedIn
        else { return }
        await startSync(
            graphID: selected,
            baseURL: LogseqSettingsPolicy.storedBaseURL(),
            preservingExisting: true
        )
    }

    private func startSync(
        graphID: String,
        baseURL: String,
        preservingExisting: Bool = false
    ) async {
        guard store.snapshot.selectedGraphId == graphID,
              openedGraphID == graphID,
              authentication.state == .signedIn
        else { return }
        await syncCoordinator.startForeground(
            graphID: graphID,
            preservingExisting: preservingExisting
        ) { [weak self] graphID in
            guard let self else { return }
            while !Task.isCancelled && authentication.state == .signedIn {
                guard store.snapshot.selectedGraphId == graphID,
                      let accessToken = try? await authentication.apiToken(),
                      !accessToken.isEmpty,
                      !Task.isCancelled,
                      store.snapshot.selectedGraphId == graphID
                else { return }
                let snapshotRequired = await store.runGraphEventsOnce(
                    graphID: graphID, baseURL: baseURL, accessToken: accessToken
                )
                if snapshotRequired {
                    guard store.snapshot.selectedGraphId == graphID,
                          let refreshedToken = try? await authentication.apiToken(),
                          !refreshedToken.isEmpty,
                          !Task.isCancelled,
                          store.snapshot.selectedGraphId == graphID
                    else { return }
                    let succeeded = await store.bootstrapSelectedGraph(
                        graphID: graphID, baseURL: baseURL, accessToken: refreshedToken,
                        forceSnapshot: true
                    )
                    await store.completeSyncSnapshot(succeeded: succeeded)
                }
                guard !Task.isCancelled else { return }
                let delay = store.graphEventsRetryDelayMilliseconds
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                else if !snapshotRequired { return }
            }
        }
    }
}
