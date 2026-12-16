package com.logseq.logseq.ui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import com.logseq.logseq.LocalEditorAppearance
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import android.content.Context
import android.os.Build
import com.logseq.logseq.AudioRecordingService
import com.logseq.logseq.R
import java.util.Locale
import com.logseq.logseq.BuildConfig
import com.logseq.logseq.AndroidAudioTranscriber
import com.logseq.logseq.AndroidRuntimeLogs
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.logseq.logseq.applyAndroidSystemBarAppearance
import androidx.core.content.edit
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import com.logseq.logseq.runtime.LogseqRuntime
import com.logseq.logseq.runtime.RecordedAudioAsset
import com.logseq.logseq.ui.extensions.ImeDismissalSignal
import com.logseq.logseq.ui.extensions.LocalImeDismissalSignal
import com.logseq.logseq.ui.extensions.LogseqDialogs
import kotlinx.coroutines.launch

// Port of the former Dart app composable + app frame:
// Material theme + a plain surface hosting the LUI backend content,
// plus the modal hosts (audio recording sheet, delete confirmation,
// error snackbar) the runtime requests through LogseqDialogs.
@Composable
internal fun DocumentFindOverlayHost(
    findVisible: Boolean,
    query: String,
    position: Int,
    count: Int,
    focusRevision: Int,
    strings: DocumentFindStrings,
    onQueryChange: (String) -> Unit,
    onStep: (backwards: Boolean) -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    matchBoundsInRoot: Rect? = null,
    content: @Composable BoxScope.() -> Unit,
) {
    val density = LocalDensity.current
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val marginPx = with(density) { 8.dp.roundToPx() }
    val clearancePx = with(density) { 8.dp.roundToPx() }
    var hostBoundsInRoot by remember { mutableStateOf(Rect.Zero) }
    var cardSize by remember { mutableStateOf(IntSize.Zero) }
    val offsetY = floatingFindCardOffsetY(
        hostBoundsInRoot = hostBoundsInRoot,
        cardSize = cardSize,
        matchBoundsInRoot = if (findVisible) matchBoundsInRoot else null,
        marginPx = marginPx,
        clearancePx = clearancePx,
        isRtl = isRtl,
    )

    Box(modifier = modifier.onGloballyPositioned { if (it.isAttached) hostBoundsInRoot = it.boundsInRoot() }) {
        content()
        if (findVisible) {
            DocumentFindBar(
                query = query,
                position = position,
                count = count,
                focusRevision = focusRevision,
                strings = strings,
                onQueryChange = onQueryChange,
                onStep = onStep,
                onClose = onClose,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .offset { IntOffset(0, offsetY) }
                    .padding(top = 8.dp, start = 8.dp, end = 8.dp)
                    .onSizeChanged { cardSize = it },
            )
        }
    }
}

@Composable
internal fun Modifier.logseqContentHostInsets(): Modifier =
    windowInsetsPadding(WindowInsets.safeDrawing)
        // LUI's editor chrome is anchored to the bottom of this host. Keep
        // command results above IMEs that do not reliably honor adjustResize.
        .imePadding()

