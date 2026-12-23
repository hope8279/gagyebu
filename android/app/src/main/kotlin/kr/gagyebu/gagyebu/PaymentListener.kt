package kr.gagyebu.gagyebu

import android.app.Notification
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

/**
 * 카드사·은행·문자 앱의 알림에서 결제/입출금 알림만 골라 대기열에 넣어요.
 * - 앱 화면이 켜져 있으면: 화면 쪽이 바로 처리
 * - 꺼져 있으면: 화면 없이 Dart 코드(captureMain)를 잠깐 실행해서 바로 기록
 */
class PaymentListener : NotificationListenerService() {

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName == packageName) return
        val n = sbn.notification ?: return
        val extras = n.extras ?: return
        // ‘금융 앱 알림’에서 꺼진 앱: 저장하지 않고 버려요.
        // 다만 결제처럼 보이면 ‘놓친 알림 n건’ 숫자만 남겨서 켜 달라고 알려 줘요 (내용은 남기지 않음).
        if (!AppFilter.allowed(this, sbn.packageName)) {
            val peek = listOf(Notification.EXTRA_TITLE, Notification.EXTRA_BIG_TEXT, Notification.EXTRA_TEXT)
                .joinToString("\n") { extras.getCharSequence(it)?.toString().orEmpty() }
            if (looksLikePayment(peek)) AppFilter.recordMissed(this, sbn.packageName)
            return
        }
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()

        // 문자가 여러 통 묶인 알림은 한 통씩 따로 꺼내요
        val items = mutableListOf<Pair<String, Long>>()
        val messages = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (messages != null && messages.isNotEmpty()) {
            for (m in messages) {
                val b = m as? Bundle ?: continue
                val text = b.getCharSequence("text")?.toString() ?: continue
                val time = b.getLong("time", sbn.postTime)
                items.add(join(title, text) to time)
            }
        } else {
            val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            if (lines != null && lines.size > 1) {
                for (l in lines) items.add(join(title, l.toString()) to sbn.postTime)
            } else {
                val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                    ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
                items.add(join(title, body) to sbn.postTime)
            }
        }

        val app = AppFilter.label(this, sbn.packageName)
        var added = false
        for ((text, time) in items) {
            if (looksLikePayment(text) && CaptureQueue.add(this, text, time, sbn.packageName, app, title)) added = true
        }
        if (!added) return
        if (CaptureQueue.onNew != null) {
            CaptureQueue.notifyFlutter()          // 앱이 켜져 있으면 화면 쪽에서
        } else {
            BackgroundRunner.start(applicationContext)  // 꺼져 있으면 백그라운드에서
        }
    }

    override fun onListenerConnected() {
        instance = this
    }

    override fun onListenerDisconnected() {
        if (instance === this) instance = null
    }

    /** 방금 켠 앱의 알림 중 아직 알림창에 남아 있는 걸 다시 읽어요 (같은 알림은 두 번 들어가지 않아요). */
    fun rescan(pkg: String) {
        val list = try { activeNotifications } catch (e: Exception) { null } ?: return
        for (sbn in list) if (sbn.packageName == pkg) onNotificationPosted(sbn)
    }

    companion object {
        @Volatile var instance: PaymentListener? = null

        // ‘12,500원’ 외에 삼성페이 등의 ‘₩12,500’, ‘12,500 KRW’ 도
        private val amount = Regex("""\d[\d,]*\s*(원|KRW)|[₩￦]\s*\d|KRW\s*\d""")
        private val keyword = Regex("승인|결제|입금|출금|사용|취소|이체|매출\\s*접수")

        fun looksLikePayment(text: String): Boolean =
            text.length in 6..600 && amount.containsMatchIn(text) && keyword.containsMatchIn(text)

        private fun join(title: String, body: String): String =
            if (title.isBlank() || body.startsWith(title)) body else "$title\n$body"
    }
}

/** 기기 안에 잠깐 쌓아 두는 대기열 (SharedPreferences). */
object CaptureQueue {
    private const val PREFS = "gagyebu_capture"
    private const val KEY = "queue"
    private const val SEEN = "seen"
    private const val MAX = 200
    private const val MAX_SEEN = 500

