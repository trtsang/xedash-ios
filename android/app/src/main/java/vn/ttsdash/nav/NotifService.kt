package vn.ttsdash.nav

import android.app.Notification
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import androidx.core.content.ContextCompat
import android.Manifest
import android.content.pm.PackageManager
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Doc thong bao (tin nhan, cuoc goi) va phien nhac dang phat, chuyen cho board;
 * nhan hanh dong tu board (nghe / tu choi / dieu khien nhac).
 */
class NotifService : NotificationListenerService() {
    companion object {
        @Volatile var instance: NotifService? = null
        val connectedFlow = kotlinx.coroutines.flow.MutableStateFlow(false)

        private val MESSAGING = setOf(
            "com.google.android.apps.messaging", "com.android.mms", "com.samsung.android.messaging",
            "com.facebook.orca", "com.zing.zalo", "org.telegram.messenger", "org.telegram.messenger.web",
            "com.whatsapp", "com.whatsapp.w4b", "com.viber.voip", "org.thoughtcrime.securesms",
            "com.discord", "com.skype.raider", "jp.naver.line.android", "com.tencent.mm", "com.google.android.gm",
            "com.instagram.android", "com.microsoft.teams", "com.Slack",
        )
    }

    private val main = Handler(Looper.getMainLooper())
    private val uidSeq = AtomicInteger(1)
    private val keyToUid = ConcurrentHashMap<String, Long>()
    private val uidToKey = ConcurrentHashMap<Long, String>()
    private val callKeys = ConcurrentHashMap<Long, Boolean>()
    private var controller: MediaController? = null
    private var msm: MediaSessionManager? = null
    private var lastMusicSig = ""

    private val sessionsListener = MediaSessionManager.OnActiveSessionsChangedListener { list -> main.post { pickController(list) } }

