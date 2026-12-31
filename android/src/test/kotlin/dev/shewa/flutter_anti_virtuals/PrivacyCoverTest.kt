package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.app.Application
import android.content.Context
import android.view.View
import android.view.ViewTreeObserver
import android.view.Window
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.clearInvocations
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.times
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

internal class CoverPictureTest {
    private val map = mapOf<String, Any?>(
        "pixels" to ByteArray(2 * 3 * 4), "width" to 2, "height" to 3,
        "left" to 0, "top" to 10, "viewWidth" to 20, "viewHeight" to 30L
    )

    @Test
    fun readsWhatDartSends() {
        val picture = CoverPicture.from(map)!!
        assertEquals(
            listOf(2, 3, 0, 10, 20, 30),
            picture.run { listOf(width, height, left, top, viewWidth, viewHeight) }
        )
    }

    @Test
    fun anIncompletePictureIsNotUsed() {
        // Copying too few pixels into the bitmap would crash the app.
        for (broken in listOf(
            null, map - "pixels", map + ("height" to 4), map + ("width" to 0), map - "viewWidth"
        )) {
            assertNull(CoverPicture.from(broken), broken?.minus("pixels").toString())
        }
    }
}

internal class HiddenInRecentsTest {
    private val secure = WindowManager.LayoutParams.FLAG_SECURE
    private val window = mock(Window::class.java)
    private val activity = mock(Activity::class.java)

    init {
        `when`(activity.window).thenReturn(window)
        `when`(window.attributes).thenReturn(mock(WindowManager.LayoutParams::class.java))
        `when`(window.decorView).thenReturn(mock(View::class.java))
    }

    private fun protector(sdk: Int) = ScreenProtector(sdk) { false }.apply {
        attach(activity) {}
        hiddenInRecents = true
    }

    @Test
    fun android7NeedsASecureWindow() {
        for (sdk in listOf(24, 25)) {
            val protector = protector(sdk)
            verify(window).addFlags(secure)
            // Asking for other protections does not take it away.
            protector.apply(ScreenProtectionConfig(filterObscuredTouches = true))
            verify(window, times(2)).addFlags(secure)
            clearInvocations(window)
            protector.hiddenInRecents = false
            verify(window).clearFlags(secure)
            clearInvocations(window)
        }
    }

    @Test
    fun laterVersionsShowTheCoverAndAllowScreenshots() {
        protector(26)
        verify(window, never()).addFlags(secure)
    }
}

internal class LeaveWatcherTest {
    private val application = mock(Application::class.java)
    private val observer = mock(ViewTreeObserver::class.java)
    private val activity = screen()
    private val seen = mutableListOf<CoverReason?>()
    private val pending = mutableListOf<() -> Unit>()
    private val delays = mutableListOf<Long>()

    private fun screen(): Activity {
        val screen = mock(Activity::class.java)
        val window = mock(Window::class.java)
        val decor = mock(View::class.java)
        `when`(screen.application).thenReturn(application)
        `when`(screen.window).thenReturn(window)
        `when`(window.decorView).thenReturn(decor)
        `when`(decor.viewTreeObserver).thenReturn(observer)
        `when`(observer.isAlive).thenReturn(true)
        return screen
    }

    private fun watcher(sdk: Int = 36) = LeaveWatcher({ delay, action -> delays += delay; pending += action }, sdk).apply {
        attach(activity)
        listen { seen += it }
    }

