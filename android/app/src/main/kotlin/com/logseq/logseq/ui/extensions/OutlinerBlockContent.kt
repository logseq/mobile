package com.logseq.logseq.ui.extensions

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.webkit.WebView
import android.webkit.WebViewClient
import android.view.WindowManager
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.awaitLongPressOrCancellation
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.DropdownMenuGroup
import androidx.compose.material3.DropdownMenuPopup
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MenuAnchorPosition
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.SelectableDropdownMenuItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.PopupProperties
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.foundation.draganddrop.dragAndDropTarget
import androidx.compose.foundation.draganddrop.dragAndDropSource
import androidx.compose.ui.draganddrop.DragAndDropEvent
import androidx.compose.ui.draganddrop.DragAndDropTarget
import androidx.compose.ui.draganddrop.DragAndDropTransferData
import androidx.compose.ui.draganddrop.toAndroidDragEvent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.isOutOfBounds
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.em
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import com.logseq.logseq.AndroidAudioPlayer
import com.logseq.logseq.runtime.logseqIconResolver
import com.logseq.logseq.ui.LocalAppUnscaledDensity
import com.logseq.logseq.ui.ProvideForwardedAppDensity
import com.logseq.logseq.ui.clampUiScalePercent
import kotlin.math.abs
import com.logseq.logseq.runtime.AndroidLaunchMetrics
import dev.lui.LuiExtensionContext
import dev.lui.luiThemeColor
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.CancellationException
import org.json.JSONArray
import org.json.JSONObject

// Port of _OutlinerBlockContent + markup/asset/embedded hosts from
// the former logseq_extensions.dart, android_audio_playback.dart,
// android_embedded_media.dart, android_math.dart, android_cloze.dart.

// Block text matches iOS `.body` (17pt, ~22pt leading).
internal val outlinerBodyStyle: TextStyle
    @Composable get() = MaterialTheme.typography.bodyLarge.copy(
        fontSize = (if (LocalPropertyValue.current) 16.sp else 17.sp) * com.logseq.logseq.LocalEditorAppearance.current.scale,
        lineHeight = (if (LocalPropertyValue.current) 21.sp else 22.sp) * com.logseq.logseq.LocalEditorAppearance.current.scale,
    )

internal object BlockImageCache {
    private val bitmaps = object : android.util.LruCache<String, android.graphics.Bitmap>(16 * 1024) {
        override fun sizeOf(key: String, value: android.graphics.Bitmap): Int =
            (value.allocationByteCount / 1024).coerceAtLeast(1)
    }

    @Synchronized fun get(key: String): android.graphics.Bitmap? = bitmaps.get(key)
    @Synchronized fun put(key: String, value: android.graphics.Bitmap) { bitmaps.put(key, value) }
}

internal fun bitmapSampleSize(width: Int, height: Int, maxDimension: Int = 2048): Int {
    var sample = 1
    while (width / sample > maxDimension || height / sample > maxDimension) sample *= 2
    return sample
}

private fun decodeSampledBytes(bytes: ByteArray): android.graphics.Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply {
        inSampleSize = bitmapSampleSize(bounds.outWidth, bounds.outHeight)
    })
}

private fun decodeSampledFile(path: String): android.graphics.Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(path, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    return BitmapFactory.decodeFile(path, BitmapFactory.Options().apply {
        inSampleSize = bitmapSampleSize(bounds.outWidth, bounds.outHeight)
    })
}

internal data class OutlinerDragOrigin(val uuid: String, val x: Float)

internal data class OutlinerGesturePolicy(
    val takesTap: Boolean,
    val tapEvent: String,
    val allowsDrag: Boolean,
    val hasMenu: Boolean,
)

internal suspend fun AwaitPointerEventScope.awaitOutlinerTap(down: PointerInputChange): PointerInputChange? {
    val touchSlop = viewConfiguration.touchSlop
    while (true) {
        val change = awaitPointerEvent(PointerEventPass.Main).changes.singleOrNull() ?: return null
        if (change.id != down.id || change.isConsumed || change.isOutOfBounds(size, extendedTouchPadding) ||
            (change.position - down.position).getDistance() > touchSlop
        ) return null
        if (change.changedToUpIgnoreConsumed()) return change
        if (awaitPointerEvent(PointerEventPass.Final).changes.any { it.isConsumed }) return null
    }
}

