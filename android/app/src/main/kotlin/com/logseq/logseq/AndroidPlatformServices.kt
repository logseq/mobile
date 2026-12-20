package com.logseq.logseq

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okio.ByteString.Companion.encodeUtf8
import com.logseq.logseq.AndroidGraphSnapshotDownloader
import com.logseq.logseq.AndroidRuntimeLogLevel
import com.logseq.logseq.AndroidRuntimeLogSource
import com.logseq.logseq.AndroidRuntimeLogs
import com.logseq.logseq.resolveAndroidFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.TimeUnit

internal const val DEFAULT_BASE_URL = "https://api.logseq.io"

internal fun normalizedBaseUrl(value: String?): String =
    value?.trim().orEmpty().ifBlank { DEFAULT_BASE_URL }

private fun serverRoot(url: String): String {
    // Match Api.api_root, then use the transport's canonical host and port.
    val root = url.removeSuffix("/").removeSuffix("/api")
    // Api.request appends a slash before each route. Include it during parsing so
    // OkHttp distinguishes requests for /graphs and //graphs on the same host.
    return "$root/".toHttpUrlOrNull()?.toString()?.removeSuffix("/") ?: root
}

internal fun serverStorageRoot(filesDir: File, baseUrl: String, legacyServer: String): File {
    val server = serverRoot(baseUrl)
    if (server == serverRoot(legacyServer)) return filesDir
    return File(filesDir, "servers/${server.encodeUtf8().sha256().hex()}")
}

internal fun resolveAppFile(filesDirectory: File, path: String): File {
    return resolveAndroidFile(filesDirectory, path)
}

class AndroidPlatformServices(private val context: Context) {
    private val preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
    private val snapshotDownloader = AndroidGraphSnapshotDownloader()

    private val baseUrl get() = normalizedBaseUrl(preferences.getString("logseq.baseURL", null))

    private fun storageRoot(server: String) = serverStorageRoot(
        context.filesDir, server, preferences.getString("logseq.legacyServer", null) ?: server,
    )

    private val graphsDirectory get() = File(storageRoot(baseUrl), "graphs")

    fun loadStorageState(): Map<String, Any> {
        val server = baseUrl
        val root = storageRoot(server)
        val graphsDirectory = File(root, "graphs").apply { mkdirs() }
        val localGraphIds = AndroidGraphLocalStorage.localGraphIds(graphsDirectory)
        val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
        val rawTabs = preferences.getString("logseq.mobile.sidebarTabs", "").orEmpty()
        return mapOf(
            "databasePath" to File(root, "logseq.sqlite").path,
            "graphsDirectory" to graphsDirectory.path,
            "baseUrl" to server,
            "selectedGraphId" to preferences.getString("logseq.selectedGraphId", "").orEmpty(),
            "localGraphIds" to localGraphIds,
            "composerDraft" to preferences.getString("logseq.composerDraft", "").orEmpty(),
            "settings" to mapOf(
                "appearance" to preferences.getString("logseq.appearance", "system").orEmpty(),
                "darkTheme" to normalizedDarkTheme(preferences.getString("logseq.darkTheme", null)),
                "language" to preferences.getString("logseq.language", "system").orEmpty(),
                "spellCheck" to preferences.getBoolean("logseq.editor.spellCheck", true),
                "automaticTaskReminders" to preferences.getBoolean("logseq.automaticTaskReminders", false),
                "autoCorrection" to preferences.getBoolean(
                    "logseq.editor.autoCorrection",
                    true,
                ),
                "sidebarTabs" to rawTabs
                    .split(',')
                    .map(String::trim)
                    .filter(String::isNotEmpty),
                "baseURL" to server,
                "version" to packageInfo.versionName.orEmpty().ifBlank { "Development" },
                "revision" to BuildConfig.GIT_REVISION,
            ),
        )
    }

    fun persistComposerDraft(draft: String) {
        preferences.edit().putString("logseq.composerDraft", draft).apply()
    }

    fun saveSettings(encoded: String) {
        val settings = JSONObject(encoded)
        val previousServer = baseUrl
        val nextServer = normalizedBaseUrl(settings.optString("baseURL", DEFAULT_BASE_URL))
        preferences.edit()
            .putString("logseq.appearance", settings.optString("appearance", "system"))
            .putString("logseq.darkTheme", normalizedDarkTheme(settings.optString(
                "darkTheme", preferences.getString("logseq.darkTheme", DEFAULT_DARK_THEME),
            )))
            .putString("logseq.language", settings.optString("language", "system"))
            .putBoolean("logseq.editor.spellCheck", settings.optBoolean("spellCheck", true))
            .putBoolean("logseq.automaticTaskReminders", settings.optBoolean("automaticTaskReminders", false))
            .putBoolean(
                "logseq.editor.autoCorrection",
                settings.optBoolean("autoCorrection", true),
            )
            .putString(
                "logseq.mobile.sidebarTabs",
                settings.optJSONArray("sidebarTabs")?.toStringList()?.joinToString(",")
                    ?: "journals,flashcards,graphs",
            )
            .putString("logseq.baseURL", nextServer)
            .also { edit ->
                if (serverRoot(previousServer) != serverRoot(nextServer)) {
                    // The original files stay in place for the server configured before the first switch.
                    if (!preferences.contains("logseq.legacyServer")) {
                        edit.putString("logseq.legacyServer", previousServer)
                    }
                    edit.remove("logseq.selectedGraphId")
                }
            }
            .apply()
        applyAndroidApplicationAppearance(context, settings.optString("appearance", "system"))
    }

