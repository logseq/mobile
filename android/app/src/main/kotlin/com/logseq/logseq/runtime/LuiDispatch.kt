package com.logseq.logseq.runtime

import dev.lui.LuiEvent
import org.json.JSONObject

internal object NativeEditorInput {
    private var owner: Any? = null
    private var pending: (() -> Unit)? = null

    fun register(owner: Any, flush: () -> Unit) {
        this.owner = owner
        pending = flush
    }

    fun unregister(owner: Any) {
        if (this.owner === owner) {
            this.owner = null
            pending = null
        }
    }

    fun flush() { pending?.invoke() }
}

// Kotlin port of the former lui_dispatch.dart: LUI events → native
// bridge calls, including the extension (text, value) extraction the OCaml
// side reinterprets by identifier/name.
internal fun dispatchLuiEvent(event: LuiEvent, native: LogseqNativeBridge) {
    when (event) {
        is LuiEvent.Appear -> native.appear(event.node)
        is LuiEvent.Press -> native.press(event.node)
        is LuiEvent.LongPress -> native.longPress(event.node)
        is LuiEvent.DoublePress -> native.doublePress(event.node)
        is LuiEvent.Change -> native.change(event.node)
        is LuiEvent.Submit -> native.submit(event.node)
        is LuiEvent.Dismiss -> native.dismiss(event.node)
        is LuiEvent.TextChanged -> native.textChanged(event.node, event.text)
        is LuiEvent.ToggleChanged -> native.toggleChanged(event.node, event.checked)
        is LuiEvent.ValueChanged -> native.valueChanged(event.node, event.value)
        is LuiEvent.Picked -> native.picked(event.node, event.payload)
        is LuiEvent.VisibleRange -> native.visibleRange(event.node, event.first, event.last)
        is LuiEvent.ScrollCompleted ->
            native.scrollCompleted(event.node, event.token, event.outcome)
        is LuiEvent.Extension -> native.extensionEvent(
            event.node,
            event.identifier,
            event.name,
            if (event.identifier == "outliner-editor" && event.name == "toolbar-action") {
                // The native ABI has one string and one integer slot. Preserve the
                // typed event fields together until the core bridge unpacks them.
                JSONObject().put("action", event.values["action"]).put("title", event.values["title"])
                    .put("caret-utf16-offset", event.values["caret-utf16-offset"])
                    .put("composing", event.values["composing"]).toString()
            } else extensionText(event.values),
            if (event.identifier == "outliner-blank-space" && event.name == "edit") {
                when (event.values["edge"]) { "first" -> 0L; "last" -> 1L; else -> -1L }
            } else if (event.identifier == "outliner-block-row" && event.name == "edit" &&
                !event.values.containsKey("caret-utf16-offset")
            ) -1L else extensionValue(event.values),
        )
        // Only events backed by shared/native/logseq_core_ffi.h are forwarded.
        // Backend-only events, including sparse virtual windows, remain ignored
        // until the core ABI adds a corresponding export.
        else -> Unit
    }
}

internal fun extensionText(values: Map<String, Any?>): String {
    for (key in listOf("uuid", "title", "query", "value", "payload", "priority")) {
        (values[key] as? String)?.let { return it }
    }
    return (values["offset"] as? Number)?.toLong()?.toString() ?: ""
}

internal fun extensionValue(values: Map<String, Any?>): Long {
    for (key in listOf("caret-utf16-offset", "selection-length", "count", "width", "index")) {
        (values[key] as? Number)?.let { return it.toLong() }
    }
    return when (values["placement"]) {
        "before" -> 0
        "inside" -> 1
        "after" -> 2
        else -> 0
    }
}
