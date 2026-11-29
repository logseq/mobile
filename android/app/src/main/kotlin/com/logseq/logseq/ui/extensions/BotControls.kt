package com.logseq.logseq.ui.extensions

import android.app.TimePickerDialog
import android.text.format.DateFormat
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import dev.lui.LuiExtensionEventSchema
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind
import java.text.SimpleDateFormat
import java.time.DayOfWeek
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.temporal.TemporalAdjusters
import java.util.Date
import java.util.Locale
import java.util.TimeZone

private fun string(name: String) = LuiExtensionProperty(name, LuiExtensionValueKind.STRING, required = true)
private fun number(name: String) = LuiExtensionProperty(name, LuiExtensionValueKind.INTEGER, required = true)
private fun flag(name: String) = LuiExtensionProperty(name, LuiExtensionValueKind.BOOLEAN, required = true)

internal fun LuiExtensionRegistry.registerBotControls() {
    register(
        identifier = "native-bot-composer",
        fingerprint = "lui-extension-v1|19:native-bot-composer|profiles:android/kotlin,ios/swiftui|" +
            "standard-children:0|children:|properties:11:placeholder:string:required:none," +
            "13:focus-request:bool:required:none,13:text-revision:int:required:none,4:text:string:required:none," +
            "5:caret:int:required:none,5:label:string:required:none|events:5:caret[6:offset:int:required],6:change[5:value:string:required,6:offset:int:required]",
        properties = listOf(string("text"), number("text-revision"), number("caret"),
            flag("focus-request"), string("placeholder"), string("label")),
        events = listOf(LuiExtensionEventSchema("change", listOf(string("value"), number("offset"))),
            LuiExtensionEventSchema("caret", listOf(number("offset")))),
    ) {
        val wire = string("text").orEmpty()
        val revision = int("text-revision") ?: 0
        val caret = (int("caret") ?: wire.length).coerceIn(0, wire.length)
        val focusRequest = flag("focus-request")
        val label = string("label").orEmpty()
        val focus = remember { FocusRequester() }
        val keyboard = LocalSoftwareKeyboardController.current
        var value by remember { mutableStateOf(TextFieldValue(wire, TextRange(caret))) }
        var lastRevision by remember { mutableStateOf(revision) }
        var awaitingEcho by remember { mutableStateOf(false) }
        var lastFocus by remember { mutableStateOf(false) }
        LaunchedEffect(wire, revision) {
            if (revision != lastRevision) {
                value = TextFieldValue(wire, TextRange(caret))
                awaitingEcho = false
                lastRevision = revision
            } else if (value.composition == null && (wire == value.text || !awaitingEcho || wire.isEmpty())) {
                if (wire != value.text) value = TextFieldValue(wire, TextRange(caret))
                awaitingEcho = false
            }
        }
        LaunchedEffect(focusRequest) {
            if (focusRequest != lastFocus) {
                focus.requestFocus()
                keyboard?.show()
                lastFocus = focusRequest
            }
        }
        val ink = MaterialTheme.colorScheme.onSurface
        BasicTextField(
            value = value,
            onValueChange = { next ->
                val contentChanged = next.text != value.text
                val selectionChanged = next.selection != value.selection
                val composing = next.composition != null
                val compositionChanged = composing != (value.composition != null)
                value = next
                if (contentChanged || compositionChanged) {
                    awaitingEcho = true
                    emit("change", "value" to next.text, "offset" to if (composing) -1 else next.selection.min)
                } else if (selectionChanged && !composing) {
                    emit("caret", "offset" to next.selection.min)
                }
            },
            modifier = Modifier.fillMaxWidth().heightIn(min = 36.dp).focusRequester(focus)
                .semantics { contentDescription = label }.testTag("bots.composer"),
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = ink),
            cursorBrush = SolidColor(ink),
            maxLines = 6,
            decorationBox = { field ->
                Box {
                    if (value.text.isEmpty()) Text(string("placeholder").orEmpty(),
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    field()
                }
            },
        )
    }
    register(
        identifier = "bot-time-picker",
        fingerprint = "lui-extension-v1|15:bot-time-picker|profiles:android/kotlin,ios/swiftui|" +
            "standard-children:0|children:|properties:13:preview-label:string:required:none,4:hour:int:required:none," +
            "4:zone:string:required:none,5:label:string:required:none,6:minute:int:required:none,7:weekday:int:required:none," +
            "8:disabled:bool:required:none|events:6:choose[4:hour:int:required,6:minute:int:required]",
        properties = listOf(string("label"), string("preview-label"), string("zone"), number("weekday"),
            number("hour"), number("minute"), flag("disabled")),
        events = listOf(LuiExtensionEventSchema("choose", listOf(number("hour"), number("minute")))),
    ) {
        val context = LocalContext.current
        val hour = int("hour") ?: 0
        val minute = int("minute") ?: 0
        val day = int("weekday") ?: 0
        val zone = string("zone").orEmpty()
        val locale = Locale.getDefault()
        val reference = Date((hour * 60L + minute) * 60_000)
        val clock = DateFormat.getTimeFormat(context).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val preview = remember(day, hour, minute, zone, locale) { nextRun(day, hour, minute, zone, locale) }
        Column {
            TextButton(
                enabled = !flag("disabled"),
                modifier = Modifier.testTag("bots.rule.time"),
                onClick = {
                    TimePickerDialog(context, { _, selectedHour, selectedMinute ->
                        emit("choose", "hour" to selectedHour, "minute" to selectedMinute)
                    }, hour, minute, DateFormat.is24HourFormat(context)).show()
                },
            ) { Text(string("label").orEmpty() + " · " + clock.format(reference)) }
            if (preview != null) Text(string("preview-label").orEmpty() + " · " + preview,
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

private fun nextRun(day: Int, hour: Int, minute: Int, zone: String, locale: Locale): String? {
    val id = runCatching { ZoneId.of(zone) }.getOrNull() ?: return null
    val now = ZonedDateTime.now(id)
    val weekday = DayOfWeek.of(if (day == 0) 7 else day)
    var date = now.toLocalDate().with(TemporalAdjusters.nextOrSame(weekday))
    repeat(2) {
        val local = LocalDateTime.of(date, LocalTime.of(hour, minute))
        val next = id.rules.getValidOffsets(local).map { local.atOffset(it).toInstant() }
            .firstOrNull { it.isAfter(now.toInstant()) }
        if (next != null) {
            val skeleton = DateFormat.getBestDateTimePattern(locale, "EEE MMM d j:mm z")
            val format = SimpleDateFormat(skeleton, locale).apply { timeZone = TimeZone.getTimeZone(id) }
            return format.format(Date.from(next))
        }
        date = date.plusWeeks(1)
    }
    return null
}
