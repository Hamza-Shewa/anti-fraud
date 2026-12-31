package dev.shewa.flutter_anti_virtuals

import android.app.Activity
import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.PorterDuff
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.ViewTreeObserver
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.eq
import org.mockito.Mockito.atLeastOnce
import org.mockito.Mockito.clearInvocations
import org.mockito.Mockito.mock
import org.mockito.Mockito.mockConstruction
import org.mockito.Mockito.never
import org.mockito.Mockito.times
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

internal class CoverPictureTest {
    private val map = mapOf<String, Any?>(
        "pixels" to ByteArray(2 * 3 * 4), "width" to 2, "height" to 3,
        "left" to 0, "top" to 10, "viewWidth" to 20, "viewHeight" to 30L
    )

    @Test
    fun readsWhatDartSends() {
        assertEquals(listOf(2, 3), CoverPicture.from(map)!!.run { listOf(width, height) })
        assertEquals(CoverPlace(0, 10, 20, 30), CoverPlace.from(map))
    }

    @Test
    fun anIncompletePictureIsNotUsed() {
        // Copying too few pixels into the bitmap would crash the app.
        for (broken in listOf(
            map - "pixels", map + ("height" to 4), map + ("width" to 0), map - "height"
        )) {
            assertNull(CoverPicture.from(broken), (broken - "pixels").toString())
        }
        for (broken in listOf(map - "viewWidth", map + ("viewHeight" to 0), map - "left")) {
            assertNull(CoverPlace.from(broken), (broken - "pixels").toString())
        }
    }
}

internal class InstantCoverTest {
    private class Surface : CoverSurface {
        var place: CoverPlace? = null
        var picture: CoverPicture? = null
        var visible = false
        var removed = false
        override fun update(picture: CoverPicture, place: CoverPlace?) { this.place = place; this.picture = picture }
        override fun draw(visible: Boolean) { this.visible = visible }
        override fun remove() { removed = true }
    }

    private val opened = mutableListOf<Surface>()
    private val ready = mutableListOf<() -> Unit>()
    private var hasFlutterView = true
    private val cover = InstantCover(
        open = { _, _ -> if (hasFlutterView) Surface().also { opened += it } else null },
        whenReady = { _, action -> ready += action }
    )
    private val activity = mock(Activity::class.java)
    private val picture = CoverPicture(ByteArray(4), 1, 1)
    private val place = CoverPlace(0, 0, 10, 10)

    @Test
    fun everyCoverIsShownAndHidden() {
        cover.attach(activity)
        cover.set(1, picture, place)
        cover.set(2, picture, place)
        cover.show()
        assertEquals(listOf(true, true), opened.map { it.visible })
        cover.hide()
        assertEquals(listOf(false, false), opened.map { it.visible })
    }

    @Test
    fun removingOneCoverLeavesTheOther() {
        cover.attach(activity)
        cover.set(1, picture, place)
        cover.set(2, picture, place)
        cover.remove(2)
        assertEquals(listOf(false, true), opened.map { it.removed })
        assertTrue(cover.wanted)
        cover.show()
        assertTrue(opened[0].visible)
        cover.remove(1)
        assertFalse(cover.wanted)
    }

    @Test
    fun theWholeAppIsHiddenUntilThePictureIsThere() {
        cover.attach(activity)
        cover.set(1)
        assertTrue(cover.wanted)
        cover.show()
        assertTrue(opened.single().visible)
        assertNull(opened.single().place)
        cover.set(1, picture, place)
        assertEquals(place, opened.single().place)
        assertSame(picture, opened.single().picture)
    }

    @Test
    fun aNewPictureOrPlaceKeepsTheSurface() {
        cover.attach(activity)
        cover.set(1, picture, place)
        val moved = place.copy(left = 5)
        cover.set(1, place = moved)
        cover.set(1, picture = CoverPicture(ByteArray(4), 1, 1))
        assertEquals(moved, opened.single().place)
        assertFalse(opened.single().removed)
    }

