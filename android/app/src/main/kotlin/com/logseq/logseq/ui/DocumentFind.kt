package com.logseq.logseq.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Rect
import com.logseq.logseq.runtime.NativeEditorInput
import org.json.JSONArray

internal object ShortcutHelp {
    var visible by mutableStateOf(false)
}

internal data class DocumentMatch(val uuid: String, val start: Int, val end: Int)

internal fun documentMatches(rows: List<Pair<String, String>>, query: String): List<DocumentMatch> {
    if (query.isEmpty()) return emptyList()
    return buildList {
        for ((uuid, text) in rows) {
            var from = 0
            while (from < text.length) {
                val match = text.indexOf(query, from, ignoreCase = true)
                if (match < 0) break
                from = match + query.length
                add(DocumentMatch(uuid, match, from))
            }
        }
    }
}

/** A search session belongs to one mounted outline. Release the text when it closes. */
internal object DocumentFind {
    internal class Surface(val send: (String, String, Int) -> Unit) {
        var navigation: com.logseq.logseq.ui.extensions.EditorNavigation? = null
        var focusedEditor: String? = null
    }
    private val surfaces = mutableListOf<Surface>()
    private var owner: Surface? = null
    private var rows = emptyList<Pair<String, String>>()
    private var hits = emptyList<DocumentMatch>()
    var visible by mutableStateOf(false)
        private set
    var focusRevision by mutableStateOf(0)
        private set
    var query by mutableStateOf("")
        private set
    var position by mutableStateOf(0)
        private set
    var count by mutableStateOf(0)
        private set
    var match by mutableStateOf<DocumentMatch?>(null)
        private set
    var matchBoundsInRoot by mutableStateOf<Rect?>(null)
        private set

    fun reportBounds(hit: DocumentMatch, bounds: Rect) {
        if (match == hit) matchBoundsInRoot = bounds
    }

    fun attach(surface: Surface) { surfaces.add(surface) }
    fun detach(surface: Surface) {
        surfaces.remove(surface)
        if (owner === surface) clear()
    }

    fun open(): Boolean {
        val surface = surfaces.lastOrNull() ?: return false
        if (!visible || owner !== surface) {
            close()
            NativeEditorInput.flush()
            owner = surface
            visible = true
            surface.send("read", "", 0)
        }
        focusRevision++
        return true
    }

    fun receive(surface: Surface, json: String) {
        if (owner !== surface || json.isEmpty()) return
        val array = JSONArray(json)
        rows = List(array.length()) { i -> array.getJSONArray(i).let { it.getString(0) to it.getString(1) } }
        change(query)
    }

    fun change(text: String) {
        query = text
        hits = documentMatches(rows, text)
        count = hits.size
        show(0)
    }

    fun step(backwards: Boolean) {
        if (count > 0) show((position - 1 + if (backwards) count - 1 else 1) % count)
    }

    private fun show(index: Int) {
        val hit = hits.getOrNull(index)
        if (hit != match) matchBoundsInRoot = null
        match = hit
        position = if (hit == null) 0 else index + 1
        if (hit != null) owner?.send("open", hit.uuid, hit.start)
    }

    fun close() {
        owner?.send("release", "", 0)
        clear()
    }

    private fun clear() {
        owner = null
        rows = emptyList()
        visible = false
        change("")
    }
}
