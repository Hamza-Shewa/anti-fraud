package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.content.Context
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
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

        fun touch(flags: Int, at: Long = 0): MotionEvent {
            val event = mock(MotionEvent::class.java)
            `when`(event.eventTime).thenReturn(at)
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

    private fun watch(screen: Screen, sdk: Int, assisted: (Context) -> Boolean = { false }): MutableList<Boolean> {
        val seen = mutableListOf<Boolean>()
        OverlayWatcher(sdk, assisted).apply {
            attach(screen.activity)
            listen { seen += it }
        }
        return seen
    }

    @Test
    fun android7IsAskedForAccessibilityServicesAndStaysQuiet() {
        val screen = Screen()
        val seen = watch(screen, sdk = 24) { it === screen.activity }
        screen.touch(UNDER, at = 0)
        screen.touch(UNDER, at = 60_000)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun upToAndroid11AMarkThatAToastCouldLeaveIsNotReported() {
        for (sdk in listOf(24, 28, 30)) {
            val screen = Screen()
            val seen = watch(screen, sdk)
            // A toast after one tap, gone at the next, and another toast much later.
            screen.touch(ELSEWHERE, at = 0)
            screen.touch(UNDER, at = 3_500)
            screen.touch(0, at = 5_000)
            screen.touch(ELSEWHERE, at = 60_000)
            assertEquals(emptyList(), seen, "Android API $sdk")
        }
    }

    @Test
    fun upToAndroid11AMarkThatOutlastsAToastIsReported() {
        val screen = Screen()
        val seen = watch(screen, sdk = 30)
        screen.touch(ELSEWHERE, at = 0)
        screen.touch(ELSEWHERE, at = 4_000)
        // Known to be an overlay by now, so the next ones count at once.
        screen.touch(UNDER, at = 4_100)
        screen.touch(0, at = 4_200)
        assertEquals(listOf(true, true, false), seen)
    }

    @Test
    fun fromAndroid12TheFirstMarkCounts() {
        val screen = Screen()
        val seen = watch(screen, sdk = 31)
        screen.touch(ELSEWHERE)
        assertEquals(listOf(true), seen)
    }

    @Test
    fun theFrameworksNullMenuIsPassedOn() {
        val screen = Screen()
        watch(screen, sdk = 36)
        assertNotSame(screen.original, screen.current)
        // PhoneWindow does this for openOptionsMenu(), through Java, so without a compiler error.
        for (name in listOf("onMenuOpened", "onPanelClosed")) {
            Window.Callback::class.java
                .getMethod(name, Int::class.javaPrimitiveType, android.view.Menu::class.java)
                .invoke(screen.current, 0, null)
        }
        val calls = org.mockito.Mockito.mockingDetails(screen.original).invocations.map { it.method.name }
        assertTrue(calls.containsAll(listOf("onMenuOpened", "onPanelClosed")))
    }

    @Test
    fun everyCallIsPassedOn() {
        val screen = Screen()
        watch(screen, sdk = 36)
        for (method in Window.Callback::class.java.methods) {
            // The unit tests' Android reports API 0, where this one does not exist yet.
            if (method.name == "onPointerCaptureChanged") continue
            val arguments = method.parameterTypes.map {
                when (it) {
                    Int::class.javaPrimitiveType -> 0
                    Boolean::class.javaPrimitiveType -> false
                    // The framework always has an event for these two.
                    MotionEvent::class.java, KeyEvent::class.java -> mock(it)
                    else -> null
                }
            }
            method.invoke(screen.current, *arguments.toTypedArray())
            val passed = org.mockito.Mockito.mockingDetails(screen.original).invocations.any { it.method == method }
            assertTrue(passed, method.toString())
        }
    }

    private fun Screen.press(code: Int): Boolean {
        val event = mock(KeyEvent::class.java)
        `when`(event.keyCode).thenReturn(code)
        `when`(original.dispatchKeyEvent(event)).thenReturn(false)
        return current.dispatchKeyEvent(event)
    }

    @Test
    fun backIsKeptFromTheAppOnlyWhileAPromptAsksForIt() {
        val screen = Screen()
        val watcher = OverlayWatcher(sdk = 30)
        watcher.attach(screen.activity)
        watcher.listen {}
        assertFalse(screen.press(KeyEvent.KEYCODE_BACK))
        watcher.holdBack = true
        assertTrue(screen.press(KeyEvent.KEYCODE_BACK))
        assertFalse(screen.press(KeyEvent.KEYCODE_VOLUME_UP))
        watcher.holdBack = false
        assertFalse(screen.press(KeyEvent.KEYCODE_BACK))

        // A hot restart listens again without having released it.
        watcher.holdBack = true
        watcher.listen {}
        assertFalse(screen.press(KeyEvent.KEYCODE_BACK))
    }

    @Test
    fun theBackGestureOfAndroid13IsHeldAndReleased() {
        val screen = Screen()
        val dispatcher = mock(OnBackInvokedDispatcher::class.java)
        `when`(screen.activity.onBackInvokedDispatcher).thenReturn(dispatcher)
        val watcher = OverlayWatcher(sdk = 33)
        watcher.attach(screen.activity)
        watcher.listen {}
        watcher.holdBack = true
        val callback = ArgumentCaptor.forClass(OnBackInvokedCallback::class.java)
        verify(dispatcher).registerOnBackInvokedCallback(
            org.mockito.ArgumentMatchers.eq(OnBackInvokedDispatcher.PRIORITY_OVERLAY), callback.capture()
        )
        watcher.stop()
        verify(dispatcher).unregisterOnBackInvokedCallback(callback.value)
    }

    @Test
    fun anOverlayRemovedWhileTheActivityWasReplacedIsReportedGone() {
        val first = Screen()
        val second = Screen()
        val seen = mutableListOf<Boolean>()
        val watcher = OverlayWatcher(sdk = 36)
        watcher.attach(first.activity)
        watcher.listen { seen += it }
        first.touch(UNDER)
        watcher.detach()
        watcher.attach(second.activity)
        second.touch(0)
        assertEquals(listOf(true, false), seen)
    }

    @Test
    fun thePluginWatchesItsActivity() {
        val screen = Screen()
        val seen = mutableListOf<Boolean>()
        `when`(screen.activity.window.attributes).thenReturn(mock(WindowManager.LayoutParams::class.java))
        `when`(screen.activity.window.decorView).thenReturn(mock(View::class.java))
        val binding = mock(ActivityPluginBinding::class.java)
        `when`(binding.activity).thenReturn(screen.activity)
        val plugin = FlutterAntiVirtualsPlugin()
        plugin.overlays.listen { seen += it }
        plugin.onAttachedToActivity(binding)
        screen.touch(UNDER, at = 0)
        screen.touch(UNDER, at = 5_000)
        assertEquals(listOf(true), seen)
        plugin.onDetachedFromActivity()
        assertSame(screen.original, screen.current)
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
    fun aServiceThatIsAlreadyOnCountsFromTheStart() {
        service(on = true)
        protector(sdk = 26)
        assertFalse(filtering)
    }

    @Test
    fun laterVersionsAlwaysFilter() {
        service(on = true)
        protector(sdk = 27)
        assertTrue(filtering)
        verify(manager, never()).addAccessibilityStateChangeListener(org.mockito.ArgumentMatchers.any())
    }
}
