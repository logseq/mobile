package com.logseq.logseq.ui

import android.content.res.Configuration
import android.content.res.Resources
import android.os.LocaleList
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import com.logseq.logseq.EditorCursorShape
import com.logseq.logseq.R
import java.util.Locale

internal enum class DeltosUiLanguage { En, De, ZhCn }

/**
 * Matches the core settings language resolver for native Deltos dialogs:
 * explicit app language overrides system locale; "system" resolves against
 * the primary locale from LocalConfiguration.locales.
 */
internal fun resolveDeltosUiLanguage(
    effectiveLanguage: String,
    primarySystemTag: String,
): DeltosUiLanguage {
    val chosen = effectiveLanguage.trim()
    val raw = if (chosen.isNotEmpty() && !chosen.equals("system", ignoreCase = true)) {
        chosen
    } else {
        primarySystemTag.trim()
    }
    val normalized = raw.replace('_', '-').lowercase(Locale.ROOT)
    val parts = normalized.split('-').filter { it.isNotEmpty() }
    val primary = parts.firstOrNull().orEmpty()
    return when {
        primary == "de" -> DeltosUiLanguage.De
        primary == "zh" && parts.none { it in setOf("hant", "tw", "hk", "mo") } -> DeltosUiLanguage.ZhCn
        else -> DeltosUiLanguage.En
    }
}

@Composable
internal fun rememberDeltosUiLanguage(effectiveLanguage: String): DeltosUiLanguage {
    val configuration = LocalConfiguration.current
    val primarySystemTag = remember(configuration) {
        val locales = configuration.locales
        if (!locales.isEmpty) locales[0].toLanguageTag() else Locale.getDefault().toLanguageTag()
    }
    return remember(effectiveLanguage, primarySystemTag) {
        resolveDeltosUiLanguage(effectiveLanguage, primarySystemTag)
    }
}

@Immutable
internal data class EditorAppearanceStrings(
    val title: String,
    val previewLabel: String,
    val previewSample: String,
    val previewCaretOffset: Int,
    val textSizeSection: String,
    val sizePercentPattern: String,
    val smaller: String,
    val larger: String,
    val reset: String,
    val shortcutIncrease: String,
    val shortcutDecrease: String,
    val shortcutReset: String,
    val shortcutSettings: String,
    val settingsLabel: String,
    val sidebarUnchanged: String,
    val cursorShapeSection: String,
    val cursorLine: String,
    val cursorBold: String,
    val cursorUnderline: String,
    val cursorBlock: String,
    val cursorBlink: String,
    val cursorSteadyState: String,
    val cursorBlinkingState: String,
    val cursorHint: String,
    val done: String,
) {
    fun formatPercent(percent: Int): String = String.format(Locale.ROOT, sizePercentPattern, percent)

    fun cursorLabel(shape: EditorCursorShape): String = when (shape) {
        EditorCursorShape.Line -> cursorLine
        EditorCursorShape.BoldLine -> cursorBold
        EditorCursorShape.Underline -> cursorUnderline
        EditorCursorShape.Block -> cursorBlock
    }
}

@Composable
internal fun rememberEditorAppearanceStrings(effectiveLanguage: String): EditorAppearanceStrings {
    val language = rememberDeltosUiLanguage(effectiveLanguage)
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    return remember(language, context, configuration) {
        when (language) {
            DeltosUiLanguage.De -> germanEditorAppearanceStrings
            DeltosUiLanguage.En -> loadEditorAppearanceStrings(
                resources = localizedResources(context, configuration, Locale.ENGLISH),
                previewCaretOffset = 9, // 'w' in "Read and write clearly"
            )
            DeltosUiLanguage.ZhCn -> loadEditorAppearanceStrings(
                resources = localizedResources(context, configuration, Locale.SIMPLIFIED_CHINESE),
                previewCaretOffset = 5, // '书' in "清晰阅读与书写笔记"
            )
        }
    }
}

private fun localizedResources(
    context: android.content.Context,
    baseConfiguration: Configuration,
    locale: Locale,
): Resources {
    val localized = Configuration(baseConfiguration).apply {
        setLocales(LocaleList(locale))
    }
    return context.createConfigurationContext(localized).resources
}