    @Test
    fun theRecentsAndHomeButtonsCoverBeforeTheActivityPauses() {
        for (key in listOf("recentapps", "homekey")) {
            seen.clear()
            val watcher = watcher()
            watcher.onSystemKey(key)
            assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen, key)
            watcher.onWindowFocusChanged(false)
            watcher.onActivityPaused(activity)
            assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen, key)
            watcher.onActivityResumed(activity)
            assertEquals(listOf(CoverReason.RECENTS, null), seen, key)
        }
    }

    @Test
    fun otherSystemKeysDoNot() {
        val watcher = watcher()
        watcher.onSystemKey("globalactions")
        watcher.onSystemKey(null)
        assertEquals(emptyList(), seen)
    }

    @Test
    fun aSwipeThatIsCancelledUncovers() {
        val watcher = watcher()
        watcher.onSystemKey("recentapps")
        watcher.onWindowFocusChanged(false)
        watcher.onWindowFocusChanged(true)
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
    }

    @Test
    fun aKeyWithoutEffectDoesNotLeaveTheAppCovered() {
        val watcher = watcher()
        `when`(activity.hasWindowFocus()).thenReturn(true)
        watcher.onSystemKey("recentapps")
        pending.single()()
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
    }

    @Test
    fun aSwipeThatIsStillHeldStaysCovered() {
        val watcher = watcher()
        `when`(activity.hasWindowFocus()).thenReturn(false)
        watcher.onSystemKey("recentapps")
        pending.single()()
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun android10KeepsTheFocusDuringTheSwipeSoItWaitsLonger() {
        for (sdk in listOf(28, 29, 30)) watcher(sdk).onSystemKey("recentapps")
        assertEquals(listOf(1_000L, 5_000L, 1_000L), delays)
    }

    @Test
    fun aTouchOnTheAppUncoversIt() {
        val watcher = watcher(sdk = 29)
        watcher.onTouched()
        assertEquals(emptyList(), seen)
        watcher.onSystemKey("recentapps")
        watcher.onTouched()
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
    }

    @Test
    fun leavingAnyOtherWayCoversToo() {
        watcher().onActivityPaused(activity)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun aPanelTakesOnlyTheFocus() {
        val watcher = watcher()
        watcher.onWindowFocusChanged(false)
        watcher.onWindowFocusChanged(true)
        // Leaving from the open panel.
        watcher.onWindowFocusChanged(false)
        watcher.onActivityPaused(activity)
        assertEquals(listOf(CoverReason.PANEL, null, CoverReason.PANEL, CoverReason.RECENTS), seen)
    }

    @Test
    fun theOtherHalfOfASplitScreenDoesNotCoverThisOne() {
        `when`(activity.isInMultiWindowMode).thenReturn(true)
        val watcher = watcher(sdk = 28)
        watcher.onWindowFocusChanged(false)
        watcher.onActivityPaused(activity)
        assertEquals(emptyList(), seen)
    }

    @Test
    fun pictureInPictureStaysVisible() {
        val watcher = watcher()
        // The home button starts it.
        watcher.onSystemKey("homekey")
        `when`(activity.isInPictureInPictureMode).thenReturn(true)
        `when`(activity.isInMultiWindowMode).thenReturn(true)
        watcher.onActivityPaused(activity)
        watcher.onSystemKey("homekey")
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
    }

    @Test
    fun otherActivitiesDoNotMatter() {
        val watcher = watcher()
        watcher.onActivityPaused(screen())
        assertEquals(emptyList(), seen)
        watcher.onActivityPaused(activity)
        watcher.onActivityResumed(screen())
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun stoppingRemovesEverythingThatWasRegistered() {
        val watcher = watcher(sdk = 33)
        verify(activity).registerReceiver(any(), any(), eq(Context.RECEIVER_NOT_EXPORTED))
        verify(application).registerActivityLifecycleCallbacks(watcher)
        verify(observer).addOnWindowFocusChangeListener(watcher)
        watcher.stop()
        verify(activity).unregisterReceiver(any())
        verify(application).unregisterActivityLifecycleCallbacks(watcher)
        verify(observer).removeOnWindowFocusChangeListener(watcher)
        watcher.onSystemKey("recentapps")
        assertEquals(emptyList(), seen)
    }

    @Test
    fun thePluginWatchesItsActivity() {
        `when`(activity.window.attributes).thenReturn(mock(WindowManager.LayoutParams::class.java))
        val binding = mock(ActivityPluginBinding::class.java)
        `when`(binding.activity).thenReturn(activity)
        val plugin = FlutterAntiVirtualsPlugin()
        plugin.leaving.listen { seen += it }
        plugin.onAttachedToActivity(binding)
        plugin.leaving.onActivityPaused(activity)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
        plugin.onDetachedFromActivity()
        verify(application).unregisterActivityLifecycleCallbacks(plugin.leaving)
    }

    @Test
    fun watchingContinuesOnTheNextActivity() {
        val watcher = watcher(sdk = 30)
        verify(activity).registerReceiver(any(), any())
        watcher.detach()
        val next = screen()
        watcher.attach(next)
        watcher.onActivityPaused(activity)
        assertEquals(emptyList(), seen)
        watcher.onActivityPaused(next)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }
}
