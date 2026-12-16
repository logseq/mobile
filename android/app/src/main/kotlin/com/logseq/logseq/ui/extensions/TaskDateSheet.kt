package com.logseq.logseq.ui.extensions

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerState
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.Button
import androidx.compose.material3.TextField
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import dev.lui.LuiExtensionContext
import dev.lui.LuiExtensionEventSchema
import dev.lui.LuiExtensionProperty
import dev.lui.LuiExtensionRegistry
import dev.lui.LuiExtensionValueKind
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlinx.coroutines.delay
import org.json.JSONObject
import org.json.JSONArray
import com.logseq.logseq.R
import com.logseq.logseq.TaskReminderAlarms
import com.logseq.logseq.ui.LocalAppUnscaledDensity
import com.logseq.logseq.ui.ProvideForwardedAppDensity

internal fun LuiExtensionRegistry.registerTaskDateSheet() {
    val value = LuiExtensionProperty("value", LuiExtensionValueKind.STRING, required = true)
    register(
        "native-task-date-sheet",
        "lui-extension-v1|22:native-task-date-sheet|profiles:android/kotlin,ios/swiftui|" +
            "standard-children:0|children:|properties:7:payload:string:required:none|" +
            "events:5:clear[],6:choose[5:value:string:required],6:submit[5:value:string:required],7:dismiss[]",
        properties = listOf(LuiExtensionProperty("payload", LuiExtensionValueKind.STRING, required = true)),
        events = listOf(
            LuiExtensionEventSchema("clear", emptyList()),
            LuiExtensionEventSchema("choose", listOf(value)),
            LuiExtensionEventSchema("submit", listOf(value)),
            LuiExtensionEventSchema("dismiss", emptyList()),
        ),
    ) {
        val payload = string("payload")
        val state = remember(payload) { payload?.let { runCatching { JSONObject(it) }.getOrNull() } }
        if (state != null) TaskDateSheet(this, state)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TaskDateSheet(context: LuiExtensionContext, state: JSONObject) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    // The slide-up animation plus the IME/inset reflow shift the layout;
    // swallow touches until the sheet has visibly settled so taps don't
    // land on the wrong date cell.
    val settled = sheetState.currentValue == SheetValue.Expanded && !sheetState.isAnimationRunning
    var inputReady by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(500)
        inputReady = true
    }
    val interactive = settled && inputReady
    val interactiveNow = rememberUpdatedState(interactive)
    val appDensity = LocalDensity.current
    val unscaledDensity = LocalAppUnscaledDensity.current
    ModalBottomSheet(
        onDismissRequest = { context.emit("dismiss") },
        sheetState = sheetState,
    ) {
        ProvideForwardedAppDensity(appDensity, unscaledDensity) {
        val presets = state.optJSONArray("reminderPresets")
        if (presets != null) {
            TaskReminderControls(context, state, presets)
            return@ProvideForwardedAppDensity
        }
        val focus = LocalFocusManager.current
        val ready = state.optBoolean("ready")
        val waiting = state.optBoolean("waiting")
        val enabled = ready && !waiting
        val error = if (state.isNull("error")) null else state.optString("error")
        var input by remember { mutableStateOf("") }
        val canSubmit = enabled && input.isNotBlank()
        val submit = { if (canSubmit) context.emit("submit", mapOf("value" to input)) }

        Column(Modifier.fillMaxWidth().testTag("sheet.task-dates")
            .semantics { testTagsAsResourceId = true }
            .pointerInput(Unit) {
                awaitEachGesture {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    if (!interactiveNow.value) event.changes.forEach { it.consume() }
                }
            }
        ) {
            TextField(
                value = input,
                onValueChange = { input = it },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).testTag("task-dates.input"),
                placeholder = { Text(state.optString("title")) },
                enabled = enabled,
                singleLine = true,
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = if (input.isEmpty()) null else {
                    {
                        IconButton(onClick = submit, enabled = canSubmit, modifier = Modifier.testTag("task-dates.submit")) {
                            Icon(Icons.Filled.Check, contentDescription = state.optString("submitTitle"))
                        }
                    }
                },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { submit() }),
            )
            HorizontalDivider(Modifier.padding(top = 8.dp))
            if (ready) {
                val selection = if (state.isNull("value")) null else {
                    Instant.ofEpochMilli(state.getLong("value")).atZone(ZoneId.systemDefault()).toLocalDate()
                }
                Box(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    TaskDateCalendar(selection, enabled) { day ->
                        focus.clearFocus()
                        context.emit("choose", mapOf("value" to (day.year * 10_000 + day.monthValue * 100 + day.dayOfMonth).toString()))
                    }
                }
            } else {
                Box(Modifier.fillMaxWidth().height(240.dp).weight(1f, fill = false),
                    contentAlignment = Alignment.Center) {
                    if (waiting) CircularProgressIndicator(Modifier.testTag("task-dates.loading"))
                }
            }
            if (error != null) {
                Text(error, Modifier.padding(horizontal = 16.dp).testTag("task-dates.error"),
                    color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            } else if (state.optBoolean("mixed")) {
                Text(state.optString("mixedTitle"), Modifier.padding(horizontal = 16.dp),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            }
            state.optJSONObject("repeatOptions")?.let { options ->
                TaskDateRepeatMenu(options, enabled) { choice ->
                    focus.clearFocus()
                    context.emit("choose", mapOf("value" to "repeat:$choice"))
                }
            }
            if (state.optBoolean("canClear")) {
                TextButton(
                    onClick = {
                        focus.clearFocus()
                        context.emit("clear")
                    },
                    enabled = enabled,
                    modifier = Modifier.padding(horizontal = 12.dp).testTag("task-dates.clear"),
                ) { Text(state.optString("clearTitle")) }
            }
        }
        }
    }
}