@Suppress("DEPRECATION") // The gesture overload lets a hold release to the menu or move to lift the block.
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
internal fun OutlinerBlockContent(
    context: LuiExtensionContext,
    resolveAssetPath: (String) -> String,
    youtubeStarts: MutableMap<String, Int>,
    onOpenImage: ((String, String) -> Unit)? = null,
    loadImage: (suspend (String, String) -> String)? = null,
) {
    val uuid = context.string("block-id") ?: ""
    val title = context.string("title") ?: ""
    val markupJson = context.string("markup-json") ?: ""
    val completed = context.flag("is-completed")
    val isAsset = context.flag("is-asset")
    val linkOnly = remember(markupJson) { isLinkOnlyMarkup(markupJson) }
    val actionsJson = context.string("row-actions")
    val selectionMode = remember(actionsJson) { actionsJson?.contains("\"selectionMode\":true") == true }
    val interaction = context.string("interaction")
    val readOnly = interaction != null
    val allowDrag = remember(readOnly, actionsJson) {
        !readOnly && actionsJson?.contains("\"allowsDrag\":false") != true
    }
    val preview = interaction == "preview"
    val currentContext by rememberUpdatedState(context)
    val haptics by rememberUpdatedState(LocalHapticFeedback.current)
    var menuOpen by remember(uuid) { mutableStateOf(false) }
    val actions = remember(menuOpen, actionsJson) {
        if (!menuOpen) null else actionsJson?.let { runCatching { JSONObject(it) }.getOrNull() }
    }
    val tapEvent = if (selectionMode) "toggle-selection" else "edit"
    val pressBlock: () -> Unit = { currentContext.emit(tapEvent, "uuid" to uuid) }
    val hasActions = !actionsJson.isNullOrEmpty()
    val gesturePolicy by rememberUpdatedState(OutlinerGesturePolicy(
        takesTap = !isAsset && (!linkOnly || selectionMode),
        tapEvent = tapEvent,
        allowsDrag = allowDrag,
        hasMenu = hasActions,
    ))
    fun openBlockMenu() { menuOpen = true }
    val rowBounds = remember { object { var heightPx = 0; var position = Offset.Zero } }
    val density = LocalDensity.current.density
    var hoverPlacement by remember { mutableStateOf("after") }
    var dragHover by remember { mutableStateOf(false) }
    val targetHoverColor = when {
        dragHover -> MaterialTheme.colorScheme.primaryContainer
        menuOpen && actions?.optBoolean("selectionMember") != true ->
            (luiThemeColor("link", foreground = true) ?: MaterialTheme.colorScheme.primary).copy(alpha = 0.24f)
        else -> Color.Transparent
    }
    val hoverColor = if (targetHoverColor == Color.Transparent) {
        Color.Transparent
    } else {
        animateColorAsState(targetHoverColor, label = "dropHighlight").value
    }

    val dropTarget = remember(uuid, density) {
        object : DragAndDropTarget {
            private fun placement(event: DragAndDropEvent): String? {
                val drag = event.toAndroidDragEvent()
                val origin = drag.localState as? OutlinerDragOrigin ?: return null
                if (origin.uuid == uuid) return null
                return outlinerDropPlacement(
                    (drag.y - rowBounds.position.y) / density,
                    rowBounds.heightPx / density,
                    (drag.x - rowBounds.position.x) / density,
                    (drag.x - origin.x) / density,
                )
            }
            override fun onDrop(event: DragAndDropEvent): Boolean {
                dragHover = false
                val placement = placement(event) ?: return false
                currentContext.emit(
                    "drop",
                    "uuid" to uuid,
                    "placement" to placement,
                )
                return true
            }

            override fun onEntered(event: DragAndDropEvent) {
                onMoved(event)
            }

            override fun onMoved(event: DragAndDropEvent) {
                val placement = placement(event)
                dragHover = placement != null
                if (placement != null) hoverPlacement = placement
            }

            override fun onExited(event: DragAndDropEvent) {
                dragHover = false
            }

            override fun onEnded(event: DragAndDropEvent) {
                dragHover = false
            }
        }
    }

    val decoration = if (completed) TextDecoration.LineThrough else null
    val rowModifier = Modifier
            .fillMaxWidth()
            .onGloballyPositioned {
                rowBounds.heightPx = it.size.height
                rowBounds.position = it.positionInRoot()
                // First placed block ≈ first frame with real journal content.
                AndroidLaunchMetrics.report("journals_ui_ready")
            }
            .then(if (hoverColor == Color.Transparent) Modifier else Modifier.background(hoverColor, RoundedCornerShape(8.dp)))
            .then(if (readOnly || (linkOnly && !selectionMode && actions == null)) Modifier else
                Modifier.dragAndDropSource(block = {
                    awaitEachGesture {
                        val initialDown = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                        val policy = gesturePolicy
                        if (policy.takesTap) {
                            val down = awaitPointerEvent(PointerEventPass.Main).changes
                                .firstOrNull { it.id == initialDown.id && !it.isConsumed } ?: return@awaitEachGesture
                            down.consume()
                        }
                        val origin = OutlinerDragOrigin(uuid, rowBounds.position.x + initialDown.position.x)
                        val finished = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                            if (policy.takesTap) {
                                awaitOutlinerTap(initialDown)?.let { up ->
                                    up.consume()
                                    currentContext.emit(policy.tapEvent, "uuid" to uuid)
                                }
                            } else {
                                waitForUpOrCancellation(PointerEventPass.Initial)
                            }
                            true
                        }
                        if (finished == true) return@awaitEachGesture

                        // A hold confirms immediately. Movement lifts the block, while releasing opens its menu.
                        if (!policy.hasMenu) currentContext.emit("drag-start", "uuid" to uuid)
                        else haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        while (true) {
                            val event = awaitPointerEvent(PointerEventPass.Initial)
                            val pointer = event.changes.singleOrNull { it.id == initialDown.id } ?: break
                            if (event.changes.any { it.id != initialDown.id && it.pressed } || pointer.isConsumed) break
                            pointer.consume()
                            if (!pointer.pressed) {
                                if (policy.hasMenu) openBlockMenu()
                                break
                            }
                            if (policy.allowsDrag && (pointer.position - initialDown.position).getDistance() >= viewConfiguration.touchSlop) {
                                if (policy.hasMenu) currentContext.emit("drag-start", "uuid" to uuid)
                                startTransfer(DragAndDropTransferData(ClipData.newPlainText("Deltos block", uuid), localState = origin))
                                break
                            }
                        }
                    }
                }))
            .then(if (!allowDrag) Modifier else Modifier.dragAndDropTarget(
                shouldStartDragAndDrop = { (it.toAndroidDragEvent().localState as? OutlinerDragOrigin)?.uuid?.let { source -> source != uuid } == true },
                target = dropTarget,
            ))
            .testTag("outliner-block-content-$uuid")
    Box(
        modifier = rowModifier,
    ) {
        Column {
            if (isAsset) {
                ProjectedAsset(
                    uuid = uuid,
                    loadImage = loadImage,
                    title = title,
                    assetType = context.string("asset-type") ?: "",
                    localPath = resolveAssetPath(context.string("local-path") ?: ""),
                    preview = preview,
                    onPreview = if (preview) null else if (selectionMode) ({ _ -> pressBlock() }) else onOpenImage?.let { open ->
                        { path -> open(uuid, path) }
                    },
                    onBlockMenu = if (readOnly || !hasActions) null else ::openBlockMenu,
                    blockMenuLabel = actions?.optJSONObject("labels")?.optString("More actions", "More actions") ?: "More actions",
                    onSelect = if (selectionMode && !preview) ({ pressBlock() }) else null,
                )
            } else {
                CompositionLocalProvider(
                    LocalShowCodeLanguage provides (context.bool("show-code-language") ?: true),
                    LocalOutlinerBlockActions provides (hasActions || readOnly),
                    LocalOutlinerSelection provides (selectionMode || preview),
                    LocalOutlinerInteraction provides interaction,
                ) {
                    ProjectedMarkup(
                        youtubeStarts = youtubeStarts,
                        encoded = markupJson,
                        fallback = title,
                        completedDecoration = decoration,
                        onOpenNode = { context.emit("open-node", "uuid" to it) },
                        onTapFallback = { pressBlock() },
                    )
                }
            }
        }
        if (menuOpen && actions != null) {
            AndroidBlockActionMenu(actions, canEdit = linkOnly, canCut = !LocalPropertyValue.current,
                expanded = menuOpen, onDismiss = { menuOpen = false },
                onAction = { action ->
                    if (action == "edit") currentContext.emit("edit", "uuid" to uuid)
                    else currentContext.emit("menu-action", "payload" to action)
                },
                onStatus = { index -> currentContext.emit("set-status", "uuid" to uuid, "count" to index) })
        }
        if (dragHover) {
            val indicator = MaterialTheme.colorScheme.primary
            Canvas(Modifier.matchParentSize().testTag("outliner.drop.$hoverPlacement")) {
                val y = if (hoverPlacement == "before") 1.dp.toPx() else size.height - 1.dp.toPx()
                val start = if (hoverPlacement == "inside") 20.dp.toPx() else 0f
                drawLine(indicator, Offset(start, y), Offset(size.width, y), strokeWidth = 2.dp.toPx())
                drawCircle(indicator, radius = 3.dp.toPx(), center = Offset(start + 3.dp.toPx(), y))
            }
        }
    }
}

private fun Modifier.outlinerSelectionSwipe(
    uuid: String,
    onStart: () -> Unit,
    onDrag: (Float) -> Unit,
    onFinish: (Boolean) -> Unit,
): Modifier = pointerInput(uuid) {
    val swipeDistance = 44.dp.toPx()
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        val start = awaitHorizontalTouchSlopOrCancellation(down.id) { change, _ ->
            val travel = change.position - down.position
            if (travel.x < -abs(travel.y) * 1.5f) change.consume()
        } ?: return@awaitEachGesture
        var distance = down.position.x - start.position.x
        val leftSwipe = distance > 0
        if (leftSwipe) onStart()
        var selected = false
        try {
            val released = horizontalDrag(start.id) { change ->
                distance -= change.positionChange().x
                if (leftSwipe) onDrag(distance.coerceAtLeast(0f))
                change.consume()
            }
            selected = released && leftSwipe && distance >= swipeDistance
        } finally {
            onFinish(selected)
        }
    }
}

