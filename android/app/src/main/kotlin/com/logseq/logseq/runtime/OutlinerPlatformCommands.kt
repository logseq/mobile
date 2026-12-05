package com.logseq.logseq.runtime

import org.json.JSONObject

// Kotlin port of the former android_outliner_commands.dart: decodes the
// outlinerCommands batch inside each core response and replays the
// platform-side commands (clipboard, haptics, attachment pickers, delete
// confirmation) exactly once per revision.
internal data class OutlinerPlatformCommand(
    val type: String,
    val style: String? = null,
    val text: String? = null,
    val uuid: String? = null,
    val uuids: List<String> = emptyList(),
    val imageClipboard: ImageClipboard? = null,
) {
    data class ImageClipboard(val graphId: String, val images: List<Asset>) {
        data class Asset(val uuid: String, val assetType: String, val numbered: Boolean? = null)

        companion object {
            fun fromJson(value: JSONObject): ImageClipboard {
                val images = value.getJSONArray("images")
                return ImageClipboard(value.getString("graphId"), (0 until images.length()).map { index ->
                    val asset = images.getJSONObject(index)
                    Asset(asset.getString("uuid"), asset.getString("assetType"), asset.opt("numbered") as? Boolean)
                })
            }
        }
    }

    companion object {
        fun fromJson(value: JSONObject): OutlinerPlatformCommand {
            val uuids = value.optJSONArray("uuids")
            return OutlinerPlatformCommand(
                type = value.optString("type"),
                style = value.optString("style").takeIf(String::isNotEmpty),
                text = value.optString("text").takeIf(String::isNotEmpty),
                uuid = value.optString("uuid").takeIf(String::isNotEmpty),
                uuids = uuids?.let { array ->
                    (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotEmpty) }
                } ?: emptyList(),
                imageClipboard = value.optJSONObject("imageClipboard")?.let(ImageClipboard::fromJson),
            )
        }
    }
}

internal data class OutlinerPlatformCommandBatch(
    val revision: Long,
    val graphName: String,
    val commands: List<OutlinerPlatformCommand>,
    val selectedBlockIds: List<String> = emptyList(),
)

internal class OutlinerPlatformCommandDispatcher(
    private val onBatch: suspend (OutlinerPlatformCommandBatch) -> Unit,
    private val onError: (Exception) -> Unit = {},
) {
    private var lastRevision = 0L

    suspend fun deliver(response: String) {
        val batch = decode(response) ?: return
        if (batch.revision <= lastRevision) return
        lastRevision = batch.revision
        if (batch.commands.isNotEmpty()) {
            try {
                onBatch(batch)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                // Picker results arrive after the original UI event has returned.
                // A failed import must not escape into the effect-drain launch.
                onError(error)
            }
        }
    }

    companion object {
        fun decode(response: String): OutlinerPlatformCommandBatch? {
            if (!response.contains("\"outlinerCommands\"")) return null
            val decoded = try {
                JSONObject(response)
            } catch (_: Throwable) {
                return null
            }
            if (!decoded.optBoolean("ok")) return null
            val result = decoded.optJSONObject("result") ?: return null
            if (!result.has("outlinerCommandRevision") || !result.has("outlinerCommands")) {
                return null
            }
            val values = result.optJSONArray("outlinerCommands") ?: return null
            val selected = result.optJSONObject("outlinerState")
                ?.optJSONArray("selectedBlockIds")
            return OutlinerPlatformCommandBatch(
                revision = result.getLong("outlinerCommandRevision"),
                graphName = result.optString("graphName"),
                commands = (0 until values.length())
                    .mapNotNull { values.optJSONObject(it) }
                    .map(OutlinerPlatformCommand::fromJson)
                    .filter { it.type.isNotEmpty() },
                selectedBlockIds = selected?.let { array ->
                    (0 until array.length())
                        .mapNotNull { array.optString(it).takeIf(String::isNotEmpty) }
                } ?: emptyList(),
            )
        }
    }
}