@Composable
private fun TaskReminderControls(context: LuiExtensionContext, state: JSONObject, presets: JSONArray) {
    val host = LocalContext.current
    val enabled = state.optBoolean("ready") && !state.optBoolean("waiting")
    val zone = ZoneId.systemDefault()
    val saved = if (state.isNull("value")) null
        else Instant.ofEpochMilli(state.getLong("value")).atZone(zone)
    var selection by remember { mutableStateOf<ZonedDateTime?>(null) }
    var selectedPreset by remember { mutableStateOf<Int?>(null) }
    val format = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
    val blocked = state.optBoolean("reminderNotificationsBlocked")
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).testTag("sheet.task-reminder")
        .semantics { testTagsAsResourceId = true }) {
        Column(Modifier.weight(1f, fill = false).heightIn(max = 420.dp).verticalScroll(rememberScrollState())) {
            Text(state.getString("title"), style = MaterialTheme.typography.titleLarge)
            Text(state.optString("reminderStatus"))
            if (!state.isNull("reminderTime")) {
                Text(Instant.ofEpochMilli(state.getLong("reminderTime")).atZone(zone).format(format))
            }
            if (!state.isNull("error")) Text(state.getString("error"), color = MaterialTheme.colorScheme.error)
            if (blocked) {
                Text(state.optString("reminderBlockedTitle"))
                TextButton(onClick = {
                    host.startActivity(android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, host.packageName))
                }) { Text(state.optString("reminderSettingsTitle")) }
            } else if (!TaskReminderAlarms.canScheduleExactly(host)) {
                Text(stringResource(R.string.task_reminder_inexact))
                TextButton(onClick = {
                    host.startActivity(android.content.Intent(
                        android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                        android.net.Uri.fromParts("package", host.packageName, null),
                    ))
                }) { Text(stringResource(R.string.task_reminder_exact_settings)) }
            }
            repeat(presets.length()) { index ->
                TextButton(enabled = enabled, onClick = {
                    val now = ZonedDateTime.now(zone).truncatedTo(ChronoUnit.SECONDS)
                    selectedPreset = index
                    selection = when (index) {
                        0 -> now.plusMinutes(20)
                        1 -> now.plusHours(1)
                        2 -> now.plusHours(3)
                        3 -> now.toLocalDate().plusDays(1).atTime(9, 0).atZone(zone)
                        4 -> now.toLocalDate().plusWeeks(1).atTime(9, 0).atZone(zone)
                        else -> selection ?: saved?.takeIf { it.isAfter(now) } ?: now.plusHours(1)
                    }
                }, modifier = Modifier.semantics { selected = selectedPreset == index }) {
                    Text(presets.getString(index))
                    if (selectedPreset == index) Icon(Icons.Filled.Check, contentDescription = null)
                }
            }
            val date = selection
            if (selectedPreset == 5 && date != null) Row {
                TextButton(enabled = enabled, onClick = {
                    android.app.DatePickerDialog(host, { _, year, month, day ->
                        selection = LocalDate.of(year, month + 1, day).atTime(date.toLocalTime()).atZone(zone)
                    }, date.year, date.monthValue - 1, date.dayOfMonth).show()
                }) { Text(stringResource(R.string.task_reminder_date)) }
                TextButton(enabled = enabled, onClick = {
                    android.app.TimePickerDialog(host, { _, hour, minute ->
                        selection = date.toLocalDate().atTime(hour, minute).atZone(zone)
                    }, date.hour, date.minute, android.text.format.DateFormat.is24HourFormat(host)).show()
                }) { Text(stringResource(R.string.task_reminder_time)) }
            }
            if (state.optBoolean("canClear")) {
                TextButton(enabled = enabled, onClick = { context.emit("clear") }) {
                    Text(state.optString("reminderClearTitle", state.getString("clearTitle")))
                }
            }
        }
        selection?.let { date ->
            val time = date.toInstant().toEpochMilli()
            HorizontalDivider()
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(date.format(format), modifier = Modifier.weight(1f))
                Button(enabled = enabled && !blocked && date.isAfter(ZonedDateTime.now(zone)), onClick = {
                    context.emit("choose", mapOf("value" to time.toString()))
                }) { Text(state.getString("submitTitle")) }
            }
            if (!state.isNull("reminderScheduled") && state.optLong("reminderScheduled") != time) {
                Text(state.optString("reminderChangeNote"), style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
private fun TaskDateRepeatMenu(options: JSONObject, enabled: Boolean, onChoose: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    val choices = options.optJSONArray("choices")
    val appDensity = LocalDensity.current
    val unscaledDensity = LocalAppUnscaledDensity.current
    Box(Modifier.padding(horizontal = 12.dp)) {
        TextButton(
            onClick = { expanded = true },
            enabled = enabled,
            modifier = Modifier.testTag("task-dates.repeat"),
        ) { Text("${options.optString("title")} · ${options.optString("value")}") }
        DropdownMenu(expanded = expanded && enabled, onDismissRequest = { expanded = false }) {
            ProvideForwardedAppDensity(appDensity, unscaledDensity) {
                for (index in 0 until (choices?.length() ?: 0)) {
                    val choice = choices?.optJSONObject(index) ?: continue
                    val id = choice.optString("id")
                    DropdownMenuItem(
                        text = { Text(choice.optString("label")) },
                        trailingIcon = if (id == options.optString("selection")) {
                            { Icon(Icons.Filled.Check, contentDescription = null) }
                        } else null,
                        onClick = {
                            expanded = false
                            onChoose(id)
                        },
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TaskDateCalendar(selection: LocalDate?, enabled: Boolean, onChoose: (LocalDate) -> Unit) {
    val yearRange = 1..9999
    val selectedMillis = selection?.takeIf { it.year in yearRange }?.let { it.toEpochDay() * 86_400_000L }
    val calendar = rememberDatePickerState(
        initialSelectedDateMillis = selectedMillis,
        initialDisplayedMonthMillis = selectedMillis ?: LocalDate.now().toEpochDay() * 86_400_000L,
        yearRange = yearRange,
    )
    LaunchedEffect(selectedMillis) { calendar.selectedDateMillis = selectedMillis }
    val choose by rememberUpdatedState(onChoose)
    val picker = remember(calendar, enabled) {
        object : DatePickerState by calendar {
            override val locale = Locale.Builder().setLocale(calendar.locale)
                .setUnicodeLocaleKeyword("ca", "gregory").build()

            override val selectableDates = object : SelectableDates {
                override fun isSelectableDate(utcTimeMillis: Long) = enabled
                override fun isSelectableYear(year: Int) = enabled
            }

            override var selectedDateMillis: Long?
                get() = calendar.selectedDateMillis
                set(value) {
                    if (enabled && value != null) choose(Instant.ofEpochMilli(value).atZone(ZoneOffset.UTC).toLocalDate())
                }
        }
    }
    DatePicker(state = picker, modifier = Modifier.testTag("task-dates.calendar"),
        title = null, headline = null, showModeToggle = false)
}
