package com.logseq.logseq

import android.app.Application

class LogseqApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        if (getProcessName() != packageName) return
        AndroidRuntimeLogs.initialize(filesDir)
        val appearance = getSharedPreferences(AndroidPlatformServices.preferencesName, MODE_PRIVATE)
            .getString("logseq.appearance", "system").orEmpty()
        applyAndroidApplicationAppearance(this, appearance)
        if (com.logseq.logseq.runtime.CLOUD_AUTH_ENABLED) {
            com.logseq.logseq.runtime.AndroidBackgroundSync.schedule(this)
        }
    }
}
