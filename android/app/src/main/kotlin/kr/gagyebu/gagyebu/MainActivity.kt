package kr.gagyebu.gagyebu

import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gagyebu/capture")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isEnabled" -> result.success(isListenerEnabled())
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "openAppInfo" -> {
                    // Android 13+: 스토어 밖에서 설치한 앱은 ‘제한된 설정 허용’을 먼저 켜야 해요 (앱 정보 → ⋮)
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "drain" -> result.success(CaptureQueue.drain(this))
                "apps" -> {
                    // 아이콘까지 그리느라 조금 걸려서 뒤에서 만들어요
                    val all = call.argument<Boolean>("all") ?: false
                    Thread {
                        val list = try { AppFilter.list(applicationContext, all) } catch (e: Exception) { emptyList() }
                        runOnUiThread { result.success(list) }
                    }.start()
                }
                "setApp" -> {
                    val pkg = call.argument<String>("pkg") ?: ""
                    val on = call.argument<Boolean>("on") ?: false
                    AppFilter.set(this, pkg, on)
                    // 켠 앱의 알림이 아직 알림창에 있으면 바로 기록
                    if (on) PaymentListener.instance?.rescan(pkg)
                    result.success(null)
                }
                "missed" -> result.success(AppFilter.missedTotal(this))
                "ignoreMissed" -> {
                    AppFilter.ignoreMissed(this, call.argument<String>("pkg") ?: "")
                    result.success(null)
                }
                "clearMissed" -> {
                    AppFilter.clearMissed(this)
                    result.success(null)
                }
                "notify" -> {
                    PerfNotify.show(this, call.argument<String>("title") ?: "", call.argument<String>("body") ?: "")
                    result.success(null)
                }
                "askNotify" -> {
                    if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
                    ) requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 7)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gagyebu/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> Thread {
                    val s = AppUpdate.fetchInfo()
                    runOnUiThread { result.success(s) }
                }.start()
                "canInstall" -> result.success(AppUpdate.canInstall(this))
                "installSettings" -> { AppUpdate.openInstallSettings(this); result.success(null) }
                "download" -> { AppUpdate.startDownload(this, call.argument<String>("sha256") ?: ""); result.success(null) }
                "progress" -> result.success(
                    mapOf(
                        "state" to AppUpdate.state, "got" to AppUpdate.got, "total" to AppUpdate.total,
                        "error" to AppUpdate.error, "installError" to AppUpdate.installError,
                    ),
                )
                "install" -> result.success(AppUpdate.install(this))
                "securitySettings" -> { AppUpdate.openSecuritySettings(this); result.success(null) }
                else -> result.notImplemented()
            }
        }
        PerfAlarm.schedule(applicationContext) // 하루 한 번 카드 실적 확인
        CaptureQueue.onNew = { channel?.invokeMethod("captured", null) }
        CaptureQueue.onReload = { channel?.invokeMethod("reload", null) }
    }

    override fun onDestroy() {
        CaptureQueue.onNew = null
        CaptureQueue.onReload = null
        channel = null
        super.onDestroy()
    }

    private fun isListenerEnabled(): Boolean {
        val flat = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: return false
        val me = ComponentName(this, PaymentListener::class.java).flattenToString()
        return flat.split(":").any { it == me || it.startsWith("$packageName/") }
    }
}
