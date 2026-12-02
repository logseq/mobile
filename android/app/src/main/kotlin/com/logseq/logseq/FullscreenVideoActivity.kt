package com.logseq.logseq

import android.app.Activity
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import android.widget.MediaController
import android.widget.Toast
import android.widget.VideoView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat

internal class FullscreenVideoActivity : Activity() {
    private var video: VideoView? = null
    private lateinit var uri: Uri
    private var prepared = false
    private var position = 0
    private var playWhenReady = true

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val source = intent.data
        if (source == null) {
            finish()
            return
        }
        uri = source
        position = savedInstanceState?.getInt("position") ?: 0
        playWhenReady = savedInstanceState?.getBoolean("playing") ?: true
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowCompat.getInsetsController(window, window.decorView).apply {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.systemBars())
        }
        val container = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        val view = VideoView(this).apply {
            setMediaController(MediaController(this@FullscreenVideoActivity))
            setOnPreparedListener {
                prepared = true
                if (position > 0) seekTo(position)
                if (playWhenReady) start()
            }
            setOnErrorListener { _, _, _ ->
                Toast.makeText(this@FullscreenVideoActivity, R.string.video_playback_failed, Toast.LENGTH_SHORT).show()
                finish()
                true
            }
        }
        container.addView(view, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT, Gravity.CENTER))
        setContentView(container)
        video = view
    }

    override fun onStart() {
        super.onStart()
        video?.setVideoURI(uri)
    }

    override fun onResume() {
        super.onResume()
        if (prepared && playWhenReady) video?.start()
    }

    override fun onPause() {
        super.onPause()
        video?.takeIf { prepared }?.let {
            position = it.currentPosition
            playWhenReady = it.isPlaying
            it.pause()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putInt("position", position)
        outState.putBoolean("playing", playWhenReady)
    }

    override fun onStop() {
        prepared = false
        video?.stopPlayback()
        super.onStop()
    }
}
