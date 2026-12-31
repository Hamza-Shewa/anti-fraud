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
import android.view.SurfaceHolder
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

/** Where a cover goes in the Flutter view, in pixels of the screen. */
internal data class CoverPlace(val left: Int, val top: Int, val width: Int, val height: Int) {
    companion object {
        fun from(map: Map<String, Any?>): CoverPlace? {
            fun int(key: String) = (map[key] as? Number)?.toInt()
            val place = CoverPlace(
                int("left") ?: return null, int("top") ?: return null,
                int("viewWidth") ?: return null, int("viewHeight") ?: return null
            )
            return place.takeIf { it.width > 0 && it.height > 0 }
        }
    }
}

/** The cover, painted ahead by Flutter as premultiplied RGBA pixels. */
internal class CoverPicture(pixels: ByteArray, val width: Int, val height: Int) {
    private var pixels: ByteArray? = pixels

    val bitmap: Bitmap by lazy {
        Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
            it.copyPixelsFromBuffer(ByteBuffer.wrap(this.pixels!!))
            this.pixels = null
        }
    }

    companion object {
        /** One black pixel, for as long as Flutter has not painted the cover. */
        fun plain() = CoverPicture(byteArrayOf(0, 0, 0, -1), 1, 1)

        fun from(map: Map<String, Any?>): CoverPicture? {
            val pixels = map["pixels"] as? ByteArray ?: return null
            val width = (map["width"] as? Number)?.toInt() ?: return null
            val height = (map["height"] as? Number)?.toInt() ?: return null
            if (width <= 0 || height <= 0 || pixels.size != width * height * 4) return null
            return CoverPicture(pixels, width, height)
        }
    }
}

/** One cover on the screen: empty until [draw] is called with true. */
internal interface CoverSurface {
    /** Without a [place] it covers everything. */
    fun update(picture: CoverPicture, place: CoverPlace?)
    fun draw(visible: Boolean)
    fun remove()
}

/**
 * Puts the covers on the screen at once. Flutter needs a few frames to draw one, and by then the
 * system has often taken its picture for the recent apps list: it moves on as soon as the activity
 * has handled its pause. So every cover has a surface of its own above Flutter's, empty until it is
 * needed, and is posted to it before the pause returns.
 *
 * Each `PrivacyCover` in the app has its own id, so that one that goes away takes only its own cover
 * with it.
 */
internal class InstantCover(
    /** Null while the activity has no Flutter view yet. */
    private val open: (Activity, () -> Boolean) -> CoverSurface?,
    /** Runs something once the activity has its views. */
    private val whenReady: (Activity, () -> Unit) -> Unit
) {
    private class Entry {
        // The user can leave before the first picture is there, and then everything is hidden.
        var picture = CoverPicture.plain()
        var place: CoverPlace? = null
        var surface: CoverSurface? = null
    }

    private val entries = linkedMapOf<Int, Entry>()
    private var activity: Activity? = null

    var shown = false
        private set

    /** Whether any part of the app asked for a cover, even if its picture is not there yet. */
    val wanted get() = entries.isNotEmpty()

    fun attach(next: Activity) {
        detach()
        activity = next
        entries.values.forEach(::refresh)
        // With an engine that outlives its activities the plugin is attached before the activity
        // has set its content.
        if (entries.values.any { it.surface == null }) {
            whenReady(next) { entries.values.forEach(::refresh) }
        }
    }

    fun detach() {
        entries.values.forEach {
            it.surface?.remove()
            it.surface = null
        }
        activity = null
        shown = false
    }

    /** Registers the cover [id], or changes what is given of it. */
    fun set(id: Int, picture: CoverPicture? = null, place: CoverPlace? = null) {
        val entry = entries.getOrPut(id, ::Entry)
        picture?.let { entry.picture = it }
        place?.let { entry.place = it }
        refresh(entry)
    }

    fun remove(id: Int) {
        entries.remove(id)?.surface?.remove()
    }

    fun clear() {
        entries.values.forEach { it.surface?.remove() }
        entries.clear()
    }

    fun show() {
        shown = true
        entries.values.forEach { it.surface?.draw(true) }
    }

    fun hide() {
        // Every millisecond counts on the way out, where a panel is often reported first.
        if (!shown) return
        shown = false
        entries.values.forEach { it.surface?.draw(false) }
    }

    private fun refresh(entry: Entry) {
        val current = activity ?: return
        val surface = entry.surface ?: open(current) { shown }?.also { entry.surface = it } ?: return
        surface.update(entry.picture, entry.place)
    }
}

