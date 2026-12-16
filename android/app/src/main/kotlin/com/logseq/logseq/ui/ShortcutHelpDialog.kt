package com.logseq.logseq.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Locale

@Immutable
internal data class ShortcutHelpItem(
    val keys: List<String>,
    val label: String,
    val keywords: String = "",
)

@Immutable
internal data class ShortcutHelpGroup(
    val id: String,
    val title: String,
    val items: List<ShortcutHelpItem>,
)

internal fun filterShortcutHelpGroups(
    groups: List<ShortcutHelpGroup>,
    query: String,
): List<ShortcutHelpGroup> {
    val tokens = query.trim().lowercase(Locale.ROOT)
        .split(Regex("\\s+"))
        .filter { it.isNotEmpty() }
    if (tokens.isEmpty()) return groups
    return groups.mapNotNull { group ->
        val groupTitle = group.title.lowercase(Locale.ROOT)
        val matchingItems = group.items.filter { item ->
            val haystack = buildString {
                append(groupTitle).append(' ')
                append(item.label.lowercase(Locale.ROOT)).append(' ')
                append(item.keys.joinToString(" ").lowercase(Locale.ROOT)).append(' ')
                append(item.keywords.lowercase(Locale.ROOT))
            }
            tokens.all { token -> haystack.contains(token) }
        }
        if (matchingItems.isEmpty()) null else group.copy(items = matchingItems)
    }
}

internal fun shortcutHelpGroups(language: DeltosUiLanguage): List<ShortcutHelpGroup> = when (language) {
    DeltosUiLanguage.De -> germanShortcutGroups
    DeltosUiLanguage.ZhCn -> zhCnShortcutGroups
    DeltosUiLanguage.En -> englishShortcutGroups
}

