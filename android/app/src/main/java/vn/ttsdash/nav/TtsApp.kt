package vn.ttsdash.nav

import android.app.Application

class TtsApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Prefs.init(this)
        BleLink.init(this)
        WifiLink.init(this)
        BleLink.onReady = {
            Events.onReady()
            NavEngine.onBoardReady()
        }
        BleLink.onLost = { Events.onLost() }
    }
}