    @Test
    fun itComesBackWithTheNextActivityEvenBeforeThatHasAFlutterView() {
        cover.attach(activity)
        cover.set(1, picture, place)
        cover.show()
        cover.detach()
        assertTrue(opened.single().removed)
        assertFalse(cover.shown)

        hasFlutterView = false
        cover.attach(mock(Activity::class.java))
        assertEquals(1, opened.size)
        hasFlutterView = true
        ready.single()()
        assertEquals(place, opened[1].place)
        cover.show()
        assertTrue(opened[1].visible)
    }

    @Test
    fun aLateAnswerOfAnOldActivityIsIgnored() {
        cover.set(1, picture, place)
        hasFlutterView = false
        cover.attach(activity)
        cover.detach()
        hasFlutterView = true
        ready.single()()
        assertEquals(0, opened.size)
    }
}

internal class CoverSurfaceViewTest {
    private val flutter = mock(FlutterView::class.java)
    private val content = mock(ViewGroup::class.java).also {
        `when`(it.childCount).thenReturn(1)
        `when`(it.getChildAt(0)).thenReturn(flutter)
    }
    private val activity = mock(Activity::class.java).also {
        `when`(it.findViewById<View>(android.R.id.content)).thenReturn(content)
    }
    private val picture = mock(CoverPicture::class.java).also {
        `when`(it.bitmap).thenReturn(mock(Bitmap::class.java))
    }
    private val canvas = mock(Canvas::class.java)
    private val holder = mock(SurfaceHolder::class.java).also {
        val surface = mock(Surface::class.java)
        `when`(surface.isValid).thenReturn(true)
        `when`(it.surface).thenReturn(surface)
        `when`(it.lockCanvas()).thenReturn(canvas)
    }

    /** What the surface does when the system has made it. */
    private fun whenMade(shown: Boolean) {
        mockConstruction(FrameLayout.LayoutParams::class.java).use {
            mockConstruction(SurfaceView::class.java) { view, _ -> `when`(view.holder).thenReturn(holder) }.use {
                val cover = CoverSurfaceView.open(activity, { shown }) {}!!
                cover.update(picture, null)
                verify(holder, never()).lockCanvas()
                (cover as SurfaceHolder.Callback).surfaceChanged(holder, 0, 1, 1)
            }
        }
    }

    @Test
    fun theBuffersAreMadeWhileTheAppIsInUse() {
        // The cover needs a free one: of two, one is on the screen and one is still being given back.
        whenMade(shown = false)
        verify(holder, times(3)).unlockCanvasAndPost(canvas)
        verify(canvas, times(3)).drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        verify(canvas, never()).drawBitmap(any(Bitmap::class.java), eq(0f), eq(0f), any())
    }