@Composable
internal fun ShortcutHelpDialog(
    language: DeltosUiLanguage,
    onDismiss: () -> Unit,
) {
    val strings = rememberShortcutHelpStrings(language)
    val allGroups = remember(language) { shortcutHelpGroups(language) }
    var query by remember { mutableStateOf("") }
    val filteredGroups = remember(allGroups, query) { filterShortcutHelpGroups(allGroups, query) }
    val searchFocusRequester = remember { FocusRequester() }
    val searchInteraction = remember { MutableInteractionSource() }
    val searchFocused by searchInteraction.collectIsFocusedAsState()
    val colors = MaterialTheme.colorScheme

    DeltosEPaperDialog(
        onDismissRequest = onDismiss,
        testTag = "dialog.shortcut-help",
        title = strings.title,
        maxWidth = 740.dp,
        pinnedHeader = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val shape = RoundedCornerShape(12.dp)
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 42.dp),
                    shape = shape,
                    color = colors.surfaceContainerLowest,
                    contentColor = colors.onSurface,
                    tonalElevation = 0.dp,
                    shadowElevation = 0.dp,
                    border = BorderStroke(
                        width = if (searchFocused) 2.dp else 1.dp,
                        color = if (searchFocused) colors.onSurface else colors.onSurface.copy(alpha = 0.30f),
                    ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(start = 12.dp, end = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Search,
                            contentDescription = null,
                            tint = colors.onSurfaceVariant,
                            modifier = Modifier.size(18.dp),
                        )
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .padding(vertical = 9.dp),
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            if (query.isEmpty()) {
                                Text(
                                    text = strings.searchPlaceholder,
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = colors.onSurfaceVariant,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            LaunchedEffect(Unit) {
                                searchFocusRequester.requestFocus()
                            }
                            BasicTextField(
                                value = query,
                                onValueChange = { query = it },
                                singleLine = true,
                                interactionSource = searchInteraction,
                                textStyle = MaterialTheme.typography.bodyMedium.copy(color = colors.onSurface),
                                cursorBrush = SolidColor(colors.onSurface),
                                keyboardOptions = KeyboardOptions(
                                    imeAction = ImeAction.Search,
                                    autoCorrectEnabled = false,
                                ),
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .focusRequester(searchFocusRequester)
                                    .testTag("field.shortcut-help.search")
                                    .semantics { contentDescription = strings.searchLabel },
                            )
                        }
                        if (query.isNotEmpty()) {
                            val clearInteraction = remember { MutableInteractionSource() }
                            val clearFocused by clearInteraction.collectIsFocusedAsState()
                            val clearShape = RoundedCornerShape(8.dp)
                            Box(
                                modifier = Modifier
                                    .defaultMinSize(minWidth = 34.dp, minHeight = 34.dp)
                                    .clip(clearShape)
                                    .deltosFocusBorder(clearFocused, colors.onSurface, clearShape, 2.dp)
                                    .clickable(
                                        role = Role.Button,
                                        interactionSource = clearInteraction,
                                        indication = null,
                                        onClick = {
                                            query = ""
                                            runCatching { searchFocusRequester.requestFocus() }
                                        },
                                    )
                                    .testTag("button.shortcut-help.clear")
                                    .semantics { contentDescription = strings.clearSearch },
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.Close,
                                    contentDescription = null,
                                    tint = colors.onSurface,
                                    modifier = Modifier.size(18.dp),
                                )
                            }
                        }
                    }
                }
                Text(
                    text = strings.modifierNote,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                )
            }
        },
        footerLeading = {
            DeltosKeycapHint(keys = strings.escapeKey, label = strings.close)
        },
        confirmLabel = strings.close,
        confirmTestTag = "button.shortcut-help.close",
        onConfirm = onDismiss,
        onToggleShortcutHelp = onDismiss,
    ) {
        if (filteredGroups.isEmpty()) {
            DeltosDialogCard(contentPadding = PaddingValues(18.dp)) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = strings.emptyTitle,
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium),
                        color = colors.onSurface,
                        modifier = Modifier.testTag("label.shortcut-help.empty"),
                    )
                    DeltosOutlinedActionButton(
                        onClick = {
                            query = ""
                            runCatching { searchFocusRequester.requestFocus() }
                        },
                        enabled = true,
                        modifier = Modifier.testTag("button.shortcut-help.reset-filter"),
                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp),
                    ) {
                        Text(
                            text = strings.resetFilter,
                            style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium),
                        )
                    }
                }
            }
        } else {
            BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
                val twoColumns = maxWidth >= 560.dp && filteredGroups.size > 1
                if (twoColumns) {
                    val left = filteredGroups.filterIndexed { index, _ -> index % 2 == 0 }
                    val right = filteredGroups.filterIndexed { index, _ -> index % 2 == 1 }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            left.forEach { group -> ShortcutHelpGroupSection(group) }
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            right.forEach { group -> ShortcutHelpGroupSection(group) }
                        }
                    }
                } else {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        filteredGroups.forEach { group -> ShortcutHelpGroupSection(group) }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ShortcutHelpGroupSection(group: ShortcutHelpGroup) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .testTag("section.shortcut-help.${group.id}"),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        DeltosDialogSectionHeader(title = group.title)
        DeltosDialogCard(contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp)) {
            group.items.forEachIndexed { index, item ->
                if (index > 0) {
                    Spacer(Modifier.height(6.dp))
                    HorizontalDivider(thickness = 1.dp, color = colors.onSurface.copy(alpha = 0.10f))
                    Spacer(Modifier.height(6.dp))
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = item.label,
                        style = MaterialTheme.typography.bodySmall.copy(fontWeight = FontWeight.Medium),
                        color = colors.onSurface,
                        modifier = Modifier.weight(1f),
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.End),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        item.keys.forEach { keycap ->
                            DeltosKeycap(keys = keycap)
                        }
                    }
                }
            }
        }
    }
}