private fun loadEditorAppearanceStrings(
    resources: Resources,
    previewCaretOffset: Int,
): EditorAppearanceStrings = EditorAppearanceStrings(
    title = resources.getString(R.string.editor_appearance_title),
    previewLabel = resources.getString(R.string.editor_preview_label),
    previewSample = resources.getString(R.string.editor_preview_sample),
    previewCaretOffset = previewCaretOffset,
    textSizeSection = resources.getString(R.string.editor_text_size),
    sizePercentPattern = resources.getString(R.string.editor_size_percent),
    smaller = resources.getString(R.string.editor_smaller),
    larger = resources.getString(R.string.editor_larger),
    reset = resources.getString(R.string.editor_reset),
    shortcutIncrease = resources.getString(R.string.editor_shortcut_increase),
    shortcutDecrease = resources.getString(R.string.editor_shortcut_decrease),
    shortcutReset = resources.getString(R.string.editor_shortcut_reset),
    shortcutSettings = resources.getString(R.string.editor_shortcut_settings),
    settingsLabel = resources.getString(R.string.editor_settings_label),
    sidebarUnchanged = resources.getString(R.string.editor_sidebar_unchanged),
    cursorShapeSection = resources.getString(R.string.editor_cursor_shape),
    cursorLine = resources.getString(R.string.editor_cursor_line),
    cursorBold = resources.getString(R.string.editor_cursor_bold),
    cursorUnderline = resources.getString(R.string.editor_cursor_underline),
    cursorBlock = resources.getString(R.string.editor_cursor_block),
    cursorBlink = resources.getString(R.string.editor_cursor_blink),
    cursorSteadyState = resources.getString(R.string.editor_cursor_steady_state),
    cursorBlinkingState = resources.getString(R.string.editor_cursor_blinking_state),
    cursorHint = resources.getString(R.string.editor_cursor_hint),
    done = resources.getString(R.string.editor_done),
)

private val germanEditorAppearanceStrings = EditorAppearanceStrings(
    title = "Schrift und Cursor",
    previewLabel = "Vorschau",
    previewSample = "Notizen klar lesen",
    previewCaretOffset = 8, // 'k' in "Notizen klar lesen"
    textSizeSection = "Notizgröße",
    sizePercentPattern = "%1\$d%%",
    smaller = "Kleiner",
    larger = "Größer",
    reset = "Zurücksetzen",
    shortcutIncrease = "Strg +",
    shortcutDecrease = "Strg −",
    shortcutReset = "Strg 0",
    shortcutSettings = "Strg ,",
    settingsLabel = "Einstellungen",
    sidebarUnchanged = "Die Seitenleiste bleibt unverändert.",
    cursorShapeSection = "Cursorform",
    cursorLine = "Dünne Linie",
    cursorBold = "Fette Linie",
    cursorUnderline = "Unterstrich",
    cursorBlock = "Block",
    cursorBlink = "Blinkender Cursor",
    cursorSteadyState = "Ruhig",
    cursorBlinkingState = "Blinkend",
    cursorHint = "Für E-Paper wird ein ruhiger Cursor empfohlen. Alle Formen fügen Text ein.",
    done = "Fertig",
)

@Immutable
internal data class GraphFilesStrings(
    val language: DeltosUiLanguage,
    val title: String,
    val backupsSection: String,
    val backupsDescription: String,
    val createBackup: String,
    val restoreBackup: String,
    val historySection: String,
    val historyDescription: String,
    val saveHistoryNow: String,
    val historyLocationLabel: String,
    val busyNotice: String,
    val close: String,
) {
    fun formatStatus(raw: String): String = localizeGraphFilesStatus(raw, language)
}

@Composable
internal fun rememberGraphFilesStrings(effectiveLanguage: String): GraphFilesStrings {
    val language = rememberDeltosUiLanguage(effectiveLanguage)
    return remember(language) {
        when (language) {
            DeltosUiLanguage.De -> germanGraphFilesStrings
            DeltosUiLanguage.ZhCn -> zhCnGraphFilesStrings
            DeltosUiLanguage.En -> englishGraphFilesStrings
        }
    }
}

/**
 * Translates known static runtime status phrases and prefixes for DE / zh-CN
 * while keeping dynamic diagnostic details (error messages, commit hashes, warnings) intact.
 */
