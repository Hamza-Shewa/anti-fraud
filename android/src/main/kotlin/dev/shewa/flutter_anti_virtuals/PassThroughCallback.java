package dev.shewa.flutter_anti_virtuals;

import android.os.Build;
import android.view.ActionMode;
import android.view.KeyEvent;
import android.view.KeyboardShortcutGroup;
import android.view.Menu;
import android.view.MenuItem;
import android.view.MotionEvent;
import android.view.SearchEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;
import java.util.List;

/**
 * Passes every call on to the window's own callback.
 *
 * <p>Java on purpose: the framework passes a null menu to {@code onMenuOpened} and {@code
 * onPanelClosed}, although it declares it non-null. Kotlin would check that and crash the app.
 */
class PassThroughCallback implements Window.Callback {
    final Window.Callback original;

    PassThroughCallback(Window.Callback original) {
        this.original = original;
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        return original.dispatchKeyEvent(event);
    }

    @Override
    public boolean dispatchKeyShortcutEvent(KeyEvent event) {
        return original.dispatchKeyShortcutEvent(event);
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent event) {
        return original.dispatchTouchEvent(event);
    }

    @Override
    public boolean dispatchTrackballEvent(MotionEvent event) {
        return original.dispatchTrackballEvent(event);
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent event) {
        return original.dispatchGenericMotionEvent(event);
    }

    @Override
    public boolean dispatchPopulateAccessibilityEvent(AccessibilityEvent event) {
        return original.dispatchPopulateAccessibilityEvent(event);
    }

    @Override
    public View onCreatePanelView(int featureId) {
        return original.onCreatePanelView(featureId);
    }

    @Override
    public boolean onCreatePanelMenu(int featureId, Menu menu) {
        return original.onCreatePanelMenu(featureId, menu);
    }

    @Override
    public boolean onPreparePanel(int featureId, View view, Menu menu) {
        return original.onPreparePanel(featureId, view, menu);
    }

    @Override
    public boolean onMenuOpened(int featureId, Menu menu) {
        return original.onMenuOpened(featureId, menu);
    }

    @Override
    public boolean onMenuItemSelected(int featureId, MenuItem item) {
        return original.onMenuItemSelected(featureId, item);
    }

    @Override
    public void onWindowAttributesChanged(WindowManager.LayoutParams attributes) {
        original.onWindowAttributesChanged(attributes);
    }

    @Override
    public void onContentChanged() {
        original.onContentChanged();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        original.onWindowFocusChanged(hasFocus);
    }

    @Override
    public void onAttachedToWindow() {
        original.onAttachedToWindow();
    }

    @Override
    public void onDetachedFromWindow() {
        original.onDetachedFromWindow();
    }

    @Override
    public void onPanelClosed(int featureId, Menu menu) {
        original.onPanelClosed(featureId, menu);
    }

    @Override
    public boolean onSearchRequested() {
        return original.onSearchRequested();
    }

    @Override
    public boolean onSearchRequested(SearchEvent event) {
        return original.onSearchRequested(event);
    }

    @Override
    public ActionMode onWindowStartingActionMode(ActionMode.Callback callback) {
        return original.onWindowStartingActionMode(callback);
    }

    @Override
    public ActionMode onWindowStartingActionMode(ActionMode.Callback callback, int type) {
        return original.onWindowStartingActionMode(callback, type);
    }

    @Override
    public void onActionModeStarted(ActionMode mode) {
        original.onActionModeStarted(mode);
    }

    @Override
    public void onActionModeFinished(ActionMode mode) {
        original.onActionModeFinished(mode);
    }

    @Override
    public void onProvideKeyboardShortcuts(List<KeyboardShortcutGroup> data, Menu menu, int deviceId) {
        original.onProvideKeyboardShortcuts(data, menu, deviceId);
    }

    @Override
    public void onPointerCaptureChanged(boolean hasCapture) {
        // Android 8 and later call it, so it exists there.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) original.onPointerCaptureChanged(hasCapture);
    }
}