private val englishShortcutGroups = listOf(
    ShortcutHelpGroup(
        id = "navigation",
        title = "Search & app",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl/⌘ K"), "Global search", "search graph jump pages ctrl meta cmd"),
            ShortcutHelpItem(listOf("Ctrl/⌘ F"), "Find in document", "search find in page ctrl meta cmd"),
            ShortcutHelpItem(listOf("Enter", "Shift Enter"), "Next / previous match in find", "search next previous f3"),
            ShortcutHelpItem(listOf("Ctrl/⌘ ,"), "Open settings", "preferences appearance text scale ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ /", "Ctrl/⌘ ?"), "Keyboard shortcuts", "help cheatsheet ctrl meta"),
            ShortcutHelpItem(listOf("Esc"), "Close find, menu, or dialog", "escape dismiss cancel"),
        ),
    ),
    ShortcutHelpGroup(
        id = "display",
        title = "UI zoom (all elements, 80–160%)",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl/⌘ +"), "Zoom UI larger (separate from note text)", "zoom in increase scale ui density 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ −"), "Zoom UI smaller (separate from note text)", "zoom out decrease scale ui density minus 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ 0"), "Reset UI scale to 100%", "zoom default reset ui density ctrl meta"),
        ),
    ),
    ShortcutHelpGroup(
        id = "outliner",
        title = "Blocks & outliner",
        items = listOf(
            ShortcutHelpItem(listOf("Esc"), "Select block (or clear selection)", "block mode escape unselect"),
            ShortcutHelpItem(listOf("Shift ↑↓"), "Select blocks (from line edge or block mode)", "extend selection multi block"),
            ShortcutHelpItem(listOf("←", "→", "Enter"), "Re-enter block editing", "edit enter focus block start end"),
            ShortcutHelpItem(listOf("Alt Shift ↑↓", "⌘ Shift ↑↓"), "Move block up / down", "reorder move meta alt"),
            ShortcutHelpItem(listOf("Ctrl ↑↓"), "Collapse / expand block", "fold unfold toggle children"),
            ShortcutHelpItem(listOf("Tab", "Shift Tab"), "Indent / outdent block", "nest unnest autocomplete"),
            ShortcutHelpItem(listOf("Ctrl/⌘ Enter"), "Toggle task status", "todo done task ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ A"), "Select block text, then all blocks", "select all"),
            ShortcutHelpItem(listOf("Del", "Backspace"), "Delete selected blocks / merge at start", "remove join"),
        ),
    ),
    ShortcutHelpGroup(
        id = "text",
        title = "Document & text navigation",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl Home/End", "⌘ ↑↓"), "Start / end of document", "top bottom first last pos1 ende"),
            ShortcutHelpItem(listOf("⌘ ←→"), "Start / end of line", "line beginning end home meta"),
            ShortcutHelpItem(listOf("Option/Ctrl ←→"), "Previous / next word", "word jump alt ctrl"),
            ShortcutHelpItem(listOf("Enter", "Shift Enter"), "New block / new line inside block", "return split newline"),
            ShortcutHelpItem(listOf("Ctrl/⌘ Z", "Shift Z"), "Undo / redo", "history ctrl y"),
            ShortcutHelpItem(listOf("Ctrl/⌘ C", "X", "V"), "Copy / cut / paste", "clipboard shift ins"),
            ShortcutHelpItem(listOf("Tab", "↑↓←→"), "Navigate dialogs & menus (Enter/Space activates)", "focus keyboard"),
        ),
    ),
)

