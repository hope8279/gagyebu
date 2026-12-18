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
        Regex("카드|뱅크|은행|뱅킹|페이(?!스)|토스(?!트)|증권|금고|신협|농협|수협|우체국|월렛|원큐|쏠|SOL|WON|캐피탈|저축|머니|금융|" +
            // 지역화폐·상품권 앱 (이름에 ‘카드·페이’가 없는 경우가 많아요)
            "지역화폐|상품권|온누리|온통대전|대전사랑|e음|동백전|여민전|탐나는전|chak|" +
            "[Pp]ay\\b|PAY|[Bb]ank|BANK|[Cc]ard\\b|CARD|[Ww]allet|[Mm]oney")

    /** 패키지 이름으로 금융 앱 찾기 (이름이 영어 약자뿐인 앱 대비). */
    private val financePackage = listOf(
        "kbcard", "kbstar", "shcard", "shinhan", "hanaskcard", "hanacard", "kebhana", "hanabank",
        "wooricard", "wooribank", "lottecard", "samsungcard", "hyundaicard", "bccard", "nonghyup",
        "nhallone", "kakaobank", "kakaopay", "republica.toss", "payco", "naverfin", "spay",
        "lcacapp", "lottemembers", "paybooc", "ibk.", "kfcc", "epost", "kbank", "nhnent.payapp", "citi",
        "scbank", "dgb", "bnk", "kjbank", "jbbank", "suhyup", "kdb", "keb.", "mobilepay", "smartpay",
        "appcard", "bankpay", "hanamembers", "sinhyup", "cu.cuon", "kbinsure",
        // 삼성페이(삼성 월렛)는 결제 알림을 앱 본체가 아닌 다른 패키지에서 보내기도 해요
        "samsung.android.spay", "samsungpay", "samsung.android.wallet",
        // 지역화폐 (온통대전 등)
        "konai", "ontong", "daejeon", "gmoney", "chak", "zeropay",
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

    private const val MISSED = "missed"
    private const val IGNORED = "missed_ignored"

    private fun ignored(ctx: Context): JSONObject = try {
        JSONObject(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(IGNORED, "{}") ?: "{}")
    } catch (e: Exception) { JSONObject() }

    /** 꺼진 앱이 결제처럼 보이는 알림을 보냈어요: 앱 이름과 횟수만 남겨요 (‘무시’한 앱은 세지 않아요). */
    @Synchronized
    fun recordMissed(ctx: Context, pkg: String) {
        if (ignored(ctx).has(pkg)) return
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val m = try { JSONObject(p.getString(MISSED, "{}") ?: "{}") } catch (e: Exception) { JSONObject() }
        m.put(pkg, m.optInt(pkg) + 1)
        p.edit().putString(MISSED, m.toString()).apply()
    }

    /** 이 앱은 놓친 알림을 세지 않아요 (지금까지 센 것도 지워요). */
    @Synchronized
    fun ignoreMissed(ctx: Context, pkg: String) {
        val ig = ignored(ctx).put(pkg, true)
        val m = missed(ctx).apply { remove(pkg) }
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(IGNORED, ig.toString())
            .putString(MISSED, m.toString())
            .apply()
    }

    /** 지금까지 센 놓친 알림을 모두 지워요 (모두 확인). */
    @Synchronized
    fun clearMissed(ctx: Context) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(MISSED, "{}").apply()
    }

    private fun missed(ctx: Context): JSONObject = try {
        JSONObject(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(MISSED, "{}") ?: "{}")
    } catch (e: Exception) { JSONObject() }

    /** 아직 꺼져 있는 앱에서 놓친 결제 알림 수 (자산 탭 안내용). */
    fun missedTotal(ctx: Context): Int {
        val m = missed(ctx)
        var n = 0
        for (k in m.keys()) if (!allowed(ctx, k)) n += m.optInt(k)
        return n
    }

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
        val m = missed(ctx).apply { remove(pkg) } // 직접 정했으니 놓친 숫자는 지워요
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(KEY, c.toString())
            .putString(MISSED, m.toString())
            .apply()
    }

    /**
     * 설치된 앱 목록. [all] 이 false 면 문자·금융 앱과 사용자가 고른 앱만.
     * 각 항목: pkg, label, kind(sms/finance/other), enabled, icon(PNG)
     */
    fun list(ctx: Context, all: Boolean): List<Map<String, Any>> {
        val pm = ctx.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val c = choices(ctx)
        val miss = missed(ctx)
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
            if (!all && kind == "other" && !c.has(pkg) && !miss.has(pkg)) continue
            val label = ri.loadLabel(pm).toString()
            labels[pkg] = label
            out.add(
                mapOf(
                    "pkg" to pkg,
                    "label" to label,
                    "kind" to kind,
                    "enabled" to allowed(ctx, pkg),
                    "missed" to miss.optInt(pkg),
                    "icon" to icon(ri.loadIcon(pm)),
                )
            )
        }
        // 홈 화면 아이콘이 없는 앱이라도 결제 알림을 보냈으면 목록에 넣어요
        for (pkg in miss.keys()) {
            if (pkg in seen) continue
            val info = try { pm.getApplicationInfo(pkg, 0) } catch (e: Exception) { continue }
            seen.add(pkg)
            out.add(
                mapOf(
                    "pkg" to pkg,
                    "label" to pm.getApplicationLabel(info).toString(),
                    "kind" to (if (isSms(ctx, pkg)) "sms" else if (isFinance(ctx, pkg)) "finance" else "other"),
                    "enabled" to allowed(ctx, pkg),
                    "missed" to miss.optInt(pkg),
                    "icon" to icon(pm.getApplicationIcon(info)),
                )
            )
        }
        // 놓친 알림이 있는 꺼진 앱을 맨 위로
        out.sortWith(
            compareBy(
                { if ((it["missed"] as Int) > 0 && it["enabled"] == false) 0 else 1 },
                { kindOrder(it["kind"] as String) },
                { it["label"] as String },
            )
        )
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
