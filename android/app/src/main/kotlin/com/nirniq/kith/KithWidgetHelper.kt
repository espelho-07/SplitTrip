package com.nirniq.kith

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.NumberFormat
import java.util.Locale

object KithWidgetHelper {

    private const val PREFS_NAME = "FlutterSharedPreferences"
    private const val KEY_SNAPSHOT = "flutter.kith_widget_snapshot"
    private const val KEY_V3_SNAPSHOT = "flutter.kith_v3_widget_snapshot"

    fun getSnapshot(context: Context): JSONObject? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val jsonStr = prefs.getString(KEY_SNAPSHOT, null) ?: return null
        return try {
            JSONObject(jsonStr)
        } catch (e: Exception) {
            null
        }
    }

    fun getV3Snapshot(context: Context): JSONObject? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val jsonStr = prefs.getString(KEY_V3_SNAPSHOT, null) ?: return null
        return try {
            JSONObject(jsonStr)
        } catch (e: Exception) {
            null
        }
    }

    fun formatCurrency(amountInPaise: Long, isPrivacyMode: Boolean): String {
        if (isPrivacyMode) return "₹••••"
        val rupees = amountInPaise / 100.0
        val isNegative = rupees < 0
        val absRupees = Math.abs(rupees)
        val format = NumberFormat.getNumberInstance(Locale("en", "IN"))
        format.minimumFractionDigits = 0
        format.maximumFractionDigits = 2
        val formatted = format.format(absRupees)
        return if (isNegative) "-₹$formatted" else "₹$formatted"
    }

    fun createDeepLinkPendingIntent(context: Context, deepLinkUri: String, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse(deepLinkUri)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    fun updateAllWidgets(context: Context) {
        val appWidgetManager = AppWidgetManager.getInstance(context)

        // 1. Snapshot Widget
        val snapshotIds = appWidgetManager.getAppWidgetIds(ComponentName(context, KithSnapshotWidgetProvider::class.java))
        for (id in snapshotIds) {
            updateSnapshotWidget(context, appWidgetManager, id)
        }

        // 2. Quick Add Widget
        val quickAddIds = appWidgetManager.getAppWidgetIds(ComponentName(context, QuickAddWidgetProvider::class.java))
        for (id in quickAddIds) {
            updateQuickAddWidget(context, appWidgetManager, id)
        }

        // 3. Budget Widget
        val budgetIds = appWidgetManager.getAppWidgetIds(ComponentName(context, BudgetWidgetProvider::class.java))
        for (id in budgetIds) {
            updateBudgetWidget(context, appWidgetManager, id)
        }

        // 4. Debts Widget
        val debtsIds = appWidgetManager.getAppWidgetIds(ComponentName(context, DebtsWidgetProvider::class.java))
        for (id in debtsIds) {
            updateDebtsWidget(context, appWidgetManager, id)
        }

        // 5. Trip Widget
        val tripIds = appWidgetManager.getAppWidgetIds(ComponentName(context, TripWidgetProvider::class.java))
        for (id in tripIds) {
            updateTripWidget(context, appWidgetManager, id)
        }

        // 6. Smart Kith Widget
        val smartIds = appWidgetManager.getAppWidgetIds(ComponentName(context, SmartKithWidgetProvider::class.java))
        for (id in smartIds) {
            updateSmartKithWidget(context, appWidgetManager, id)
        }
    }

    fun updateSnapshotWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_kith_snapshot)
            val data = getSnapshot(context)
            val isPrivacy = data?.optBoolean("isPrivacyMode", false) ?: false
            val tripTitle = data?.optString("activeTripTitle", "")?.takeIf { it.isNotBlank() }
                ?: getV3Snapshot(context)?.optString("activeTripName", "Goa Beach Trip")
                ?: "Goa Beach Trip"
            val tripEmoji = data?.optString("activeTripEmoji", "")?.takeIf { it.isNotBlank() }
                ?: getV3Snapshot(context)?.optString("activeTripEmoji", "🏖️")
                ?: "🏖️"
            val netPaise = data?.optLong("activeTripUserBalancePaise", 0L) ?: 0L

            views.setTextViewText(R.id.txt_quick_bar_emoji, tripEmoji)
            views.setTextViewText(R.id.txt_snapshot_amount, tripTitle)
            val subtitleText = when {
                isPrivacy -> "₹•••• net balance"
                netPaise > 0L -> "+${formatCurrency(netPaise, false)} owed to you"
                netPaise < 0L -> "${formatCurrency(Math.abs(netPaise), false)} you owe"
                else -> "All settled ✓"
            }
            val balanceColor = when {
                netPaise < 0L -> android.graphics.Color.parseColor("#DC2626")
                else -> android.graphics.Color.parseColor("#16A34A")
            }
            views.setTextViewText(R.id.txt_snapshot_subtitle, subtitleText)
            views.setTextColor(R.id.txt_snapshot_subtitle, balanceColor)

            views.setOnClickPendingIntent(
                R.id.widget_snapshot_root,
                createDeepLinkPendingIntent(context, "kith://trip/active", 100)
            )
            views.setOnClickPendingIntent(
                R.id.btn_quick_bar_qr_sync,
                createDeepLinkPendingIntent(context, "kith://sync/qr", 102)
            )
            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun updateQuickAddWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_quick_add)
            val data = getSnapshot(context)
            val tripName = data?.optString("activeTripTitle", "")?.takeIf { it.isNotBlank() }
                ?: getV3Snapshot(context)?.optString("activeTripName", "Goa Beach Trip")
                ?: "Goa Beach Trip"
            views.setTextViewText(R.id.txt_quick_add_label, tripName)
            views.setOnClickPendingIntent(
                R.id.btn_quick_add_main,
                createDeepLinkPendingIntent(context, "kith://trip/active/add-expense", 201)
            )
            views.setOnClickPendingIntent(
                R.id.widget_quick_add_root,
                createDeepLinkPendingIntent(context, "kith://trip/active/add-expense", 200)
            )
            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun updateBudgetWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_budget)
            val data = getSnapshot(context)
            val isPrivacy = data?.optBoolean("isPrivacyMode", false) ?: false
            val spentPaise = data?.optLong("spentPaise", 0L) ?: 0L
            val budgetPaise = data?.optLong("budgetPaise", 0L) ?: 0L
            val remainingPaise = data?.optLong("remainingPaise", 0L) ?: 0L
            val monthName = data?.optString("monthName", "MONTH") ?: "MONTH"
            val dailyRunwayPaise = data?.optLong("dailyRunwayPaise", 0L) ?: 0L

            views.setTextViewText(R.id.txt_budget_month, "$monthName BUDGET".uppercase())

            if (budgetPaise > 0) {
                val percent = Math.min(100, Math.max(0, ((spentPaise.toDouble() / budgetPaise) * 100).toInt()))
                views.setTextViewText(R.id.txt_budget_percent, "$percent%")
                views.setTextViewText(
                    R.id.txt_budget_spent_total,
                    "${formatCurrency(spentPaise, isPrivacy)} / ${formatCurrency(budgetPaise, isPrivacy)}"
                )
                views.setProgressBar(R.id.progress_budget_bar, 100, percent, false)

                val remainingStr = if (remainingPaise >= 0) {
                    "${formatCurrency(remainingPaise, isPrivacy)} left"
                } else {
                    "${formatCurrency(Math.abs(remainingPaise), isPrivacy)} over"
                }
                views.setTextViewText(R.id.txt_budget_remaining, remainingStr)

                val runwayStr = if (dailyRunwayPaise > 0) {
                    "${formatCurrency(dailyRunwayPaise, isPrivacy)}/day"
                } else {
                    "Runway 0/day"
                }
                views.setTextViewText(R.id.txt_budget_daily_runway, runwayStr)
            } else {
                views.setTextViewText(R.id.txt_budget_percent, "0%")
                views.setTextViewText(R.id.txt_budget_spent_total, "${formatCurrency(spentPaise, isPrivacy)} spent")
                views.setProgressBar(R.id.progress_budget_bar, 100, 0, false)
                views.setTextViewText(R.id.txt_budget_remaining, "No budget set")
                views.setTextViewText(R.id.txt_budget_daily_runway, "Tap to set")
            }

            views.setOnClickPendingIntent(
                R.id.widget_budget_root,
                createDeepLinkPendingIntent(context, "kith://budget", 301)
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun updateDebtsWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_debts)
            val data = getSnapshot(context)
            val isPrivacy = data?.optBoolean("isPrivacyMode", false) ?: false
            val owedTotalPaise = data?.optLong("moneyOwedTotalPaise", 0L) ?: 0L
            val youOweTotalPaise = data?.optLong("moneyYouOweTotalPaise", 0L) ?: 0L
            val topDebtsArray = data?.optJSONArray("topDebts")

            if (owedTotalPaise > 0 && topDebtsArray != null && topDebtsArray.length() > 0) {
                views.setTextViewText(R.id.txt_debts_header, "YOU'RE OWED")
                views.setTextViewText(R.id.txt_debts_total, formatCurrency(owedTotalPaise, isPrivacy))
                views.setViewVisibility(R.id.layout_debts_list, View.VISIBLE)
                views.setViewVisibility(R.id.layout_debts_all_clear, View.GONE)

                val item1 = topDebtsArray.optJSONObject(0)
                if (item1 != null) {
                    views.setViewVisibility(R.id.layout_debts_item1, View.VISIBLE)
                    views.setTextViewText(R.id.txt_debts_item1_name, item1.optString("name", "Friend"))
                    views.setTextViewText(R.id.txt_debts_item1_amount, formatCurrency(item1.optLong("amountPaise", 0L), isPrivacy))
                } else {
                    views.setViewVisibility(R.id.layout_debts_item1, View.GONE)
                }

                val item2 = topDebtsArray.optJSONObject(1)
                if (item2 != null) {
                    views.setViewVisibility(R.id.layout_debts_item2, View.VISIBLE)
                    views.setTextViewText(R.id.txt_debts_item2_name, item2.optString("name", "Friend"))
                    views.setTextViewText(R.id.txt_debts_item2_amount, formatCurrency(item2.optLong("amountPaise", 0L), isPrivacy))
                } else {
                    views.setViewVisibility(R.id.layout_debts_item2, View.GONE)
                }
            } else if (youOweTotalPaise > 0) {
                views.setTextViewText(R.id.txt_debts_header, "YOU OWE")
                views.setTextViewText(R.id.txt_debts_total, formatCurrency(youOweTotalPaise, isPrivacy))
                views.setViewVisibility(R.id.layout_debts_list, View.VISIBLE)
                views.setViewVisibility(R.id.layout_debts_all_clear, View.GONE)

                val youOweArray = data?.optJSONArray("topYouOwe")
                val item1 = youOweArray?.optJSONObject(0)
                if (item1 != null) {
                    views.setViewVisibility(R.id.layout_debts_item1, View.VISIBLE)
                    views.setTextViewText(R.id.txt_debts_item1_name, item1.optString("name", "Friend"))
                    views.setTextViewText(R.id.txt_debts_item1_amount, formatCurrency(item1.optLong("amountPaise", 0L), isPrivacy))
                } else {
                    views.setViewVisibility(R.id.layout_debts_item1, View.GONE)
                }
                views.setViewVisibility(R.id.layout_debts_item2, View.GONE)
            } else {
                views.setTextViewText(R.id.txt_debts_header, "DEBTS & CREDITS")
                views.setTextViewText(R.id.txt_debts_total, "₹0")
                views.setViewVisibility(R.id.layout_debts_list, View.GONE)
                views.setViewVisibility(R.id.layout_debts_all_clear, View.VISIBLE)
            }

            views.setOnClickPendingIntent(
                R.id.widget_debts_root,
                createDeepLinkPendingIntent(context, "kith://personal/debts", 401)
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun updateTripWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_trip)
            val data = getSnapshot(context)
            val v3 = getV3Snapshot(context)
            val isPrivacy = data?.optBoolean("isPrivacyMode", false) ?: false
            val tripId = data?.optString("activeTripId", "") ?: ""
            val tripName = data?.optString("activeTripTitle", "")?.takeIf { it.isNotBlank() }
                ?: v3?.optString("activeTripName", "Goa Beach Trip")
                ?: "Goa Beach Trip"
            val tripEmoji = data?.optString("activeTripEmoji", "")?.takeIf { it.isNotBlank() }
                ?: v3?.optString("activeTripEmoji", "🏖️")
                ?: "🏖️"
            val memberCount = data?.optInt("activeTripMemberCount", 0) ?: 0
            val netPaise = data?.optLong("activeTripUserBalancePaise", 0L)
                ?: v3?.optLong("netBalanceInPaise", 0L)
                ?: 0L

            if (data != null && tripId.isBlank()) {
                views.setViewVisibility(R.id.layout_trip_content, View.GONE)
                views.setViewVisibility(R.id.layout_trip_empty, View.VISIBLE)
                views.setOnClickPendingIntent(
                    R.id.btn_trip_create,
                    createDeepLinkPendingIntent(context, "kith://create-trip", 505)
                )
            } else {
                views.setViewVisibility(R.id.layout_trip_content, View.VISIBLE)
                views.setViewVisibility(R.id.layout_trip_empty, View.GONE)
                views.setTextViewText(R.id.txt_trip_emoji, tripEmoji)
                views.setTextViewText(R.id.txt_trip_title, tripName)
                val subtitle = if (memberCount > 0) "$memberCount members • Active trip" else "Active trip"
                views.setTextViewText(R.id.txt_trip_subtitle, subtitle)

                val labelText = when {
                    netPaise > 0L -> "YOU ARE OWED"
                    netPaise < 0L -> "YOU OWE"
                    else -> "ALL SETTLED"
                }
                val balanceText = when {
                    isPrivacy -> "₹••••"
                    netPaise > 0L -> "+${formatCurrency(netPaise, false)}"
                    netPaise < 0L -> formatCurrency(Math.abs(netPaise), false)
                    else -> "₹0"
                }
                val balanceColor = when {
                    netPaise < 0L -> android.graphics.Color.parseColor("#DC2626")
                    else -> android.graphics.Color.parseColor("#16A34A")
                }

                views.setTextViewText(R.id.txt_trip_balance_label, labelText)
                views.setTextViewText(R.id.txt_trip_balance_amount, balanceText)
                views.setTextColor(R.id.txt_trip_balance_amount, balanceColor)

                views.setOnClickPendingIntent(
                    R.id.widget_trip_root,
                    createDeepLinkPendingIntent(context, "kith://trip/active", 501)
                )
                views.setOnClickPendingIntent(
                    R.id.btn_trip_add_expense,
                    createDeepLinkPendingIntent(context, "kith://trip/active/add-expense", 503)
                )
                views.setOnClickPendingIntent(
                    R.id.btn_trip_payments,
                    createDeepLinkPendingIntent(context, "kith://trip/active/payments", 504)
                )
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    fun updateSmartKithWidget(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int) {
        try {
            val views = RemoteViews(context.packageName, R.layout.widget_smart_kith)
            val data = getSnapshot(context)
            val headline = data?.optString("smartHeadline", "Everything is up to date ✓") ?: "Everything is up to date ✓"
            val subtext = data?.optString("smartSubtext", "All expenses and debts are settled") ?: "All expenses and debts are settled"
            val actionLabel = data?.optString("smartActionLabel", "Open Kith") ?: "Open Kith"
            val actionLink = data?.optString("smartActionDeepLink", "kith://home") ?: "kith://home"

            views.setTextViewText(R.id.txt_smart_headline, headline)
            views.setTextViewText(R.id.txt_smart_subtext, subtext)
            views.setTextViewText(R.id.btn_smart_action, actionLabel)

            views.setOnClickPendingIntent(
                R.id.btn_smart_action,
                createDeepLinkPendingIntent(context, actionLink, 601)
            )
            views.setOnClickPendingIntent(
                R.id.widget_smart_kith_root,
                createDeepLinkPendingIntent(context, actionLink, 600)
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }
}
