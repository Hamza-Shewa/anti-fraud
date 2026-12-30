package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.content.Context
import android.view.MotionEvent
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import org.mockito.ArgumentCaptor
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.mock
import org.mockito.Mockito.never
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotSame
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

private const val DOWN = MotionEvent.ACTION_DOWN
private const val UNDER = MotionEvent.FLAG_WINDOW_IS_OBSCURED
private const val ELSEWHERE = MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED

internal class OverlayRulesTest {
    private fun read(action: Int, flags: Int, sdk: Int = 36, assisted: Boolean = false) =
        OverlayRules.read(action, flags, sdk) { assisted }

    @Test
    fun aMarkedTouchMeansCoveredAndAnUnmarkedOneFree() {
        for (sdk in listOf(24, 28, 29, 36)) {
            assertEquals(true, read(DOWN, UNDER, sdk))
            assertEquals(true, read(DOWN, ELSEWHERE, sdk))
            assertEquals(false, read(DOWN, 0, sdk))
        }
    }

    @Test
    fun onlyTheStartOfAGestureCounts() {
        assertNull(read(MotionEvent.ACTION_MOVE, UNDER))
        assertNull(read(MotionEvent.ACTION_UP, 0))
    }

    @Test
    fun anAccessibilityServiceIsNotAnOverlayUpToAndroid8() {
        assertNull(read(DOWN, UNDER, sdk = 24, assisted = true))
        assertNull(read(DOWN, ELSEWHERE, sdk = 26, assisted = true))
        assertEquals(false, read(DOWN, 0, sdk = 24, assisted = true))
        // Later versions leave those windows out themselves, so a mark is another app's.
        assertEquals(true, read(DOWN, UNDER, sdk = 27, assisted = true))
    }
}

internal class OverlayWatcherTest {
    /** An activity whose window remembers the callback that is set on it. */
    private class Screen {
        val original: Window.Callback = mock(Window.Callback::class.java)
        var current: Window.Callback = original
        val activity: Activity = mock(Activity::class.java)

        init {
            val window = mock(Window::class.java)
            `when`(activity.window).thenReturn(window)
            `when`(window.callback).thenAnswer { current }
            doAnswer { current = it.getArgument(0); null }.`when`(window).callback =
                org.mockito.ArgumentMatchers.any()
        }

        fun touch(flags: Int): MotionEvent {
            val event = mock(MotionEvent::class.java)
            `when`(event.actionMasked).thenReturn(DOWN)
            `when`(event.flags).thenReturn(flags)
            current.dispatchTouchEvent(event)
            return event
        }
    }

    @Test
    fun reportsEveryCoveredTouchAndTheFirstFreeOne() {
        val screen = Screen()
        val seen = mutableListOf<Boolean>()
        OverlayWatcher(sdk = 36).apply {
            attach(screen.activity)
            listen { seen += it }
        }
        listOf(0, UNDER, ELSEWHERE, 0, 0).forEach { screen.touch(it) }
        assertEquals(listOf(true, true, false), seen)
    }

    @Test
    fun android7IsAskedForAccessibilityServicesAndStaysQuiet() {
        val screen = Screen()
        val seen = mutableListOf<Boolean>()
        OverlayWatcher(sdk = 24, assisted = { it === screen.activity }).apply {
            attach(screen.activity)
            listen { seen += it }
        }
        screen.touch(UNDER)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun touchesStillReachTheActivity() {
        val screen = Screen()
        `when`(screen.original.dispatchTouchEvent(org.mockito.ArgumentMatchers.any())).thenReturn(true)
        OverlayWatcher(sdk = 36).apply {
            attach(screen.activity)
            listen {}
        }
        val event = screen.touch(UNDER)
        verify(screen.original).dispatchTouchEvent(event)
        assertTrue(screen.current.dispatchTouchEvent(event))
        // A default method of the Java interface, which Kotlin does not delegate.
        screen.current.onProvideKeyboardShortcuts(mutableListOf(), null, 7)
        verify(screen.original).onProvideKeyboardShortcuts(mutableListOf(), null, 7)
    }

    @Test
    fun theWindowIsLeftAloneUnlessSomebodyListens() {
        val screen = Screen()
        val watcher = OverlayWatcher(sdk = 36)
        watcher.attach(screen.activity)
        assertSame(screen.original, screen.current)
        watcher.listen {}
        assertNotSame(screen.original, screen.current)
        watcher.stop()
        assertSame(screen.original, screen.current)
    }

    @Test
    fun aCallbackSetOnTopOfOursIsKept() {
        val screen = Screen()
        val seen = mutableListOf<Boolean>()
        val watcher = OverlayWatcher(sdk = 36)
        watcher.attach(screen.activity)
        watcher.listen { seen += it }
        val ours = screen.current
        val theirs = object : Window.Callback by ours {}
        screen.current = theirs
        watcher.stop()
        assertSame(theirs, screen.current)
        val event = screen.touch(UNDER)
        verify(screen.original).dispatchTouchEvent(event)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun listeningContinuesOnTheNextActivity() {
        val first = Screen()
        val second = Screen()
        val seen = mutableListOf<Boolean>()
        val watcher = OverlayWatcher(sdk = 36)
        watcher.listen { seen += it }
        watcher.attach(first.activity)
        watcher.detach()
        assertSame(first.original, first.current)
        watcher.attach(second.activity)
        second.touch(UNDER)
        assertEquals(listOf(true), seen)
    }
}

internal class ScreenProtectorAssistanceTest {
    private val activity = mock(Activity::class.java)
    private val manager = mock(AccessibilityManager::class.java)
    private var filtering = false

    init {
        val window = mock(Window::class.java)
        val decor = mock(View::class.java)
        `when`(activity.window).thenReturn(window)
        `when`(activity.getSystemService(Context.ACCESSIBILITY_SERVICE)).thenReturn(manager)
        `when`(window.attributes).thenReturn(mock(WindowManager.LayoutParams::class.java))
        `when`(window.decorView).thenReturn(decor)
        `when`(decor.filterTouchesWhenObscured).thenAnswer { filtering }
        doAnswer { filtering = it.getArgument(0); null }.`when`(decor).filterTouchesWhenObscured =
            org.mockito.ArgumentMatchers.anyBoolean()
    }

    // As on a device: when the change is announced, the list of services is still empty.
    private fun service(on: Boolean) {
        `when`(manager.isEnabled).thenReturn(on)
        `when`(manager.getEnabledAccessibilityServiceList(org.mockito.ArgumentMatchers.anyInt()))
            .thenReturn(emptyList())
    }

    private fun protector(sdk: Int) = ScreenProtector(sdk).apply {
        attach(activity) {}
        apply(ScreenProtectionConfig(filterObscuredTouches = true))
    }

    @Test
    fun upToAndroid8TheFilterFollowsTheAccessibilityService() {
        val protector = protector(sdk = 26)
        assertTrue(filtering)

        val listener = ArgumentCaptor.forClass(AccessibilityManager.AccessibilityStateChangeListener::class.java)
        verify(manager).addAccessibilityStateChangeListener(listener.capture())
        service(on = true)
        listener.value.onAccessibilityStateChanged(true)
        assertFalse(filtering)
        service(on = false)
        listener.value.onAccessibilityStateChanged(false)
        assertTrue(filtering)

        protector.detach()
        verify(manager).removeAccessibilityStateChangeListener(listener.value)
    }

    @Test
    fun laterVersionsAlwaysFilter() {
        service(on = true)
        protector(sdk = 27)
        assertTrue(filtering)
        verify(manager, never()).addAccessibilityStateChangeListener(org.mockito.ArgumentMatchers.any())
    }
}
