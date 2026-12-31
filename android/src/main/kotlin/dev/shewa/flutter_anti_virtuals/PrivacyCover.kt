package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.PorterDuff
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.MotionEvent
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterView
import java.nio.ByteBuffer

/** Why the app should hide its content. */
internal enum class CoverReason(val wire: String) {
    /** The user is leaving: the recent apps list, the home screen or another app. */
    RECENTS("recents"),

    /** The app is in front, but a system panel such as the notification shade has the focus. */
    PANEL("panel")
}

/**
 * The cover, painted ahead by Flutter: premultiplied RGBA pixels, and where they go in the Flutter
 * view (in pixels of the screen).
 */
internal class CoverPicture(
    val pixels: ByteArray,
    val width: Int,
    val height: Int,
    val left: Int,
    val top: Int,
    val viewWidth: Int,
    val viewHeight: Int
) {
    companion object {
        fun from(map: Map<String, Any?>?): CoverPicture? {
            val pixels = map?.get("pixels") as? ByteArray ?: return null
            fun int(key: String) = (map[key] as? Number)?.toInt() ?: 0
            val picture = CoverPicture(
                pixels, int("width"), int("height"),
                int("left"), int("top"), int("viewWidth"), int("viewHeight")
            )
            val complete = picture.width > 0 && picture.height > 0 && picture.viewWidth > 0 &&
                picture.viewHeight > 0 && pixels.size == picture.width * picture.height * 4
            return picture.takeIf { complete }
        }
    }
}

/**
 * Puts the cover on the screen at once. Flutter needs a few frames to draw one, and by then the
 * system has often taken its picture for the recent apps list: it moves on as soon as the activity
 * has handled its pause. So the cover has a surface of its own above Flutter's, empty until it is
 * needed, and is posted to it before the pause returns.
 */
internal class InstantCover(private val onTouched: () -> Unit) {
    private var activity: Activity? = null
    private var picture: CoverPicture? = null
    private var bitmap: Bitmap? = null
    private var view: SurfaceView? = null
    private var shown = false

    fun attach(next: Activity) {
        removeView()
        activity = next
        addView()
    }

    fun detach() {
        removeView()
        activity = null
    }

    fun set(next: CoverPicture?) {
        removeView()
        picture = next
        bitmap = next?.let {
            Bitmap.createBitmap(it.width, it.height, Bitmap.Config.ARGB_8888).apply {
                copyPixelsFromBuffer(ByteBuffer.wrap(it.pixels))
            }
        }
        addView()
    }

    fun show() {
        val cover = bitmap ?: return
        draw {
            // The last row and column of the picture are only partly covered when the size is not a
            // whole number of pixels.
            it.drawColor(Color.BLACK)
            it.drawBitmap(cover, 0f, 0f, null)
        }
        shown = true
    }

    fun hide() {
        // Every millisecond counts on the way out, where a panel is often reported first.
        if (!shown) return
        shown = false
        draw { it.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR) }
    }

    private fun draw(paint: (Canvas) -> Unit) {
        val holder = view?.holder ?: return
        if (!holder.surface.isValid) return
        val canvas = holder.lockCanvas() ?: return
        paint(canvas)
        holder.unlockCanvasAndPost(canvas)
    }

    private fun addView() {
        val cover = picture ?: return
        val content = activity?.findViewById<ViewGroup>(android.R.id.content) ?: return
        val flutter = flutterView(content) ?: return
        val origin = IntArray(2).also { flutter.getLocationInWindow(it) }
        val base = IntArray(2).also { content.getLocationInWindow(it) }
        val place = FrameLayout.LayoutParams(cover.viewWidth, cover.viewHeight, Gravity.TOP or Gravity.LEFT)
        place.leftMargin = origin[0] - base[0] + cover.left
        place.topMargin = origin[1] - base[1] + cover.top
        view = SurfaceView(content.context).also {
            it.setZOrderOnTop(true)
            it.holder.setFormat(PixelFormat.TRANSLUCENT)
            // The system scales it, so the bitmap is copied as it is.
            it.holder.setFixedSize(cover.width, cover.height)
            it.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            // It lies above the app, so it is asked first. False hands the touch on to the app.
            @Suppress("ClickableViewAccessibility")
            it.setOnTouchListener { _, event ->
                if (event.actionMasked == MotionEvent.ACTION_DOWN) onTouched()
                false
            }
            content.addView(it, place)
        }
    }

    private fun removeView() {
        val current = view ?: return
        view = null
        shown = false
        (current.parent as? ViewGroup)?.removeView(current)
    }

    private fun flutterView(parent: ViewGroup): View? {
        for (i in 0 until parent.childCount) {
            val child = parent.getChildAt(i)
            if (child is FlutterView) return child
            (child as? ViewGroup)?.let { flutterView(it) }?.let { return it }
        }
        return null
    }
}

