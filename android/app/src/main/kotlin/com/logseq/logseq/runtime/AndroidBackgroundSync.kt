package com.logseq.logseq.runtime

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.util.Log
import com.logseq.logseq.AndroidPlatformServices
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import com.logseq.logseq.AndroidRuntimeLogs
import com.logseq.logseq.AndroidSyncJobService
import com.logseq.logseq.AndroidWidgetContent
import com.logseq.logseq.CognitoAuthProvider
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import com.logseq.logseq.AndroidE2EECrypto
import com.logseq.logseq.AndroidHttpTransport
import com.logseq.logseq.widgetRequest
import org.json.JSONObject

internal enum class BackgroundSyncResult { Success, Skipped, Retry }

// One native session owns the process. A live UI supplies its own sync operation;
// a cold background job acquires the same lease before opening any database.
internal object NativeCoreSession {
    val gate = Mutex()
    @Volatile var syncActive: (suspend () -> BackgroundSyncResult)? = null
    @Volatile var updateActiveWidgetTask: (suspend (WidgetTaskStatusChange) -> Boolean)? = null
    @Volatile var refreshActiveRandomWidget: (suspend () -> Unit)? = null
    val cleanupScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
}

internal data class WidgetTaskStatusChange(
    val graphId: String,
    val uuid: String,
    val expectedStatusUuid: String,
    val statusUuid: String,
) {
    fun request(): String = widgetRequest("setWidgetTaskStatus", JSONObject()
        .put("graphId", graphId)
        .put("uuid", uuid)
        .put("expectedStatusUuid", expectedStatusUuid)
        .put("statusUuid", statusUuid))
}

internal object AndroidBackgroundSync {
    private const val logTag = "BackgroundSync"
    const val jobId = 0x1001
    private const val widgetSyncJobId = 0x1002

    fun log(message: String, warning: Boolean = false) {
        if (warning) Log.w(logTag, message) else Log.i(logTag, message)
        AndroidRuntimeLogs.shared.append(
            AndroidRuntimeLogLevel.INFO, AndroidRuntimeLogSource.CORE, message,
            persistForBackgroundSync = true,
        )
    }

