package vn.ttsdash.nav

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.util.UUID

enum class LinkState { IDLE, SCANNING, CONNECTING, DISCOVERING, AUTHENTICATING, READY, WRONG_PASSWORD }

class FoundBoard(val device: BluetoothDevice, val name: String, val rssi: Int) {
    val address: String get() = device.address
}

/** Ket noi BLE toi board TTS Dash (vai tro Central). Moi thao tac GATT di qua mot hang doi duy nhat. */
@SuppressLint("MissingPermission")
object BleLink {
    val SERVICE: UUID = UUID.fromString("7d5e0001-6b1c-4c1e-9a52-3f1b2f9c0a10")
    private val NAV: UUID = UUID.fromString("7d5e0002-6b1c-4c1e-9a52-3f1b2f9c0a10")
    private val CONFIG: UUID = UUID.fromString("7d5e0003-6b1c-4c1e-9a52-3f1b2f9c0a10")
    private val EVENT: UUID = UUID.fromString("7d5e0004-6b1c-4c1e-9a52-3f1b2f9c0a10")
    private val ACTION: UUID = UUID.fromString("7d5e0005-6b1c-4c1e-9a52-3f1b2f9c0a10")
    private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())

    private val _link = MutableStateFlow(LinkState.IDLE)
    val link: StateFlow<LinkState> get() = _link
    private val _found = MutableStateFlow<List<FoundBoard>>(emptyList())
    val found: StateFlow<List<FoundBoard>> get() = _found
    private val _boardName = MutableStateFlow("")
    val boardName: StateFlow<String> get() = _boardName
    private val _info = MutableStateFlow("")
    val info: StateFlow<String> get() = _info
    private val _boardTheme = MutableStateFlow(0)
    val boardTheme: StateFlow<Int> get() = _boardTheme
    private val _boardNotify = MutableStateFlow(true)
    val boardNotify: StateFlow<Boolean> get() = _boardNotify
    private val _radioOn = MutableStateFlow(true)
    val radioOn: StateFlow<Boolean> get() = _radioOn

    /** Board gui hanh dong (tra loi / tu choi cuoc goi, dieu khien nhac). */
    @Volatile var onAction: ((ByteArray) -> Unit)? = null
    /** Goi khi da san sang (de gui dong ho, nhac...). */
    @Volatile var onReady: (() -> Unit)? = null
    @Volatile var onLost: (() -> Unit)? = null

    private var gatt: BluetoothGatt? = null
    private var device: BluetoothDevice? = null
    private var navCh: BluetoothGattCharacteristic? = null
    private var cfgCh: BluetoothGattCharacteristic? = null
    private var evCh: BluetoothGattCharacteristic? = null
    private var actCh: BluetoothGattCharacteristic? = null
    private var wantConnected = false
    private var scanning = false
    private var mtu = 23
    private var pendingCmd = 0
    private var pendingPassword: String? = null
    private var firstAttempt = true

    // Hang doi thao tac: dieu khien > su kien > chi duong
    private val control = ArrayDeque<() -> Boolean>()
    private val events = ArrayDeque<ByteArray>()
    private val navQ = ArrayDeque<ByteArray>()
    private var busy = false
    private var busySince = 0L

    fun init(ctx: Context) {
        app = ctx.applicationContext
    }

    private fun adapter(): BluetoothAdapter? =
        (app.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    fun refreshRadio() { _radioOn.value = adapter()?.isEnabled == true }

    val maxWrite: Int get() = if (mtu > 23) min(mtu - 3, 244) else 20
    private fun min(a: Int, b: Int) = if (a < b) a else b
    val hasBacklog: Boolean get() = synchronized(this) { navQ.isNotEmpty() || events.isNotEmpty() }
    val isReady: Boolean get() = _link.value == LinkState.READY

    // ---- Quet / ket noi ----

    fun startScan() {
        val sc = adapter()?.bluetoothLeScanner ?: run { refreshRadio(); return }
        stopScan()
        _found.value = emptyList()
        _info.value = ""
        if (_link.value == LinkState.IDLE || _link.value == LinkState.SCANNING) _link.value = LinkState.SCANNING
        val filters = listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(SERVICE)).build())
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        try {
            sc.startScan(filters, settings, scanCb)
            scanning = true
        } catch (e: Exception) {
            _info.value = Lf("Không kết nối được: %s", e.message ?: "")
        }
    }

    fun stopScan() {
        if (!scanning) return
        scanning = false
        try { adapter()?.bluetoothLeScanner?.stopScan(scanCb) } catch (_: Exception) { }
    }

    private val scanCb = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val name = result.scanRecord?.deviceName ?: result.device.name ?: "TTS Dash"
            val item = FoundBoard(result.device, name, result.rssi)
            val cur = _found.value.toMutableList()
            val i = cur.indexOfFirst { it.address == item.address }
            if (i >= 0) cur[i] = item else cur.add(item)
            _found.value = cur
            if (Prefs.lastBoard == item.address && _link.value == LinkState.SCANNING) connect(item.device)
        }

        override fun onScanFailed(errorCode: Int) {
            scanning = false
            _info.value = Lf("Không kết nối được: %s", "scan $errorCode")
        }
    }

    /** Mo app: co board da luu thi ket noi luon, khong thi quet. */
    fun autoConnectOrScan() {
        val ad = adapter() ?: return
        refreshRadio()
        if (!ad.isEnabled) return
        if (_link.value != LinkState.IDLE) return
        val last = Prefs.lastBoard
        if (last.isNotEmpty()) {
            try { connect(ad.getRemoteDevice(last)); return } catch (_: Exception) { }
        }
        startScan()
    }

    fun connect(d: BluetoothDevice) {
        stopScan()
        device = d
        wantConnected = true
        firstAttempt = true
        _link.value = LinkState.CONNECTING
        _info.value = ""
        openGatt(false)
    }

    private fun openGatt(auto: Boolean) {
        val d = device ?: return
        closeGatt()
        gatt = if (Build.VERSION.SDK_INT >= 23) d.connectGatt(app, auto, cb, BluetoothDevice.TRANSPORT_LE)
        else d.connectGatt(app, auto, cb)
    }

    private fun closeGatt() {
        try { gatt?.disconnect() } catch (_: Exception) { }
        try { gatt?.close() } catch (_: Exception) { }
        gatt = null
        navCh = null; cfgCh = null; evCh = null; actCh = null
        synchronized(this) { control.clear(); events.clear(); navQ.clear(); busy = false }
    }

    fun disconnect(forget: Boolean) {
        wantConnected = false
        if (forget) Prefs.lastBoard = ""
        stopScan()
        closeGatt()
        _link.value = LinkState.IDLE
        _boardName.value = ""
    }

    private val retryRunnable = Runnable {
        if (wantConnected && adapter()?.isEnabled == true) {
            _link.value = LinkState.CONNECTING
            openGatt(true)   // autoConnect: he thong cho den khi board xuat hien lai
        }
    }

    private fun scheduleRetry() {
        main.removeCallbacks(retryRunnable)
        main.postDelayed(retryRunnable, 1500)
    }

    // ---- Callback GATT ----

    private val cb = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            main.post {
                if (g !== gatt) { try { g.close() } catch (_: Exception) { }; return@post }
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    Prefs.lastBoard = g.device.address
                    _boardName.value = g.device.name ?: "TTS Dash"
                    _link.value = LinkState.DISCOVERING
                    mtu = 23
                    try { g.requestMtu(247) } catch (_: Exception) { g.discoverServices() }
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    val wasReady = _link.value == LinkState.READY
                    try { g.close() } catch (_: Exception) { }
                    gatt = null
                    navCh = null; cfgCh = null; evCh = null; actCh = null
                    synchronized(this@BleLink) { control.clear(); events.clear(); navQ.clear(); busy = false }
                    if (wasReady) onLost?.invoke()
                    if (wantConnected) {
                        if (firstAttempt && status != 0) _info.value = Lf("Không kết nối được: %s", "status $status")
                        firstAttempt = false
                        _link.value = LinkState.CONNECTING
                        scheduleRetry()
                    } else {
                        _link.value = LinkState.IDLE
                    }
                }
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, m: Int, status: Int) {
            main.post {
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = m
                try { g.discoverServices() } catch (_: Exception) { }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                val svc = g.getService(SERVICE)
                if (svc == null) {
                    _info.value = L("Thiết bị này không phải board TTS Dash.")
                    return@post
                }
                navCh = svc.getCharacteristic(NAV)
                cfgCh = svc.getCharacteristic(CONFIG)
                evCh = svc.getCharacteristic(EVENT)
                actCh = svc.getCharacteristic(ACTION)
                if (navCh == null || cfgCh == null) {
                    _info.value = L("Thiếu characteristic trên board (firmware cũ?).")
                    return@post
                }
                authenticate()
            }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post {
                if (c.uuid == CONFIG) {
                    if (status != BluetoothGatt.GATT_SUCCESS) {
                        _info.value = Lf("Không kết nối được: %s", "write $status")
                    } else {
                        if (pendingCmd == 0x12) {
                            pendingPassword?.let { Prefs.boardPassword = it }
                            pendingPassword = null
                            _info.value = L("Đã đổi mật khẩu kết nối.")
                        }
                        if (pendingCmd != 0x15) enqueueControl { readConfig() }
                    }
                }
                opDone()
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            main.post { opDone() }
        }

        @Deprecated("old overload")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            @Suppress("DEPRECATION") val v = c.value ?: ByteArray(0)
            main.post { handleRead(c, v, status) }
        }

        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
            main.post { handleRead(c, value, status) }
        }

        @Deprecated("old overload")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION") val v = c.value ?: return
            handleChanged(c, v)
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            handleChanged(c, value)
        }
    }

    private fun handleChanged(c: BluetoothGattCharacteristic, v: ByteArray) {
        if (c.uuid == ACTION) main.post { onAction?.invoke(v) }
    }

    private fun handleRead(c: BluetoothGattCharacteristic, b: ByteArray, status: Int) {
        if (c.uuid == CONFIG && status == BluetoothGatt.GATT_SUCCESS && b.size >= 3) {
            _boardTheme.value = b[1].toInt() and 0xFF
            _boardNotify.value = b[2].toInt() != 0
            if (b[0].toInt() == 1) {
                if (_link.value != LinkState.READY) {
                    _link.value = LinkState.READY
                    onReady?.invoke()
                }
            } else if (_link.value == LinkState.AUTHENTICATING) {
                _link.value = LinkState.WRONG_PASSWORD
            }
        }
        opDone()
    }

    // ---- Xac thuc / cau hinh ----

    fun authenticate() {
        val c = cfgCh ?: return
        _link.value = LinkState.AUTHENTICATING
        actCh?.let { enableNotify(it) }
        // 0x15 = day la Android (khong can xac thuc), roi moi gui mat khau
        enqueueControl { writeConfig(c, byteArrayOf(0x15, 1)) }
        enqueueControl { writeConfig(c, byteArrayOf(0x10) + Prefs.boardPassword.toByteArray(Charsets.UTF_8)) }
    }

    fun retryAuth(newPassword: String) {
        Prefs.boardPassword = newPassword
        authenticate()
    }

    private fun writeConfig(c: BluetoothGattCharacteristic, data: ByteArray): Boolean {
        pendingCmd = data[0].toInt() and 0xFF
        return writeChar(c, data, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT)
    }

    private fun readConfig(): Boolean {
        val g = gatt ?: return false
        val c = cfgCh ?: return false
        return try { g.readCharacteristic(c) } catch (_: Exception) { false }
    }

    private fun enableNotify(c: BluetoothGattCharacteristic) {
        enqueueControl {
            val g = gatt
            if (g == null) false else {
                try {
                    g.setCharacteristicNotification(c, true)
                    val d = c.getDescriptor(CCCD)
                    if (d == null) false else if (Build.VERSION.SDK_INT >= 33) {
                        g.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == BluetoothGatt.GATT_SUCCESS
                    } else {
                        @Suppress("DEPRECATION") run {
                            d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                            g.writeDescriptor(d)
                        }
                    }
                } catch (_: Exception) { false }
            }
        }
    }

    private fun sendConfig(cmd: Int, payload: ByteArray) {
        if (!isReady) return
        val c = cfgCh ?: return
        enqueueControl { writeConfig(c, byteArrayOf(cmd.toByte()) + payload) }
    }

    fun setBoardName(name: String) {
        val a = name.toByteArray(Charsets.UTF_8)
        if (a.size !in 1..20 || a.any { (it.toInt() and 0xFF) !in 0x20..0x7E }) {
            _info.value = L("Tên phải gồm 1 đến 20 ký tự không dấu."); return
        }
        _info.value = L("Đã gửi tên mới. Board sẽ khởi động lại, app tự kết nối lại.")
        sendConfig(0x11, a)
    }

    fun setBoardPassword(pw: String) {
        val a = pw.toByteArray(Charsets.UTF_8)
        if (a.size !in 4..16 || a.any { (it.toInt() and 0xFF) !in 0x20..0x7E }) {
            _info.value = L("Mật khẩu phải gồm 4 đến 16 ký tự không dấu."); return
        }
        pendingPassword = pw
        sendConfig(0x12, a)
    }

    fun setBoardTheme(v: Int) {
        _boardTheme.value = v
        _info.value = L("Board sẽ khởi động lại để đổi giao diện.")
        sendConfig(0x13, byteArrayOf(if (v == 0) 0 else 1))
    }

    fun setBoardNotify(on: Boolean) {
        _boardNotify.value = on
        sendConfig(0x14, byteArrayOf(if (on) 1 else 0))
    }

    // ---- Hang doi thao tac ----

    private fun writeChar(c: BluetoothGattCharacteristic, data: ByteArray, type: Int): Boolean {
        val g = gatt ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= 33) {
                g.writeCharacteristic(c, data, type) == BluetoothGatt.GATT_SUCCESS
            } else {
                @Suppress("DEPRECATION") run {
                    c.writeType = type
                    c.value = data
                    g.writeCharacteristic(c)
                }
            }
        } catch (_: Exception) { false }
    }

    private fun enqueueControl(op: () -> Boolean) {
        synchronized(this) { control.addLast(op) }
        pump()
    }

    /** Goi chi duong / ban do. Nghen thi bo goi cu. */
    fun sendNav(data: ByteArray) {
        if (!isReady) return
        synchronized(this) {
            if (data.isNotEmpty() && data[0].toInt() == 0) navQ.clear()
            else if (navQ.size > 30) navQ.clear()
            navQ.addLast(data)
        }
        pump()
    }

    /** Su kien (thong bao, nhac, dong ho). Khong bo goi, chi gioi han 60 goi cho. */
    fun sendEvent(data: ByteArray) {
        if (!isReady || evCh == null) return
        synchronized(this) {
            if (events.size >= 60) events.removeFirst()
            events.addLast(data)
        }
        pump()
    }

    private fun opDone() {
        synchronized(this) { busy = false }
        pump()
    }

    private fun pump() {
        main.post { pumpMain() }
    }

    private fun pumpMain() {
        while (true) {
            var op: (() -> Boolean)? = null
            var ev: ByteArray? = null
            var nav: ByteArray? = null
            synchronized(this) {
                if (busy && System.currentTimeMillis() - busySince > 3000) busy = false   // thao tac treo: giai phong
                if (busy) return
                when {
                    control.isNotEmpty() -> op = control.removeFirst()
                    events.isNotEmpty() && _link.value == LinkState.READY -> ev = events.removeFirst()
                    navQ.isNotEmpty() && _link.value == LinkState.READY -> nav = navQ.removeFirst()
                    else -> return
                }
                busy = true
                busySince = System.currentTimeMillis()
            }
            val ok = when {
                op != null -> op!!.invoke()
                ev != null -> evCh?.let { writeChar(it, ev!!, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE) } ?: false
                nav != null -> navCh?.let { writeChar(it, nav!!, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE) } ?: false
                else -> false
            }
            if (ok) return          // cho callback hoan tat roi pump tiep
            synchronized(this) { busy = false }   // that bai: bo thao tac nay, lam tiep
        }
    }
}
