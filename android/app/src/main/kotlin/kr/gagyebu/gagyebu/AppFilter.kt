package kr.gagyebu.gagyebu

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.provider.Telephony
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/**
 * 어느 앱의 알림을 볼지 정해요 (‘금융 앱 알림’ 설정).
 * - 사용자가 켜고 끈 앱은 그대로 따라요.
 * - 정하지 않은 앱은: 문자 앱, 카드·은행·페이 앱만 켜져 있어요.
 * 꺼진 앱의 알림은 내용을 읽지도, 저장하지도 않아요.
 */
object AppFilter {
    private const val PREFS = "gagyebu_capture"
    private const val KEY = "app_choices"

    private val smsPackages = setOf(
        "com.samsung.android.messaging",
        "com.google.android.apps.messaging",
        "com.android.mms",
        "com.android.messaging",
    )

    /** 이름으로 금융 앱 찾기. */
    private val financeLabel =
        Regex("카드|뱅크|은행|뱅킹|페이(?!스)|토스(?!트)|증권|금고|신협|농협|우체국|월렛|[Pp]ay\\b|PAY|[Bb]ank|BANK|[Cc]ard\\b|CARD|[Ww]allet")

    /** 패키지 이름으로 금융 앱 찾기 (이름이 영어 약자뿐인 앱 대비). */
    private val financePackage = listOf(
        "kbcard", "kbstar", "shcard", "shinhan", "hanaskcard", "hanacard", "kebhana", "hanabank",
        "wooricard", "wooribank", "lottecard", "samsungcard", "hyundaicard", "bccard", "nonghyup",
        "nhallone", "kakaobank", "kakaopay", "republica.toss", "payco", "naverfin", "spay",
    )

    private val labels = HashMap<String, String>()

    fun label(ctx: Context, pkg: String): String = labels.getOrPut(pkg) {
        try {
            val pm = ctx.packageManager
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
        } catch (e: Exception) { "" }
    }

    fun isSms(ctx: Context, pkg: String): Boolean =
        pkg in smsPackages || pkg == try { Telephony.Sms.getDefaultSmsPackage(ctx) } catch (e: Exception) { null }

    fun isFinance(ctx: Context, pkg: String): Boolean =
        financePackage.any { pkg.contains(it) } || financeLabel.containsMatchIn(label(ctx, pkg))

    private fun choices(ctx: Context): JSONObject = try {
        JSONObject(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, "{}") ?: "{}")
    } catch (e: Exception) { JSONObject() }

    /** 이 앱의 알림을 볼지. */
    fun allowed(ctx: Context, pkg: String): Boolean {
        val c = choices(ctx)
        if (c.has(pkg)) return c.optBoolean(pkg)
        return isSms(ctx, pkg) || isFinance(ctx, pkg)
    }

    @Synchronized
    fun set(ctx: Context, pkg: String, on: Boolean) {
        val c = choices(ctx).put(pkg, on)
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, c.toString()).apply()
    }

    /**
     * 설치된 앱 목록. [all] 이 false 면 문자·금융 앱과 사용자가 고른 앱만.
     * 각 항목: pkg, label, kind(sms/finance/other), enabled, icon(PNG)
     */
    fun list(ctx: Context, all: Boolean): List<Map<String, Any>> {
        val pm = ctx.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val c = choices(ctx)
        val out = ArrayList<Map<String, Any>>()
        val seen = HashSet<String>()
        for (ri in pm.queryIntentActivities(intent, 0)) {
            val pkg = ri.activityInfo.packageName
            if (pkg == ctx.packageName || !seen.add(pkg)) continue
            val kind = when {
                isSms(ctx, pkg) -> "sms"
                isFinance(ctx, pkg) -> "finance"
                else -> "other"
            }
            if (!all && kind == "other" && !c.has(pkg)) continue
            val label = ri.loadLabel(pm).toString()
            labels[pkg] = label
            out.add(
                mapOf(
                    "pkg" to pkg,
                    "label" to label,
                    "kind" to kind,
                    "enabled" to allowed(ctx, pkg),
                    "icon" to icon(ri.loadIcon(pm)),
                )
            )
        }
        out.sortWith(compareBy({ kindOrder(it["kind"] as String) }, { it["label"] as String }))
        return out
    }

    private fun kindOrder(k: String) = when (k) { "sms" -> 0; "finance" -> 1; else -> 2 }

    private fun icon(d: android.graphics.drawable.Drawable): ByteArray {
        val size = 96
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(canvas)
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        bmp.recycle()
        return out.toByteArray()
    }
}
