package com.logseq.logseq

import android.content.Intent
import android.view.KeyEvent
import android.net.Uri
import android.os.Bundle
import android.os.Build
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.edit
import androidx.activity.compose.setContent
import androidx.compose.ui.graphics.toArgb
import androidx.core.view.doOnPreDraw
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.logseq.logseq.runtime.AndroidLaunchMetrics
import com.logseq.logseq.runtime.LogseqRuntime
import com.logseq.logseq.ui.LogseqApp
import com.logseq.logseq.ui.LogseqTheme
import kotlinx.coroutines.launch
import com.logseq.logseq.AndroidE2EECrypto
import com.logseq.logseq.AndroidHttpTransport
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import com.logseq.logseq.AndroidRuntimeLogs

class MainActivity : ComponentActivity() {
    private lateinit var runtime: LogseqRuntime
    private var entryToken = java.util.UUID.randomUUID().toString()
    private var entryHandled = false
    private var notificationPermission: kotlinx.coroutines.CancellableContinuation<Boolean>? = null
    private val requestNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        result ->
        notificationPermission?.let { continuation ->
            notificationPermission = null
            continuation.resumeWith(Result.success(result))
        }
    }

    internal val hasRequestedNotifications: Boolean
        get() = getPreferences(MODE_PRIVATE).getBoolean("requestedNotifications", false)

    internal suspend fun requestNotificationPermission(): Boolean =
        kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
            if (Build.VERSION.SDK_INT < 33) { continuation.resumeWith(Result.success(true)); return@suspendCancellableCoroutine }
            check(notificationPermission == null)
            notificationPermission = continuation
            getPreferences(MODE_PRIVATE).edit { putBoolean("requestedNotifications", true) }
            requestNotifications.launch(android.Manifest.permission.POST_NOTIFICATIONS)
        }

    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean {
        // Unhandled shortcuts also reach a reading view with no focused field.
        // Focused editors consume theirs in the Compose pre-IME path first.
        val action = editorShortcutAction(event)
        if (::runtime.isInitialized && action != null && runtime.handleEditorShortcut(action)) return true
        return super.onKeyShortcut(keyCode, event)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && ::runtime.isInitialized) {
            // Window/decor focus can restore flags from the platform theme
            // after Compose's first SideEffect, including after a dialog closes.
            val dark = androidAppearanceIsDark(runtime.effectiveAppearance, resources.configuration)
            val background = LogseqTheme.colorScheme(dark, runtime.effectiveDarkTheme).background
            applyAndroidSystemBarAppearance(window, dark, background.toArgb())
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        AndroidE2EECrypto.initialize(applicationContext)
        AndroidHttpTransport.initialize(applicationContext)
        AndroidRuntimeLogs.shared.append(
            AndroidRuntimeLogLevel.INFO,
            AndroidRuntimeLogSource.UI,
            "Android host started",
        )
        super.onCreate(savedInstanceState)
        entryToken = savedInstanceState?.getString("entryToken") ?: entryToken
        entryHandled = savedInstanceState?.getBoolean("entryHandled") ?: false
        // App theme controls system-bar contrast, rather than an OS scrim.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }

        val initialWidgetLink = if (!entryHandled && intent?.action == Intent.ACTION_VIEW) {
            AndroidAppEntryParser.initialWidgetBlock(intent.dataString)
        } else null
        val token = entryToken
        runtime = LogseqRuntime(this, lifecycleScope)
        runtime.start(initialWidgetLink?.plus("captureUuid" to entryId(token, "link"))) {
            if (entryToken == token) {
                entryHandled = true
                setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
            }
        }

        AndroidLaunchMetrics.activity = this
        setContent {
            LogseqApp(runtime)
        }
        window.decorView.doOnPreDraw {
            AndroidLaunchMetrics.report("first_ui_rendered")
        }

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                runtime.onLifecycleResumed(resumed = true)
                try {
                    kotlinx.coroutines.awaitCancellation()
                } finally {
                    runtime.onLifecycleResumed(resumed = false)
                }
            }
        }
        if (initialWidgetLink == null && !entryHandled) enqueueIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        entryToken = java.util.UUID.randomUUID().toString()
        entryHandled = false
        enqueueIntent(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("entryToken", entryToken)
        outState.putBoolean("entryHandled", entryHandled)
        super.onSaveInstanceState(outState)
    }

    private fun enqueueIntent(intent: Intent?) {
        val token = entryToken
        lifecycleScope.launch {
            try {
                handleAppIntent(intent, token)
                if (entryToken == token) entryHandled = true
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.e("LogseqAppEntry", "Could not retain incoming share", error)
                com.logseq.logseq.ui.extensions.LogseqDialogs.notifyError(
                    error.message ?: "Could not retain incoming share")
            }
        }
    }

    private fun entryId(token: String, part: String): String =
        java.util.UUID.nameUUIDFromBytes("$token:$part".toByteArray(Charsets.UTF_8)).toString()

    private suspend fun handleAppIntent(intent: Intent?, token: String) {
        if (intent == null) return
        if (intent.action == TaskReminderAlarms.OPEN) {
            val path = intent.data?.pathSegments
            if (path?.size == 2) {
                val graphId = runCatching { java.util.UUID.fromString(path[0]) }.getOrNull()
                val taskId = runCatching { java.util.UUID.fromString(path[1]) }.getOrNull()
                if (graphId != null && taskId != null) {
                    runtime.publishAppEntry(mapOf(
                        "kind" to "task-reminder", "graphId" to graphId.toString(),
                        "taskId" to taskId.toString(), "captureUuid" to entryId(token, "task-reminder"),
                    ))
                }
            }
            intent.action = Intent.ACTION_MAIN
            intent.data = null
            return
        }
        val notificationGraph = intent.getStringExtra("graphId")
        val notificationEvent = intent.getStringExtra("eventId")
        if (notificationGraph != null && notificationEvent != null) {
            runtime.openDiscussionPush(notificationGraph, notificationEvent)
            intent.removeExtra("graphId")
            intent.removeExtra("eventId")
            return
        }
        if (intent.action == Intent.ACTION_VIEW) {
            AndroidAppEntryParser.deepLink(intent.dataString)?.let { publishAppEntry(it + ("captureUuid" to entryId(token, "link"))) }
            if (entryToken == token) setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
            return
        }
        if (intent.action != Intent.ACTION_SEND &&
            intent.action != Intent.ACTION_SEND_MULTIPLE
        ) {
            return
        }
        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        val sharedTitle = intent.getStringExtra(Intent.EXTRA_TITLE)
        if (!sharedText.isNullOrBlank() || !sharedTitle.isNullOrBlank()) {
            publishAppEntry(mapOf("kind" to "shared-text", "text" to sharedText, "title" to sharedTitle,
                "captureUuid" to entryId(token, "text")))
        }
        sharedUris(intent).forEach { uri ->
            runtime.assetImporter.importShared(uri, entryId(token, uri.toString()))?.let { asset ->
                publishAppEntry(mapOf("kind" to "shared-asset", "asset" to asset,
                    "captureUuid" to entryId(token, uri.toString())))
            }
        }
        if (entryToken == token) setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
    }

    private suspend fun publishAppEntry(entry: Map<String, Any?>) {
        Log.i("LogseqAppEntry", "Publishing kind=${entry["kind"]}")
        runtime.publishAppEntry(entry)
        AndroidRuntimeLogs.shared.append(
            AndroidRuntimeLogLevel.INFO,
            AndroidRuntimeLogSource.UI,
            "Received Android app entry kind=${entry["kind"]}",
        )
    }

    @Suppress("DEPRECATION")
    private fun sharedUris(intent: Intent): List<Uri> = buildList {
        intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let(::addAll)
        intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(::add)
        intent.clipData?.let { clips ->
            for (index in 0 until clips.itemCount) {
                clips.getItemAt(index).uri?.let(::add)
            }
        }
    }.distinct()

    @Deprecated("Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (runtime.assetImporter.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        if (runtime.audioRecorder.onRequestPermissionsResult(requestCode, grantResults)) return
        // Permissions the importer or other services may request fall
        // through to the platform default.
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onStart() {
        super.onStart()
        if (::runtime.isInitialized) runtime.onActivityStarted()
    }

    override fun onStop() {
        super.onStop()
        if (::runtime.isInitialized && !isChangingConfigurations) runtime.onActivityStopped()
    }

    override fun onDestroy() {
        if (::runtime.isInitialized) {
            runtime.audioRecorder.detach()
            runtime.audioPlayer.release()
            runtime.dispose()
        }
        super.onDestroy()
    }
}