    /** 앱 화면이 켜져 있으면 바로 알려 주는 통로 (MainActivity 가 설정). */
    @Volatile var onNew: (() -> Unit)? = null

    /** 백그라운드 기록이 끝났을 때 화면에 다시 읽으라고 알려 주는 통로. */
    @Volatile var onReload: (() -> Unit)? = null

    /**
     * 대기열에 넣어요. 전에 받은 적 있는 문구면 넣지 않아요
     * (묶인 문자 알림은 새 문자가 올 때마다 예전 문자까지 다시 보내기 때문).
     */
    @Synchronized
    fun add(context: Context, text: String, time: Long, pkg: String, app: String = "", title: String = ""): Boolean {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val seen = try { JSONArray(prefs.getString(SEEN, "[]")) } catch (e: Exception) { JSONArray() }
        val h = "${text.hashCode()}:${text.length}"
        for (i in 0 until seen.length()) if (seen.optString(i) == h) return false
        seen.put(h)
        val arr = try { JSONArray(prefs.getString(KEY, "[]")) } catch (e: Exception) { JSONArray() }
        arr.put(JSONObject().put("text", text).put("time", time).put("pkg", pkg).put("app", app).put("title", title))
        prefs.edit()
            .putString(KEY, tail(arr, MAX).toString())
            .putString(SEEN, tail(seen, MAX_SEEN).toString())
            .apply()
        return true
    }

    private fun tail(a: JSONArray, max: Int): JSONArray {
        if (a.length() <= max) return a
        val out = JSONArray()
        for (i in a.length() - max until a.length()) out.put(a.get(i))
        return out
    }

    /** 쌓인 것을 모두 꺼내고 비워요. */
    @Synchronized
    fun drain(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val s = prefs.getString(KEY, "[]") ?: "[]"
        prefs.edit().putString(KEY, "[]").apply()
        return s
    }

    @Synchronized
    fun size(context: Context): Int = try {
        JSONArray(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "[]")).length()
    } catch (e: Exception) { 0 }

    fun notifyFlutter() {
        val cb = onNew ?: return
        Handler(Looper.getMainLooper()).post { cb() }
    }
}

/**
 * 화면 없이 Dart 의 captureMain() 을 실행하는 엔진.
 * 일이 끝나면(done) 20초 기다렸다가 정리해요. 그 사이 새 알림이 오면 다시 일해요.
 */
object BackgroundRunner {
    private const val TAG = "GagyebuCapture"
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private val stop = Runnable { shutdown() }

    fun start(context: Context) {
        handler.post { startOnMain(context.applicationContext) }
    }

    private fun startOnMain(app: Context) {
        handler.removeCallbacks(stop)
        if (engine != null) {
            channel?.invokeMethod("wake", null)
            handler.postDelayed(stop, 120_000)
            return
        }
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            if (!loader.initialized()) loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)
            val e = FlutterEngine(app)
            val ch = MethodChannel(e.dartExecutor.binaryMessenger, "gagyebu/capture_bg")
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "drain" -> result.success(CaptureQueue.drain(app))
                    "notify" -> {
                        PerfNotify.show(app, call.argument<String>("title") ?: "", call.argument<String>("body") ?: "")
                        result.success(null)
                    }
                    "done" -> {
                        result.success(null)
                        handler.removeCallbacks(stop)
                        if (CaptureQueue.size(app) > 0) {
                            channel?.invokeMethod("wake", null)   // 처리하는 사이 새로 온 것
                            handler.postDelayed(stop, 120_000)
                        } else {
                            handler.postDelayed(stop, 20_000)
                        }
                        CaptureQueue.onReload?.let { cb -> handler.post { cb() } }
                    }
                    else -> result.notImplemented()
                }
            }
            engine = e
            channel = ch
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "captureMain")
            )
            handler.postDelayed(stop, 120_000) // 안전장치: 2분 넘게 걸리면 정리
        } catch (t: Throwable) {
            // 실패해도 대기열은 남아 있어서 앱을 열면 처리돼요
            Log.w(TAG, "background capture failed", t)
            shutdown()
        }
    }

    private fun shutdown() {
        handler.removeCallbacks(stop)
        try { engine?.destroy() } catch (_: Throwable) {}
        engine = null
        channel = null
    }
}
