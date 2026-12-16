package com.logseq.logseq

import com.logseq.logseq.ui.DeltosUiLanguage
import com.logseq.logseq.ui.localizeGraphFilesStatus
import com.logseq.logseq.ui.resolveDeltosUiLanguage
import org.junit.Assert.*
import org.junit.Test

class DeltosDialogStringsTest {
    @Test fun explicitAppLanguageOverridesSystemAndTraditionalChineseDoesNotBecomeSimplified() {
        assertEquals(DeltosUiLanguage.De, resolveDeltosUiLanguage("de-AT", "en-US"))
        assertEquals(DeltosUiLanguage.ZhCn, resolveDeltosUiLanguage("zh_Hans_CN", "de-DE"))
        assertEquals(DeltosUiLanguage.De, resolveDeltosUiLanguage("system", "de-DE"))
        assertEquals(DeltosUiLanguage.En, resolveDeltosUiLanguage("fr", "de-DE"))
        for (locale in listOf("zh-TW", "zh-Hant", "zh-HK", "zh-MO")) {
            assertEquals(DeltosUiLanguage.En, resolveDeltosUiLanguage(locale, "zh-CN"))
        }
    }

    @Test fun localizedStatusesKeepDiagnosticDetailsAndNamesIntact() {
        val detail = "permission denied: /数据/α.md\nline 2 (device error)"
        val message = "Backup failed: $detail"
        for (language in listOf(DeltosUiLanguage.De, DeltosUiLanguage.ZhCn)) {
            val translated = localizeGraphFilesStatus(message, language)
            assertNotEquals(message, translated)
            assertTrue(translated.endsWith(detail))
            assertTrue(localizeGraphFilesStatus("Restored as Notiz 中文 (restored).", language).contains("Notiz 中文 (restored)"))
            assertTrue(localizeGraphFilesStatus("Local history saved (a1b2c3d4).", language).contains("a1b2c3d4"))
            assertEquals("Unknown error: $detail", localizeGraphFilesStatus("Unknown error: $detail", language))
        }
        assertEquals(message, localizeGraphFilesStatus(message, DeltosUiLanguage.En))
    }
}