@Composable
internal fun OutlinerRowSwipeSurface(context: LuiExtensionContext) {
    val blockId = context.string("block-id").orEmpty()
    val currentContext by rememberUpdatedState(context)
    OutlinerRowSwipeContainer(
        blockId = blockId,
        enabled = context.flag("enabled"),
        markerInsetDp = context.int("marker-inset") ?: 0,
        onToggleSelection = { currentContext.emit("toggle-selection", "uuid" to blockId) },
    ) {
        context.Children()
    }
}

@Composable
internal fun OutlinerRowSwipeContainer(
    blockId: String,
    enabled: Boolean,
    markerInsetDp: Int,
    onToggleSelection: () -> Unit,
    content: @Composable () -> Unit,
) {
    if (!enabled) {
        content()
        return
    }
    val currentOnToggle by rememberUpdatedState(onToggleSelection)
    val rowBounds = remember { object { var coords: androidx.compose.ui.layout.LayoutCoordinates? = null } }
    val density = LocalDensity.current
    val markerInset = with(density) { markerInsetDp.dp.toPx() }
    val maxSwipe = with(density) { 48.dp.toPx() }
    fun swipeLimit(): Float {
        val left = rowBounds.coords?.takeIf { it.isAttached }?.positionInWindow()?.x ?: 0f
        return (left + markerInset).coerceIn(0f, maxSwipe)
    }
    var offset by remember(blockId) { mutableFloatStateOf(0f) }
    var swiping by remember(blockId) { mutableStateOf(false) }
    val displacement = if (!swiping && offset == 0f) {
        0f
    } else {
        animateFloatAsState(offset, if (swiping) snap() else spring(), label = "blockSwipeOffset").value
    }
    val swipe = if (!enabled) Modifier else Modifier.outlinerSelectionSwipe(
        blockId,
        onStart = { swiping = true },
        onDrag = { travel ->
            val limit = swipeLimit()
            val resistanceStart = limit * 0.75f
            val resistedTravel = minOf(travel, resistanceStart) +
                (travel - resistanceStart).coerceAtLeast(0f) * 0.18f
            offset = minOf(resistedTravel, limit)
        },
        onFinish = { selected ->
            swiping = false
            offset = 0f
            if (selected) currentOnToggle()
        },
    )
    val shiftModifier = if (displacement == 0f) Modifier else Modifier.graphicsLayer {
        translationX = -minOf(displacement, swipeLimit())
    }
    Box(Modifier.fillMaxWidth().onPlaced { rowBounds.coords = it }.then(swipe).then(shiftModifier)) {
        content()
    }
}