internal fun localizeGraphFilesStatus(raw: String, language: DeltosUiLanguage): String {
    if (language == DeltosUiLanguage.En || raw.isEmpty()) return raw
    val exact = when (raw) {
        "Creating backup…" -> if (language == DeltosUiLanguage.De) "Sicherung wird erstellt…" else "正在创建备份…"
        "Backup saved." -> if (language == DeltosUiLanguage.De) "Sicherung gespeichert." else "备份已保存。"
        "Checking backup…" -> if (language == DeltosUiLanguage.De) "Sicherung wird geprüft…" else "正在检查备份…"
        "Saving local history…" -> if (language == DeltosUiLanguage.De) "Lokaler Verlauf wird gespeichert…" else "正在保存本地历史…"
        "Local history is up to date." -> if (language == DeltosUiLanguage.De) "Lokaler Verlauf ist aktuell." else "本地历史已是最新。"
        else -> null
    }
    if (exact != null) return exact

    if (raw.startsWith("Restored as ") && raw.endsWith(".")) {
        val name = raw.removePrefix("Restored as ").removeSuffix(".")
        return if (language == DeltosUiLanguage.De) "Wiederhergestellt als $name." else "已恢复为 $name。"
    }
    if (raw.startsWith("Local history saved (") && raw.endsWith(").")) {
        val hash = raw.removePrefix("Local history saved (").removeSuffix(").")
        return if (language == DeltosUiLanguage.De) "Lokaler Verlauf gespeichert ($hash)." else "本地历史已保存（$hash）。"
    }

    val prefixes = listOf(
        Triple("Backup failed: ", "Sicherung fehlgeschlagen: ", "备份失败："),
        Triple("Restore failed: ", "Wiederherstellung fehlgeschlagen: ", "恢复失败："),
        Triple(
            "The restored graph is saved, but could not be opened: ",
            "Der wiederhergestellte Graph wurde gespeichert, konnte aber nicht geöffnet werden: ",
            "已保存恢复的图谱，但无法打开：",
        ),
        Triple("Local history could not be saved: ", "Lokaler Verlauf konnte nicht gespeichert werden: ", "无法保存本地历史："),
        Triple("History is incomplete:\n", "Verlauf ist unvollständig:\n", "历史记录不完整：\n"),
    )
    for ((enPrefix, dePrefix, zhPrefix) in prefixes) {
        if (raw.startsWith(enPrefix)) {
            val detail = raw.removePrefix(enPrefix)
            return (if (language == DeltosUiLanguage.De) dePrefix else zhPrefix) + detail
        }
    }
    return raw
}

private val englishGraphFilesStrings = GraphFilesStrings(
    language = DeltosUiLanguage.En,
    title = "Backups and history",
    backupsSection = "ZIP backups",
    backupsDescription = "ZIP backups include the database and attachments. Restoring creates a separate graph. ZIP backups are unencrypted.",
    createBackup = "Create ZIP backup",
    restoreBackup = "Restore ZIP as a new graph",
    historySection = "Local Markdown history",
    historyDescription = "Markdown history is saved locally in Git after a writing pause and when leaving the app. The database remains authoritative.",
    saveHistoryNow = "Save history now",
    historyLocationLabel = "Local folder",
    busyNotice = "Operation in progress…",
    close = "Close",
)

private val germanGraphFilesStrings = GraphFilesStrings(
    language = DeltosUiLanguage.De,
    title = "Sicherungen und Verlauf",
    backupsSection = "ZIP-Sicherungen",
    backupsDescription = "ZIP-Sicherungen enthalten Datenbank und Anhänge. Beim Wiederherstellen entsteht ein eigener Graph. ZIP-Sicherungen sind unverschlüsselt.",
    createBackup = "ZIP-Sicherung erstellen",
    restoreBackup = "ZIP als neuen Graphen wiederherstellen",
    historySection = "Lokaler Markdown-Verlauf",
    historyDescription = "Der Markdown-Verlauf wird nach Schreibpausen und beim Verlassen der App lokal in Git gespeichert. Maßgeblich bleibt die Datenbank.",
    saveHistoryNow = "Verlauf jetzt sichern",
    historyLocationLabel = "Speicherort",
    busyNotice = "Vorgang läuft…",
    close = "Schließen",
)

private val zhCnGraphFilesStrings = GraphFilesStrings(
    language = DeltosUiLanguage.ZhCn,
    title = "备份与历史",
    backupsSection = "ZIP 备份",
    backupsDescription = "ZIP 备份包含数据库和附件。恢复时会创建独立图谱。ZIP 备份未加密。",
    createBackup = "创建 ZIP 备份",
    restoreBackup = "恢复 ZIP 为新图谱",
    historySection = "本地 Markdown 历史",
    historyDescription = "在停顿或离开应用后，Markdown 历史会在本地保存到 Git。数据库仍为权威来源。",
    saveHistoryNow = "立即保存历史",
    historyLocationLabel = "本地目录",
    busyNotice = "正在处理…",
    close = "关闭",
)