@Composable
internal fun LogseqApp(runtime: LogseqRuntime) {
    val systemDark = isSystemInDarkTheme()
    val dark = when (runtime.effectiveAppearance) {
        "light" -> false
        "dark" -> true
        else -> systemDark
    }
    val window = LocalActivity.current?.window
    val colorScheme = LogseqTheme.colorScheme(dark, runtime.effectiveDarkTheme)
    SideEffect {
        if (window != null) {
            applyAndroidSystemBarAppearance(window, dark, colorScheme.background.toArgb())
        }
    }
    val appearance = runtime.editorAppearance.value
    val (unscaledDensity, appDensity) = rememberScaledAppDensity(appearance.uiPercent)
    val uiLanguage = rememberDeltosUiLanguage(runtime.effectiveLanguage)
    val documentFindStrings = rememberDocumentFindStrings(uiLanguage)
    CompositionLocalProvider(
        LocalAppUnscaledDensity provides unscaledDensity,
        LocalDensity provides appDensity,
        LocalEditorAppearance provides appearance,
        LocalDeltosUiLanguage provides uiLanguage,
    ) {
    MaterialExpressiveTheme(
        colorScheme = colorScheme,
        typography = LogseqTheme.typography,
    ) {
        val imeDismissal = remember { ImeDismissalSignal() }
        // Compose owns insets callbacks on its owner view, so listen at the
        // window root where the IME animation callback remains registered.
        val hostView = LocalView.current.rootView
        DisposableEffect(hostView, imeDismissal) {
            val callback = object : WindowInsetsAnimationCompat.Callback(
                WindowInsetsAnimationCompat.Callback.DISPATCH_MODE_CONTINUE_ON_SUBTREE,
            ) {
                override fun onPrepare(animation: WindowInsetsAnimationCompat) {
                    val insets = ViewCompat.getRootWindowInsets(hostView)
                    val hidingIme = insets != null &&
                        insets.isVisible(WindowInsetsCompat.Type.ime()) &&
                        insets.getInsets(WindowInsetsCompat.Type.ime()).bottom > 0
                    if ((animation.typeMask and WindowInsetsCompat.Type.ime()) != 0 && hidingIme) {
                        imeDismissal.notifyStarted()
                    }
                }

                override fun onProgress(
                    insets: WindowInsetsCompat,
                    runningAnimations: MutableList<WindowInsetsAnimationCompat>,
                ): WindowInsetsCompat = insets
            }
            ViewCompat.setWindowInsetsAnimationCallback(hostView, callback)
            onDispose { ViewCompat.setWindowInsetsAnimationCallback(hostView, null) }
        }
        androidx.compose.runtime.CompositionLocalProvider(
            dev.lui.LocalLuiThemeDark provides dark,
            dev.lui.LocalLuiSemanticColors provides LogseqTheme.semanticColors(MaterialTheme.colorScheme),
            LocalImeDismissalSignal provides imeDismissal,
        ) {
            if (BuildConfig.DEBUG) {
                LaunchedEffect(Unit) {
                    AndroidRuntimeLogs.errors.collect { LogseqDialogs.notifyError(it) }
                }
            }
            if (runtime.graphFilesOpen) GraphFilesDialog(runtime)
            if (runtime.accountProfileOpen) AccountProfileSheet(
                readProfile = runtime.authentication::readProfile,
                updateProfile = { name, photo ->
                    runtime.authentication.updateProfile(name, photo)
                    runtime.refreshAccountProfileToken()
                },
                dismiss = runtime::closeAccountProfile,
            )
            Scaffold { padding ->
                // Expose test tags as accessibility resource IDs for Maestro.
                val host = Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }
                val rootId = runtime.rootNodeId
                val loading = runtime.isOpeningInitialWidgetBlock || runtime.isRestoringInitialGraph ||
                    (rootId == null && runtime.startupError == null)
                if (loading) {
                    Box(host, contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(Modifier.testTag("spinner.graph-loading"))
                    }
                } else if (rootId != null) {
                    DocumentFindOverlayHost(
                        findVisible = DocumentFind.visible,
                        query = DocumentFind.query,
                        position = DocumentFind.position,
                        count = DocumentFind.count,
                        focusRevision = DocumentFind.focusRevision,
                        strings = documentFindStrings,
                        onQueryChange = DocumentFind::change,
                        onStep = DocumentFind::step,
                        onClose = DocumentFind::close,
                        matchBoundsInRoot = DocumentFind.matchBoundsInRoot,
                        modifier = host
                            .padding(padding)
                            .consumeWindowInsets(padding)
                            .logseqContentHostInsets()
                            .editorShortcuts(runtime::handleEditorShortcut),
                    ) {
                        runtime.backend.Content(rootId)
                        DeleteConfirmationDialog()
                    }
                    BackHandler(enabled = DocumentFind.visible) { DocumentFind.close() }
                }
            }
            val error = LogseqDialogs.errorMessage
            if (error != null) {
                val dialogDensity = LocalDensity.current
                val dialogUnscaledDensity = LocalAppUnscaledDensity.current
                AlertDialog(
                    onDismissRequest = LogseqDialogs::clearError,
                    title = {
                        ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                            Text("Error")
                        }
                    },
                    text = {
                        ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                            Box(Modifier.verticalScroll(rememberScrollState())) {
                                Text(error)
                            }
                        }
                    },
                    confirmButton = {
                        ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                            TextButton(onClick = LogseqDialogs::clearError) { Text("OK") }
                        }
                    },
                )
            }
            if (runtime.editorAppearanceOpen) EditorAppearanceDialog(runtime)
            if (ShortcutHelp.visible) {
                ShortcutHelpDialog(
                    language = uiLanguage,
                    onDismiss = { ShortcutHelp.visible = false },
                )
            }
            AudioRecordingDialog(runtime.audioRecorder)
            JournalCalendarDialog()
            ImageGalleryHost()
            GraphProgressDialog(runtime.graphProgress)
        }
    }
}
}

