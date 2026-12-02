package com.logseq.logseq.ui.extensions

import android.media.MediaMetadataRetriever
import android.net.Uri
import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

private val videoExtensions = setOf("mp4", "m4v", "mov", "quicktime", "webm", "mkv", "matroska", "3gp", "3gpp", "avi", "mpeg", "mpg", "ogv")
private val videoPreviewSlots = Semaphore(2)

internal fun isVideoAsset(assetType: String, path: String): Boolean {
    val type = assetType.substringBefore(';').trim().lowercase()
    return type.startsWith("video/") || type in videoExtensions || File(path).extension.lowercase() in videoExtensions
}

@Composable
internal fun GraphVideoPreview(
    uuid: String,
    title: String,
    assetType: String,
    localPath: String,
    loadAsset: (suspend (String, String) -> String)?,
    interactive: Boolean,
    onSelect: (() -> Unit)?,
    onBlockMenu: (() -> Unit)?,
    blockMenuLabel: String,
) {
    var retry by remember(uuid, localPath) { mutableIntStateOf(0) }
    var file by remember(uuid, localPath) { mutableStateOf<File?>(null) }
    var thumbnail by remember(uuid, localPath) { mutableStateOf<ImageBitmap?>(null) }
    var loadFailed by remember(uuid, localPath) { mutableStateOf(false) }
    var playerFile by remember(uuid, localPath) { mutableStateOf<File?>(null) }
    LaunchedEffect(uuid, assetType, localPath, retry) {
        loadFailed = false
        try {
            videoPreviewSlots.withPermit {
                val local = withContext(Dispatchers.IO) {
                    File(localPath).takeIf { localPath.isNotEmpty() && it.isFile }
                } ?: File(requireNotNull(loadAsset) { "Video unavailable" }(uuid, assetType))
                file = local
                thumbnail = withContext(Dispatchers.IO) { readVideoThumbnail(local)?.asImageBitmap() }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            loadFailed = true
        }
    }
    val label = if (loadFailed) "Retry video" else "Play video"
    val controls = when {
        !interactive -> Modifier
        onSelect != null -> Modifier.clickable(role = Role.Button, onClick = onSelect)
        else -> Modifier.clickable(enabled = file != null || loadFailed, role = Role.Button, onClickLabel = label) {
            if (loadFailed) retry++ else playerFile = file
        }
    }
    Box(
        modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f)
            .clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .then(controls).semantics {
                contentDescription = title
                onBlockMenu?.let { open -> onLongClick(label = blockMenuLabel) { open(); true } }
            }.testTag("asset.preview.video"),
        contentAlignment = Alignment.Center,
    ) {
        thumbnail?.let {
            Image(it, contentDescription = null, modifier = Modifier.fillMaxSize().testTag("asset.video.thumbnail"))
        }
        when {
            loadFailed -> Text(label)
            file == null -> CircularProgressIndicator(modifier = Modifier.size(24.dp))
            else -> Box(
                modifier = Modifier.size(48.dp).background(Color.Black.copy(alpha = 0.65f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = Color.White)
            }
        }
    }
    playerFile?.let { VideoPlaybackDialog(it, title) { playerFile = null } }
}

private fun readVideoThumbnail(file: File): android.graphics.Bitmap? {
    val key = "video:${file.path}:${file.lastModified()}:${file.length()}"
    BlockImageCache.get(key)?.let { return it }
    return runCatching {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.path)
            retriever.getScaledFrameAtTime(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 640, 640)
        } finally {
            retriever.release()
        }
    }.getOrNull()?.also { BlockImageCache.put(key, it) }
}

@Composable
private fun VideoPlaybackDialog(file: File, title: String, close: () -> Unit) {
    var player by remember { mutableStateOf<VideoView?>(null) }
    var failed by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { player?.pause() }
    AlertDialog(
        onDismissRequest = close,
        title = { Text(title, maxLines = 2) },
        text = {
            if (failed) {
                Text("Unable to play this video")
            } else {
                AndroidView(
                    factory = { context ->
                        VideoView(context).apply {
                            player = this
                            setMediaController(MediaController(context))
                            setOnErrorListener { _, _, _ -> failed = true; true }
                            setVideoURI(Uri.fromFile(file))
                            start()
                        }
                    },
                    onReset = null,
                    onRelease = { it.stopPlayback() },
                    modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f).testTag("player.asset.video"),
                )
            }
        },
        confirmButton = { TextButton(onClick = close) { Text("Close") } },
    )
}
