package kr.gagyebu.gagyebu

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * 앱 안 업데이트: 우리 저장소 Releases 에서만 받고, 받은 파일의 확인값과 서명을 확인한 뒤 설치 화면을 띄워요.
 * 설치 확인은 Android 가 꼭 사람에게 물어봐요 (마켓 밖 앱).
 */
object AppUpdate {
    private const val BASE = "https://github.com/hope8279/gagyebu/releases/latest/download/"
    const val INFO_URL = BASE + "version.json"
    const val APK_URL = BASE + "gagyebu.apk"
    private const val PREFS = "app_update"
    const val ACTION_STATUS = "kr.gagyebu.gagyebu.INSTALL_STATUS"

    @Volatile var state = "idle" // idle | downloading | done | error
    @Volatile var got = 0L
    @Volatile var total = 0L
    @Volatile var error = ""

    /** 설치 화면까지 갔는데 설치가 끝나지 않았어요 (자동 차단, 취소 등). 다음 설치를 시작하면 지워요. */
    @Volatile var installError = ""

    private fun open(url: String): HttpURLConnection {
        val c = URL(url).openConnection() as HttpURLConnection
        c.connectTimeout = 15000
        c.readTimeout = 30000
        c.instanceFollowRedirects = true
        c.setRequestProperty("Cache-Control", "no-cache")
        return c
    }

    /** version.json 내용 (못 받으면 null). 느려서 뒤에서 불러요. */
    fun fetchInfo(): String? = try {
        val c = open(INFO_URL)
        if (c.responseCode != 200) null else c.inputStream.bufferedReader().use { it.readText() }
    } catch (e: Exception) { null }

    private fun apkFile(ctx: Context) = File(ctx.cacheDir, "update.apk")