private val germanShortcutGroups = listOf(
    ShortcutHelpGroup(
        id = "navigation",
        title = "Suche & App",
        items = listOf(
            ShortcutHelpItem(listOf("Strg/⌘ K"), "Globale Suche", "search suche graph seiten ctrl meta cmd"),
            ShortcutHelpItem(listOf("Strg/⌘ F"), "Im Dokument suchen", "suche find search ctrl meta cmd"),
            ShortcutHelpItem(listOf("Eingabe", "Umschalt Eingabe"), "Nächster / vorheriger Treffer", "enter shift f3 suche"),
            ShortcutHelpItem(listOf("Strg/⌘ ,"), "Einstellungen öffnen", "settings darstellung schrift ctrl meta"),
            ShortcutHelpItem(listOf("Strg/⌘ /", "Strg/⌘ ?"), "Tastenkürzel-Hilfe", "hilfe shortcuts ctrl meta"),
            ShortcutHelpItem(listOf("Esc"), "Suche, Menü oder Dialog schließen", "escape abbrechen"),
        ),
    ),
    ShortcutHelpGroup(
        id = "display",
        title = "UI-Zoom (alle Elemente, 80–160 %)",
        items = listOf(
            ShortcutHelpItem(listOf("Strg/⌘ +"), "Oberfläche vergrößern (getrennt vom Notiztext)", "zoom größer ui skalierung 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Strg/⌘ −"), "Oberfläche verkleinern (getrennt vom Notiztext)", "zoom kleiner minus ui skalierung 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Strg/⌘ 0"), "Oberfläche zurücksetzen (100 %)", "zoom standard reset ui ctrl meta"),
        ),
    ),
    ShortcutHelpGroup(
        id = "outliner",
        title = "Blöcke & Outliner",
        items = listOf(
            ShortcutHelpItem(listOf("Esc"), "Block auswählen (oder Auswahl aufheben)", "escape blockauswahl unselect"),
            ShortcutHelpItem(listOf("Umschalt ↑↓"), "Blockauswahl (ab Zeilenrand oder im Blockmodus)", "shift block markieren"),
            ShortcutHelpItem(listOf("←", "→", "Eingabe"), "Wiedereinstieg in den Block", "enter bearbeiten anfang ende"),
            ShortcutHelpItem(listOf("Alt Umschalt ↑↓", "⌘ Umschalt ↑↓"), "Block nach oben / unten verschieben", "move sortieren meta alt"),
            ShortcutHelpItem(listOf("Strg ↑↓"), "Block ein- / ausklappen", "collapse expand falten"),
            ShortcutHelpItem(listOf("Tab", "Umschalt Tab"), "Block ein- / ausrücken", "indent outdent vorschlag"),
            ShortcutHelpItem(listOf("Strg/⌘ Eingabe"), "Aufgabenstatus umschalten", "task todo erledigt ctrl meta"),
            ShortcutHelpItem(listOf("Strg/⌘ A"), "Im Block, dann alle Blöcke auswählen", "alles markieren select all"),
            ShortcutHelpItem(listOf("Entf", "Rücktaste"), "Ausgewählte Blöcke löschen / am Anfang verbinden", "delete backspace"),
        ),
    ),
    ShortcutHelpGroup(
        id = "text",
        title = "Dokument- & Textnavigation",
        items = listOf(
            ShortcutHelpItem(listOf("Strg Pos1/Ende", "⌘ ↑↓"), "Dokumentanfang / -ende", "home end first last oben unten"),
            ShortcutHelpItem(listOf("⌘ ←→"), "Zeilenanfang / -ende", "line start end meta"),
            ShortcutHelpItem(listOf("Option/Strg ←→"), "Wort zurück / vor", "word springen alt ctrl"),
            ShortcutHelpItem(listOf("Eingabe", "Umschalt Eingabe"), "Neuer Block / Zeilenumbruch im Block", "enter shift neue zeile"),
            ShortcutHelpItem(listOf("Strg/⌘ Z", "Umschalt Z"), "Rückgängig / Wiederholen", "undo redo strg y"),
            ShortcutHelpItem(listOf("Strg/⌘ C", "X", "V"), "Kopieren / Ausschneiden / Einfügen", "copy cut paste zwischenablage"),
            ShortcutHelpItem(listOf("Tab", "↑↓←→"), "Dialoge & Menüs steuern (Eingabe/Leertaste)", "fokus tastatur navigation"),
        ),
    ),
)

