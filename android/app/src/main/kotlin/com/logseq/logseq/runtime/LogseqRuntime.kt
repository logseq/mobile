package com.logseq.logseq.runtime

import android.app.Activity
import android.graphics.BitmapFactory
import android.util.Log
import androidx.core.view.HapticFeedbackConstantsCompat
import androidx.core.view.ViewCompat
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.asImageBitmap
import com.logseq.logseq.AndroidAssetImporter
import com.logseq.logseq.AndroidAudioPlayer
import com.logseq.logseq.AndroidAudioRecorder
import com.logseq.logseq.AndroidAudioTranscriber
import com.logseq.logseq.AndroidWidgetContent
import com.logseq.logseq.AndroidPlatformServices
import com.logseq.logseq.CognitoAuthProvider
import com.logseq.logseq.MainActivity
import com.logseq.logseq.R
import com.logseq.logseq.TaskReminderAlarms
import com.logseq.logseq.DEFAULT_DARK_THEME
import com.logseq.logseq.isNetworkUnavailable
import com.logseq.logseq.ui.extensions.LogseqDialogs
import dev.lui.LuiBackend
import dev.lui.LuiEvent
import dev.lui.LuiPatchBatch
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import com.logseq.logseq.AndroidRuntimeLogs
import org.json.JSONObject
import com.logseq.logseq.AndroidAppEntryParser
import java.io.File
import android.net.Uri
import com.logseq.logseq.GraphBackupArchive