internal val LocalOutlinerBlockActions = compositionLocalOf { false }
internal val LocalOutlinerSelection = compositionLocalOf { false }
internal val LocalOutlinerInteraction = compositionLocalOf<String?> { null }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun OutlinerMenuPopup(
    expanded: Boolean,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val appDensity = LocalDensity.current
    val unscaledDensity = LocalAppUnscaledDensity.current
    DropdownMenuPopup(
        expanded = expanded,
        onDismissRequest = onDismiss,
        popupPositionProvider = MenuDefaults.rememberDropdownMenuPopupPositionProvider(MenuAnchorPosition.Below),
        properties = PopupProperties(
            flags = WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM,
        ),
    ) {
        ProvideForwardedAppDensity(appDensity, unscaledDensity) {
            Column(
                modifier = modifier
                    .verticalScroll(rememberScrollState())
                    .onPreviewKeyEvent { event ->
                        if (event.type == KeyEventType.KeyDown && event.key == Key.Escape) {
                            onDismiss()
                            true
                        } else {
                            false
                        }
                    },
                verticalArrangement = Arrangement.spacedBy(MenuDefaults.GroupSpacing),
                content = content,
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun OutlinerMenuGroup(
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    DropdownMenuGroup(shapes = MenuDefaults.groupShapes(), modifier = modifier, content = content)
}

private data class BlockMenuAction(
    val title: String,
    val icon: String,
    val action: String,
    val submenu: Boolean = false,
    val destructive: Boolean = false,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AndroidBlockActionMenu(
    actions: JSONObject,
    canEdit: Boolean,
    canCut: Boolean,
    expanded: Boolean,
    onDismiss: () -> Unit,
    onAction: (String) -> Unit,
    onStatus: (Int) -> Unit,
) {
    val labels = actions.optJSONObject("labels")
    val statuses = actions.optJSONArray("statuses") ?: JSONArray()
    val reactions = actions.optJSONArray("reactionChoices") ?: JSONArray()
    var submenu by remember(expanded) { mutableStateOf<String?>(null) }
    fun label(key: String) = labels?.optString(key, key) ?: key
    fun perform(action: String) {
        onDismiss()
        if (action.isNotEmpty()) onAction(action)
    }

    val hasReactions = actions.optBoolean("discussionsAvailable") && reactions.length() > 0
    val showsReactions = hasReactions && submenu == null
    OutlinerMenuPopup(
        expanded = expanded,
        onDismiss = onDismiss,
        modifier = Modifier.testTag("outliner.block.menu").widthIn(min = 200.dp, max = if (showsReactions) 320.dp else 256.dp),
    ) {
        if (showsReactions) OutlinerMenuGroup(Modifier.fillMaxWidth()) {
            BlockReactionChoices(reactions, label("Add reaction"), ::perform)
        }
        submenu?.let { section ->
            OutlinerMenuGroup(Modifier.fillMaxWidth()) {
                DropdownMenuItem(
                    text = { Text(label("Back")) },
                    onClick = { submenu = if (section == "status") "task" else null },
                    shape = MenuDefaults.itemShape(0, 1).shape,
                    leadingIcon = { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = null) },
                )
            }
        }
        if (submenu == "status") {
            OutlinerMenuGroup(Modifier.fillMaxWidth()) {
                for (index in 0 until statuses.length()) {
                    val status = statuses.optJSONObject(index) ?: continue
                    OutlinerMenuChoice(
                        title = status.optString("title"),
                        icon = status.optString("icon"),
                        selected = status.optBoolean("selected"),
                        index = index,
                        itemCount = statuses.length(),
                        tint = luiThemeColor(status.optString("foreground"), foreground = true),
                    ) {
                        onDismiss()
                        onStatus(index)
                    }
                }
            }
        } else {
            val groups = when (submenu) {
                "move" -> listOf(listOf(
                    BlockMenuAction("Move up", "toolbar-move-up", "moveUp"),
                    BlockMenuAction("Move down", "toolbar-move-down", "moveDown"),
                    BlockMenuAction("Outdent", "toolbar-outdent", "outdent"),
                    BlockMenuAction("Indent", "toolbar-indent", "indent"),
                ))
                "task" -> listOf(buildList {
                    add(BlockMenuAction("Scheduled", "calendar", "scheduled"))
                    add(BlockMenuAction("Deadline", "deadline", "deadline"))
                    if (actions.optBoolean("showsReminderAction") && !actions.optBoolean("completed")) {
                        when (actions.optString("appleReminder")) {
                            "linked" -> add(BlockMenuAction("Reminded by Apple", "bell", ""))
                            "removed" -> {
                                add(BlockMenuAction("Apple reminder removed", "bell", ""))
                                add(BlockMenuAction(actions.optString("reminderTitle", "Remind me"), "bell", "reminder"))
                            }
                            else -> add(BlockMenuAction(actions.optString("reminderTitle", "Remind me"), "bell", "reminder"))
                        }
                    }
                    if (statuses.length() > 0) add(BlockMenuAction("Status", "toolbar-task", "status", submenu = true))
                })
                "more" -> listOf(buildList {
                    if (canCut) add(BlockMenuAction("Cut", "toolbar-cut", "cut"))
                    add(BlockMenuAction("Copy reference", "toolbar-copy-reference", "copyReference"))
                    add(BlockMenuAction("Copy URL", "toolbar-copy-url", "copyURL"))
                })
                else -> listOf(
                    buildList {
                        add(BlockMenuAction("Open block", "external-link", "open"))
                        if (canEdit) add(BlockMenuAction("Edit", "edit", "edit"))
                        if (canCut) {
                            val title = if (actions.optBoolean("selectionMember")) "Unselect" else "Select"
                            add(BlockMenuAction(title, "selected", "select"))
                        }
                        if (actions.optBoolean("discussionsAvailable") && !actions.optBoolean("isComment")) {
                            add(BlockMenuAction("Add comment", "discussion-comment", "comments"))
                        }
                    },
                    buildList {
                        if (actions.optBoolean("isTask")) add(BlockMenuAction("Task", "toolbar-task", "task", submenu = true))
                        add(BlockMenuAction("Copy", "toolbar-copy", "copy"))
                        add(BlockMenuAction("Move", "toolbar-move-up", "move", submenu = true))
                        add(BlockMenuAction("More actions", "more-horiz", "more", submenu = true))
                    },
                    listOf(BlockMenuAction("Delete", "toolbar-delete", "delete", destructive = true)),
                )
            }
            groups.forEach { group ->
                OutlinerMenuGroup(Modifier.fillMaxWidth()) {
                    group.forEachIndexed { index, item ->
                        BlockActionItem(
                            title = label(item.title),
                            icon = item.icon,
                            index = index,
                            itemCount = group.size,
                            submenu = item.submenu,
                            destructive = item.destructive,
                        ) {
                            if (item.submenu) submenu = item.action else perform(item.action)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun BlockReactionChoices(reactions: JSONArray, addTitle: String, perform: (String) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        for (index in 0 until reactions.length()) {
            val choice = reactions.optJSONObject(index) ?: continue
            val id = choice.getString("id")
            val active = choice.optBoolean("selected")
            Surface(
                onClick = { perform("reaction:" + id) },
                shape = CircleShape,
                color = Color.Transparent,
                modifier = Modifier.size(48.dp).testTag("reaction.quick.$id").semantics {
                    contentDescription = choice.getString("name")
                    selected = active
                },
            ) {
                Box(contentAlignment = Alignment.Center) {
                    val color = if (active) luiThemeColor("task-tab-selected-background", foreground = false)
                        ?: MaterialTheme.colorScheme.secondaryContainer
                    else MaterialTheme.colorScheme.surfaceContainerHighest
                    Box(Modifier.size(44.dp).background(color, CircleShape), contentAlignment = Alignment.Center) {
                        Text(choice.getString("emoji"), fontSize = 22.sp)
                    }
                }
            }
        }
        Surface(
            onClick = { perform("reaction") },
            shape = CircleShape,
            color = Color.Transparent,
            modifier = Modifier.size(48.dp).testTag("reaction.more"),
        ) {
            Box(contentAlignment = Alignment.Center) {
                val color = MaterialTheme.colorScheme.surfaceContainerHighest
                Box(Modifier.size(44.dp).background(color, CircleShape), contentAlignment = Alignment.Center) {
                    logseqIconResolver.icon("reaction-add")?.let {
                        Icon(it, contentDescription = addTitle)
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BlockActionItem(
    title: String,
    icon: String,
    index: Int,
    itemCount: Int,
    modifier: Modifier = Modifier,
    submenu: Boolean = false,
    destructive: Boolean = false,
    onClick: () -> Unit,
) {
    val tint = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface
    val image = logseqIconResolver.icon(icon)
    DropdownMenuItem(
        text = { Text(title, color = tint) },
        onClick = onClick,
        shape = MenuDefaults.itemShape(index, itemCount).shape,
        modifier = modifier,
        leadingIcon = image?.let { { Icon(it, contentDescription = null, tint = tint) } },
        trailingContent = if (submenu) ({
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                modifier = Modifier.size(MenuDefaults.TrailingIconSize))
        }) else null,
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun OutlinerMenuChoice(
    title: String,
    icon: String,
    selected: Boolean,
    index: Int,
    itemCount: Int,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    onClick: () -> Unit,
) {
    val image = logseqIconResolver.icon(icon)
    val leadingIcon: (@Composable () -> Unit)? = image?.let {
        { Icon(it, contentDescription = null, tint = tint ?: LocalContentColor.current) }
    }
    SelectableDropdownMenuItem(
        selected = selected,
        onClick = onClick,
        text = { Text(title) },
        shapes = MenuDefaults.itemShape(index, itemCount),
        modifier = modifier,
        leadingIcon = leadingIcon,
        selectedLeadingIcon = leadingIcon,
        trailingContent = {
            if (selected) Icon(Icons.Filled.Check, contentDescription = null,
                modifier = Modifier.size(MenuDefaults.TrailingIconSize))
        },
    )
}

internal fun isLinkOnlyMarkup(encoded: String): Boolean = try {
    val values = JSONArray(encoded)
    values.length() == 1 && values.optJSONObject(0)?.optString("type") in
        setOf("link", "nodeReference", "url", "pageReference")
} catch (_: Throwable) {
    false
}

internal fun outlinerDropPlacement(localY: Float, rowHeight: Float, localX: Float, horizontalTravel: Float): String {
    val height = if (rowHeight <= 0) 1f else rowHeight
    return when {
        localY < minOf(16f, height * 0.25f) -> "before"
        localX >= 22f && horizontalTravel >= 22f -> "inside"
        else -> "after"
    }
}

// --- markup-json ---

@Composable
internal fun ProjectedMarkup(
    youtubeStarts: MutableMap<String, Int>,
    encoded: String,
    fallback: String,
    completedDecoration: TextDecoration?,
    onOpenNode: (String) -> Unit,
    onTapFallback: () -> Unit,
) {
    val nodes = remember(encoded) { decodeMarkup(encoded) }
    if (nodes.isEmpty()) {
        Text(
            fallback,
            style = outlinerBodyStyle.copy(
                textDecoration = completedDecoration
            ),
            maxLines = if (LocalOutlinerInteraction.current == "preview") 5 else Int.MAX_VALUE,
            overflow = TextOverflow.Ellipsis,
        )
        return
    }
    val chunks = remember(nodes) { markupChunks(nodes) }
    if (chunks.size == 1) {
        MarkupChunk(chunks.single(), 0, completedDecoration, onOpenNode, onTapFallback, youtubeStarts)
    } else {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for ((index, chunk) in chunks.withIndex()) {
                MarkupChunk(chunk, index, completedDecoration, onOpenNode, onTapFallback, youtubeStarts)
            }
        }
    }
}

@Composable
private fun MarkupChunk(
    chunk: List<JSONObject>,
    index: Int,
    completedDecoration: TextDecoration?,
    onOpenNode: (String) -> Unit,
    onTapFallback: () -> Unit,
    youtubeStarts: MutableMap<String, Int>,
) {
    if (chunk.size == 1 && isRichNode(chunk.first())) {
        MarkupRichNode(chunk.first(), completedDecoration, onOpenNode, onTapFallback, youtubeStarts)
    } else {
        val annotated = remember(chunk, completedDecoration) {
            markupAnnotatedString(chunk, completedDecoration)
        }
        MarkupInlineText(
            annotated = annotated,
            modifier = Modifier.fillMaxWidth().testTag("block.rich.inline.$index"),
            mathNodes = chunk,
            onOpenNode = onOpenNode,
            onTapFallback = onTapFallback,
        )
    }
}

private fun decodeMarkup(encoded: String): List<JSONObject> {
    if (encoded.isBlank()) return emptyList()
    return try {
        val array = JSONArray(encoded)
        (0 until array.length()).mapNotNull { array.optJSONObject(it) }
    } catch (_: Throwable) {
        emptyList()
    }
}

private fun isRichNode(node: JSONObject): Boolean =
    !(node.optString("type") == "math" && node.optString("style") == "inline") && node.optString("type") in setOf(
    "quote", "table", "math", "codeBlock", "video", "iframe", "html", "image", "youtubeTimestamp", "cloze",
)

private fun markupChunks(nodes: List<JSONObject>): List<List<JSONObject>> {
    val result = mutableListOf<List<JSONObject>>()
    var inline = mutableListOf<JSONObject>()
    for (node in nodes) {
        if (isRichNode(node)) {
            if (inline.isNotEmpty()) result.add(inline)
            inline = mutableListOf()
            result.add(listOf(node))
        } else {
            inline.add(node)
        }
    }
    if (inline.isNotEmpty()) result.add(inline)
    return result
}

private const val TAG_NODE = "lui.node"
private const val TAG_URL = "lui.url"
private const val TAG_TIMESTAMP = "lui.timestamp"

private fun markupAnnotatedString(
    nodes: List<JSONObject>,
    decoration: TextDecoration?,
): AnnotatedString = buildAnnotatedString {
    for (node in nodes) appendNode(node, decoration)
}

private fun AnnotatedString.Builder.appendNode(node: JSONObject, decoration: TextDecoration?) {
    when (node.optString("type")) {
        "text" -> withStyle(SpanStyle(textDecoration = decoration)) {
            append(node.optString("text"))
        }
        "emphasis" -> {
            val style = when (node.optString("style")) {
                "heading-1" -> SpanStyle(fontSize = (28f / 17f).em, fontWeight = FontWeight.Bold)
                "heading-2" -> SpanStyle(fontSize = (24f / 17f).em, fontWeight = FontWeight.Bold)
                "heading-3" -> SpanStyle(fontSize = (20f / 17f).em, fontWeight = FontWeight.Bold)
                "heading-4", "heading-5", "heading-6" -> SpanStyle(fontSize = (17f / 17f).em, fontWeight = FontWeight.Bold)
                "bold" -> SpanStyle(fontWeight = FontWeight.Bold)
                "italic" -> SpanStyle(fontStyle = FontStyle.Italic)
                "underline" -> SpanStyle(textDecoration = TextDecoration.Underline)
                "strikeThrough" -> SpanStyle(textDecoration = TextDecoration.LineThrough)
                else -> SpanStyle()
            }
            val combined = listOfNotNull(decoration, style.textDecoration)
                .takeIf { it.isNotEmpty() }?.let(TextDecoration::combine)
            withStyle(style.copy(textDecoration = combined)) {
                appendChildren(node, combined)
            }
        }
        "code" -> withStyle(
            SpanStyle(
                fontFamily = FontFamily.Monospace,
                background = Color(0x33000000),
            )
        ) { append(node.optString("text")) }
        "nodeReference", "tagReference" -> {
            val uuid = node.optString("uuid")
            val label = node.optString("title").ifEmpty { uuid }
            withStyle(
                SpanStyle(
                    fontWeight = FontWeight.Medium,
                )
            ) {
                pushStringAnnotation(TAG_NODE, uuid)
                append(if (node.optString("type") == "nodeReference") "[[$label]]" else "#$label")
                pop()
            }
        }
        "link" -> {
            val url = node.optString("url")
            val children = node.optJSONArray("children")
            pushStringAnnotation(TAG_URL, url)
            withStyle(SpanStyle()) {
                if (children != null && children.length() > 0) {
                    for (i in 0 until children.length()) {
                        children.optJSONObject(i)?.let { appendNode(it, decoration) }
                    }
                } else {
                    append(url)
                }
            }
            pop()
        }
        "youtubeTimestamp" -> {
            val seconds = node.optString("style")
            pushStringAnnotation(TAG_TIMESTAMP, node.optString("embedURL"))
            withStyle(
                SpanStyle(
                    fontFamily = FontFamily.Monospace,
                )
            ) {
                append(node.optString("text").ifEmpty { seconds })
            }
            pop()
        }
        "math" -> {
            val source = node.optString("text")
            if (node.optString("style") == "inline") appendInlineContent("math:" + source, source.ifEmpty { " " })
            else append(source)
        }
        else -> appendChildren(node, decoration)
    }
}

private fun AnnotatedString.Builder.appendChildren(node: JSONObject, decoration: TextDecoration?) {
    val children = node.optJSONArray("children")
    if (children == null) {
        append(node.optString("text"))
    } else {
        for (index in 0 until children.length()) {
            children.optJSONObject(index)?.let { appendNode(it, decoration) }
        }
    }
}

private fun inlineMathSources(nodes: List<JSONObject>, result: MutableSet<String> = linkedSetOf()): Set<String> {
    for (node in nodes) {
        if (node.optString("type") == "math" && node.optString("style") == "inline") result += node.optString("text")
        node.optJSONArray("children")?.let { children ->
            inlineMathSources((0 until children.length()).mapNotNull { children.optJSONObject(it) }, result)
        }
    }
    return result
}

@Composable
private fun inlineMathContent(sources: Set<String>, availableWidth: Int): Map<String, InlineTextContent> {
    val density = LocalDensity.current
    val size = with(density) { outlinerBodyStyle.fontSize.toPx() }
    val content = linkedMapOf<String, InlineTextContent>()
    for (source in sources) {
        val bitmap = rememberFormulaBitmap(source, size) ?: continue
        if (availableWidth <= 1) continue
        // A placeholder wider than the paragraph can drop the formula altogether.
        val widthPx = minOf(bitmap.width, availableWidth - 1)
        val width = with(density) { widthPx.toSp() }
        val height = with(density) { (bitmap.height * (widthPx.toFloat() / bitmap.width)).toSp() }
        content["math:" + source] = InlineTextContent(Placeholder(width, height, PlaceholderVerticalAlign.TextCenter)) {
            Image(bitmap.asImageBitmap(), contentDescription = source, modifier = Modifier.fillMaxSize())
        }
    }
    return content
}

@Composable
private fun MarkupInlineText(
    annotated: AnnotatedString,
    modifier: Modifier,
    onOpenNode: (String) -> Unit,
    onTapFallback: () -> Unit,
    textStyle: TextStyle? = null,
    mathNodes: List<JSONObject> = emptyList(),
) {
    val context = LocalContext.current
    val openNode by rememberUpdatedState(onOpenNode)
    val edit by rememberUpdatedState(onTapFallback)
    val linkColor = luiThemeColor("link", foreground = true) ?: MaterialTheme.colorScheme.primary
    val selectionMode = LocalOutlinerSelection.current
    val usesBlockMenu = LocalOutlinerBlockActions.current
    val interaction = LocalOutlinerInteraction.current
    val mathSources = remember(mathNodes) { inlineMathSources(mathNodes) }
    var paragraphWidth by remember { mutableIntStateOf(0) }
    val mathLayout = if (mathSources.isEmpty()) Modifier else
        Modifier.fillMaxWidth().onSizeChanged { paragraphWidth = it.width }
    val linked = remember(annotated, context, linkColor, selectionMode) {
        val links = annotated.getStringAnnotations(0, annotated.length)
            .filter { it.tag in setOf(TAG_NODE, TAG_URL, TAG_TIMESTAMP) }
        if (links.isEmpty() || selectionMode) annotated else AnnotatedString.Builder(annotated).apply {
            for (link in links) {
                addStyle(SpanStyle(color = linkColor), link.start, link.end)
                addLink(LinkAnnotation.Clickable(link.tag,
                    styles = if (link.tag == TAG_NODE) TextLinkStyles() else null,
                    linkInteractionListener = {
                    when (link.tag) {
                        TAG_NODE -> openNode(link.item)
                        TAG_URL, TAG_TIMESTAMP -> openExternalUrl(context, link.item)
                        else -> edit()
                    }
                }), link.start, link.end)
            }
        }.toAnnotatedString()
    }
    // Native text links avoid ClickableText's layout-result state update on
    // every newly composed row, and expose link/edit actions to accessibility.
    Text(
        text = linked,
        // Until a bitmap is available, Compose lays out its alternate TeX as ordinary text.
        inlineContent = inlineMathContent(mathSources, paragraphWidth),
        style = textStyle ?: outlinerBodyStyle.copy(
            color = MaterialTheme.colorScheme.onSurface
        ),
        // The row owns fallback gestures; annotated links consume short taps here.
        modifier = modifier.then(mathLayout)
            // A link-only block otherwise has no tappable surface that enters
            // editing: Text consumes every short tap to open the URL. Observe
            // a hold before the link handler and turn it into the block's edit
            // action, while leaving ordinary taps to native link semantics.
            .then(if (usesBlockMenu) Modifier else Modifier.pointerInput(edit) {
                awaitEachGesture {
                    val down = awaitFirstDown(
                        requireUnconsumed = false,
                        pass = PointerEventPass.Initial,
                    )
                    awaitLongPressOrCancellation(down.id)?.let { release ->
                        release.consume()
                        edit()
                    }
                }
            })
            .semantics {
                if (interaction == null) {
                    onClick(label = "Edit block") { onTapFallback(); true }
                }
            },
        maxLines = if (interaction == "preview") 5 else Int.MAX_VALUE,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
private fun MarkupRichNode(
    node: JSONObject,
    completedDecoration: TextDecoration?,
    onOpenNode: (String) -> Unit,
    onTapFallback: () -> Unit,
    youtubeStarts: MutableMap<String, Int>,
) {
    val richType = node.optString("type")
    val selfTagged = richType in setOf("math", "table", "html", "image", "codeBlock", "video", "youtubeTimestamp")
    Box(modifier = if (selfTagged) Modifier else Modifier.testTag("block.rich.$richType")) {
    when (node.optString("type")) {
        "table" -> MarkupTable(node, completedDecoration, onOpenNode, onTapFallback, youtubeStarts)
        "quote" -> {
            val annotated = remember(node, completedDecoration) {
                buildAnnotatedString { appendChildren(node, completedDecoration) }
            }
            val border = MaterialTheme.colorScheme.outlineVariant
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 2.dp)
                    .drawBehind {
                        drawLine(border, Offset.Zero, Offset(0f, size.height), strokeWidth = 3.dp.toPx())
                    },
            ) {
                MarkupInlineText(
                    annotated = annotated,
                    mathNodes = listOf(node),
                    modifier = Modifier.padding(start = 13.dp),
                    onOpenNode = onOpenNode,
                    onTapFallback = onTapFallback,
                    textStyle = outlinerBodyStyle.copy(
                        fontStyle = FontStyle.Italic,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    ),
                )
            }
        }
        "math" -> AndroidMath(node.optString("text"))
        "codeBlock" -> AndroidCodeBlock(
            code = node.optString("text"),
            language = node.optString("style"),
        )
        "video" -> {
            val original = node.optString("embedURL").ifEmpty { node.optString("url") }
            val start = youtubeStarts[node.optString("url")]
            val uri = androidEmbeddedMediaUri(original)
            val url = if (start == null || uri == null) original else {
                uri.buildUpon().clearQuery().apply {
                    for (key in uri.queryParameterNames.filter { it != "start" }) {
                        uri.getQueryParameters(key).forEach { appendQueryParameter(key, it) }
                    }
                    appendQueryParameter("start", start.toString())
                }.build().toString()
            }
            val videoTag = "block.rich.video" + (start?.let { ".start.$it" } ?: "")
            Box(modifier = Modifier.testTag(videoTag)) {
                AndroidEmbeddedMedia(url = url, isVideo = true, headers = mediaHeaders(node))
            }
        }
        "iframe" -> AndroidEmbeddedMedia(url = node.optString("embedURL"), isVideo = false, headers = mediaHeaders(node))
        "html" -> AndroidHtml(node.optString("text"))
        "image" -> AndroidLinkedImage(node.optString("url"), node.optString("text"))
        "youtubeTimestamp" -> {
            val target = node.optString("url")
            val seconds = node.optInt("seconds", -1)
            val activeStart = youtubeStarts[target]
            val timestampTag = "block.rich.youtubeTimestamp" + (activeStart?.let { ".start.$it" } ?: "")
            TextButton(onClick = { youtubeStarts[target] = seconds },
                enabled = androidEmbeddedMediaUri(target) != null && seconds >= 0,
                modifier = Modifier.testTag(timestampTag)) {
                Text("◷ " + node.optString("text"))
            }
        }
        "cloze" -> AndroidCloze(node.optString("text"))
        else -> Text(node.optString("text"), style = outlinerBodyStyle)
    }
    }
}

@Composable
private fun MarkupTable(
    node: JSONObject,
    completedDecoration: TextDecoration?,
    onOpenNode: (String) -> Unit,
    onTapFallback: () -> Unit,
    youtubeStarts: MutableMap<String, Int>,
) {
    val header = node.optJSONArray("header")
    val rows = buildList {
        if (header != null) add(header)
        val body = node.optJSONArray("rows")
        if (body != null) for (index in 0 until body.length()) {
            body.optJSONArray(index)?.let { add(it) }
        }
    }
    val columns = rows.maxOfOrNull { it.length() } ?: 0
    Column(Modifier.horizontalScroll(rememberScrollState()).testTag("block.rich.table")) {
        for ((rowIndex, row) in rows.withIndex()) {
            Row(Modifier.height(IntrinsicSize.Min)) {
                for (column in 0 until columns) {
                    Box(Modifier.width(220.dp).fillMaxHeight()
                        .background(if (header != null && rowIndex == 0)
                            MaterialTheme.colorScheme.surfaceVariant else Color.Transparent)
                        .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant)
                        .padding(10.dp)) {
                        ProjectedMarkup(
                            youtubeStarts = youtubeStarts,
                            encoded = row.optJSONArray(column)?.toString() ?: "[]",
                            fallback = "", completedDecoration = completedDecoration,
                            onOpenNode = onOpenNode, onTapFallback = onTapFallback,
                        )
                    }
                }
            }
        }
    }
}

// --- assets ---

internal fun themedHtmlContent(html: String, dark: Boolean, foreground: Int, link: Int): String {
    fun cssColor(color: Int) = "#%06x".format(java.util.Locale.ROOT, color and 0xffffff)
    return "<meta name='viewport' content='width=device-width,initial-scale=1'>" +
        "<style>:root{color-scheme:${if (dark) "dark" else "light"}}" +
        "body{background:transparent;color:${cssColor(foreground)};font:17px sans-serif;margin:0}" +
        "a{color:${cssColor(link)}}img{max-width:100%}</style>" + html
}

@Composable
private fun AndroidHtml(html: String) {
    val appearance = com.logseq.logseq.LocalEditorAppearance.current
    val textZoom = ((appearance.sizePercent * clampUiScalePercent(appearance.uiPercent) + 50) / 100).coerceIn(50, 320)
    val scheme = MaterialTheme.colorScheme
    val dark = dev.lui.LocalLuiThemeDark.current ?: androidx.compose.foundation.isSystemInDarkTheme()
    val content = themedHtmlContent(html, dark, scheme.onSurface.toArgb(), scheme.primary.toArgb())
    AndroidView(factory = { context -> WebView(context).apply {
        setBackgroundColor(android.graphics.Color.TRANSPARENT)
        settings.textZoom = textZoom
        webViewClient = WebViewClient()
        tag = content
        loadDataWithBaseURL(null, content, "text/html", "UTF-8", null)
    } }, update = { view ->
        view.settings.textZoom = textZoom
        if (view.tag != content) {
            view.tag = content
            view.loadDataWithBaseURL(null, content, "text/html", "UTF-8", null)
        }
    }, onRelease = { it.destroy() }, modifier = Modifier.fillMaxWidth().height(220.dp).testTag("block.rich.html"))
}

@Composable
private fun AndroidLinkedImage(url: String, alt: String) {
    var bitmap by remember(url) { mutableStateOf(BlockImageCache.get("remote:$url")) }
    var failed by remember(url) { mutableStateOf(false) }
    LaunchedEffect(url) {
        try {
            val uri = androidEmbeddedMediaUri(url) ?: error("Invalid image URL")
            bitmap = withContext(Dispatchers.IO) {
                BlockImageCache.get("remote:$url")?.let { return@withContext it }
                val connection = java.net.URL(uri.toString()).openConnection().apply {
                    connectTimeout = 10_000
                    readTimeout = 10_000
                }
                val bytes = connection.getInputStream().use { input ->
                    val output = java.io.ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    var remaining = 20_000_001
                    while (remaining > 0) {
                        val count = input.read(buffer, 0, minOf(buffer.size, remaining))
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        remaining -= count
                    }
                    output.toByteArray()
                }
                require(bytes.size <= 20_000_000) { "Image is too large" }
                requireNotNull(decodeSampledBytes(bytes)) { "Invalid image" }.also {
                    BlockImageCache.put("remote:$url", it)
                }
            }
            failed = bitmap == null
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (_: Exception) { failed = true }
    }
    val image = bitmap
    if (image != null) Image(image.asImageBitmap(), alt, contentScale = ContentScale.Fit,
        modifier = Modifier.fillMaxWidth().height(220.dp).clip(RoundedCornerShape(12.dp)).testTag("block.rich.image"))
    else Text(if (failed) "Image unavailable" else "Loading image…", style = outlinerBodyStyle)
}

@Composable
internal fun ProjectedAsset(
    uuid: String, title: String, assetType: String, localPath: String,
    loadImage: (suspend (String, String) -> String)?, onPreview: ((String) -> Unit)?,
    preview: Boolean,
    onBlockMenu: (() -> Unit)?, blockMenuLabel: String,
    onOpenFile: (() -> Unit)? = null,
    onSelect: (() -> Unit)? = null,
) {
    when {
        isImageAsset(assetType, localPath) ->
            GraphImagePreview(uuid, title, assetType, localPath, loadImage, onPreview, onBlockMenu, blockMenuLabel)
        isVideoAsset(assetType, localPath.ifEmpty { title }) ->
            GraphVideoPreview(uuid, title, assetType, localPath, loadImage, !preview, onSelect, onBlockMenu, blockMenuLabel)
        preview -> AssetFallback(title)
        assetType.lowercase() in listOf("pdf", "application/pdf") || localPath.endsWith(".pdf", ignoreCase = true) ->
            PdfAssetButton(uuid, title, assetType, localPath, loadImage)
        localPath.isNotEmpty() && isAudioAsset(assetType, localPath) ->
            AndroidAudioPlaybackRow(title = title, path = localPath)
        else -> AssetFallback(title, onOpenFile)
    }
}

@Composable
private fun AssetFallback(title: String, onOpen: (() -> Unit)? = null) {
    Row(
        modifier = if (onOpen == null) Modifier else Modifier.clickable(onClick = onOpen),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Filled.Add, contentDescription = null)
        Text(title, modifier = Modifier.padding(start = 8.dp))
    }
}

internal fun isImageAsset(assetType: String, localPath: String): Boolean {
    val normalized = assetType.lowercase().split(";").first().trim()
    if (normalized.startsWith("image/")) return true
    val extensions = setOf(
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "wbmp", "heic", "heif", "avif",
    )
    if (normalized in extensions) return true
    val dot = localPath.lastIndexOf('.')
    if (dot < 0 || dot == localPath.length - 1) return false
    return localPath.substring(dot + 1).lowercase() in extensions
}

internal fun isAudioAsset(assetType: String, localPath: String): Boolean {
    val normalized = assetType.lowercase().split(";").first().trim()
    if (normalized.startsWith("audio/")) return true
    val extensions = setOf("m4a", "aac", "mp3", "wav", "ogg", "opus", "flac")
    if (normalized in extensions) return true
    val dot = localPath.lastIndexOf('.')
    if (dot < 0 || dot == localPath.length - 1) return false
    return localPath.substring(dot + 1).lowercase() in extensions
}

// --- audio playback (android_audio_playback.dart) ---

@Composable
private fun AndroidAudioPlaybackRow(title: String, path: String) {
    val context = LocalContext.current
    val activity = context as? android.app.Activity
    val player = remember { AndroidAudioPlayer(activity ?: context as android.app.Activity) }
    var sessionId by remember { mutableIntStateOf(-1) }
    var playing by remember { mutableStateOf(false) }
    var progress by remember { mutableFloatStateOf(0f) }
    var durationMs by remember { mutableIntStateOf(0) }
    val scope = rememberCoroutineScope()

    DisposableEffect(Unit) {
        onDispose { player.release() }
    }
    LaunchedEffect(playing, sessionId) {
        while (playing && sessionId >= 0) {
            val status = player.status(sessionId)
            val position = (status["positionMs"] as? Number)?.toInt() ?: 0
            val duration = (status["durationMs"] as? Number)?.toInt() ?: durationMs
            durationMs = duration
            progress = if (duration > 0) position / duration.toFloat() else 0f
            if (status["state"] == "completed" || status["state"] == "stopped") {
                playing = false
                progress = 0f
            }
            delay(200)
        }
    }

    val togglePlayback: () -> Unit = {
        scope.launch {
            if (sessionId < 0) {
                val result = player.start(path)
                sessionId = (result["sessionId"] as? Number)?.toInt() ?: -1
                playing = sessionId >= 0
            } else if (playing) {
                player.pause(sessionId)
                playing = false
            } else {
                player.resume(sessionId)
                playing = true
            }
        }
    }
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = Modifier
            .fillMaxWidth()
            .clickable(
                onClickLabel = if (playing) "Pause audio" else "Play audio",
                onClick = togglePlayback,
            )
            .semantics {
                contentDescription = if (playing) "Pause audio" else "Play audio"
            }
            .testTag("player.asset.audio"),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
        ) {
            Box(modifier = Modifier.padding(12.dp).testTag("button.audio.play")) {
                Icon(
                    if (playing) Icons.Filled.Add else Icons.Filled.PlayArrow,
                    contentDescription = null,
                )
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(title, style = outlinerBodyStyle, maxLines = 1)
                androidx.compose.material3.LinearProgressIndicator(
                    progress = { progress },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

// --- embedded media / math / cloze / code ---

private fun mediaHeaders(node: JSONObject): Map<String, String> {
    val headers = node.optJSONObject("mediaHeaders") ?: return emptyMap()
    return headers.keys().asSequence().associateWith { headers.getString(it) }
}

internal fun androidEmbeddedMediaUri(value: String): Uri? {
    val uri = runCatching { value.toUri() }.getOrNull() ?: return null
    return uri.takeIf { !value.isBlank() && it.scheme in listOf("http", "https") }
}

@Composable
internal fun AndroidEmbeddedMedia(url: String, isVideo: Boolean, headers: Map<String, String> = emptyMap()) {
    val uri = remember(url) { androidEmbeddedMediaUri(url) }
    if (uri == null) {
        Text(
            if (isVideo) "Invalid video URL" else "Invalid embed URL",
            style = outlinerBodyStyle.copy(
                color = MaterialTheme.colorScheme.onSurfaceVariant
            ),
        )
        return
    }
    AndroidView(
        factory = { ctx ->
            WebView(ctx).apply {
                settings.javaScriptEnabled = true
                settings.mediaPlaybackRequiresUserGesture = true
                webViewClient = WebViewClient()
                loadUrl(uri.toString(), headers)
            }
        },
        update = { webView -> if (webView.url != uri.toString()) webView.loadUrl(uri.toString(), headers) },
        modifier = Modifier
            .fillMaxWidth()
            .height(220.dp)
            .clip(RoundedCornerShape(16.dp))
            .testTag("media.webview.loaded"),
    )
}

@Composable
internal fun AndroidCloze(text: String) {
    var revealed by remember { mutableStateOf(false) }
    Surface(
        shape = RoundedCornerShape(16.dp),
        color = MaterialTheme.colorScheme.secondaryContainer,
        modifier = Modifier
            .testTag("button.cloze.reveal")
            .clickable { revealed = !revealed },
    ) {
        Text(
            if (revealed) text else "Tap to reveal",
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
            style = if (revealed) outlinerBodyStyle else MaterialTheme.typography.bodySmall,
        )
    }
}

private fun openExternalUrl(context: android.content.Context, url: String) {
    if (url.isBlank()) return
    try {
        context.startActivity(Intent(Intent.ACTION_VIEW, url.toUri()))
    } catch (_: ActivityNotFoundException) {
    }
}

@Composable
internal fun GraphImagePreview(
    uuid: String, title: String, assetType: String, localPath: String,
    loadImage: (suspend (String, String) -> String)?,
    onPreview: ((String) -> Unit)?,
    onBlockMenu: (() -> Unit)? = null,
    blockMenuLabel: String = "More actions",
) {
    var retry by remember(uuid, localPath) { mutableIntStateOf(0) }
    var loadedPath by remember(uuid, localPath) { mutableStateOf("") }
    var bitmap by remember(uuid, localPath) { mutableStateOf<androidx.compose.ui.graphics.ImageBitmap?>(null) }
    var failed by remember(uuid, localPath) { mutableStateOf(false) }
    LaunchedEffect(uuid, assetType, localPath, retry) {
        failed = false
        try {
            val path = if (localPath.isNotEmpty() && File(localPath).isFile) localPath
                else requireNotNull(loadImage) { "Image unavailable" }(uuid, assetType)
            val file = File(path)
            val cacheKey = "file:$path:${file.lastModified()}:${file.length()}"
            val image = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                val decoded = BlockImageCache.get(cacheKey) ?:
                    requireNotNull(decodeSampledFile(path)) { "Image unavailable" }
                        .also { BlockImageCache.put(cacheKey, it) }
                decoded.asImageBitmap()
            }
            loadedPath = path
            bitmap = image
        } catch (cancelled: kotlinx.coroutines.CancellationException) {
            throw cancelled
        } catch (_: Exception) { failed = true }
    }
    val image = bitmap
    if (image != null) {
        Image(bitmap = image, contentDescription = title,
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .then(if (onPreview != null) Modifier.clickable { onPreview(loadedPath) } else Modifier)
                .then(if (onBlockMenu != null) Modifier.semantics {
                    onLongClick(label = blockMenuLabel) { onBlockMenu(); true }
                } else Modifier)
                .testTag("asset.preview.image"), contentScale = ContentScale.FillWidth)
    } else if (failed) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, modifier = Modifier.weight(1f))
            TextButton(onClick = { retry++ }) { Text("Retry") }
        }
    } else {
        androidx.compose.material3.CircularProgressIndicator(Modifier.padding(12.dp))
    }
}
