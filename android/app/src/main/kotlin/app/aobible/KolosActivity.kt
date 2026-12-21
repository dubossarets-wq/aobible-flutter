package app.aobible

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// AudioServiceActivity — чтобы проигрыватель работал в фоне и с экрана блокировки (audio_service).
// Канал kolos/screen: экран не гаснет на «Кафедре» (lib/features/sermons/screen_on.dart).
// Канал kolos/icon: значок приложения на выбор (lib/features/shell/app_icon.dart). Каждый значок — свой ярлык
// (activity-alias в AndroidManifest.xml); ярлык основного значка называется .MainActivity, как прежде назывался
// этот экран, — ярлыки на рабочем столе у людей не пропадают после обновления.
class KolosActivity : AudioServiceActivity() {
    companion object {
        // ключ значка → имя ярлыка; основной — прежнее имя экрана
        val ICONS = linkedMapOf(
            "default" to "MainActivity",
            "classic" to "IconClassic",
            "graphite" to "IconGraphite",
            "blue" to "IconBlue",
            "graphite_solid" to "IconGraphiteSolid",
            "light" to "IconLight",
            "light_graphite" to "IconLightGraphite",
        )
        private const val PREFS = "kolos_icon"
    }

    // выбранный, но ещё не применённый значок: Android меняет ярлык, когда человек вышел из приложения,
    // иначе на части телефонов приложение закрылось бы на ходу
    private var pendingIcon: String? = null

    // Ссылки aobible.app/перевод/книга/глава[/стих] и ярлыки значка (kolos://…): с чем открыли — отдаём во Flutter
    private var linkChannel: MethodChannel? = null
    private var initialLink: String? = null

    private fun linkOf(intent: Intent?): String? =
        if (intent?.action == Intent.ACTION_VIEW) intent.dataString else null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        linkOf(intent)?.let { linkChannel?.invokeMethod("open", it) }
    }

    private fun currentIcon(): String {
        val pm = packageManager
        for ((key, alias) in ICONS) {
            val st = pm.getComponentEnabledSetting(ComponentName(this, "$packageName.$alias"))
            val on = st == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (st == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && key == "default")
            if (on) return key
        }
        return "default"
    }

    private fun applyIcon(key: String) {
        if (!ICONS.containsKey(key) || key == currentIcon()) return
        val pm = packageManager
        // сначала включить новый ярлык, потом выключить прежние — чтобы не остаться без ярлыка совсем
        pm.setComponentEnabledSetting(ComponentName(this, "$packageName.${ICONS[key]}"), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        for ((k, alias) in ICONS) {
            if (k != key) pm.setComponentEnabledSetting(ComponentName(this, "$packageName.$alias"), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
        }
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("icon", key).apply()
    }

    override fun onStop() {
        super.onStop()
        pendingIcon?.let {
            pendingIcon = null
            applyIcon(it)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) initialLink = linkOf(intent)
        preferHighRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        preferHighRefreshRate()
    }

    // Самая высокая частота экрана (90/120/144 Гц) при том же разрешении: многие телефоны (Samsung, Xiaomi и др.)
    // иначе держат приложение на 60 Гц, и анимации с прокруткой идут не так плавно, как в системе
    private fun preferHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        @Suppress("DEPRECATION")
        val d = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display else windowManager.defaultDisplay) ?: return
        val cur = d.mode
        val best = d.supportedModes
            .filter { it.physicalWidth == cur.physicalWidth && it.physicalHeight == cur.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        if (window.attributes.preferredDisplayModeId != best.modeId) {
            window.attributes = window.attributes.also { it.preferredDisplayModeId = best.modeId }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kolos/screen").setMethodCallHandler { call, result ->
            if (call.method == "keepOn") {
                runOnUiThread {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        linkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kolos/link").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "initial") {
                    result.success(initialLink)
                    initialLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kolos/icon").setMethodCallHandler { call, result ->
            when (call.method) {
                "get" -> result.success(pendingIcon ?: currentIcon())
                "set" -> {
                    val key = call.arguments as? String
                    if (key == null || !ICONS.containsKey(key)) {
                        result.error("icon", "unknown icon", null)
                    } else {
                        pendingIcon = if (key == currentIcon()) null else key
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