    private val controllerCb = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) { main.post { pushMusic() } }
        override fun onMetadataChanged(metadata: MediaMetadata?) { main.post { pushMusic() } }
        override fun onSessionDestroyed() { main.post { pickController(null) } }
    }

    private val periodic = object : Runnable {
        override fun run() {
            if (BleLink.isReady) pushMusic(force = true)
            main.postDelayed(this, 10_000)
        }
    }

    override fun onListenerConnected() {
        instance = this
        connectedFlow.value = true
        BleLink.onAction = { d -> onBoardAction(d) }
        try {
            msm = getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager
            val cn = ComponentName(this, NotifService::class.java)
            msm?.addOnActiveSessionsChangedListener(sessionsListener, cn)
            pickController(msm?.getActiveSessions(cn))
        } catch (e: Exception) {
            AppLog.add("LOI", "Khong doc duoc phien nhac: ${e.message}")
        }
        main.removeCallbacks(periodic)
        main.postDelayed(periodic, 10_000)
    }

    override fun onListenerDisconnected() {
        connectedFlow.value = false
        main.removeCallbacks(periodic)
        try { msm?.removeOnActiveSessionsChangedListener(sessionsListener) } catch (_: Exception) { }
        try { controller?.unregisterCallback(controllerCb) } catch (_: Exception) { }
        controller = null
        if (instance === this) instance = null
    }

    // ---- Thong bao ----

    private fun appLabel(pkg: String): String = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) { pkg }

    private fun uidFor(key: String): Long = keyToUid.getOrPut(key) {
        val u = uidSeq.getAndIncrement().toLong()
        uidToKey[u] = key
        u
    }

    private fun findAction(n: Notification, words: List<String>): Notification.Action? {
        val acts = n.actions ?: return null
        return acts.firstOrNull { a ->
            val t = RoutePlan.fold(a.title?.toString() ?: "")
            words.any { t.contains(it) }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        try { handlePosted(sbn) } catch (e: Exception) { AppLog.add("LOI", "Thong bao: ${e.message}") }
    }

    private fun handlePosted(sbn: StatusBarNotification) {
        if (!BleLink.isReady) return
        if (sbn.packageName == packageName) return
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        val ex = n.extras
        val cat = n.category ?: ""
        val title = ex.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        var text = ex.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?: ex.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""

        // Cuoc goi
        if (cat == Notification.CATEGORY_CALL) {
            val callType = ex.getInt("android.callType", 0)   // 1 den, 2 dang goi, 3 sang loc
            val incoming = if (callType != 0) callType == 1 else ((n.actions?.size ?: 0) >= 2)
            if (!incoming) return
            val decl = findAction(n, listOf("decline", "reject", "tu choi", "dismiss", "tu choi cuoc goi"))
                ?: n.actions?.firstOrNull()
            val ans = findAction(n, listOf("answer", "accept", "tra loi", "nghe", "pick"))
                ?: (n.actions?.let { if (it.size >= 2) it[1] else null })
            val uid = uidFor(sbn.key)
            callKeys[uid] = true
            callActions[uid] = Pair(ans?.actionIntent, decl?.actionIntent)
            BleLink.sendEvent(Events.notification(1, true, true, uid, appLabel(sbn.packageName), title, ""))
            return
        }
        if (cat == "missed_call") {
            val uid = uidFor(sbn.key)
            BleLink.sendEvent(Events.notification(2, false, false, uid, appLabel(sbn.packageName), title, text))
            return
        }
        if (n.flags and Notification.FLAG_ONGOING_EVENT != 0) return

        // Tin nhan
        val isMsg = cat == Notification.CATEGORY_MESSAGE || sbn.packageName in MESSAGING
        if (!isMsg) return
        // MessagingStyle: lay tin cuoi cung
        try {
            @Suppress("DEPRECATION")
            val arr = ex.getParcelableArray(Notification.EXTRA_MESSAGES)
            val last = arr?.lastOrNull() as? android.os.Bundle
            val lt = last?.getCharSequence("text")?.toString()
            if (!lt.isNullOrEmpty()) text = lt
        } catch (_: Exception) { }
        if (title.isEmpty() && text.isEmpty()) return
        val uid = uidFor(sbn.key)
        BleLink.sendEvent(Events.notification(0, false, false, uid, appLabel(sbn.packageName), title, text))
    }

    private val callActions = ConcurrentHashMap<Long, Pair<PendingIntent?, PendingIntent?>>()

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        val uid = keyToUid.remove(sbn.key) ?: return
        uidToKey.remove(uid)
        callActions.remove(uid)
        callKeys.remove(uid)
        if (BleLink.isReady) BleLink.sendEvent(Events.removed(uid))
    }

    // ---- Hanh dong tu board ----

    private fun onBoardAction(d: ByteArray) {
        if (d.isEmpty()) return
        when (d[0].toInt()) {
            0x01 -> if (d.size >= 6) {
                val uid = (d[1].toLong() and 0xFF) or ((d[2].toLong() and 0xFF) shl 8) or
                    ((d[3].toLong() and 0xFF) shl 16) or ((d[4].toLong() and 0xFF) shl 24)
                answerCall(uid, positive = d[5].toInt() != 0)
            }
            0x02 -> if (d.size >= 2) musicCommand(d[1].toInt() and 0xFF)
        }
    }

    private fun answerCall(uid: Long, positive: Boolean) {
        val pair = callActions[uid]
        val pi = if (positive) pair?.first else pair?.second
        var done = false
        if (pi != null) {
            try { pi.send(); done = true } catch (_: Exception) { }
        }
        if (!done && Build.VERSION.SDK_INT >= 26 &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED) {
            try {
                val tm = getSystemService(Context.TELECOM_SERVICE) as TelecomManager
                if (positive) tm.acceptRingingCall() else if (Build.VERSION.SDK_INT >= 28) tm.endCall()
            } catch (e: Exception) {
                AppLog.add("LOI", "Cuoc goi: ${e.message}")
            }
        }
    }

    // ---- Nhac ----

    private fun pickController(list: List<MediaController>?) {
        val cur = list ?: try { msm?.getActiveSessions(ComponentName(this, NotifService::class.java)) } catch (_: Exception) { null }
        val pick = cur?.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING } ?: cur?.firstOrNull()
        if (pick?.sessionToken != controller?.sessionToken) {
            try { controller?.unregisterCallback(controllerCb) } catch (_: Exception) { }
            controller = pick
            try { pick?.registerCallback(controllerCb) } catch (_: Exception) { }
            lastMusicSig = ""
        }
        pushMusic()
    }

    fun pushMusic(force: Boolean = false) {
        if (!BleLink.isReady) return
        val c = controller
        val md = c?.metadata
        val title = md?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: md?.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE) ?: ""
        if (c == null || title.isEmpty()) {
            if (lastMusicSig != "none" || force) { lastMusicSig = "none"; BleLink.sendEvent(Events.musicClear()) }
            return
        }
        val artist = md?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: md?.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST) ?: ""
        val st = c.playbackState
        val playing = st?.state == PlaybackState.STATE_PLAYING
        val dur = ((md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L) / 1000).toInt().coerceIn(0, 65535)
        var pos = ((st?.position ?: 0L) / 1000).toInt()
        if (playing && st != null) {
            val dt = android.os.SystemClock.elapsedRealtime() - st.lastPositionUpdateTime
            pos = ((st.position + dt * st.playbackSpeed) / 1000).toInt()
        }
        pos = pos.coerceIn(0, 65535)
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val vmax = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val vol = if (vmax > 0) am.getStreamVolume(AudioManager.STREAM_MUSIC) * 100 / vmax else 255
        val sig = "$title|$artist|$playing|$vol|$dur"
        if (!force && sig == lastMusicSig) return
        lastMusicSig = sig
        BleLink.sendEvent(Events.music(playing, vol, dur, pos, title, artist))
    }

    private fun musicCommand(cmd: Int) {
        val tc = controller?.transportControls
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        try {
            when (cmd) {
                0 -> tc?.play()
                1 -> tc?.pause()
                2 -> if (controller?.playbackState?.state == PlaybackState.STATE_PLAYING) tc?.pause() else tc?.play()
                3 -> tc?.skipToNext()
                4 -> tc?.skipToPrevious()
                5 -> am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, 0)
                6 -> am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, 0)
                else -> { }   // lap lai / ngau nhien: Android khong co lenh chuan
            }
        } catch (e: Exception) {
            AppLog.add("LOI", "Dieu khien nhac: ${e.message}")
        }
        main.postDelayed({ pushMusic(force = true) }, 300)
    }
}