    fun schedule(context: Context) {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(jobId) != null) {
            log("Background sync already scheduled trigger=periodic jobId=$jobId")
            return
        }
        val job = JobInfo.Builder(jobId, ComponentName(context, AndroidSyncJobService::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(15 * 60 * 1000L, 5 * 60 * 1000L)
            .setPersisted(true)
            .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            .build()
        if (scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) {
            log("Background sync scheduled trigger=periodic jobId=$jobId")
        } else {
            log("Background sync scheduling failed trigger=periodic jobId=$jobId", warning = true)
        }
    }

    suspend fun updateWidgetTaskStatus(context: Context, change: WidgetTaskStatusChange): Boolean {
        return try {
            withTimeoutOrNull(8_000) {
                NativeCoreSession.updateActiveWidgetTask?.let { return@withTimeoutOrNull it(change) }
                val owner = Any()
                NativeCoreSession.gate.lock(owner)
                try {
                    val saved = updateStoredWidgetTask(context, change)
                    if (saved && CLOUD_AUTH_ENABLED) scheduleWidgetSync(context)
                    saved
                } finally {
                    NativeCoreSession.gate.unlock(owner)
                }
            } ?: false
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w("LogseqWidgets", "Could not update widget task status", error)
            false
        }
    }

    suspend fun refreshRandomWidget(context: Context) {
        try {
            withTimeoutOrNull(8_000) {
                NativeCoreSession.refreshActiveRandomWidget?.let {
                    it()
                    return@withTimeoutOrNull
                }
                val owner = Any()
                NativeCoreSession.gate.lock(owner)
                try {
                    val bridge = LogseqNativeBridge()
                    if (restoreStoredWidgetGraph(context, bridge)) {
                        AndroidWidgetContent.refresh(context, bridge::callCore, resampleRandom = true)
                    }
                } finally {
                    NativeCoreSession.gate.unlock(owner)
                }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w("LogseqWidgets", "Could not refresh random blocks", error)
        }
    }

    private suspend fun updateStoredWidgetTask(context: Context, change: WidgetTaskStatusChange): Boolean {
        val bridge = LogseqNativeBridge()
        if (!restoreStoredWidgetGraph(context, bridge, change.graphId)) return false
        val saved = JSONObject(bridge.callCore(change.request())).optBoolean("ok")
        AndroidWidgetContent.refresh(context, bridge::callCore)
        return saved
    }

    private suspend fun restoreStoredWidgetGraph(
        context: Context,
        bridge: LogseqNativeBridge,
        expectedGraphId: String? = null,
    ): Boolean {
        val storage = AndroidStorageState.fromPlatformMap(AndroidPlatformServices(context).loadStorageState())
        if (storage.selectedGraphId !in storage.localGraphIds ||
            (expectedGraphId != null && storage.selectedGraphId != expectedGraphId)
        ) return false
        AndroidE2EECrypto.initialize(context.applicationContext)
        val restored = CoreBootstrap(bridge::callCore).restore(CoreStartupState(
            storage.databasePath, storage.graphsDirectory, storage.baseUrl,
            storage.selectedGraphId, storage.localGraphIds, accessToken = "",
        ))
        return restored.graphResponse != null
    }

    private fun scheduleWidgetSync(context: Context) {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(widgetSyncJobId) != null) return
        val job = JobInfo.Builder(widgetSyncJobId, ComponentName(context, AndroidSyncJobService::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPersisted(true)
            .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            .build()
        if (scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) {
            log("Background sync scheduled trigger=widget jobId=$widgetSyncJobId")
        } else {
            log("Background sync scheduling failed trigger=widget jobId=$widgetSyncJobId", warning = true)
        }
    }

    suspend fun run(context: Context): BackgroundSyncResult = try {
        withTimeout(90_000) {
            NativeCoreSession.syncActive?.let {
                log("Background sync running mode=active-pending-writes")
                return@withTimeout it()
            }
            val owner = Any()
            if (!NativeCoreSession.gate.tryLock(owner)) {
                log("Background sync retry reason=core-busy")
                return@withTimeout BackgroundSyncResult.Retry
            }
            log("Background sync running mode=stored-graph")
            try { withContext(Dispatchers.IO) { syncStoredGraph(context) } }
            finally { NativeCoreSession.gate.unlock(owner) }
        }
    } catch (timeout: TimeoutCancellationException) {
        currentCoroutineContext().ensureActive()
        log("Background sync retry reason=timeout", warning = true)
        BackgroundSyncResult.Retry
    } catch (cancelled: CancellationException) {
        currentCoroutineContext().ensureActive()
        log("Background sync retry reason=operation-cancelled")
        BackgroundSyncResult.Retry
    } catch (error: Exception) {
        log("Background sync failed exception=${error.javaClass.simpleName}", warning = true)
        BackgroundSyncResult.Retry
    }

    private suspend fun syncStoredGraph(context: Context): BackgroundSyncResult {
        if (!CLOUD_AUTH_ENABLED) {
            log("Background sync skipped reason=cloud-auth-disabled")
            return BackgroundSyncResult.Skipped
        }
        val authentication = CognitoAuthProvider(context)
        if (!authentication.hasStoredSession()) {
            log("Background sync skipped reason=no-stored-session")
            return BackgroundSyncResult.Skipped
        }
        val storage = AndroidStorageState.fromPlatformMap(AndroidPlatformServices(context).loadStorageState())
        if (storage.selectedGraphId.isEmpty() || storage.selectedGraphId !in storage.localGraphIds) {
            log("Background sync skipped reason=no-local-selected-graph")
            return BackgroundSyncResult.Skipped
        }
        val token = authentication.apiToken()?.takeIf { it.isNotBlank() }
        if (token == null) {
            log("Background sync skipped reason=no-access-token")
            return BackgroundSyncResult.Skipped
        }
        AndroidE2EECrypto.initialize(context.applicationContext)
        AndroidHttpTransport.initialize(context.applicationContext)
        val bridge = LogseqNativeBridge()
        val restored = CoreBootstrap(bridge::callCore).restore(CoreStartupState(
            storage.databasePath, storage.graphsDirectory, storage.baseUrl,
            storage.selectedGraphId, storage.localGraphIds, token))
        if (restored.graphResponse == null) {
            log("Background sync skipped reason=graph-locked")
            return BackgroundSyncResult.Skipped
        }
        var lastResponse = JSONObject(restored.graphResponse)
        if (lastResponse.optJSONObject("result")?.optString("selectedGraphOrigin") == "local") {
            log("Background sync skipped reason=local-only-graph")
            return BackgroundSyncResult.Skipped
        }
        val cursorBefore = lastResponse.optJSONObject("result")?.opt("appliedServerT") as? Number
        val job = currentCoroutineContext().job
        lateinit var pull: AndroidGraphEventsSync
        val pump = AndroidPendingSyncPump(bridge::callCore, { response ->
            lastResponse = JSONObject(response)
            check(lastResponse.optBoolean("ok")) { "The native core rejected background sync" }
        }, { !job.isActive }, sendWebSocket = { pull.sendPending(it) })
        pull = AndroidGraphEventsSync(bridge::callCore, { response ->
            lastResponse = JSONObject(response)
        }, { pump.run() }, { !job.isActive }, stopAfterFirstPull = true)
        val result = pull.runSession(AndroidGraphEventsSync.Connection(storage.selectedGraphId, storage.baseUrl, token))
        val state = lastResponse.optJSONObject("result")
        val cursorAfter = state?.opt("appliedServerT") as? Number
        val pendingFailed = state?.isNull("pendingSyncError") == false
        val replay = when (result) {
            AndroidGraphEventsSync.SessionOutcome.Completed -> "completed"
            AndroidGraphEventsSync.SessionOutcome.SnapshotRequired -> "snapshot-required"
            is AndroidGraphEventsSync.SessionOutcome.Retry -> "retry-requested"
            AndroidGraphEventsSync.SessionOutcome.Stopped -> "stopped"
        }
        log("Background sync replay result=$replay cursorBefore=$cursorBefore cursorAfter=$cursorAfter pendingWriteError=$pendingFailed")
        AndroidWidgetContent.refresh(context, bridge::callCore)
        return if (result == AndroidGraphEventsSync.SessionOutcome.Completed && !pendingFailed)
            BackgroundSyncResult.Success else BackgroundSyncResult.Retry
    }
}