    fun openExternalUrl(url: String): Boolean {
        if (url == "app-settings:") {
            return start(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName))
        }
        val parsed = Uri.parse(url)
        if (parsed.scheme !in setOf("http", "https") || parsed.host.isNullOrBlank()) return false
        return start(Intent(Intent.ACTION_VIEW, parsed))
    }

    fun copyText(text: String) {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newPlainText("Logseq", text))
    }

    fun clipboardTimestamp(): Long? =
        context.getSystemService(ClipboardManager::class.java).primaryClipDescription?.timestamp

    fun copyImages(paths: List<String>, replacing: Long?, numbering: List<Boolean?> = emptyList()) {
        if (paths.isEmpty()) return
        val uris = paths.map { path ->
            val file = File(path)
            check(file.isFile) { "The image file could not be found" }
            contentUri(file)
        }
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        if (clipboard.primaryClipDescription?.timestamp != replacing) return
        val description = ClipData.newUri(context.contentResolver, "Logseq", uris.first()).description
        val items = uris.mapIndexed { index, uri -> AndroidBlockClipboard.imageItem(uri, numbering.getOrNull(index)) }
        val clip = ClipData(description, items.first())
        items.drop(1).forEach { clip.addItem(context.contentResolver, it) }
        clipboard.setPrimaryClip(clip)
    }

    fun refreshRuntimeLog(source: String, flags: Int): String {
        val requestedSource = AndroidRuntimeLogSource.entries.firstOrNull {
            it.wireValue == source
        } ?: return "[]"
        return AndroidRuntimeLogs.shared.encodedSnapshot(
            source = requestedSource,
            errorsOnly = flags and 1 != 0,
            newestFirst = flags and 2 != 0,
        )
    }

    fun appendRuntimeLog(level: String, source: String, message: String): Boolean {
        val requestedLevel = AndroidRuntimeLogLevel.entries.firstOrNull {
            it.wireValue.equals(level, ignoreCase = true)
        } ?: return false
        val requestedSource = AndroidRuntimeLogSource.entries.firstOrNull {
            it.wireValue == source
        } ?: return false
        AndroidRuntimeLogs.shared.append(requestedLevel, requestedSource, message)
        return true
    }

    fun presentAttachment(kind: String): Boolean {
        val intent = when (kind) {
            "camera" -> Intent(MediaStore.ACTION_IMAGE_CAPTURE)
            "photos" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }
            "audio" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "audio/*"
            }
            "files" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }
            else -> return false
        }
        return start(intent)
    }

    fun presentAsset(metadata: String): Boolean {
        val asset = JSONObject(metadata)
        val path = asset.optString("localPath")
        if (path.isBlank()) return false
        val file = File(resolveAssetPath(path))
        if (!file.isFile) return false
        val contentType = asset.optString("assetType", "application/octet-stream")
            .ifBlank { "application/octet-stream" }
        return start(fileViewIntent(contentUri(file), contentType))
    }

    internal fun playVideo(file: File, assetType: String): Boolean {
        val uri = runCatching { contentUri(file) }.getOrNull() ?: return false
        val contentType = assetType.substringBefore(';').trim().lowercase().takeIf { it.startsWith("video/") }
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
                ?.takeIf { it.startsWith("video/") }
            ?: "video/*"
        val intent = fileViewIntent(uri, contentType)
        val launched = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            start(intent.addFlags(Intent.FLAG_ACTIVITY_REQUIRE_DEFAULT))
        } else {
            val match = context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            match != null && match.match != 0 && start(intent)
        }
        return launched || start(Intent(context, FullscreenVideoActivity::class.java).setData(uri))
    }

    fun presentPageShare(text: String, metadata: String): Boolean {
        val paths = JSONArray(metadata).toStringList()
        val files = paths
            .map { path -> File(resolveAssetPath(path)) }
            .filter(File::isFile)
        val intent = if (files.size > 1) {
            Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                putParcelableArrayListExtra(
                    Intent.EXTRA_STREAM,
                    ArrayList(files.map(::contentUri)),
                )
            }
        } else {
            Intent(Intent.ACTION_SEND).apply {
                files.firstOrNull()?.let { putExtra(Intent.EXTRA_STREAM, contentUri(it)) }
            }
        }.apply {
            type = if (files.isEmpty()) "text/plain" else "application/octet-stream"
            putExtra(Intent.EXTRA_TEXT, text)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return start(Intent.createChooser(intent, "Share from Logseq"))
    }

    internal fun sharePdf(file: File, title: String): Boolean {
        if (!file.isFile) return false
        val name = title.trim().replace('/', '-').replace('\\', '-').ifBlank { file.name }
        val filename = if (name.endsWith(".pdf", ignoreCase = true)) name else "$name.pdf"
        return shareFile(file, filename, "application/pdf", "Share PDF")
    }

    internal fun shareRuntimeLog(): Boolean {
        val cache = context.cacheDir
        val prefix = "logseq-runtime-"
        // The chooser does not report when a recipient has read the file.
        val cutoff = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(1)
        cache.listFiles { file ->
            file.isFile && file.name.startsWith(prefix) && file.extension == "txt" &&
                file.lastModified() < cutoff
        }?.forEach { it.delete() }

        val file = File.createTempFile(prefix, ".txt", cache)
        var presented = false
        try {
            file.writeText(AndroidRuntimeLogs.shared.exportText())
            presented = shareFile(file, "logseq-runtime.txt", "text/plain", null)
            return presented
        } finally {
            if (!presented) file.delete()
        }
    }

    private fun shareFile(file: File, filename: String, contentType: String, chooserTitle: String?): Boolean {
        val uri = runCatching {
            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file, filename)
        }.getOrNull() ?: return false
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = contentType
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newUri(context.contentResolver, filename, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(intent, chooserTitle).apply {
            putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(context, MainActivity::class.java)))
        }
        return start(chooser)
    }

    fun deleteLocalGraph(graphId: String): Boolean {
        if (graphId.isBlank() || graphId.contains('/') || graphId.contains("..")) return false
        val directory = AndroidGraphLocalStorage.directory(graphsDirectory, graphId)
        if (!directory.exists()) return true
        return directory.deleteRecursively()
    }

    fun exportGraphDatabase(): Boolean {
        val graphId = preferences.getString("logseq.selectedGraphId", "").orEmpty()
        if (graphId.isBlank()) return false
        val database = File(AndroidGraphLocalStorage.directory(graphsDirectory, graphId), "graph.sqlite")
        if (!database.isFile) return false
        return presentPageShare("", JSONArray(listOf(database.path)).toString())
    }

    suspend fun downloadGraphSnapshot(
        baseUrl: String,
        graphId: String,
        accessToken: String,
        workingDirectory: String,
        callCore: suspend (String) -> String,
        onProgress: (String, Long, Long?) -> Unit = { _, _, _ -> },
    ): Map<String, String> = withContext(Dispatchers.IO) {
        val snapshot = snapshotDownloader.download(
            baseUrl = baseUrl,
            graphId = graphId,
            accessToken = accessToken,
            workingDirectory = workingDirectory,
            callCore = callCore,
            onProgress = onProgress,
        )
        mapOf(
            "metadataBody" to snapshot.metadataBody,
            "filePath" to snapshot.filePath,
        )
    }

    fun persistSelectedGraphId(graphId: String) {
        preferences.edit().putString("logseq.selectedGraphId", graphId).apply()
    }

    // Asset paths the core emits are files-directory-relative; absolute
    // paths pass through untouched.
    fun resolveAssetPath(path: String): String =
        if (path.isEmpty() || File(path).isAbsolute) {
            path
        } else {
            val graphId = preferences.getString("logseq.selectedGraphId", "").orEmpty()
            val directory = AndroidGraphLocalStorage.directory(graphsDirectory, graphId)
            val graphFile = File(directory, path)
            if (graphId.isNotBlank() && graphFile.isFile) graphFile.path
            else resolveAppFile(context.filesDir, path).path
        }

    fun deleteTemporaryFile(path: String) {
        val graphsDirectory = this.graphsDirectory.canonicalFile
        val file = File(path).canonicalFile
        val isGraphTemporaryFile = file.path.startsWith(graphsDirectory.path + File.separator) &&
            file.name.startsWith("logseq-graph-") &&
            file.extension in setOf("download", "snapshot")
        if (isGraphTemporaryFile) file.delete()
    }

    private fun contentUri(file: File): Uri = FileProvider.getUriForFile(
        context,
        "${context.packageName}.fileprovider",
        file,
    )

    private fun fileViewIntent(uri: Uri, contentType: String): Intent = Intent(Intent.ACTION_VIEW)
        .setDataAndType(uri, contentType)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)

    private fun start(intent: Intent): Boolean = runCatching {
        context.startActivity(intent)
        true
    }.getOrDefault(false)

    private fun JSONArray.toStringList(): List<String> =
        (0 until length()).mapNotNull { index -> optString(index).takeIf(String::isNotBlank) }

    internal companion object {
        const val preferencesName = "logseq"
    }
}
