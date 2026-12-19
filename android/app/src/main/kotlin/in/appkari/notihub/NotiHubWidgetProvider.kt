package `in`.appkari.notihub

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject

/**
 * Home screen widget: the number of notifications in the inbox and, only if
 * the user opted in, the latest few items. Dart sends a small JSON summary
 * through the "updateWidget" channel call; it is stored here and drawn from
 * storage, so the widget also works while the app is not running.
 */
class NotiHubWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    companion object {
        private const val TAG = "NotiHubWidget"
        private const val PREFS = "notihub_widget"
        private const val KEY_SUMMARY = "summary"
        private const val MAX_ITEMS = 3

        private val ITEM_IDS = intArrayOf(R.id.widget_item_1, R.id.widget_item_2, R.id.widget_item_3)

        /** Stores [json] from Dart and redraws every widget. */
        fun store(context: Context, json: String) {
            // Items are kept only if the summary says the user opted in, so the
            // opt-in does not rest on Dart alone. A bad string is stored as 0.
            val safe = try {
                val o = JSONObject(json)
                if (!o.optBoolean("showItems", false)) o.put("items", JSONArray())
                o.toString()
            } catch (e: Exception) {
                Log.w(TAG, "Ignoring a malformed widget summary", e)
                "{\"count\":0,\"showItems\":false,\"items\":[]}"
            }
            context.applicationContext
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_SUMMARY, safe)
                .apply()
            refresh(context)
        }

        fun refresh(context: Context) {
            val app = context.applicationContext
            val manager = AppWidgetManager.getInstance(app)
            val ids = manager.getAppWidgetIds(ComponentName(app, NotiHubWidgetProvider::class.java))
            if (ids.isEmpty()) return
            val views = buildViews(app)
            for (id in ids) {
                manager.updateAppWidget(id, views)
            }
        }

        private fun buildViews(context: Context): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.notihub_widget)
            var count = 0
            val lines = ArrayList<String>()
            try {
                val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                    .getString(KEY_SUMMARY, null)
                if (raw != null) {
                    val json = JSONObject(raw)
                    count = json.optInt("count", 0)
                    val items =
                        if (json.optBoolean("showItems", false)) json.optJSONArray("items") else null
                    if (items != null) {
                        for (i in 0 until minOf(items.length(), MAX_ITEMS)) {
                            val item = items.optJSONObject(i) ?: continue
                            val app = item.optString("app", "")
                            val title = item.optString("title", "")
                            lines.add(if (title.isEmpty()) app else "$app: $title")
                        }
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Could not read widget summary", e)
            }

            views.setTextViewText(R.id.widget_count, count.toString())
            views.setTextViewText(
                R.id.widget_label,
                context.resources.getQuantityString(R.plurals.widget_notifications, count)
            )
            for (i in ITEM_IDS.indices) {
                if (i < lines.size) {
                    views.setTextViewText(ITEM_IDS[i], lines[i])
                    views.setViewVisibility(ITEM_IDS[i], View.VISIBLE)
                } else {
                    views.setViewVisibility(ITEM_IDS[i], View.GONE)
                }
            }

            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                flags = flags or PendingIntent.FLAG_IMMUTABLE
            }
            val pending = PendingIntent.getActivity(context, 0, launch, flags)
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            return views
        }
    }
}
