package kr.gagyebu.gagyebu

import android.app.Notification
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

/**
 * 카드사·은행·문자 앱의 알림에서 결제/입출금 알림만 골라 대기열에 넣어요.
 * 앱이 꺼져 있어도 쌓이고, 앱을 열면 Flutter 쪽에서 읽어 가계부에 넣어요.
 */
class PaymentListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return
        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
        val text = if (title.isBlank()) body else "$title\n$body"
        if (!looksLikePayment(text)) return
        CaptureQueue.add(this, text, sbn.postTime, sbn.packageName)
        CaptureQueue.notifyFlutter()
    }

    companion object {
        private val amount = Regex("""\d[\d,]*\s*원""")
        private val keyword = Regex("승인|결제|입금|출금|사용|취소|이체")

        fun looksLikePayment(text: String): Boolean =
            text.length in 6..600 && amount.containsMatchIn(text) && keyword.containsMatchIn(text)
    }
}

/** 기기 안에 잠깐 쌓아 두는 대기열 (SharedPreferences). */
object CaptureQueue {
    private const val PREFS = "gagyebu_capture"
    private const val KEY = "queue"
    private const val MAX = 200

    /** 앱이 켜져 있으면 바로 알려 주는 통로 (MainActivity 가 설정). */
    @Volatile var onNew: (() -> Unit)? = null

    @Synchronized
    fun add(context: Context, text: String, time: Long, pkg: String) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try { JSONArray(prefs.getString(KEY, "[]")) } catch (e: Exception) { JSONArray() }
        // 같은 알림이 다시 올라오는 경우(업데이트) 건너뛰기
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (o.optString("text") == text) return
        }
        arr.put(JSONObject().put("text", text).put("time", time).put("pkg", pkg))
        val out = JSONArray()
        val start = if (arr.length() > MAX) arr.length() - MAX else 0
        for (i in start until arr.length()) out.put(arr.get(i))
        prefs.edit().putString(KEY, out.toString()).apply()
    }

    /** 쌓인 것을 모두 꺼내고 비워요. */
    @Synchronized
    fun drain(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val s = prefs.getString(KEY, "[]") ?: "[]"
        prefs.edit().putString(KEY, "[]").apply()
        return s
    }

    fun notifyFlutter() {
        val cb = onNew ?: return
        Handler(Looper.getMainLooper()).post { cb() }
    }
}
