package com.logseq.logseq

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import org.json.JSONObject

internal object AndroidBlockClipboard {
    private const val MIME = "application/logseq"
    private const val IMAGE_LIST_TYPE = "com.logseq.image-list-type"

    data class Image(val uri: Uri, val numbered: Boolean?)

    fun imageItem(uri: Uri, numbered: Boolean?): ClipData.Item {
        val metadata = numbered?.let { Intent().putExtra(IMAGE_LIST_TYPE, it) }
        return ClipData.Item(null, null, metadata, uri)
    }

    fun copy(context: Context, payload: String) {
        val fields = JSONObject(payload)
        val plain = fields.getString("plainText")
        val rich = fields.getString("blocksEDN")
        val item = ClipData.Item(plain, null, Intent().putExtra(MIME, rich), null)
        context.getSystemService(ClipboardManager::class.java)
            .setPrimaryClip(ClipData("Logseq", arrayOf("text/plain", MIME), item))
    }

    fun content(context: Context, before: String, start: Int, length: Int): String? {
        val clip = context.getSystemService(ClipboardManager::class.java).primaryClip ?: return null
        if (clip.itemCount == 0) return null
        val item = clip.getItemAt(0)
        if (item.text == null && imageUris(context, clip).isNotEmpty()) return null
        val plain = item.coerceToText(context)?.toString() ?: return null
        return JSONObject().put("beforeTitle", before).put("selectionStart", start)
            .put("selectionLength", length).put("plainText", plain)
            .put("blocksEDN", item.intent?.getStringExtra(MIME).orEmpty()).toString()
    }

    fun imageUris(context: Context, clip: ClipData?): List<Uri> = images(context, clip).map { it.uri }

    fun images(context: Context, clip: ClipData?): List<Image> {
        if (clip == null || !clip.description.hasMimeType("image/*")) return emptyList()
        return (0 until clip.itemCount).mapNotNull { index ->
            val item = clip.getItemAt(index)
            val uri = item.uri ?: return@mapNotNull null
            if (uri.scheme != "content" ||
                runCatching { context.contentResolver.getType(uri) }.getOrNull()?.startsWith("image/") != true
            ) return@mapNotNull null
            val numbered = item.intent?.takeIf { it.hasExtra(IMAGE_LIST_TYPE) }?.getBooleanExtra(IMAGE_LIST_TYPE, false)
            Image(uri, numbered)
        }
    }
}
