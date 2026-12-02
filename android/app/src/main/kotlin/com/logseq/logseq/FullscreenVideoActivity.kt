package com.logseq.logseq

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.MediaController
import android.widget.Toast
import android.widget.VideoView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.updateLayoutParams
import kotlin.math.roundToInt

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
            id = R.id.fullscreen_video_surface
            nextFocusUpId = R.id.fullscreen_video_back
            // Move focus before VideoView can open its media controls for this key.
            setOnKeyListener { source, key, event ->
                key == KeyEvent.KEYCODE_DPAD_UP && event.action == KeyEvent.ACTION_DOWN &&
                    source.focusSearch(View.FOCUS_UP)?.requestFocus() == true
            }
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
        addBackButton(container)
        setContentView(container)
        video = view
    }

    private fun addBackButton(container: FrameLayout) {
        val density = resources.displayMetrics.density
        val size = (48 * density).roundToInt()
        val margin = (12 * density).roundToInt()
        val buttonBackground = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.argb(180, 0, 0, 0))
        }
        val button = ImageButton(this).apply {
            id = R.id.fullscreen_video_back
            nextFocusDownId = R.id.fullscreen_video_surface
            contentDescription = getString(R.string.video_playback_back)
            setImageResource(R.drawable.ic_fullscreen_video_back)
            scaleType = ImageView.ScaleType.CENTER
            background = RippleDrawable(
                ColorStateList.valueOf(Color.argb(60, 255, 255, 255)), buttonBackground, null,
            )
            setOnClickListener { finish() }
        }
        container.addView(button, FrameLayout.LayoutParams(size, size, Gravity.TOP or Gravity.START))
        ViewCompat.setOnApplyWindowInsetsListener(container) { view, insets ->
            val safeArea = insets.getInsetsIgnoringVisibility(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            val startInset = if (view.layoutDirection == View.LAYOUT_DIRECTION_RTL) safeArea.right else safeArea.left
            val params = button.layoutParams as FrameLayout.LayoutParams
            val start = startInset + margin
            val top = safeArea.top + margin
            if (params.marginStart != start || params.topMargin != top) {
                button.updateLayoutParams<FrameLayout.LayoutParams> {
                    marginStart = start
                    topMargin = top
                }
            }
            insets
        }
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