    @Test
    fun aSurfaceThatComesWhileTheAppIsHiddenIsCovered() {
        whenMade(shown = true)
        verify(holder).unlockCanvasAndPost(canvas)
        verify(canvas).drawBitmap(any(Bitmap::class.java), eq(0f), eq(0f), any())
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
    fun theCoverDoesNotWaitForTheSystem() {
        // Before Android 11 this asks the system, which is busy opening the list by then.
        val seenWhenAsked = mutableListOf<List<CoverReason?>>()
        `when`(activity.isInPictureInPictureMode).thenAnswer { seenWhenAsked += seen.toList(); false }
        watcher(sdk = 29).onSystemKey("recentapps")
        assertEquals(listOf(listOf<CoverReason?>(CoverReason.RECENTS)), seenWhenAsked)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
        // The pause can come first.
        seen.clear()
        seenWhenAsked.clear()
        `when`(activity.isInMultiWindowMode).thenAnswer { seenWhenAsked += seen.toList(); false }
        watcher(sdk = 29).onActivityPaused(activity)
        assertEquals(List(2) { listOf<CoverReason?>(CoverReason.RECENTS) }, seenWhenAsked)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun aKeyDoesNotLeaveASmallWindowCovered() {
        `when`(activity.isInPictureInPictureMode).thenReturn(true)
        watcher().onSystemKey("homekey")
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
        assertEquals(0, pending.size)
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
    fun theCheckOfAnEarlierSwipeDoesNotUncoverTheNextOne() {
        val watcher = watcher(sdk = 29)
        `when`(activity.hasWindowFocus()).thenReturn(true)
        watcher.onSystemKey("recentapps")
        watcher.onTouched()
        watcher.onSystemKey("recentapps")
        seen.clear()
        pending[0]()
        assertEquals(emptyList(), seen)
        pending[1]()
        assertEquals(listOf<CoverReason?>(null), seen)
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
        val watcher = watcher(sdk = 30)
        watcher.onWindowFocusChanged(false)
        watcher.onActivityPaused(activity)
        assertEquals(emptyList(), seen)
        // Older versions only know it once they have asked the system.
        val old = watcher(sdk = 29)
        old.onWindowFocusChanged(false)
        old.onActivityPaused(activity)
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
    }

    @Test
    fun aSplitScreenIsCoveredWhenItLeaves() {
        `when`(activity.isInMultiWindowMode).thenReturn(true)
        // Another app took its place, without a key.
        val old = watcher(sdk = 30)
        old.onActivityPaused(activity)
        old.onActivityStopped(activity)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
        // Another screen of this app does not count.
        val other = screen()
        `when`(other.isInMultiWindowMode).thenReturn(true)
        old.onActivityStarted(other)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
        // Back, while the other half is the one in use.
        old.onActivityStarted(activity)
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
        // Since Android 12 both halves stay resumed until they leave.
        seen.clear()
        watcher(sdk = 31).onActivityPaused(activity)
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun pictureInPictureThatStartsAfterThePauseIsUncovered() {
        val watcher = watcher()
        watcher.onActivityPaused(activity)
        `when`(activity.isInPictureInPictureMode).thenReturn(true)
        pending.single()()
        assertEquals(listOf(CoverReason.RECENTS, null), seen)
        // An app that just left stays covered.
        seen.clear()
        pending.clear()
        `when`(activity.isInPictureInPictureMode).thenReturn(false)
        watcher.onActivityResumed(activity)
        watcher.onActivityPaused(activity)
        pending.single()()
        assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen)
    }

    @Test
    fun aHalfThatIsAlreadyLeavingStaysCovered() {
        `when`(activity.isInMultiWindowMode).thenReturn(true)
        for (sdk in listOf(29, 30)) {
            seen.clear()
            val watcher = watcher(sdk)
            watcher.onSystemKey("recentapps")
            watcher.onActivityPaused(activity)
            assertEquals(listOf<CoverReason?>(CoverReason.RECENTS), seen, "$sdk")
        }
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
    fun thePluginShowsTheCoverBeforeThePauseReturns() {
        `when`(activity.window.attributes).thenReturn(mock(WindowManager.LayoutParams::class.java))
        val binding = mock(ActivityPluginBinding::class.java)
        `when`(binding.activity).thenReturn(activity)
        val plugin = FlutterAntiVirtualsPlugin()
        plugin.onAttachedToActivity(binding)
        plugin.onLeaving.onListen(null, mock(EventChannel.EventSink::class.java))
        plugin.leaving.onWindowFocusChanged(false)
        assertFalse(plugin.cover.shown)
        plugin.leaving.onActivityPaused(activity)
        assertTrue(plugin.cover.shown)
        plugin.leaving.onActivityResumed(activity)
        assertFalse(plugin.cover.shown)

        val result = mock(MethodChannel.Result::class.java)
        plugin.onMethodCall(MethodCall("setRecentsCover", mapOf("id" to 7)), result)
        assertTrue(plugin.cover.wanted)
        verify(result).success(null)
        // The version is 0 here, so older than Android 8.
        verify(activity.window).addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // The next activity gets the covers too.
        plugin.cover.set(7, CoverPicture(ByteArray(4), 1, 1), CoverPlace(0, 0, 1, 1))
        clearInvocations(activity)
        plugin.onAttachedToActivity(binding)
        verify(activity, atLeastOnce()).findViewById<View>(android.R.id.content)
        plugin.onMethodCall(MethodCall("setRecentsCover", mapOf("id" to 7, "pixels" to ByteArray(3))), result)
        verify(result).error(eq("bad_cover"), any(), any())
        plugin.onMethodCall(MethodCall("removeRecentsCover", 7), result)
        assertFalse(plugin.cover.wanted)
        plugin.cover.set(8)
        plugin.onLeaving.onCancel(null)
        assertFalse(plugin.cover.wanted)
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
