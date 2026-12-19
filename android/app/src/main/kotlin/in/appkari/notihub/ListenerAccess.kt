package `in`.appkari.notihub

import android.content.ComponentName
import android.content.Context
import android.provider.Settings

/** Whether this app's notification listener is switched on in system settings. */
object ListenerAccess {
    fun isEnabled(context: Context): Boolean {
        val flat = try {
            Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
        } catch (e: Exception) {
            null
        } ?: return false
        // Compare whole package names. A plain substring test would treat
        // "in.appkari.notihub" as enabled when only "in.appkari.notihub.development" is.
        return flat.split(":").any {
            ComponentName.unflattenFromString(it)?.packageName == context.packageName
        }
    }
}
