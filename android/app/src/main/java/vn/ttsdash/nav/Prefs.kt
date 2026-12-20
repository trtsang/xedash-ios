package vn.ttsdash.nav

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/** Cai dat cua app (luu ben vung). */
object Prefs {
    private lateinit var sp: SharedPreferences

    private val _lang = MutableStateFlow("vi")
    val lang: StateFlow<String> get() = _lang
    private val _theme = MutableStateFlow(0)          // 0 theo he thong, 1 sang, 2 toi
    val theme: StateFlow<Int> get() = _theme

    fun init(ctx: Context) {
        sp = ctx.getSharedPreferences("ttsdash", Context.MODE_PRIVATE)
        _lang.value = if (sp.getString("lang", "vi") == "en") "en" else "vi"
        _theme.value = sp.getInt("theme", 0)
    }

    fun setLang(code: String) {
        sp.edit().putString("lang", code).apply()
        _lang.value = code
    }

    fun setTheme(v: Int) {
        sp.edit().putInt("theme", v).apply()
        _theme.value = v
    }

    var boardPassword: String
        get() = sp.getString("boardPassword", "0000") ?: "0000"
        set(v) { sp.edit().putString("boardPassword", v).apply() }

    var lastBoard: String
        get() = sp.getString("lastBoard", "") ?: ""
        set(v) { sp.edit().putString("lastBoard", v).apply() }

    var avoidHighway: Boolean
        get() = sp.getBoolean("avoidHighway", false)
        set(v) { sp.edit().putBoolean("avoidHighway", v).apply() }

    var avoidToll: Boolean
        get() = sp.getBoolean("avoidToll", false)
        set(v) { sp.edit().putBoolean("avoidToll", v).apply() }

    var keepAwake: Boolean
        get() = sp.getBoolean("keepAwake", true)
        set(v) { sp.edit().putBoolean("keepAwake", v).apply() }

    var simSpeedKmh: Double
        get() = sp.getFloat("simSpeed", 30f).toDouble()
        set(v) { sp.edit().putFloat("simSpeed", v.toFloat()).apply() }

    /** Khoa REST (Routes / Places) do nguoi dung tu nhap neu ban build khong co khoa. */
    var restKey: String
        get() = sp.getString("restKey", "") ?: ""
        set(v) { sp.edit().putString("restKey", v.trim()).apply() }

    val apiKey: String get() = if (BuildConfig.MAPS_KEY.isNotEmpty()) BuildConfig.MAPS_KEY else restKey
}
