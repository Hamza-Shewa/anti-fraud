package dev.shewa.flutter_anti_virtuals

import android.annotation.TargetApi
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.provider.Settings
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.Window
import android.view.accessibility.AccessibilityManager
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.io.ByteArrayOutputStream

/**
 * Android 7.0 to 8.0 mark touches under the windows of accessibility services (a screen reader's
 * focus ring, an assistive button) just like touches under another app's overlay. Later versions
 * leave those windows out. People who depend on such a service must not lose the app over it, so on
 * the old versions a mark means nothing while a service is on.
 */
internal object AssistiveWindows {
    fun lookLikeOverlays(sdk: Int): Boolean = sdk < Build.VERSION_CODES.O_MR1

    /**
     * Reads the state flag, not the list of services: a service that was just switched on joins the
     * list only after the state change has been announced.
     */
    fun present(context: Context): Boolean =
        (context.getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager)?.isEnabled == true
}

/** What a touch says about other apps' windows on top of ours. */
internal object OverlayRules {
    /**
     * True: another app's window covers ours. False: nothing does. Null: this touch cannot tell.
     *
     * Only the start of a gesture is read. The mark for a touch beside the overlay became public in
     * Android 10, but Android 7 already sets it.
     */
    fun read(action: Int, flags: Int, sdk: Int, assisted: () -> Boolean): Boolean? {
        if (action != MotionEvent.ACTION_DOWN) return null
        val marks = MotionEvent.FLAG_WINDOW_IS_OBSCURED or MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED
        if (flags and marks == 0) return false
        return if (AssistiveWindows.lookLikeOverlays(sdk) && assisted()) null else true
    }
}

/**
 * Until Android 11 the app's own toasts mark touches just like another app's window (12 made toasts
 * trusted). A toast is gone after a few seconds, so there a mark counts once it has lasted longer
 * than that.
 */
internal object Toasts {
    /** The longest toast takes 3.5 seconds, plus its animation. */
    const val LONGEST_MS = 4_000L

    fun lookLikeOverlays(sdk: Int): Boolean = sdk < Build.VERSION_CODES.S
}

/**
 * Tells the listener when a touch arrives while another app's window covers the activity, and when
 * one arrives after it is gone. Needs no permission: the system marks the touches. Touches are read
 * before the view hierarchy, so also those `filterTouchesWhenObscured` drops.
 */
internal class OverlayWatcher(
    private val sdk: Int = Build.VERSION.SDK_INT,
    private val assisted: (Context) -> Boolean = AssistiveWindows::present
) {
    private var activity: Activity? = null
    private var listener: ((Boolean) -> Unit)? = null
    private var installed: WindowReader? = null
    // What the last touches said. Kept when the activity is replaced, because an overlay stays.
    private var covered = false
    private var markedSince: Long? = null
    private val back = BackGesture(sdk)

    /**
     * Keeps Back away from the app while a prompt covers it. Otherwise a user who wants to close the
     * prompt leaves the page under it.
     */
    var holdBack = false
        set(value) {
            field = value
            syncBack()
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

    fun listen(onOverlay: (Boolean) -> Unit) {
        stop()
        listener = onOverlay
        install()
    }

    fun stop() {
        uninstall()
        listener = null
        covered = false
        markedSince = null
        // Whoever asked for it is gone too, also after a hot restart.
        holdBack = false
    }

    private fun install() {
        if (listener == null) return
        val window = activity?.window ?: return
        val original = window.callback ?: return
        installed = WindowReader(original, this).also { window.callback = it }
        syncBack()
    }

    private fun uninstall() {
        val reader = installed ?: return
        installed = null
        syncBack()
        reader.watcher = null
        // Somebody may have wrapped the callback after us. Ours then stays in the chain and only
        // passes events on.
        val window = activity?.window ?: return
        if (window.callback === reader) window.callback = reader.original
    }

    private fun syncBack() = back.hold(activity.takeIf { holdBack && installed != null })

    private fun onTouch(event: MotionEvent) {
        val current = activity ?: return
        val now = OverlayRules.read(event.actionMasked, event.flags, sdk) { assisted(current) } ?: return
        if (now) {
            val since = markedSince ?: event.eventTime.also { markedSince = it }
            if (Toasts.lookLikeOverlays(sdk) && event.eventTime - since < Toasts.LONGEST_MS) return
        } else {
            markedSince = null
        }
        // Every covered touch is reported, because the Dart side may have been told to look again.
        if (now || covered) listener?.invoke(now)
        covered = now
    }

    private class WindowReader(
        original: Window.Callback,
        var watcher: OverlayWatcher?
    ) : PassThroughCallback(original) {
        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            watcher?.onTouch(event)
            return super.dispatchTouchEvent(event)
        }

        override fun dispatchKeyEvent(event: KeyEvent): Boolean =
            (watcher?.holdBack == true && event.keyCode == KeyEvent.KEYCODE_BACK) || super.dispatchKeyEvent(event)
    }
}

/**
 * Holds the Back gesture on Android 13 and later, where apps that opted in to predictive back get
 * it from a dispatcher instead of as a key.
 */
private class BackGesture(private val sdk: Int) {
    private var release: (() -> Unit)? = null

    /** Holds Back in [activity], or releases it when that is null. */
    fun hold(activity: Activity?) {
        release?.invoke()
        release = if (activity == null || sdk < Build.VERSION_CODES.TIRAMISU) null else register(activity)
    }

    @TargetApi(Build.VERSION_CODES.TIRAMISU)
    private fun register(activity: Activity): () -> Unit {
        val dispatcher = activity.onBackInvokedDispatcher
        val ignore = OnBackInvokedCallback {}
        // Above the callback that Flutter registers for its navigator.
        dispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_OVERLAY, ignore)
        return { dispatcher.unregisterOnBackInvokedCallback(ignore) }
    }
}

internal object OverlaySettings {
    /**
     * Opens the system list of apps that may display over other apps, or the closest screen this
     * device has (Android Go has no such list). Returns false when nothing could be opened.
     */
    fun open(activity: Activity?, context: Context): Boolean = listOf(
        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
        Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS,
        Settings.ACTION_SETTINGS
    ).any { action ->
        try {
            val intent = Intent(action)
            if (activity != null) {
                activity.startActivity(intent)
            } else {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            true
        } catch (_: Exception) {
            // ActivityNotFoundException, or a SecurityException on a vendor's settings app.
            false
        }
    }
}

internal object AppIcon {
    private const val SIZE = 192

    /** The app's own launcher icon as a PNG. */
    fun png(context: Context): ByteArray {
        val icon = context.packageManager.getApplicationIcon(context.applicationInfo)
        val bitmap = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        icon.setBounds(0, 0, SIZE, SIZE)
        icon.draw(Canvas(bitmap))
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }
}