/** A see-through [SurfaceView] above the Flutter view. */
internal class CoverSurfaceView private constructor(
    private val content: ViewGroup,
    private val flutter: View,
    private val shown: () -> Boolean,
    private val onTouched: () -> Unit
) : CoverSurface, SurfaceHolder.Callback {
    private var view: SurfaceView? = null
    private var picture: CoverPicture? = null
    private var place: CoverPlace? = null

    override fun update(picture: CoverPicture, place: CoverPlace?) {
        val old = this.picture
        this.picture = picture
        val layout = if (place == this.place) null else layout(place)
        this.place = place
        val current = view
        if (current == null) {
            view = create(picture, layout ?: layout(place))
            return
        }
        if (layout != null) current.layoutParams = layout
        if (picture === old) return
        // The system scales it, so the bitmap is copied as it is.
        if (picture.width != old?.width || picture.height != old.height) {
            current.holder.setFixedSize(picture.width, picture.height)
        }
        if (shown()) draw(true)
    }

    override fun draw(visible: Boolean) {
        val cover = picture?.bitmap ?: return
        val holder = view?.holder ?: return
        if (!holder.surface.isValid) return
        val canvas = holder.lockCanvas() ?: return
        if (visible) {
            // The last row and column of the picture are only partly covered when the size is not a
            // whole number of pixels.
            canvas.drawColor(Color.BLACK)
            canvas.drawBitmap(cover, 0f, 0f, null)
        } else {
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        }
        holder.unlockCanvasAndPost(canvas)
    }

    override fun remove() {
        val current = view ?: return
        view = null
        current.holder.removeCallback(this)
        content.removeView(current)
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        // New or resized, and so empty.
        if (shown()) draw(true) else repeat(BUFFERS) { draw(false) }
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) = Unit

    private fun create(picture: CoverPicture, layout: FrameLayout.LayoutParams): SurfaceView {
        // Copied now, because there is no time for it when the app is leaving.
        picture.bitmap
        return SurfaceView(content.context).also {
            it.setZOrderOnTop(true)
            it.holder.setFormat(PixelFormat.TRANSLUCENT)
            it.holder.setFixedSize(picture.width, picture.height)
            it.holder.addCallback(this)
            it.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            // It lies above the app, so it is asked first. False hands the touch on to the app.
            @Suppress("ClickableViewAccessibility")
            it.setOnTouchListener { _, event ->
                if (event.actionMasked == MotionEvent.ACTION_DOWN) onTouched()
                false
            }
            content.addView(it, layout)
        }
    }

    private fun layout(place: CoverPlace?): FrameLayout.LayoutParams {
        if (place == null) {
            return FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        }
        val origin = IntArray(2).also { flutter.getLocationInWindow(it) }
        val base = IntArray(2).also { content.getLocationInWindow(it) }
        return FrameLayout.LayoutParams(place.width, place.height, Gravity.TOP or Gravity.LEFT).apply {
            leftMargin = origin[0] - base[0] + place.left
            topMargin = origin[1] - base[1] + place.top
        }
    }

    companion object {
        /**
         * The system makes a buffer when it is first drawn into, and on a busy device that took
         * longer than the picture for the recent apps list. So they are made ahead: one is on the
         * screen, one may still be on its way back from it, and one is free for the cover.
         */
        private const val BUFFERS = 3

        fun open(activity: Activity, shown: () -> Boolean, onTouched: () -> Unit): CoverSurface? {
            val content = activity.findViewById<ViewGroup>(android.R.id.content) ?: return null
            val flutter = flutterView(content) ?: return null
            return CoverSurfaceView(content, flutter, shown, onTouched)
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
    private var keys = 0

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

    internal fun onSystemKey(name: String?) {
        val current = watched ?: return
        if (name != "recentapps" && name != "homekey") return
        if (!resumed) return
        report(CoverReason.RECENTS)
        // Only asked now: before Android 11 the system answers this, and while it opens the list that
        // took longer than its picture of the app.
        if (current.isInPictureInPictureMode) {
            report(null)
            return
        }
        val key = ++keys
        // Nothing follows when the key had no effect, so make sure that the app is not left covered.
        later(if (sdk == Build.VERSION_CODES.Q) SETTLE_HELD_MS else SETTLE_MS) {
            if (key == keys && watched === current && resumed && current.hasWindowFocus()) report(null)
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
        val before = reason
        // The pause can come before the broadcast, and the questions below take as long as the one
        // there.
        if (sdk < Build.VERSION_CODES.R) report(CoverReason.RECENTS)
        when {
            // Still in view and in use, as a small window.
            paused.isInPictureInPictureMode -> report(null)
            // Before Android 12 the half of a split screen that is not touched can be paused, while
            // the user still reads it. It is covered when it stops.
            paused.isInMultiWindowMode && sdk < Build.VERSION_CODES.S -> report(before)
            else -> {
                report(CoverReason.RECENTS)
                // Since Android 12 an activity can enter picture-in-picture by itself, and is told so
                // after its pause.
                if (sdk >= Build.VERSION_CODES.S) later(PICTURE_IN_PICTURE_MS) {
                    if (watched === paused && paused.isInPictureInPictureMode) report(null)
                }
            }
        }
    }

    override fun onActivityStarted(started: Activity) {
        // Back in a split screen, where it is not always resumed.
        if (started === watched && started.isInMultiWindowMode) report(null)
    }

    override fun onActivityStopped(stopped: Activity) {
        if (stopped !== watched) return
        resumed = false
        report(CoverReason.RECENTS)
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
    override fun onActivitySaveInstanceState(saved: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(destroyed: Activity) = Unit

    private companion object {
        const val SETTLE_MS = 1_000L

        // On Android 10 the app keeps the focus while the finger drags it to the list, so a swipe
        // that is still going on looks like one without effect.
        const val SETTLE_HELD_MS = 5_000L

        const val PICTURE_IN_PICTURE_MS = 300L
    }
}
