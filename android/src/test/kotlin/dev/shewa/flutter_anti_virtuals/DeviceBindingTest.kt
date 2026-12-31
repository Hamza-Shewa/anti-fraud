package dev.shewa.flutter_anti_virtuals

import android.content.Context
import android.content.SharedPreferences
import org.mockito.Mockito.mock
import org.mockito.Mockito.mockStatic
import org.mockito.Mockito.`when`
import java.security.KeyStore
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The names that the device binding is stored under. With other names an app loses its binding. */
internal class DeviceBindingTest {
    private fun check(key: String): Detection {
        val bound = mock(SharedPreferences::class.java)
        `when`(bound.getString("id", null)).thenReturn("7f3a")
        val context = mock(Context::class.java)
        `when`(context.applicationContext).thenReturn(context)
        `when`(context.getSharedPreferences("dev.shewa.flutter_anti_virtuals.binding", Context.MODE_PRIVATE))
            .thenReturn(bound)
        val store = mock(KeyStore::class.java)
        `when`(store.containsAlias(key)).thenReturn(true)
        return mockStatic(KeyStore::class.java).use { statics ->
            statics.`when`<KeyStore> { KeyStore.getInstance("AndroidKeyStore") }.thenReturn(store)
            DeviceBinding(context).check()
        }
    }

    @Test
    fun dataWithItsKeyOnThisDeviceIsClean() {
        assertFalse(check("dev.shewa.flutter_anti_virtuals.binding.7f3a").detected)
    }

    @Test
    fun dataWithoutItsKeyIsReported() {
        assertTrue(check("dev.shewa.flutter_anti_virtuals.binding.other").detected)
    }
}