    /** 뒤에서 받기 시작해요. 진행은 [state], [got], [total] 로 봐요. */
    fun startDownload(ctx: Context, sha256: String) {
        if (state == "downloading") return
        val app = ctx.applicationContext
        // 이미 받아 둔 파일이 같은 버전이면 다시 받지 않아요 (자동 차단을 끄고 다시 설치할 때)
        val have = apkFile(app)
        if (sha256.isNotEmpty() && have.exists() && sha(have).equals(sha256, ignoreCase = true)) {
            got = have.length(); total = have.length(); error = ""; state = "done"
            return
        }
        state = "downloading"; got = 0; total = 0; error = ""
        Thread {
            val f = apkFile(app)
            try {
                val c = open(APK_URL)
                if (c.responseCode != 200) throw Exception("받기 실패 (${c.responseCode})")
                total = c.contentLengthLong
                val md = MessageDigest.getInstance("SHA-256")
                c.inputStream.use { input ->
                    f.outputStream().use { out ->
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            out.write(buf, 0, n); md.update(buf, 0, n); got += n
                        }
                    }
                }
                val hex = md.digest().joinToString("") { "%02x".format(it) }
                if (sha256.isNotEmpty() && !hex.equals(sha256, ignoreCase = true)) {
                    f.delete()
                    throw Exception("받은 파일이 올린 파일과 달라요. 잠시 뒤 다시 해 주세요")
                }
                state = "done"
            } catch (e: Exception) {
                f.delete()
                error = e.message ?: "받지 못했어요"
                state = "error"
            }
        }.start()
    }

    private fun sha(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /** 설정 → 보안 및 개인정보 보호 (삼성 ‘자동 차단’ 이 있는 곳). 자동 차단 화면을 바로 여는 방법은 공개돼 있지 않아요. */
    fun openSecuritySettings(ctx: Context) {
        try {
            ctx.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (e: Exception) {
            ctx.startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    fun canInstall(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < 26 || ctx.packageManager.canRequestPackageInstalls()

    fun openInstallSettings(ctx: Context) {
        if (Build.VERSION.SDK_INT >= 26) {
            ctx.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    @Suppress("DEPRECATION")
    private fun signatures(pm: PackageManager, info: android.content.pm.PackageInfo?): Set<String> {
        if (info == null) return emptySet()
        val sigs = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.let { if (it.hasMultipleSigners()) it.apkContentsSigners else it.signingCertificateHistory }
        } else info.signatures
        return sigs?.map { s -> MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) } }?.toSet()
            ?: emptySet()
    }

    /** 받은 파일이 우리 앱(같은 이름·같은 서명)인지 확인하고 설치 화면을 띄워요. 문제가 있으면 이유를 돌려줘요. */
    @Suppress("DEPRECATION")
    fun install(ctx: Context): String? {
        val f = apkFile(ctx)
        if (state != "done" || !f.exists()) return "받은 파일이 없어요"
        installError = ""
        val pm = ctx.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val archive = pm.getPackageArchiveInfo(f.path, flags)
        if (archive == null || archive.packageName != ctx.packageName) return "나의 가계부 앱 파일이 아니에요"
        val mine = signatures(pm, pm.getPackageInfo(ctx.packageName, flags))
        if (Build.VERSION.SDK_INT >= 28) {
            archive.applicationInfo?.let { it.sourceDir = f.path; it.publicSourceDir = f.path }
        }
        val theirs = signatures(pm, archive)
        if (mine.isEmpty() || theirs.isEmpty() || mine.intersect(theirs).isEmpty()) return "서명이 달라서 설치하지 않았어요"

        return try {
            val installer = pm.packageInstaller
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(ctx.packageName)
            val id = installer.createSession(params)
            installer.openSession(id).use { s ->
                s.openWrite("gagyebu.apk", 0, f.length()).use { out ->
                    f.inputStream().use { it.copyTo(out) }
                    s.fsync(out)
                }
                val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val pi = PendingIntent.getBroadcast(
                    ctx, id,
                    Intent(ctx, AppUpdateReceiver::class.java).setAction(ACTION_STATUS),
                    mutable or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean("started", true).apply()
                s.commit(pi.intentSender)
            }
            null
        } catch (e: Exception) {
            "설치를 시작하지 못했어요: ${e.message}"
        }
    }

    /** 업데이트로 다시 설치된 뒤: 앱이 스스로 화면을 띄울 수는 없어서 ‘눌러서 열기’ 알림을 띄워요. */
    fun afterUpdate(ctx: Context) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!p.getBoolean("started", false)) return
        p.edit().putBoolean("started", false).apply()
        apkFile(ctx).delete()
        if (Build.VERSION.SDK_INT >= 33 &&
            ctx.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel("app_update") == null) {
            nm.createNotificationChannel(NotificationChannel("app_update", "앱 업데이트", NotificationManager.IMPORTANCE_HIGH))
        }
        val open = PendingIntent.getActivity(
            ctx, 2,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        @Suppress("DEPRECATION")
        val b = if (Build.VERSION.SDK_INT >= 26) android.app.Notification.Builder(ctx, "app_update")
                else android.app.Notification.Builder(ctx)
        val n = b.setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("나의 가계부 업데이트 완료")
            .setContentText("눌러서 열기")
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        nm.notify(9001, n)
    }
}

/** 설치 진행 결과: 사람 확인이 필요하면 설치 화면을 띄우고, 실패하면 이유를 남겨요. */
class AppUpdateReceiver : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                              else intent.getParcelableExtra(Intent.EXTRA_INTENT)
                confirm?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)?.let { ctx.startActivity(it) }
            }
            PackageInstaller.STATUS_SUCCESS -> {}
            else -> {
                // 받은 파일은 그대로 두고 (state 는 done) 이유만 남겨요: 자동 차단을 끄고 바로 다시 설치할 수 있게
                ctx.getSharedPreferences("app_update", Context.MODE_PRIVATE).edit().putBoolean("started", false).apply()
                AppUpdate.installError = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "설치하지 못했어요"
            }
        }
    }
}