/**
 * Tells when the app is about to be shown in the recent apps list, or lies under a system panel.
 * Reports null when it is in use again.
 *
 * The system takes the picture for the list while the app leaves, so waiting for the activity to
 * stop is too late. The first sign is the broadcast it sends for the recents and home buttons and
 * gestures. Leaving any other way (a call, a notification) shows as a pause.
 */
internal class LeaveWatcher(
    private val later: (Long, () -> Unit) -> Unit,
    private val sdk: Int = Build.VERSION.SDK_INT
) : Application.ActivityLifecycleCallbacks, ViewTreeObserver.OnWindowFocusChangeListener {
    private var activity: Activity? = null
    private var listener: ((CoverReason?) -> Unit)? = null
    private var watched: Activity? = null
    private var observer: ViewTreeObserver? = null
    private var resumed = true
    private var reason: CoverReason? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = onSystemKey(intent.getStringExtra("reason"))
    }

    fun attach(next: Activity) {
        uninstall()
        activity = next
        install()
    }

    fun detach() {
        uninstall()
        activity = null
    }

    fun listen(onChange: (CoverReason?) -> Unit) {
        stop()
        listener = onChange
        install()
    }

    fun stop() {
        uninstall()
        listener = null
        reason = null
    }

    private fun install() {
        if (listener == null) return
        val current = activity ?: return
        watched = current
        resumed = true
        current.application?.registerActivityLifecycleCallbacks(this)
        observer = current.window?.decorView?.viewTreeObserver?.also { it.addOnWindowFocusChangeListener(this) }
        val filter = IntentFilter(Intent.ACTION_CLOSE_SYSTEM_DIALOGS)
        if (sdk >= Build.VERSION_CODES.TIRAMISU) {
            current.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            current.registerReceiver(receiver, filter)
        }
    }

    private fun uninstall() {
        val current = watched ?: return
        watched = null
        current.application?.unregisterActivityLifecycleCallbacks(this)
        // The tree hands its listeners to another observer when it is attached to a window.
        val alive = observer?.takeIf { it.isAlive } ?: current.window?.decorView?.viewTreeObserver
        alive?.removeOnWindowFocusChangeListener(this)
        observer = null
        try {
            current.unregisterReceiver(receiver)
        } catch (_: IllegalArgumentException) {
            // The system already dropped it together with the activity.
        }
    }

    internal fun onSystemKey(key: String?) {
        val current = watched ?: return
        if (key != "recentapps" && key != "homekey") return
        if (!resumed || current.isInPictureInPictureMode) return
        report(CoverReason.RECENTS)
        // Nothing follows when the key had no effect, so make sure that the app is not left covered.
        later(if (sdk == Build.VERSION_CODES.Q) SETTLE_HELD_MS else SETTLE_MS) {
            if (watched === current && resumed && current.hasWindowFocus()) report(null)
        }
    }

    /** A touch only arrives when the app is in front and in use. */
    internal fun onTouched() {
        if (watched != null) report(null)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        val current = watched ?: return
        if (hasFocus) {
            if (resumed) report(null)
        } else if (reason == null && resumed && !current.isInMultiWindowMode) {
            // In split screen the other app has the focus, and this one is still being read.
            report(CoverReason.PANEL)
        }
    }

    override fun onActivityPaused(paused: Activity) {
        if (paused !== watched) return
        resumed = false
        when {
            // Still in view and in use, as a small window.
            paused.isInPictureInPictureMode -> report(null)
            // Up to Android 9 the half of a split screen that is not touched is paused.
            paused.isInMultiWindowMode -> Unit
            else -> report(CoverReason.RECENTS)
        }
    }

    override fun onActivityResumed(next: Activity) {
        if (next !== watched) return
        resumed = true
        report(null)
    }

    private fun report(next: CoverReason?) {
        if (next == reason) return
        reason = next
        listener?.invoke(next)
    }

    override fun onActivityCreated(created: Activity, state: Bundle?) = Unit
    override fun onActivityStarted(started: Activity) = Unit
    override fun onActivityStopped(stopped: Activity) = Unit
    override fun onActivitySaveInstanceState(saved: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(destroyed: Activity) = Unit

    private companion object {
        const val SETTLE_MS = 1_000L

        // On Android 10 the app keeps the focus while the finger drags it to the list, so a swipe
        // that is still going on looks like one without effect.
        const val SETTLE_HELD_MS = 5_000L
    }
}