@Composable
private fun AudioRecordingDialog(recorder: com.logseq.logseq.AndroidAudioRecorder) {
    val request = LogseqDialogs.recordingRequest ?: return
    val context = LocalContext.current
    val displayLocale = LocalConfiguration.current.locales[0]
    val preferences = remember { context.getSharedPreferences("audio-recording", Context.MODE_PRIVATE) }
    var language by remember(request) {
        mutableStateOf(AndroidAudioTranscriber.defaultLanguage(preferences.getString("language", null)))
    }
    var languageMenu by remember { mutableStateOf(false) }
    val state by AudioRecordingService.state.collectAsState()
    val scope = request.scope
    val locked = state.preparing || request.busy
    val transcriptScroll = rememberScrollState()
    val error = request.error ?: state.error

    fun startRecording() {
        if (request.busy || state.hasRecording || state.preparing) return
        request.busy = true
        request.error = null
        preferences.edit { putString("language", language.toLanguageTag()) }
        scope.launch {
            try {
                recorder.start(if (request.transcriptionEnabled) language else null)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                request.error = failure.localizedMessage
                AndroidRuntimeLogs.shared.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.UI, failure.toString())
            } finally {
                request.busy = false
            }
        }
    }

    LaunchedEffect(request, recorder) {
        request.transcriptionEnabled = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            preferences.getBoolean("transcribe", true)
        startRecording()
    }
    LaunchedEffect(state.transcript) { transcriptScroll.animateScrollTo(transcriptScroll.maxValue) }

    fun cancel() {
        recorder.cancel()
        request.result.complete(null)
    }

    val dialogDensity = LocalDensity.current
    val dialogUnscaledDensity = LocalAppUnscaledDensity.current

    AlertDialog(
        onDismissRequest = { if (!request.busy && !request.result.isCompleted) cancel() },
        title = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                Text(stringResource(R.string.audio_recording))
            }
        },
        text = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    LinearProgressIndicator(progress = { state.level }, modifier = Modifier.weight(1f))
                    Text("%d:%02d".format(state.seconds / 60, state.seconds % 60), modifier = Modifier.padding(start = 12.dp))
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(
                            checked = request.transcriptionEnabled,
                            enabled = !locked,
                            modifier = Modifier.testTag("toggle.audio.transcription")
                                .semantics { testTagsAsResourceId = true },
                            onCheckedChange = {
                                request.transcriptionEnabled = it
                                preferences.edit { putBoolean("transcribe", it) }
                                recorder.setTranscriptionLanguage(if (it) language else null)
                            },
                        )
                        Text(stringResource(R.string.audio_transcribe))
                    }
                    if (request.transcriptionEnabled) {
                        Box {
                            TextButton(enabled = !locked, onClick = { languageMenu = true },
                                modifier = Modifier.testTag("audio.language")) {
                                Text(stringResource(R.string.audio_language) + ": " + language.getDisplayName(displayLocale))
                            }
                            DropdownMenu(expanded = languageMenu, onDismissRequest = { languageMenu = false }) {
                                ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                                    AndroidAudioTranscriber.languages.sortedBy { it.getDisplayName(displayLocale) }.forEach { item ->
                                        DropdownMenuItem(text = { Text(item.getDisplayName(displayLocale)) }, onClick = {
                                            language = item
                                            preferences.edit { putString("language", item.toLanguageTag()) }
                                            recorder.setTranscriptionLanguage(item)
                                            languageMenu = false
                                        })
                                    }
                                }
                            }
                        }
                    }
                }
                if (request.transcriptionEnabled && (error == null || state.transcript.isNotBlank())) {
                    Column(modifier = Modifier.padding(top = 12.dp).height(180.dp).verticalScroll(transcriptScroll)) {
                        if (error == null && (state.preparing || state.preparingTranscription)) {
                            LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                            Text(stringResource(R.string.audio_preparing), modifier = Modifier.padding(top = 8.dp))
                        }
                        if (state.transcript.isNotBlank() || (state.recording && !state.preparingTranscription)) {
                            SelectionContainer {
                                Text(state.transcript.ifBlank { stringResource(R.string.audio_listening) },
                                    modifier = Modifier.testTag("audio.transcript"))
                            }
                        }
                    }
                }
                error?.let {
                    Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 8.dp))
                }
            }
            }
        },
        confirmButton = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
            TextButton(
                enabled = !request.busy && !request.result.isCompleted && !state.preparing,
                modifier = Modifier.testTag(if (state.hasRecording) "button.audio.stop" else "button.audio.start"),
                onClick = {
                    if (!state.hasRecording) {
                        startRecording()
                    } else {
                        request.busy = true
                        request.error = null
                        scope.launch {
                            try {
                                val recording = recorder.stop()
                                val map = recording.asset
                                request.transcript = recording.transcript
                                request.result.complete(RecordedAudioAsset(
                                    uuid = map["uuid"] as String,
                                    title = map["title"] as String,
                                    assetType = map["assetType"] as String,
                                    size = (map["size"] as Number).toLong(),
                                    checksum = map["checksum"] as String,
                                    localPath = map["localPath"] as String,
                                ))
                            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                                throw cancelled
                            } catch (failure: Exception) {
                                request.error = failure.localizedMessage
                                AndroidRuntimeLogs.shared.append(AndroidRuntimeLogLevel.ERROR, AndroidRuntimeLogSource.UI, failure.toString())
                            } finally {
                                request.busy = false
                            }
                        }
                    }
                },
            ) { Text(stringResource(if (state.hasRecording) R.string.audio_stop else R.string.audio_start)) }
            }
        },
        dismissButton = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                TextButton(enabled = (!request.busy || state.preparing) && !request.result.isCompleted, onClick = { cancel() }) {
                    Text(stringResource(android.R.string.cancel))
                }
            }
        },
    )
}
@Composable
private fun DeleteConfirmationDialog() {
    val request = LogseqDialogs.deleteConfirmation ?: return
    val dialogDensity = LocalDensity.current
    val dialogUnscaledDensity = LocalAppUnscaledDensity.current
    AlertDialog(
        modifier = androidx.compose.ui.Modifier.semantics { testTagsAsResourceId = true },
        onDismissRequest = { request.result.complete(false) },
        title = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                Text(if (request.multiple) "Delete blocks?" else "Delete block?")
            }
        },
        text = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                Text(
                    if (request.multiple) {
                        "The selected blocks will be removed permanently."
                    } else {
                        "The selected block will be removed permanently."
                    }
                )
            }
        },
        confirmButton = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                TextButton(
                    modifier = Modifier.testTag("button.outliner-delete.confirm"),
                    onClick = { request.result.complete(true) },
                ) { Text("Delete") }
            }
        },
        dismissButton = {
            ProvideForwardedAppDensity(dialogDensity, dialogUnscaledDensity) {
                TextButton(onClick = { request.result.complete(false) }) { Text("Cancel") }
            }
        },
    )
}
