package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.provider.Settings
import android.view.KeyboardShortcutGroup
import android.view.Menu
import android.view.MotionEvent
import android.view.Window
import android.view.accessibility.AccessibilityManager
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
    private var installed: TouchReader? = null
    private var covered = false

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
        uninstall()
        listener = onOverlay
        install()
    }

    fun stop() {
        uninstall()
        listener = null
    }

    private fun install() {
        if (listener == null) return
        val window = activity?.window ?: return
        val original = window.callback ?: return
        installed = TouchReader(original, ::onTouch).also { window.callback = it }
    }

    private fun uninstall() {
        val reader = installed ?: return
        installed = null
        covered = false
        reader.onTouch = null
        // Somebody may have wrapped the callback after us. Ours then stays in the chain and only
        // passes events on.
        val window = activity?.window ?: return
        if (window.callback === reader) window.callback = reader.original
    }

    private fun onTouch(event: MotionEvent) {
        val current = activity ?: return
        val now = OverlayRules.read(event.actionMasked, event.flags, sdk) { assisted(current) } ?: return
        // Every covered touch is reported, because the Dart side may have been told to look again.
        if (now || covered) listener?.invoke(now)
        covered = now
    }

    /** Passes everything on to [original] and shows the touches to [onTouch] first. */
    private class TouchReader(
        val original: Window.Callback,
        var onTouch: ((MotionEvent) -> Unit)?
    ) : Window.Callback by original {
        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            onTouch?.invoke(event)
            return original.dispatchTouchEvent(event)
        }

        // Kotlin's delegation leaves out the default methods of a Java interface.
        override fun onProvideKeyboardShortcuts(
            data: MutableList<KeyboardShortcutGroup>?, menu: Menu?, deviceId: Int
        ) = original.onProvideKeyboardShortcuts(data, menu, deviceId)

        override fun onPointerCaptureChanged(hasCapture: Boolean) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) original.onPointerCaptureChanged(hasCapture)
        }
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