private val zhCnShortcutGroups = listOf(
    ShortcutHelpGroup(
        id = "navigation",
        title = "搜索与应用",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl/⌘ K"), "全局搜索", "global search 搜索 页面 ctrl meta cmd"),
            ShortcutHelpItem(listOf("Ctrl/⌘ F"), "在文档中查找", "find search 查找 ctrl meta cmd"),
            ShortcutHelpItem(listOf("Enter", "Shift Enter"), "查找下一个 / 上一个匹配项", "next previous f3"),
            ShortcutHelpItem(listOf("Ctrl/⌘ ,"), "打开设置", "settings preferences ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ /", "Ctrl/⌘ ?"), "快捷键帮助", "help shortcuts ctrl meta"),
            ShortcutHelpItem(listOf("Esc"), "关闭查找、菜单或对话框", "escape dismiss"),
        ),
    ),
    ShortcutHelpGroup(
        id = "display",
        title = "界面缩放（全部元素，80–160%）",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl/⌘ +"), "放大界面（与笔记文字独立）", "zoom larger ui scale 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ −"), "缩小界面（与笔记文字独立）", "zoom smaller ui scale 80 160 ctrl meta"),
            ShortcutHelpItem(listOf("Ctrl/⌘ 0"), "重置界面缩放为 100%", "zoom reset default ui ctrl meta"),
        ),
    ),
    ShortcutHelpGroup(
        id = "outliner",
        title = "块与大纲",
        items = listOf(
            ShortcutHelpItem(listOf("Esc"), "选中当前块（或取消选择）", "select block escape"),
            ShortcutHelpItem(listOf("Shift ↑↓"), "选择多个块（行首/行尾或块模式）", "extend block selection"),
            ShortcutHelpItem(listOf("←", "→", "Enter"), "重新进入块编辑", "re-enter edit block"),
            ShortcutHelpItem(listOf("Alt Shift ↑↓", "⌘ Shift ↑↓"), "上移 / 下移块", "move block reorder"),
            ShortcutHelpItem(listOf("Ctrl ↑↓"), "折叠 / 展开块", "collapse expand"),
            ShortcutHelpItem(listOf("Tab", "Shift Tab"), "缩进 / 取消缩进块", "indent outdent autocomplete"),
            ShortcutHelpItem(listOf("Ctrl/⌘ Enter"), "切换任务状态", "task todo done"),
            ShortcutHelpItem(listOf("Ctrl/⌘ A"), "全选块文本，再次按全选所有块", "select all"),
            ShortcutHelpItem(listOf("Del", "Backspace"), "删除所选块 / 行首合并到上一块", "delete merge"),
        ),
    ),
    ShortcutHelpGroup(
        id = "text",
        title = "文档与文本导航",
        items = listOf(
            ShortcutHelpItem(listOf("Ctrl Home/End", "⌘ ↑↓"), "跳转到文档开头 / 结尾", "document start end first last"),
            ShortcutHelpItem(listOf("⌘ ←→"), "跳转到行首 / 行尾", "line start end"),
            ShortcutHelpItem(listOf("Option/Ctrl ←→"), "按词左移 / 右移", "word jump"),
            ShortcutHelpItem(listOf("Enter", "Shift Enter"), "新建块 / 块内换行", "return newline"),
            ShortcutHelpItem(listOf("Ctrl/⌘ Z", "Shift Z"), "撤销 / 重做", "undo redo ctrl y"),
            ShortcutHelpItem(listOf("Ctrl/⌘ C", "X", "V"), "复制 / 剪切 / 粘贴", "copy cut paste"),
            ShortcutHelpItem(listOf("Tab", "↑↓←→"), "对话框与菜单导航（Enter/Space 激活）", "focus dialog menu"),
        ),
    ),
)