// Kotlin port of the former Dart app state: owns the LUI
// backend, the JNI bridge, the effect drain, bootstrap/restore, graph
// catalog polling, app entries (deep links + share intents), and
// outliner platform commands. Compose state fields drive LogseqApp.
internal class LogseqRuntime(
    private val activity: Activity,
    parentScope: CoroutineScope,
) {
    private val runtimeJob = SupervisorJob(parentScope.coroutineContext[kotlinx.coroutines.Job])
    private val scope = CoroutineScope(parentScope.coroutineContext + runtimeJob)
    private var ownsCore = false
    private var widgetRefreshJob: Job? = null
    private var activityStopped = false
    private var widgetRefreshPending = false
    private var clipboardImageJob: Job? = null
    private var taskReminderJob: Job? = null
    private var historyJob: Job? = null
    private var historyRetryAfter = 0L
    private var pendingTaskReminder: AndroidTaskReminderTarget? = null

    val editorAppearance = com.logseq.logseq.EditorAppearancePreferences(activity)
    var editorAppearanceOpen by mutableStateOf(false)
        private set

    fun closeEditorAppearance() {
        editorAppearanceOpen = false
        scope.launch { hostUpdate("resume-settings", "null") }
    }

    fun handleEditorShortcut(action: com.logseq.logseq.EditorShortcutAction): Boolean {
        if (action == com.logseq.logseq.EditorShortcutAction.OpenSettings) {
            if (!ownsCore) return false
            presentSettingsDestination(com.logseq.logseq.EditorSettingsDestination.General)
            return true
        }
        if (!hasOpenGraph) return false
        val current = editorAppearance.value
        when (action) {
            com.logseq.logseq.EditorShortcutAction.Increase -> editorAppearance.update(current.copy(uiPercent = current.uiPercent + 10))
            com.logseq.logseq.EditorShortcutAction.Decrease -> editorAppearance.update(current.copy(uiPercent = current.uiPercent - 10))
            com.logseq.logseq.EditorShortcutAction.Reset -> editorAppearance.update(current.copy(uiPercent = 100))
            com.logseq.logseq.EditorShortcutAction.OpenSettings -> return false
            com.logseq.logseq.EditorShortcutAction.Find -> return com.logseq.logseq.ui.DocumentFind.open()
            com.logseq.logseq.EditorShortcutAction.Search -> {
                com.logseq.logseq.ui.DocumentFind.close()
                NativeEditorInput.flush()
                hostUpdateAsync("open-search", "null")
            }
            com.logseq.logseq.EditorShortcutAction.Help -> com.logseq.logseq.ui.ShortcutHelp.visible = true
        }
        return true
    }

    private fun presentSettingsDestination(destination: com.logseq.logseq.EditorSettingsDestination) {
        when (destination) {
            com.logseq.logseq.EditorSettingsDestination.Editor -> editorAppearanceOpen = true
            com.logseq.logseq.EditorSettingsDestination.General -> {
                editorAppearanceOpen = false
                NativeEditorInput.flush()
                scope.launch {
                    try {
                        flushGraphEditor()
                        hostUpdate("open-settings", "null")
                    } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                    catch (error: Exception) { reportError(error) }
                }
            }
        }
    }

    val platformServices = AndroidPlatformServices(activity)
    val authentication = CognitoAuthProvider(activity.applicationContext)
    val assetImporter = AndroidAssetImporter(activity, scope)
    val audioRecorder = AndroidAudioRecorder(activity)
    val audioPlayer = AndroidAudioPlayer(activity)

    companion object {
        private const val STORAGE_MAINTENANCE_DELAY_MS = 30_000L
        private const val LOGO_IMAGE_ID = 1
    }

    private data class InitialState(
        val storage: AndroidStorageState,
        val rootNode: Long,
        val hasStoredSession: Boolean,
        val hasInitialWidgetBlock: Boolean,
    )

    private val discussionPush = com.logseq.logseq.AndroidDiscussionPush(activity)
    private val uiSession = activity.getSharedPreferences("logseq.uiSession", android.content.Context.MODE_PRIVATE)
    private var pendingDiscussionPush: String? = null

    fun openDiscussionPush(graph: String, event: String) {
        if (runCatching { java.util.UUID.fromString(graph); java.util.UUID.fromString(event) }.isFailure) return
        pendingDiscussionPush = JSONObject().put("graphId", graph).put("eventId", event).toString()
        deliverDiscussionPush()
    }

    private fun deliverDiscussionPush() {
        if (!hasAuthenticatedSession || !hasOpenGraph) return
        val payload = pendingDiscussionPush ?: return
        pendingDiscussionPush = null
        hostUpdateAsync("open-pushed-discussion", payload)
        launchDrain()
    }

    private val platformEffects = AndroidPlatformEffects(
        authentication = CognitoAndroidAuthentication(authentication),
        platform = platformServices,
        attachmentsImporter = assetImporter::import,
        syncNow = ::requestSyncNow,
        presentJournalCalendar = ::presentJournalCalendar,
        setDiscussionPush = { value ->
            val token = if (value.enabled || discussionPush.preferences.enabled) authentication.apiToken() else null
            discussionPush.setPreferences(value, storageBaseUrl, token)
        },
        revokeDiscussionPush = {
            try {
                authentication.apiToken()?.let { discussionPush.signOut(storageBaseUrl, it) }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                // A provider token can also expire while the app is offline.
            }
        },
        persistUISession = ::persistUISession,
    )

    val backend = LuiBackend(
        onEvent = ::dispatch,
        extensions = com.logseq.logseq.ui.extensions.logseqExtensionRegistry(
            resolveAssetPath = platformServices::resolveAssetPath,
            onOpenImage = ::openImageGallery,
            loadImage = { uuid, type -> graphAssetLoader.load(uuid, type) },
            importPastedImage = { uri ->
                val asset = checkNotNull(assetImporter.importShared(uri)) { "The image could not be imported" }
                AndroidImportedAsset.fromMap(asset).payload()
            },
        ),
        icons = logseqIconResolver,
    )

    init {
        // The product logo ships as a bundled raster (same PNG the iOS
        // asset catalog carries); the shared view references it through
        // the image-id channel.
        backend.registerImage(
            LOGO_IMAGE_ID,
            BitmapFactory.decodeResource(
                activity.resources,
                com.logseq.logseq.R.drawable.logseq_logo,
            ).asImageBitmap(),
        )
    }
    private val patchFilter = LuiPatchFilter(backend)
    private val bridge = LogseqNativeBridge(onPatch = ::deliverPatch)
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var awaitingRendererSnapshot = false
    private var rendererSnapshotPending = false

    private val graphAssetLoader by lazy {
        AndroidGraphAssetLoader(java.io.File(activity.cacheDir, "asset-downloads"), bridge::callCore)
    }

    private var coreEffects: CoreEffectExecutor? = null
    private var effectDrain: NativeEffectDrain? = null
    private var graphCatalogAutoRefresh: GraphCatalogAutoRefresh? = null
    private val appEntries = AndroidAppEntryCoordinator(
        scope, ::handleAppEntry, ::reportQueuedAppEntryError, java.io.File(activity.filesDir, "incoming-shares"),
    )
    private val outlinerCommands = OutlinerPlatformCommandDispatcher(
        onBatch = ::handleOutlinerCommandBatch,
        onError = { error ->
            reportError(error)
            LogseqDialogs.notifyError(error.message ?: "The action could not be completed")
        },
    )

    var rootNodeId by mutableStateOf<Long?>(null)
        private set
    var isRestoringInitialGraph by mutableStateOf(false)
        private set
    var isOpeningInitialWidgetBlock by mutableStateOf(false)
        private set
    var startupError by mutableStateOf<Throwable?>(null)
        private set
    var graphProgress by mutableStateOf<AndroidGraphProgress?>(null)
        private set

    @Volatile private var hasAuthenticatedSession = false
    private var configuredAccessToken = ""
    private var restartingGraphEvents = false
    @Volatile private var hasOpenGraph = false
    @Volatile private var appIsForeground = false
    @Volatile private var pendingSyncRequested = false
    @Volatile private var appliedServerT = -1L
    @Volatile private var graphSelectionRevision = 0L
    @Volatile private var selectedGraphId = ""
        set(value) {
            if (field == value) return
            field = value
            graphSelectionRevision++
            historyRetryAfter = 0L
            graphFilesStatus = ""
            graphHistoryStatus = ""
        }
    @Volatile private var storageBaseUrl = ""
    private val graphSyncEligibility = CoreGraphSyncEligibility()
    private var pendingSyncJob: kotlinx.coroutines.Job? = null
    @Volatile private var graphEventsSync: AndroidGraphEventsSync? = null
    private var journalDayJob: kotlinx.coroutines.Job? = null
    private var refreshedJournalDay: String? = null
    private var audioRecordingJob: kotlinx.coroutines.Job? = null
    private val graphEventsSession = AndroidForegroundSyncSession(scope)
    private var graphLifecycle: AndroidGraphLifecycle? = null
    private var activeBootstrap: kotlinx.coroutines.Job? = null
    private var activeBootstrapHadSession = false
    private var appearance by mutableStateOf("system")
    private var language by mutableStateOf("system")
    private var automaticTaskReminders = false
    private var darkTheme by mutableStateOf(DEFAULT_DARK_THEME)

    private val drainDispatcher = NativeCoreThread.dispatcher

    private fun launchDrain() {
        val drain = effectDrain ?: return
        scope.launch(drainDispatcher) { drain.drain(this) }
    }

    init {
        bridge.onCoreIdle = { launchDrain() }
        logRuntime("info", "ui", "Kotlin host initialized")
    }

    fun start(initialWidgetLink: Map<String, Any?>?, onInitialWidgetRetained: () -> Unit) {
        isOpeningInitialWidgetBlock = initialWidgetLink != null
        scope.launch {
            try {
                NativeCoreSession.gate.lock(this@LogseqRuntime)
                ownsCore = true
                if (initialWidgetLink != null) {
                    try {
                        appEntries.publish(initialWidgetLink, initialWidgetBlock = true)
                        onInitialWidgetRetained()
                    } catch (cancelled: kotlinx.coroutines.CancellationException) {
                        throw cancelled
                    } catch (error: Exception) {
                        reportWidgetLinkError(error)
                    }
                }
                AndroidGraphImportProgress.listener = { graphId, phase, completed, total ->
                    val current = graphProgress
                    if (current?.graphId == graphId && phase in setOf("importing", "opening"))
                        graphProgress = current.copy(phase = phase, completed = completed, total = total)
                }
                // Prepare the retained tree while the activity draws its first frame.
                val (storage, rootNode, hasStoredSession, hasInitialWidgetBlock) = withContext(NativeCoreThread.dispatcher) {
                    val (authenticationCode, savedStorage, pendingWidgetBlock) = withContext(Dispatchers.IO) {
                        Triple(
                            platformEffects.initialAuthenticationCode(),
                            platformEffects.loadStorageState(),
                            appEntries.hasInitialWidgetBlocks(),
                        )
                    }
                    val root = bridge.initialize(authenticationCode = authenticationCode)
                    for (update in savedStorage.startupHostUpdates) {
                        deliverPatch(bridge.applyHostUpdate(update.kind, update.payload))
                    }
                    InitialState(savedStorage, root, authenticationCode == 3, pendingWidgetBlock)
                }
                isOpeningInitialWidgetBlock = hasInitialWidgetBlock
                isRestoringInitialGraph = storage.selectedGraphId.isNotEmpty() &&
                    storage.selectedGraphId in storage.localGraphIds
                appearance = storage.settings.appearance
                language = storage.settings.language
                darkTheme = storage.settings.darkTheme
                automaticTaskReminders = storage.settings.automaticTaskReminders
                storageBaseUrl = storage.baseUrl

                val lifecycle = AndroidGraphLifecycle(
                    callCore = bridge::callCore,
                    effects = platformEffects,
                    accessTokenProvider = platformEffects::restoreAccessToken,
                    createLocally = { !hasAuthenticatedSession },
                    trace = ::traceGraphLifecycle,
                    onProgress = { progress ->
                        val current = graphProgress
                        graphProgress = if (progress != null && current?.graphId == progress.graphId &&
                            current.phase == progress.phase && progress.total == null) current else progress
                    },
                )
                graphLifecycle = lifecycle
                val executor = CoreEffectExecutor(
                    callCore = bridge::callCore,
                    executePlatformEffect = NativeEffectExecutor { effect ->
                        if (effect.kind == "sync-pending") {
                            if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) {
                                NativeEffectResolution.Discard(succeeded = false)
                            } else {
                                mainHandler.post { requestSyncNow() }
                                NativeEffectResolution.Discard(succeeded = true)
                            }
                        } else {
                            withContext(Dispatchers.Main) { platformEffects.execute(effect) }
                        }
                    },
                    executeGraphEffect = NativeEffectExecutor { effect ->
                        withContext(Dispatchers.Main) { lifecycle.execute(effect) }
                    },
                )
                coreEffects = executor
                graphCatalogAutoRefresh = GraphCatalogAutoRefresh(
                    scope = scope,
                    callCore = bridge::callCore,
                    applyCoreResponse = ::applyCoreResponse,
                    trace = { traceGraphCatalogRefresh("automatic $it") },
                )
                val drain = NativeEffectDrain(
                    runtime = object : NativeEffectRuntime {
                        override suspend fun takeEffect() = onCore { deliverDispatchPatch(bridge.takeEffect()) }
                        // Patches decode on the core thread and reach the main thread
                        // before the drain resumes, so the returned string is empty.
                        override suspend fun resolveEffect(id: Long, succeeded: Boolean, message: String) =
                            onCore { deliverPatch(bridge.resolveEffect(id, succeeded, message)); "" }
                        override suspend fun applySnapshot(response: String) =
                            onCore { deliverPatch(bridge.applySnapshot(response)); "" }
                        override suspend fun completeEffectWithResponse(id: Long, response: String) =
                            onCore { deliverPatch(bridge.completeEffectWithResponse(id, response)); "" }
                        override suspend fun applyHostUpdate(kind: String, payload: String) =
                            onCore { deliverPatch(bridge.applyHostUpdate(kind, payload)); "" }
                    },
                    execute = NativeEffectExecutor(::executeEffect),
                    applyPatch = { patch -> if (patch.isNotEmpty()) mainHandler.post { applyPatch(patch) } },
                    onError = { error -> mainHandler.post { reportError(error) } },
                    trace = ::traceNativeEffect,
                    afterCoreResponseApplied = { response ->
                        val hasMetadata = response.contains("\"outlinerCommands\"") ||
                            response.contains("\"selectedGraphId\"") ||
                            response.contains("\"appliedServerT\"") ||
                            response.contains("\"graphBootstrap\"") ||
                            response.contains("\"isGraphUnlocked\"")
                        if (hasMetadata || !graphEventsSession.isActive) {
                            scope.launch {
                                outlinerCommands.deliver(response)
                                trackSyncState(response)
                                ensureGraphEventsSync()
                            }
                        }
                    },
                )
                effectDrain = drain

                rootNodeId = rootNode
                NativeCoreSession.syncActive = ::syncInBackground
                NativeCoreSession.updateActiveWidgetTask = ::setWidgetTaskStatus
                NativeCoreSession.refreshActiveRandomWidget = {
                    AndroidWidgetContent.refresh(activity.applicationContext, bridge::callCore, resampleRandom = true)
                }
                launchDrain()
                restoreCore(hasStoredSession, storage)
                startLocalHistory()
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                startupError = error
                isRestoringInitialGraph = false
                isOpeningInitialWidgetBlock = false
                reportError(error)
            }
        }
    }

    private suspend fun syncInBackground(): BackgroundSyncResult = scope.async {
        activeBootstrap?.join()
        if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) BackgroundSyncResult.Skipped
        else {
            requestSyncNow()
            pendingSyncJob?.join()
            if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) BackgroundSyncResult.Skipped
            else {
                val snapshot = JSONObject(bridge.callCore("""{"apiVersion":1,"method":"snapshot","params":{}}"""))
                val state = snapshot.optJSONObject("result")
                val accepted = snapshot.optBoolean("ok")
                val pendingWriteError = state?.isNull("pendingSyncError") == false
                AndroidBackgroundSync.log(
                    "Background sync pending writes snapshotOk=$accepted " +
                        "pendingWrites=${state?.optBoolean("hasPendingSemanticOperations")} pendingWriteError=$pendingWriteError",
                )
                if (accepted && state != null && !pendingWriteError)
                    BackgroundSyncResult.Success else BackgroundSyncResult.Retry
            }
        }
    }.await()

    private suspend fun publishTaskNotificationPermission() {
        val permissionRequested = android.os.Build.VERSION.SDK_INT < 33 ||
            (activity as? MainActivity)?.hasRequestedNotifications == true || automaticTaskReminders
        val blocked = permissionRequested && !TaskReminderAlarms.notificationsAllowed(activity)
        hostUpdate("task-notifications-blocked", blocked.toString())
    }

    fun onLifecycleResumed(resumed: Boolean) {
        appIsForeground = resumed
        updateCatalogPolling("lifecycle")
        ensureGraphEventsSync()
        if (resumed) scope.launch { publishTaskNotificationPermission() }
        if (resumed && hasOpenGraph) {
            requestTaskReminderRefresh()
            appEntries.markReady()
            deliverDiscussionPush()
            if (CLOUD_AUTH_ENABLED && discussionPush.preferences.enabled) scope.launch {
                runCatching { authentication.apiToken()?.let { discussionPush.refresh(storageBaseUrl, it) } }
                hostUpdate("push-preference", discussionPush.preferences.json().toString())
            }
        }
        journalDayJob?.cancel()
        journalDayJob = if (resumed) scope.launch {
            while (true) {
                if (hasOpenGraph) {
                    val key = selectedGraphId + ":" + java.time.ZoneId.systemDefault().id + ":" + java.time.LocalDate.now()
                    if (key != refreshedJournalDay) {
                        val response = bridge.callCore("""{"apiVersion":1,"method":"snapshot","params":{}}""")
                        if (JSONObject(response).optBoolean("ok")) {
                            applyCoreResponse(response)
                            refreshedJournalDay = key
                        }
                    }
                }
                kotlinx.coroutines.delay(30_000)
            }
        } else null
    }

    suspend fun publishAppEntry(entry: Map<String, Any?>) = appEntries.publish(entry)

    // --- LUI event dispatch ---

    private fun dispatch(event: LuiEvent) {
        // Pending editor text must reach the core before the press it precedes.
        if (event is LuiEvent.Press) NativeEditorInput.flush()
        NativeCoreThread.execute { dispatchLuiEvent(event, bridge) }
        launchDrain()
    }

    private suspend fun <T> onCore(block: () -> T): T = withContext(NativeCoreThread.dispatcher) { block() }

    /** Apply a host update on the core thread and queue its patch for the main thread. */
    private suspend fun hostUpdate(kind: String, payload: String) =
        onCore { deliverPatch(bridge.applyHostUpdate(kind, payload)) }

    private fun hostUpdateAsync(kind: String, payload: String) {
        NativeCoreThread.execute { deliverPatch(bridge.applyHostUpdate(kind, payload)) }
    }

    // Core thread: hand a dequeued effect's patch to deliverPatch in this same core
    // task, so later events cannot overtake it. The drain sees an empty patch.
    private fun deliverDispatchPatch(encoded: String): String {
        val envelope = runCatching { JSONObject(encoded) }.getOrNull() ?: return encoded
        val patch = envelope.optString("patch")
        if (patch.isEmpty()) return encoded
        deliverPatch(patch)
        return envelope.put("patch", "").toString()
    }

    // Core thread: decode here, then apply on the main thread in production order.
    private fun deliverPatch(patch: String) {
        if (patch.isEmpty()) return
        val batch = runCatching { traced("lui.parsePatch") { LuiPatchBatch.parse(patch) } }
        mainHandler.post { applyPatch(batch) }
    }

    private fun applyPatch(patch: String) {
        if (patch.isNotEmpty()) applyPatch(runCatching { LuiPatchBatch.parse(patch) })
    }

    private fun applyPatch(batch: Result<LuiPatchBatch>) {
        if (awaitingRendererSnapshot) {
            requestRendererSnapshot()
            return
        }
        try {
            traced("lui.applyPatch") { patchFilter.apply(batch.getOrThrow()) }
        } catch (error: Throwable) {
            awaitingRendererSnapshot = true
            Log.w("LogseqRuntime", "Rejected UI delta; requesting authoritative snapshot", error)
            requestRendererSnapshot()
        }
    }

    private fun requestRendererSnapshot() {
        if (rendererSnapshotPending) return
        rendererSnapshotPending = true
        NativeCoreThread.execute {
            try {
                bridge.resync { snapshot -> mainHandler.post { applyRendererSnapshot(snapshot) } }
            } catch (failure: Throwable) {
                mainHandler.post {
                    rendererSnapshotPending = false
                    reportError(failure)
                    startupError = failure
                }
            }
        }
    }

    private fun applyRendererSnapshot(snapshot: String) {
        rendererSnapshotPending = false
        try {
            patchFilter.applySnapshotJson(snapshot)
            awaitingRendererSnapshot = false
            startupError = null
        } catch (error: Throwable) {
            reportError(error)
            startupError = error
        }
    }

    private suspend fun applyCoreResponse(response: String) {
        // Decode big snapshot patches (~0.5s for a 461KB journal) on the core
        // thread; the retained tree is only mutated on the main thread.
        onCore { deliverPatch(bridge.applySnapshot(response)) }
        finishAppliedCoreResponse(response)
    }

    private suspend fun finishAppliedCoreResponse(response: String) {
        outlinerCommands.deliver(response)
        trackSyncState(response)
        ensureGraphEventsSync()
        launchDrain()
    }

    // The core reports the sync cursor and selected graph on every
    // snapshot; cache them so the WebSocket loop can pull entity changes
    // without holding client-side state of its own (iOS snapshot fields).
    private fun trackSyncState(response: String) {
        graphSyncEligibility.update(response)
        if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) {
            pendingSyncRequested = false
            pendingSyncJob?.cancel()
        }
        if (!response.contains("\"appliedServerT\"") && !response.contains("\"selectedGraphId\"")) return
        runCatching {
            val oldCursor = appliedServerT
            val oldGraph = selectedGraphId
            val result = JSONObject(response).optJSONObject("result") ?: return
            if (result.has("appliedServerT") && !result.isNull("appliedServerT")) {
                appliedServerT = result.getLong("appliedServerT")
            }
            if (result.has("selectedGraphId") && !result.isNull("selectedGraphId")) {
                selectedGraphId = result.getString("selectedGraphId")
            }
            if (appliedServerT != oldCursor || selectedGraphId != oldGraph) requestTaskReminderRefresh()
        }
    }

    private fun requestTaskReminderRefresh() {
        scope.launch(Dispatchers.Main) {
            taskReminderJob?.cancel()
            val graph = selectedGraphId
            if (!hasOpenGraph || graph.isEmpty()) return@launch
            taskReminderJob = scope.launch(Dispatchers.Main) {
                kotlinx.coroutines.delay(250)
                val request = JSONObject().put("apiVersion", 1).put("method", "dispatch")
                    .put("params", JSONObject().put("action", "taskReminders")
                        .put("payload", JSONObject().put("graphId", graph).toString()))
                val result = JSONObject(bridge.callCore(request.toString())).optJSONObject("result") ?: return@launch
                if (!result.optBoolean("complete") || result.optString("graphId") != graph ||
                    graph != selectedGraphId || !hasOpenGraph) return@launch
                val tasks = result.getJSONArray("tasks")
                TaskReminderAlarms.reconcile(activity, graph, tasks, automaticTaskReminders)
                val pending = pendingTaskReminder ?: return@launch
                if (pending.graphId == graph) {
                    pendingTaskReminder = null
                    if ((0 until tasks.length()).any { tasks.getJSONObject(it).optString("uuid") == pending.taskId }) {
                        hostUpdate("open-node", JSONObject.quote(pending.taskId))
                    }
                }
            }
        }
    }

    fun onActivityStarted() {
        activityStopped = false
        widgetRefreshJob?.cancel()
    }

    fun onActivityStopped() {
        activityStopped = true
        NativeEditorInput.flush()
        scope.launch {
            try {
                flushGraphEditor()
                if (canBackUpGraph) graphFileCall("saveGraphEditing", JSONObject())
                maintainLocalHistory(force = true)
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { graphHistoryStatus = "Local history could not be saved: ${error.message}" }
        }
        scheduleStoppedWidgetRefresh()
    }

    private val localHistory by lazy {
        GraphHistoryMaintenance(bridge::callCore,
            mirrorRoot = File(activity.getExternalFilesDir(null) ?: activity.filesDir, "mirror"))
    }

    private fun startLocalHistory() {
        historyJob?.cancel()
        historyJob = scope.launch {
            while (isActive) {
                delay(if (activityStopped) 30_000L else if (hasOpenGraph && localHistory.renderingPending) 100L else 2_000L)
                if (!activityStopped && hasOpenGraph) maintainLocalHistory()
            }
        }
    }

    private suspend fun maintainLocalHistory(force: Boolean = false) {
        if (!ownsCore || !hasOpenGraph || !graphSyncEligibility.canUseLocalHistory()) return
        if (!force && System.currentTimeMillis() < historyRetryAfter) return
        val selection = graphSelectionRevision
        try {
            var result: GraphHistoryMaintenance.Result
            do {
                result = withContext(Dispatchers.IO) { localHistory.maintain(force) }
                if (selection != graphSelectionRevision) return
                if (force && result.pending) delay(10)
            } while (force && result.pending)
            if (result.warnings.isNotEmpty()) {
                graphHistoryStatus = "History is incomplete:\n" + result.warnings.joinToString("\n")
            } else if (result.commitId != null) graphHistoryStatus = "Local history saved (${result.commitId.take(8)})."
            else if (result.confirmed) graphHistoryStatus = "Local history is up to date."
            historyRetryAfter = 0L
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            if (selection != graphSelectionRevision) return
            val message = "Local history could not be saved: ${error.message}"
            if (graphHistoryStatus != message) logRuntime("warn", "core", message)
            graphHistoryStatus = message
            historyRetryAfter = System.currentTimeMillis() + 10_000L
        }
    }

    private fun scheduleStoppedWidgetRefresh() {
        if (!activityStopped || !ownsCore) return
        widgetRefreshPending = true
        if (widgetRefreshJob?.isActive == true) return
        widgetRefreshJob = scope.launch {
            while (activityStopped && widgetRefreshPending) {
                widgetRefreshPending = false
                AndroidWidgetContent.refresh(activity.applicationContext, bridge::callCore)
                // Storage cleanup reads every index node and cannot be interrupted
                // once it runs, so a quick app switch must not delay the next input.
                delay(STORAGE_MAINTENANCE_DELAY_MS)
                if (activityStopped) {
                    runCatching {
                        bridge.callCore(
                            """{"apiVersion":1,"method":"dispatch","params":{"action":"maintainStorage"}}""",
                        )
                    }
                }
            }
        }
    }

    private suspend fun setWidgetTaskStatus(change: WidgetTaskStatusChange): Boolean {
        val response = bridge.callCore(change.request())
        val saved = JSONObject(response).optBoolean("ok")
        AndroidWidgetContent.refresh(activity.applicationContext, bridge::callCore)
        if (saved) {
            applyCoreResponse(response)
            requestSyncNow()
        }
        return saved
    }

    // --- Graph events WebSocket (port of iOS startSync/runGraphEventsOnce) ---

    private suspend fun restoreCoreAccessToken(): String? {
        val token = withContext(Dispatchers.IO) {
            platformEffects.restoreAccessToken()
        }?.takeIf { it.isNotBlank() } ?: return null
        if (token == configuredAccessToken) return token
        val response = bridge.callCore(JSONObject()
            .put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", "setAccessToken").put("payload", token))
            .toString())
        check(JSONObject(response).optBoolean("ok")) { "Core authentication refresh failed" }
        configuredAccessToken = token
        if (graphEventsSync != null) {
            restartingGraphEvents = true
            try {
                graphEventsSession.cancel()
                graphEventsSession.join()
            } finally {
                restartingGraphEvents = false
            }
        }
        applyCoreResponse(response)
        return token
    }

    private fun ensureGraphEventsSync() {
        Log.d(
            "GraphEvents",
            "ensure open=$hasOpenGraph graph=$selectedGraphId " +
                "base=$storageBaseUrl cursor=$appliedServerT " +
                "job=${graphEventsSession.isActive} foreground=$appIsForeground",
        )
        val sessionGraphId = selectedGraphId.takeIf {
            graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph) &&
                !restartingGraphEvents && it.isNotEmpty() && storageBaseUrl.isNotEmpty()
        }
        graphEventsSession.update(sessionGraphId, appIsForeground) { graphId ->
            while (isActive) {
                val token = try {
                    restoreCoreAccessToken()
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (error: Throwable) {
                    if (isNetworkUnavailable(error)) {
                        logRuntime("info", "core", "Authentication refresh unavailable; retrying")
                        kotlinx.coroutines.delay(5_000)
                        continue
                    }
                    logRuntime("warn", "core", "access token unavailable: ${error.javaClass.simpleName}")
                    break
                }
                if (token.isNullOrBlank() || !isActive) break
                val sync = AndroidGraphEventsSync(
                    callCore = bridge::callCoreAndApplySnapshot,
                    applyResponse = ::finishAppliedCoreResponse,
                    onChangesApplied = { requestSyncNow() },
                    isCancelled = { !isActive },
                )
                val outcome = try {
                    graphEventsSync = sync
                    sync.runSession(AndroidGraphEventsSync.Connection(graphId, storageBaseUrl, token))
                } catch (error: kotlinx.coroutines.CancellationException) {
                    throw error
                } catch (error: Throwable) {
                    logRuntime("error", "core", "graph events stopped: $error")
                    break
                } finally {
                    if (graphEventsSync === sync) graphEventsSync = null
                }
                when (outcome) {
                    is AndroidGraphEventsSync.SessionOutcome.SnapshotRequired -> {
                        logRuntime("info", "core", "snapshot required for $graphId")
                        val recovery = runCatching { graphLifecycle?.openGraphForResync(graphId) }.getOrElse {
                            if (it is kotlinx.coroutines.CancellationException) throw it
                            null
                        }
                        if (recovery is NativeEffectResolution.CoreResponse) {
                            applyCoreResponse(recovery.response)
                        }
                        if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) break
                        val failureMessage = when (recovery) {
                            is NativeEffectResolution.Failure -> recovery.message
                            is NativeEffectResolution.Discard -> recovery.message.substringAfter('\n')
                            else -> null
                        }
                        val wait = sync.completeSnapshot(recovery?.succeeded == true, failureMessage)
                        if (wait > 0) kotlinx.coroutines.delay(wait)
                    }
                    is AndroidGraphEventsSync.SessionOutcome.Retry -> {
                        logRuntime("warn", "core", "graph events retry in ${outcome.delayMilliseconds}ms: ${outcome.message}")
                        kotlinx.coroutines.delay(outcome.delayMilliseconds)
                    }
                    AndroidGraphEventsSync.SessionOutcome.Stopped,
                    AndroidGraphEventsSync.SessionOutcome.Completed -> break
                }
            }
        }
    }

    // --- Pending sync pump (port of iOS runPendingSyncPump) ---

    fun requestSyncNow(): Boolean {
        if (!graphSyncEligibility.canSync(hasAuthenticatedSession, hasOpenGraph)) return false
        pendingSyncRequested = true
        if (pendingSyncJob?.isActive != true) {
            pendingSyncJob = scope.launch {
                try {
                    runPendingSyncPump()
                } catch (error: Throwable) {
                    reportError(error)
                }
            }
        }
        return true
    }

    private suspend fun runPendingSyncPump() {
        val job = kotlinx.coroutines.currentCoroutineContext().job
        do {
            pendingSyncRequested = false
            if (restoreCoreAccessToken().isNullOrBlank()) return
            AndroidPendingSyncPump(
                callCore = bridge::callCoreAndApplySnapshot,
                applyResponse = ::finishAppliedCoreResponse,
                isCancelled = { !job.isActive },
                log = { level, message -> logRuntime(level, "core", message) },
                sendWebSocket = { graphEventsSync?.sendPending(it) },
            ).run()
        } while (pendingSyncRequested && job.isActive)
    }

    // --- Effects ---

    private fun openImageGallery(uuid: String, fallback: String) {
        scope.launch {
            var paths = listOf(fallback)
            var selectedIndex = 0
            try {
                val response = JSONObject(bridge.callCore(JSONObject().put("apiVersion", 1)
                    .put("method", "dispatch").put("params", JSONObject()
                        .put("action", "cachedImageGallery").put("payload", uuid)).toString()))
                if (response.optBoolean("ok")) {
                    val gallery = response.getJSONObject("result")
                    val values = gallery.getJSONArray("paths")
                    if (values.length() > 0) {
                        paths = List(values.length()) { values.getString(it) }
                        selectedIndex = gallery.optInt("selectedIndex")
                    }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                logRuntime("warn", "ui", "Could not load neighboring images: ${failure.message}")
            }
            LogseqDialogs.openImageGallery(paths, selectedIndex)
        }
    }

    var accountProfileOpen by androidx.compose.runtime.mutableStateOf(false)
        private set

    var graphFilesOpen by mutableStateOf(false)
        private set
    var graphFilesBusy by mutableStateOf(false)
        private set
    var graphFilesStatus by mutableStateOf("")
        private set
    var graphHistoryStatus by mutableStateOf("")
        private set
    val canBackUpGraph: Boolean get() = hasOpenGraph && selectedGraphId.isNotBlank() && graphSyncEligibility.canUseLocalHistory()
    val graphHistoryLocation: String get() =
        File(activity.getExternalFilesDir(null) ?: activity.filesDir, "mirror/$selectedGraphId/markdown").path

    fun closeGraphFiles() { if (!graphFilesBusy) graphFilesOpen = false }

    fun saveHistoryNow() {
        NativeEditorInput.flush()
        scope.launch {
            graphFilesBusy = true
            graphHistoryStatus = "Saving local history…"
            try {
                flushGraphEditor()
                graphFileCall("saveGraphEditing", JSONObject())
                maintainLocalHistory(force = true)
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { graphHistoryStatus = "Local history could not be saved: ${error.message}" }
            finally { graphFilesBusy = false }
        }
    }

    private suspend fun graphFileCall(action: String, payload: JSONObject): JSONObject {
        val raw = bridge.callCore(JSONObject().put("apiVersion", 1).put("method", "dispatch")
            .put("params", JSONObject().put("action", action).put("payload", payload.toString())).toString())
        val response = JSONObject(raw)
        check(response.optBoolean("ok")) { response.optJSONObject("error")?.optString("message") ?: "Graph file operation failed" }
        return response.getJSONObject("result")
    }

    fun createGraphBackup(uri: Uri) {
        if (graphFilesBusy || !canBackUpGraph) return
        NativeEditorInput.flush()
        scope.launch {
            graphFilesBusy = true
            graphFilesStatus = "Creating backup…"
            var staging: File? = null
            var archive: File? = null
            try {
                flushGraphEditor()
                val prepared = withContext(Dispatchers.IO) {
                    java.nio.file.Files.createTempDirectory(activity.cacheDir.toPath(), "graph-backup-").toFile().also { staging = it }
                }
                val metadata = graphFileCall("prepareGraphBackup", JSONObject().put("stagingPath", prepared.path))
                withContext(Dispatchers.IO) {
                    val zip = File.createTempFile("graph-backup-", ".zip", activity.cacheDir).also { archive = it }
                    zip.outputStream().use { GraphBackupArchive.write(prepared, it, metadata.getString("graphId"), metadata.getString("name")) }
                    checkNotNull(activity.contentResolver.openOutputStream(uri, "w")) { "Could not open backup destination" }.use { output ->
                        zip.inputStream().use { it.copyTo(output, 65536) }
                    }
                }
                graphFilesStatus = "Backup saved."
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { graphFilesStatus = "Backup failed: ${error.message}" }
            finally {
                withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { staging?.deleteRecursively(); archive?.delete() }
                graphFilesBusy = false
            }
        }
    }

    fun restoreGraphBackup(uri: Uri) {
        if (graphFilesBusy) return
        NativeEditorInput.flush()
        scope.launch {
            graphFilesBusy = true
            graphFilesStatus = "Checking backup…"
            var staging: File? = null
            var published = false
            try {
                flushGraphEditor()
                val imported = withContext(Dispatchers.IO) {
                    checkNotNull(activity.contentResolver.openInputStream(uri)) { "Could not open backup" }.use {
                        GraphBackupArchive.read(it, activity.cacheDir).also { result -> staging = result.directory }
                    }
                }
                val graph = java.util.UUID.randomUUID().toString()
                val name = "${imported.name} (restored)"
                graphFileCall("restoreGraphBackup", JSONObject().put("stagingPath", imported.directory.path)
                    .put("graphId", graph).put("originalGraphId", imported.originalGraphId).put("name", name))
                val graphs = File(platformEffects.loadStorageState().graphsDirectory)
                withContext(Dispatchers.IO) {
                    check(graphs.isDirectory || graphs.mkdirs()) { "Could not create graph directory" }
                    val destination = File(graphs, graph)
                    check(!destination.exists()) { "Restore destination already exists" }
                    java.nio.file.Files.move(imported.directory.toPath(), destination.toPath())
                    published = true
                    staging = null
                }
                val recovered = bridge.callCore(JSONObject().put("apiVersion", 1).put("method", "dispatch")
                    .put("params", JSONObject().put("action", "recoverLocalGraphs").put("payload",
                        JSONObject().put("graphsDirectory", graphs.path).toString())).toString())
                check(JSONObject(recovered).optBoolean("ok")) { "Restored files could not be added to the graph list" }
                applyCoreResponse(recovered)
                val opened = executeEffect(NativeEffect(0, "open-graph", graph))
                check(opened.succeeded && opened is NativeEffectResolution.CoreResponse) { opened.message }
                applyCoreResponse(opened.response)
                graphFilesStatus = "Restored as $name."
            } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) {
                graphFilesStatus = if (published) "The restored graph is saved, but could not be opened: ${error.message}"
                    else "Restore failed: ${error.message}"
            } finally {
                withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { staging?.deleteRecursively() }
                graphFilesBusy = false
            }
        }
    }

    private suspend fun flushGraphEditor() {
        withContext(Dispatchers.Main) { NativeEditorInput.flush() }
        withContext(drainDispatcher) { effectDrain?.drain(scope) }
    }

    fun closeAccountProfile() {
        accountProfileOpen = false
        scope.launch { hostUpdate("resume-settings", "null") }
    }

    suspend fun refreshAccountProfileToken() {
        try { restoreCoreAccessToken() }
        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
        catch (_: Exception) { logRuntime("warn", "sync", "Profile saved. Sync authentication will refresh on retry.") }
    }

    private val mainThreadEffectKinds = setOf(
        "present-account-profile",
        "present-graph-files",
        "present-attachment",
        "open-graph",
        "unlock-graph",
        "create-graph",
        "delete-local-graph",
        "save-settings",
        "sign-in",
        "sign-out",
    )

    private suspend fun executeEffect(effect: NativeEffect): NativeEffectResolution {
        if (effect.kind == "open-external-url" &&
            com.logseq.logseq.EditorSettingsDestination.resolve(effect.text) != null) {
            withContext(Dispatchers.Main) {
                presentSettingsDestination(com.logseq.logseq.EditorSettingsDestination.resolve(effect.text)!!)
            }
            return NativeEffectResolution.Discard()
        }
        if (effect.kind in setOf("open-graph", "create-graph") && canBackUpGraph) {
            try { graphFileCall("saveGraphEditing", JSONObject()) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { return NativeEffectResolution.Discard(false, "Save the current edit before switching graphs: ${error.message}") }
            maintainLocalHistory(force = true)
        }
        if (effect.kind in mainThreadEffectKinds) {
            return withContext(Dispatchers.Main) { executeEffectOnMain(effect) }
        }
        val executor = coreEffects
            ?: return NativeEffectResolution.Discard(
                succeeded = false,
                message = "The native core effect executor is unavailable",
            )
        if (effect.kind == "node-property") {
            val property = JSONObject(effect.text)
            if (property.optString("action") == "setTaskReminder" && !property.isNull("timestampMs")) {
                val allowed = withContext(Dispatchers.Main) {
                    if (TaskReminderAlarms.notificationsAllowed(activity)) true
                    else if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        activity.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                        android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        (activity as? MainActivity)?.requestNotificationPermission() == true &&
                            TaskReminderAlarms.notificationsAllowed(activity)
                    } else false
                }
                publishTaskNotificationPermission()
                if (!allowed) return NativeEffectResolution.Failure(activity.getString(R.string.task_reminder_permission_blocked))
            }
        }
        val resolution = executor.execute(effect)
        if (resolution.succeeded && effect.kind in setOf("node-property", "delete-block", "delete-page",
                "set-outliner-task-status", "save-outliner-editing")) requestTaskReminderRefresh()
        if (effect.kind == "save-outliner-editing" && resolution.succeeded) {
            mainHandler.post { scheduleStoppedWidgetRefresh() }
        }
        return resolution
    }

    private suspend fun executeEffectOnMain(effect: NativeEffect): NativeEffectResolution {
        if (effect.kind == "present-graph-files") {
            graphFilesOpen = true
            return NativeEffectResolution.Discard()
        }
        if (effect.kind == "present-account-profile") {
            accountProfileOpen = true
            return NativeEffectResolution.Discard()
        }
        if (effect.kind == "present-attachment") {
            return try {
                if (effect.text == "audio") {
                    presentAudioRecording(null)
                } else {
                    for (asset in assetImporter.importDraft(effect.text)) {
                        val payload = AndroidImportedAsset.fromMap(asset).payload()
                        hostUpdate("composer-asset", payload.toString())
                    }
                }
                NativeEffectResolution.Discard()
            } catch (error: Throwable) {
                reportError(error)
                NativeEffectResolution.Failure(error.toString())
            }
        }
        val executor = coreEffects
            ?: return NativeEffectResolution.Discard(
                succeeded = false,
                message = "The native core effect executor is unavailable",
            )
        val deletingOpenGraph = effect.kind == "delete-local-graph" && effect.text == selectedGraphId
        if (deletingOpenGraph) {
            hasOpenGraph = false
            graphCatalogAutoRefresh?.stopPeriodic()
            graphEventsSession.cancel()
            pendingSyncJob?.cancel()
            graphEventsSession.join()
            pendingSyncJob?.join()
            pendingSyncJob = null
            pendingSyncRequested = false
            val closed = bridge.callCore(JSONObject()
                .put("apiVersion", 1).put("method", "dispatch")
                .put("params", JSONObject().put("action", "closeGraph")
                    .put("payload", JSONObject().put("graphId", effect.text).toString()))
                .toString())
            val response = JSONObject(closed)
            if (!response.optBoolean("ok")) {
                runCoreRestore(hasAuthenticatedSession, platformEffects.loadStorageState())
                return NativeEffectResolution.Failure(response.optJSONObject("error")?.optString("message").orEmpty())
            }
            appliedServerT = -1L
            applyCoreResponse(closed)
        }
        val resolution = executor.execute(effect)
        if (resolution is NativeEffectResolution.CoreResponse) trackSyncState(resolution.response)
        if (effect.kind == "save-outliner-editing" && resolution.succeeded) scheduleStoppedWidgetRefresh()
        if (effect.kind == "delete-local-graph" && resolution.succeeded) {
            TaskReminderAlarms.clear(activity, effect.text)
            val removed = bridge.callCore(JSONObject()
                .put("apiVersion", 1).put("method", "dispatch")
                .put("params", JSONObject().put("action", "removeLocalGraph")
                    .put("payload", JSONObject().put("graphId", effect.text).toString()))
                .toString())
            if (JSONObject(removed).optBoolean("ok")) {
                applyCoreResponse(removed)
            }
        }
        if (deletingOpenGraph) {
            if (resolution.succeeded) {
                platformEffects.persistSelectedGraphId("")
                selectedGraphId = ""
            } else {
                runCoreRestore(hasAuthenticatedSession, platformEffects.loadStorageState())
            }
            updateCatalogPolling("delete-local-graph")
        }
        if (effect.kind == "save-settings" && resolution.succeeded) {
            val storage = platformEffects.loadStorageState()
            appearance = storage.settings.appearance
            language = storage.settings.language
            darkTheme = storage.settings.darkTheme
            if (automaticTaskReminders != storage.settings.automaticTaskReminders) {
                automaticTaskReminders = storage.settings.automaticTaskReminders
                if (automaticTaskReminders) {
                    (activity as? MainActivity)?.requestNotificationPermission()
                } else {
                    TaskReminderAlarms.disableAutomatic(activity)
                }
                publishTaskNotificationPermission()
                requestTaskReminderRefresh()
            }
            if (storage.baseUrl != storageBaseUrl) {
                TaskReminderAlarms.clear(activity)
                graphCatalogAutoRefresh?.stopPeriodic()
                hasOpenGraph = false
                graphEventsSession.cancel()
                pendingSyncJob?.cancel()
                graphEventsSession.join()
                pendingSyncJob?.join()
                pendingSyncJob = null
                pendingSyncRequested = false
                selectedGraphId = ""
                appliedServerT = -1L
                storageBaseUrl = storage.baseUrl
                platformEffects.persistSelectedGraphId("")
                runCoreRestore(hasAuthenticatedSession, storage.copy(selectedGraphId = ""))
            }
        }
        if (effect.kind == "sign-in" && resolution.succeeded &&
            runCatching { JSONObject(resolution.message).optBoolean("signedIn") }.getOrDefault(false)) {
            restoreCore(hasStoredSession = true)
        }
        if (effect.kind == "sign-out" && resolution.succeeded) {
            hasAuthenticatedSession = false
            hasOpenGraph = false
            TaskReminderAlarms.clear(activity)
            graphCatalogAutoRefresh?.stopPeriodic()
            graphEventsSession.cancel()
            pendingSyncJob?.cancel()
            graphEventsSession.join()
            pendingSyncJob?.join()
            pendingSyncJob = null
            pendingSyncRequested = false
            val payload = JSONObject()
                .put("baseUrl", storageBaseUrl)
                .put("graphId", selectedGraphId)
                .put("token", "")
                .toString()
            val cleared = bridge.callCore(JSONObject()
                .put("apiVersion", 1).put("method", "dispatch")
                .put("params", JSONObject().put("action", "configure").put("payload", payload))
                .toString())
            configuredAccessToken = ""
            applyCoreResponse(cleared)
        }
        if (resolution.succeeded &&
            effect.kind in setOf("open-graph", "unlock-graph", "create-graph")
        ) {
            hasOpenGraph = true
            requestTaskReminderRefresh()
            resumeAudioRecording()
            appEntries.markReady()
            graphCatalogAutoRefresh?.stopPeriodic()
            requestSyncNow()
            // First post-open snapshots ship an empty sidebar; fill it
            // off the launch path once the journal is up.
            loadSidebarAfterOpen()
        }
        if (resolution.succeeded &&
            effect.kind in setOf("send-capture", "send-task", "send-tagged", "sync-now")
        ) {
            requestSyncNow()
        }
        return resolution
    }

    // --- Bootstrap / restore ---

    private fun loadSidebarAfterOpen() {
        scope.launch {
            try {
                graphLifecycle?.loadSidebar()?.let { applyCoreResponse(it) }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                reportError(error)
            }
        }
    }

    private fun restoreCore(hasStoredSession: Boolean, storage: AndroidStorageState? = null) {
        val active = activeBootstrap
        if (active != null) {
            if (hasStoredSession && !activeBootstrapHadSession) {
                scope.launch {
                    active.join()
                    restoreCore(hasStoredSession = true)
                }
            }
            return
        }
        activeBootstrapHadSession = hasStoredSession
        activeBootstrap = scope.launch {
            try {
                runCoreRestore(hasStoredSession, storage)
            } finally {
                activeBootstrap = null
            }
        }
    }

    private suspend fun runCoreRestore(hasStoredSession: Boolean, storage: AndroidStorageState?) {
        try {
            val restoredAuthentication = restoreAndroidAuthentication(hasStoredSession, platformEffects::restoreAccessToken)
            hasAuthenticatedSession = restoredAuthentication.hasSession
            if (hasStoredSession && !restoredAuthentication.hasSession) {
                hostUpdate(
                    kind = "authentication",
                    payload = JSONObject()
                        .put("state", "signedOut")
                        .put("errorMessage", JSONObject.NULL)
                        .toString(),
                )
                AndroidLaunchMetrics.report("authentication_published")
            }
            if (restoredAuthentication.unavailable) {
                logRuntime("info", "core", "Authentication refresh unavailable; restoring cached state without a network token")
            }
            logRuntime("info", "core", "Restoring core state")
            val state = platformEffects.coreStartupState(restoredAuthentication.accessToken, storage)
            val restored = CoreBootstrap(
                callCore = bridge::callCore,
                trace = { traceGraphLifecycle("bootstrap $it") },
            ).restore(state)
            configuredAccessToken = restoredAuthentication.accessToken
            applyCoreResponse(restored.catalogResponse)
            restored.catalogRecoveryResponse?.let { applyCoreResponse(it) }
            graphCatalogAutoRefresh?.rememberCatalog(
                restored.catalogRecoveryResponse ?: restored.catalogResponse,
            )
            hostUpdate(
                kind = "local-graph-ids",
                payload = org.json.JSONArray(restored.localGraphIds).toString(),
            )
            hasOpenGraph = restored.graphResponse != null
            restored.graphResponse?.let { applyCoreResponse(it) }
            requestTaskReminderRefresh()
            uiSession.getString("session", null)?.let { session ->
                hostUpdate("restore-ui-session", session)
            }
            hostUpdate("push-preference", discussionPush.preferences.json().toString())
            deliverDiscussionPush()
            if (isOpeningInitialWidgetBlock) {
                try {
                    appEntries.deliverInitialWidgetBlocks(::reportWidgetLinkError)
                } catch (cancelled: kotlinx.coroutines.CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    reportWidgetLinkError(error)
                }
            }
            hostUpdate("graph-loading", "false")
            // The catalog patch carries the authentication snapshot the UI
            // renders against; by now auth state is published either way.
            AndroidLaunchMetrics.report("authentication_published")
            logRuntime("info", "core", "Core state restored")
            resumeAudioRecording()
            if (hasOpenGraph) {
                requestSyncNow()
                loadSidebarAfterOpen()
            }
            appEntries.markReady()
            updateCatalogPolling("restore")
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (error: Throwable) {
            reportError(error)
            hostUpdate("graph-loading", "false")
        } finally {
            isRestoringInitialGraph = false
            isOpeningInitialWidgetBlock = false
        }
    }

    private fun updateCatalogPolling(reason: String) {
        if (shouldPollGraphCatalog(hasAuthenticatedSession, hasOpenGraph, appIsForeground)) {
            graphCatalogAutoRefresh?.startPeriodic()
            scope.launch { graphCatalogAutoRefresh?.refresh() }
        } else {
            graphCatalogAutoRefresh?.stopPeriodic()
        }
    }

    // --- App entries (deep links + share intents) ---

    private fun reportQueuedAppEntryError(error: Throwable) {
        if (error is AndroidAppEntryRejected &&
            (error.code == "outliner_effect_failed" || error.code == "outliner_command_failed")
        ) {
            reportWidgetLinkError(error)
        } else {
            reportError(error)
        }
    }

    private fun reportWidgetLinkError(error: Throwable) {
        reportError(error)
        LogseqDialogs.notifyError(error.message ?: "The linked block could not be opened.")
    }

    private suspend fun handleAppEntry(entry: AndroidAppEntry) {
        logRuntime("info", "ui", "Handling Android app entry ${entry.kind}")
        when (entry.kind) {
            AndroidAppEntryKind.OpenCapture ->
                hostUpdate("open-capture", "{}")
            AndroidAppEntryKind.OpenJournal -> applyAppEntryCoreRequest(
                JSONObject()
                    .put("apiVersion", 1)
                    .put("method", "dispatch")
                    .put(
                        "params",
                        JSONObject().put("action", "clearSelectedPage"),
                    )
                    .toString()
            )
            AndroidAppEntryKind.DeepLink -> {
                val link = entry.deepLink
                val destination = com.logseq.logseq.EditorSettingsDestination.resolve(link?.get("url") as? String)
                if (destination != null) {
                    withContext(Dispatchers.Main) { presentSettingsDestination(destination) }
                } else applyAppEntryCoreRequest(entry.coreRequest())
            }
            AndroidAppEntryKind.SharedText -> applyAppEntryCoreRequest(entry.coreRequest())
            AndroidAppEntryKind.TaskReminder -> {
                val reminder = requireNotNull(entry.taskReminder)
                if (CLOUD_AUTH_ENABLED && !hasAuthenticatedSession) return
                if (!hasOpenGraph || selectedGraphId != reminder.graphId) {
                    val local = withContext(Dispatchers.IO) { platformEffects.loadStorageState().localGraphIds }
                    if (reminder.graphId !in local) return
                    val opened = executeEffect(NativeEffect(id = 0, kind = "open-graph", text = reminder.graphId))
                    if (!opened.succeeded) return
                    if (opened is NativeEffectResolution.CoreResponse) applyCoreResponse(opened.response)
                }
                pendingTaskReminder = reminder
                requestTaskReminderRefresh()
            }
            AndroidAppEntryKind.SharedAsset -> {
                check(hasOpenGraph) { "Open a graph before adding a shared attachment" }
                addImportedAsset(requireNotNull(entry.asset), targetBlockId = null)
            }
        }
    }

    private suspend fun presentJournalCalendar(): NativeEffectResolution {
        val day = com.logseq.logseq.ui.extensions.LogseqDialogs.chooseJournalDate()
            ?: return NativeEffectResolution.Discard()
        val response = JSONObject(bridge.callCore(
            JSONObject().put("apiVersion", 1).put("method", "dispatch")
                .put("params", JSONObject().put("action", "ensureJournal")
                    .put("payload", day.toString())).toString()
        ))
        if (!response.optBoolean("ok")) {
            return NativeEffectResolution.Failure(
                response.optJSONObject("error")?.optString("message") ?: "Could not open journal"
            )
        }
        val uuid = response.getJSONObject("result").getString("uuid")
        return NativeEffectResolution.HostUpdate(kind = "open-node", payload = JSONObject.quote(uuid))
    }

    private suspend fun applyAppEntryCoreRequest(request: String, allowGraphSwitch: Boolean = true) {
        val response = bridge.callCore(request)
        val decoded = JSONObject(response)
        if (!decoded.optBoolean("ok")) {
            val error = decoded.optJSONObject("error")
            val message = error?.optString("message")?.takeIf(String::isNotBlank)
            throw AndroidAppEntryRejected(message ?: "The native core rejected the Android app entry", error?.optString("code"))
        }
        applyCoreResponse(response)
        val result = decoded.optJSONObject("result")
        val graphID = result?.optString("deepLinkGraphId")?.takeIf { it.isNotEmpty() && it != "null" }
        if (graphID != null) {
            check(allowGraphSwitch) { "The linked graph did not finish opening" }
            val opened = executeEffect(NativeEffect(id = 0, kind = "open-graph", text = graphID))
            check(opened.succeeded) { opened.message }
            if (opened is NativeEffectResolution.CoreResponse) applyCoreResponse(opened.response)
            applyAppEntryCoreRequest(request, allowGraphSwitch = false)
            return
        }
        result?.optString("deepLinkNodeUuid")?.takeIf { it.isNotEmpty() && it != "null" }?.let { uuid ->
            hostUpdate("open-node", JSONObject.quote(uuid))
        }
        decoded.optJSONObject("result")?.optString("deepLinkQuickAction")?.takeIf(String::isNotEmpty)?.let { action ->
            hostUpdate("open-quick-action", JSONObject.quote(action))
        }
    }

    // --- Attachments / audio ---

    private suspend fun persistUISession(encoded: String) = withContext(Dispatchers.IO) {
        val previous = uiSession.getString("session", null)?.let {
            runCatching { attachmentPaths(JSONObject(it)) }.getOrDefault(emptySet())
        }.orEmpty()
        val retained = attachmentPaths(JSONObject(encoded))
        check(uiSession.edit().putString("session", encoded).commit()) { "Could not save the UI session" }
        for (path in previous - retained) {
            val file = File(path)
            if (file.parentFile == assetImporter.draftDirectory) file.delete()
        }
    }

    private fun attachmentPaths(session: JSONObject): Set<String> = buildSet {
        val assets = session.optJSONArray("assets") ?: return@buildSet
        for (index in 0 until assets.length()) {
            assets.optJSONObject(index)?.optString("localPath")?.let(::add)
        }
    }

    suspend fun presentAttachment(kind: String, targetBlockId: String?) {
        logRuntime("info", "ui", "Requesting $kind attachment")
        val assets = assetImporter.import(kind)
        logRuntime("info", "ui", "Imported ${assets.size} $kind attachment(s)")
        var previousAssetUuid: String? = null
        for (imported in assets) {
            val asset = AndroidImportedAsset.fromMap(imported)
            addImportedAsset(asset, targetBlockId, previousAssetUuid)
            previousAssetUuid = asset.uuid
        }
    }

    private suspend fun addImportedAsset(
        asset: AndroidImportedAsset,
        targetBlockId: String?,
        afterAssetUuid: String? = null,
    ) {
        val response = bridge.callCore(asset.coreRequest(targetBlockId, afterAssetUuid))
        asset.requireAccepted(response)
        logRuntime("info", "core", "Added attachment ${asset.title}")
        applyCoreResponse(response)
    }

    suspend fun presentAudioRecording(targetBlockId: String?) {
        com.logseq.logseq.ui.extensions.LogseqDialogs.beginAudioRecording(targetBlockId, selectedGraphId)
        resumeAudioRecording()
    }

    private fun resumeAudioRecording() {
        val request = com.logseq.logseq.ui.extensions.LogseqDialogs.recordingRequest ?: return
        if (audioRecordingJob?.isActive == true) return
        audioRecordingJob = scope.launch {
            try {
                val recording = com.logseq.logseq.ui.extensions.LogseqDialogs.awaitAudioRecording(request)
                withContext(kotlinx.coroutines.NonCancellable) {
                    try {
                        if (recording != null) {
                            val (asset, transcript) = recording
                            check(hasOpenGraph && request.graphId == selectedGraphId) {
                                "The recording cannot be attached because its original graph is no longer open. Audio retained at ${asset.localPath}"
                            }
                            val response = bridge.callCore(asset.coreRequest(request.targetBlockId, transcript))
                            check(JSONObject(response).optBoolean("ok")) { "The native core rejected the recorded audio asset" }
                            applyCoreResponse(response)
                        }
                    } finally {
                        com.logseq.logseq.ui.extensions.LogseqDialogs.finishAudioRecording(request)
                    }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                reportError(error)
            }
        }
    }

    // --- Outliner platform commands ---

    private suspend fun handleOutlinerCommandBatch(batch: OutlinerPlatformCommandBatch) {
        for (command in batch.commands) {
            if (command.type.startsWith("setClipboard")) clipboardImageJob?.cancel()
            when (command.type) {
                "haptic" -> performHaptic(command.style)
                "confirmDelete" -> confirmDeletion(command.uuids)
                "setClipboardText" -> platformServices.copyText(command.text.orEmpty())
                "setClipboardBlocks" -> com.logseq.logseq.AndroidBlockClipboard.copy(activity, command.text.orEmpty())
                "setClipboardImages" -> command.imageClipboard?.let(::copyImages)
                "setClipboardReferences" -> platformServices.copyText(
                    command.uuids.joinToString("\n") { "[[$it]]" }
                )
                "setClipboardURLs" -> platformServices.copyText(
                    command.uuids.joinToString("\n") {
                        AndroidAppEntryParser.blockURL(batch.graphName.orEmpty(), it)
                    }
                )
                "pickAttachment" -> presentAttachment("files", command.uuid)
                "takePhoto" -> presentAttachment("camera", command.uuid)
                "recordAudio" -> presentAudioRecording(command.uuid)
                "focusBlock" -> Unit // autofocus handles it in the retained editor
            }
        }
    }

    private fun copyImages(clipboard: OutlinerPlatformCommand.ImageClipboard) {
        val timestamp = platformServices.clipboardTimestamp()
        clipboardImageJob = scope.launch {
            try {
                val paths = clipboard.images.map { image ->
                    graphAssetLoader.load(image.uuid, image.assetType, clipboard.graphId)
                }
                platformServices.copyImages(paths, replacing = timestamp, numbering = clipboard.images.map { it.numbered })
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                reportError(error)
                LogseqDialogs.notifyError(error.message ?: "The image could not be copied")
            }
        }
    }

    private fun performHaptic(style: String?) {
        val view = activity.window.decorView
        val constant = when (style) {
            "selection" -> HapticFeedbackConstantsCompat.CONFIRM
            else -> HapticFeedbackConstantsCompat.LONG_PRESS
        }
        ViewCompat.performHapticFeedback(view, constant)
    }

    private suspend fun confirmDeletion(blockIds: List<String>) {
        if (blockIds.isEmpty()) return
        val confirmed = com.logseq.logseq.ui.extensions.LogseqDialogs
            .confirmDeletion(blockIds.size > 1)
        if (confirmed) {
            hostUpdate("confirm-outliner-delete", "null")
            launchDrain()
        }
    }

    // --- Tracing / logging ---

    private fun reportError(error: Throwable) {
        if (isNetworkUnavailable(error)) {
            logRuntime("info", "ui", "Network temporarily unavailable (${error.javaClass.simpleName})")
            Log.w("LogseqRuntime", "Network temporarily unavailable", error)
            return
        }
        logRuntime("error", "ui", error.toString())
        Log.e("LogseqRuntime", "Effect failed\n${error.stackTraceToString()}")
    }

    private fun traceNativeEffect(message: String) {
        val interesting = listOf(
            "kind=open-graph", "kind=create-graph", "kind=unlock-graph",
            "kind=refresh-graphs", "kind=send-capture", "kind=send-task",
            "kind=search-nodes", "patch",
        )
        if (interesting.none(message::contains)) return
        Log.d("NativeEffect", message)
        logRuntime("info", "ui", message)
    }

    private fun traceGraphLifecycle(message: String) {
        Log.d("GraphLifecycle", message)
        logRuntime("info", "core", message)
    }

    private fun traceGraphCatalogRefresh(message: String) {
        Log.d("GraphCatalog", message)
        logRuntime("info", "core", message)
    }

    private fun logRuntime(level: String, source: String, message: String) {
        platformServices.appendRuntimeLog(level, source, message)
    }

    fun dispose() {
        graphCatalogAutoRefresh?.dispose()
        effectDrain?.dispose()
        bridge.onCoreIdle = null
        if (ownsCore) {
            NativeCoreSession.syncActive = null
            NativeCoreSession.updateActiveWidgetTask = null
            NativeCoreSession.refreshActiveRandomWidget = null
        }
        runtimeJob.cancel()
        NativeCoreSession.cleanupScope.launch {
            runtimeJob.join()
            graphProgress = null
            if (ownsCore) {
                AndroidGraphImportProgress.listener = null
                try { withContext(NativeCoreThread.dispatcher) { bridge.close() } }
                finally {
                    ownsCore = false
                    NativeCoreSession.gate.unlock(this@LogseqRuntime)
                }
            }
        }
    }

    val effectiveLanguage: String get() = language
    val effectiveAppearance: String get() = appearance
    val effectiveDarkTheme: String get() = darkTheme
}

// Recorded audio asset produced by the recording sheet — payload shape
// matches the former android_audio_recording.dart.
internal data class RecordedAudioAsset(
    val uuid: String,
    val title: String,
    val assetType: String,
    val size: Long,
    val checksum: String,
    val localPath: String,
) {
    fun coreRequest(targetBlockId: String?, transcript: String?): String = JSONObject()
        .put("apiVersion", 1)
        .put("method", "dispatch")
        .put(
            "params",
            JSONObject()
                .put("action", "addAsset")
                .put(
                    "payload",
                    JSONObject()
                        .put("uuid", uuid)
                        .put("title", title)
                        .put("assetType", assetType)
                        .put("assetSize", size)
                        .put("assetChecksum", checksum)
                        .put("localPath", localPath)
                        .apply {
                            if (!targetBlockId.isNullOrEmpty()) {
                                put("targetBlockId", targetBlockId)
                            }
                            if (!transcript.isNullOrBlank()) {
                                val transcriptUuid = java.util.UUID.nameUUIDFromBytes("recording-transcript:$uuid".encodeToByteArray())
                                put("transcript", transcript)
                                put("transcriptUUID", transcriptUuid.toString())
                            }
                        }
                        .toString(),
                ),
        )
        .toString()
}
