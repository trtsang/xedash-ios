package vn.ttsdash.nav

import android.content.Intent
import android.provider.Settings
import android.view.WindowManager
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.ui.viewinterop.AndroidView
import org.osmdroid.config.Configuration
import org.osmdroid.tileprovider.tilesource.TileSourceFactory
import org.osmdroid.util.BoundingBox
import org.osmdroid.util.GeoPoint
import org.osmdroid.views.MapView
import org.osmdroid.views.overlay.Marker
import org.osmdroid.views.overlay.Polyline
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun AppTheme(mode: Int, content: @Composable () -> Unit) {
    val dark = when (mode) { 1 -> false; 2 -> true; else -> isSystemInDarkTheme() }
    MaterialTheme(colorScheme = if (dark) darkColorScheme() else lightColorScheme(), content = content)
}

@Composable
fun RootScreen(granted: Boolean, askPermissions: () -> Unit) {
    var tab by remember { mutableIntStateOf(0) }
    val keepAwake by NavEngine.isNavigating.collectAsState()
    val view = LocalView.current
    DisposableEffect(keepAwake) {
        val on = keepAwake && Prefs.keepAwake
        if (on) view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
    Scaffold(
        bottomBar = {
            NavigationBar {
                NavigationBarItem(selected = tab == 0, onClick = { tab = 0 }, icon = { Text("🧭") }, label = { Text(L("Dẫn đường")) })
                NavigationBarItem(selected = tab == 1, onClick = { tab = 1 }, icon = { Text("🔗") }, label = { Text(L("Kết nối board")) })
                NavigationBarItem(selected = tab == 2, onClick = { tab = 2 }, icon = { Text("⚙") }, label = { Text(L("Cài đặt")) })
            }
        },
    ) { pad ->
        Surface(Modifier.fillMaxSize().padding(pad)) {
            if (!granted) {
                PermissionGate(askPermissions)
            } else when (tab) {
                0 -> NavigateScreen(goConnect = { tab = 1 })
                1 -> ConnectScreen()
                else -> SettingsScreen()
            }
        }
    }
}

@Composable
fun PermissionGate(ask: () -> Unit) {
    val ctx = LocalContext.current
    Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(L("Cấp quyền Bluetooth và vị trí"), fontSize = 20.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(8.dp))
        Text(L("Ứng dụng cần Bluetooth để nói chuyện với board trên xe."))
        Spacer(Modifier.height(16.dp))
        Button(onClick = ask) { Text(L("Cấp quyền")) }
        TextButton(onClick = {
            ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + ctx.packageName)))
        }) { Text(L("Mở cài đặt")) }
    }
}

// ============================ Dan duong ============================

@Composable
fun NavigateScreen(goConnect: () -> Unit) {
    val link by BleLink.link.collectAsState()
    val plan by NavEngine.plan.collectAsState()
    val dest by NavEngine.destination.collectAsState()
    val nav by NavEngine.isNavigating.collectAsState()
    val sim by NavEngine.simulate.collectAsState()
    val pk by NavEngine.packet.collectAsState()
    val msg by NavEngine.message.collectAsState()
    val busy by NavEngine.busyRoute.collectAsState()
    val cur by NavEngine.current.collectAsState()
    val head by NavEngine.heading.collectAsState()
    val fix by Tracker.last.collectAsState()
    val scope = rememberCoroutineScope()

    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<PlaceHit>>(emptyList()) }
    var searchMsg by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var askedConnect by remember { mutableStateOf(false) }

    fun doSearch() {
        val q = query.trim()
        if (q.isEmpty()) return
        searching = true
        searchMsg = ""
        scope.launch {
            try {
                val near = Tracker.last.value?.ll
                val hits = withContext(Dispatchers.IO) { OsmApi.search(q, near) }
                results = hits
                if (hits.isEmpty()) searchMsg = Lf("Không tìm thấy kết quả cho \"%s\".", q)
            } catch (e: Exception) {
                results = emptyList()
                searchMsg = Lf("Lỗi tìm kiếm: %s", e.message ?: "")
            }
            searching = false
        }
    }

    Box(Modifier.fillMaxSize()) {
        OsmMap(plan, dest, cur ?: fix?.ll, head, nav, Modifier.fillMaxSize())

        Column(Modifier.fillMaxWidth().padding(10.dp)) {
            if (link != LinkState.READY && !askedConnect) {
                Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer)) {
                    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(L("Chưa kết nối board"), Modifier.weight(1f))
                        TextButton(onClick = goConnect) { Text(L("Kết nối ngay")) }
                        TextButton(onClick = { askedConnect = true }) { Text(L("Để sau")) }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
            if (!nav) {
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(8.dp)) {
                        OutlinedTextField(
                            value = query, onValueChange = { query = it }, singleLine = true,
                            modifier = Modifier.fillMaxWidth(),
                            placeholder = { Text(L("Tìm điểm đến (địa chỉ, quán, địa danh)")) },
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(onSearch = { doSearch() }),
                            trailingIcon = { TextButton(onClick = { doSearch() }) { Text(if (searching) "…" else "🔍") } },
                        )
                        if (searchMsg.isNotEmpty()) Text(searchMsg, color = MaterialTheme.colorScheme.error, fontSize = 13.sp, modifier = Modifier.padding(4.dp))
                        if (results.isNotEmpty()) {
                            LazyColumn(Modifier.height((results.size.coerceAtMost(4) * 62).dp)) {
                                items(results) { r ->
                                    Column(Modifier.fillMaxWidth().clickable {
                                        results = emptyList()
                                        query = r.name
                                        NavEngine.setDestination(r)
                                        NavEngine.computeRoute(Tracker.last.value?.ll)
                                    }.padding(8.dp)) {
                                        Text(r.name.ifEmpty { L("Không tên") }, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                        Text(r.address, fontSize = 12.sp, maxLines = 1)
                                    }
                                    HorizontalDivider()
                                }
                            }
                        }
                    }
                }
            }
            if (nav) {
                val p = pk
                Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer)) {
                    Column(Modifier.padding(14.dp)) {
                        if (p != null) {
                            Text(L(p.turn.label), fontSize = 24.sp, fontWeight = FontWeight.Bold)
                            Text("${p.distanceToTurn} m  •  ${p.street}", fontSize = 16.sp)
                            Text(Lf("%d phút", p.etaMinutes) + "  •  ${"%.1f".format(p.remainingMeters / 1000.0)} km", fontSize = 14.sp)
                        } else {
                            Text(L("Đang chờ vị trí GPS..."))
                        }
                    }
                }
            }
        }

        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(10.dp)) {
            if (msg.isNotEmpty()) {
                Card(Modifier.fillMaxWidth()) { Text(msg, Modifier.padding(10.dp), fontSize = 13.sp) }
                Spacer(Modifier.height(6.dp))
            }
            val p = plan
            if (p != null) {
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(12.dp)) {
                        if (!nav) {
                            Text(dest?.name ?: L("Đích"), fontWeight = FontWeight.Bold, fontSize = 18.sp, maxLines = 1)
                            Text(Lf("%s • %d phút", "%.1f km".format(p.total / 1000.0), (p.travelTime / 60).toInt()), fontSize = 14.sp)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Switch(checked = sim, onCheckedChange = { NavEngine.simulate.value = it })
                                Spacer(Modifier.width(8.dp))
                                Text(Lf("Mô phỏng chạy %d km/h", Prefs.simSpeedKmh.toInt()), fontSize = 13.sp)
                            }
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Button(onClick = { NavEngine.start() }, enabled = !busy, modifier = Modifier.weight(1f)) { Text(L("Bắt đầu dẫn đường")) }
                                OutlinedButton(onClick = { NavEngine.clearRoute(); query = "" }) { Text(L("Hủy tuyến")) }
                            }
                        } else {
                            Button(onClick = { NavEngine.stop() }, modifier = Modifier.fillMaxWidth()) { Text(L("Dừng dẫn đường")) }
                        }
                    }
                }
            } else if (busy) {
                Card(Modifier.fillMaxWidth()) { Text(L("Đang tính đường..."), Modifier.padding(12.dp)) }
            }
        }
    }
}

// ============================ Ket noi ============================

@Composable
fun ConnectScreen() {
    val link by BleLink.link.collectAsState()
    val found by BleLink.found.collectAsState()
    val name by BleLink.boardName.collectAsState()
    val info by BleLink.info.collectAsState()
    val radio by BleLink.radioOn.collectAsState()
    var pw by remember { mutableStateOf("") }

    Column(Modifier.fillMaxSize().padding(16.dp).verticalScroll(rememberScrollState())) {
        Text(L("Kết nối board"), fontSize = 22.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(12.dp))
        if (!radio) {
            Text(L("Bluetooth của điện thoại đang tắt. Hãy bật Bluetooth rồi quay lại đây."), color = MaterialTheme.colorScheme.error)
            Spacer(Modifier.height(8.dp))
            Button(onClick = { BleLink.refreshRadio(); BleLink.autoConnectOrScan() }) { Text(L("Thử lại")) }
            return@Column
        }
        val statusText = when (link) {
            LinkState.READY -> Lf("Đã kết nối %s", name)
            LinkState.SCANNING -> L("Đang tìm board TTS Dash gần đây...")
            LinkState.CONNECTING, LinkState.DISCOVERING -> L("Đang kết nối tới board...")
            LinkState.AUTHENTICATING -> L("Đang xác thực...")
            LinkState.WRONG_PASSWORD -> L("Sai mật khẩu kết nối (mặc định là 0000). Nhập lại:")
            LinkState.IDLE -> L("Bật nguồn board rồi bấm Kết nối")
        }
        Text(statusText, fontSize = 16.sp)
        if (info.isNotEmpty()) Text(info, fontSize = 13.sp, color = MaterialTheme.colorScheme.secondary)
        Spacer(Modifier.height(12.dp))

        when (link) {
            LinkState.WRONG_PASSWORD -> {
                OutlinedTextField(value = pw, onValueChange = { pw = it }, singleLine = true, label = { Text(L("Mật khẩu board")) },
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { BleLink.retryAuth(pw) }) { Text(L("Thử lại")) }
                    OutlinedButton(onClick = { BleLink.disconnect(false) }) { Text(L("Ngắt kết nối")) }
                }
            }
            LinkState.READY -> {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { BleLink.disconnect(false) }) { Text(L("Ngắt kết nối")) }
                    OutlinedButton(onClick = { BleLink.disconnect(true) }) { Text(L("Quên board này")) }
                }
            }
            else -> {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = { BleLink.startScan() }) { Text(if (link == LinkState.SCANNING) L("Quét lại") else L("Quét")) }
                    if (link != LinkState.IDLE) OutlinedButton(onClick = { BleLink.disconnect(false) }) { Text(L("Ngắt kết nối")) }
                }
            }
        }
        Spacer(Modifier.height(16.dp))
        if (link == LinkState.SCANNING || (found.isNotEmpty() && link == LinkState.IDLE)) {
            for (b in found) {
                Card(Modifier.fillMaxWidth().padding(vertical = 4.dp).clickable { BleLink.connect(b.device) }) {
                    Row(Modifier.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(b.name, fontWeight = FontWeight.SemiBold)
                            Text("${b.address}  •  ${b.rssi} dBm", fontSize = 12.sp)
                        }
                        Text(L("Kết nối"))
                    }
                }
            }
        }
    }
}

// ============================ Cai dat ============================

@Composable
private fun Section(title: String, content: @Composable () -> Unit) {
    Spacer(Modifier.height(18.dp))
    Text(title, fontWeight = FontWeight.Bold, fontSize = 15.sp, color = MaterialTheme.colorScheme.primary)
    Spacer(Modifier.height(6.dp))
    content()
}

@Composable
private fun SwitchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked = checked, onCheckedChange = onChange)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen() {
    val ctx = LocalContext.current
    val link by BleLink.link.collectAsState()
    val info by BleLink.info.collectAsState()
    val lang by Prefs.lang.collectAsState()
    val theme by Prefs.theme.collectAsState()
    val bTheme by BleLink.boardTheme.collectAsState()
    val bNotify by BleLink.boardNotify.collectAsState()
    val ready = link == LinkState.READY

    var newName by remember { mutableStateOf("") }
    var newPw by remember { mutableStateOf("") }
    var avoidH by remember { mutableStateOf(Prefs.avoidHighway) }
    var avoidT by remember { mutableStateOf(Prefs.avoidToll) }
    var keep by remember { mutableStateOf(Prefs.keepAwake) }
    val listenerOn = NotifService.connected

    Column(Modifier.fillMaxSize().padding(16.dp).verticalScroll(rememberScrollState())) {
        Text(L("Cài đặt"), fontSize = 22.sp, fontWeight = FontWeight.Bold)

        Section(L("Giao diện")) {
            Text(L("Ngôn ngữ"))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = lang == "vi", onClick = { Prefs.setLang("vi") }, label = { Text("Tiếng Việt") })
                FilterChip(selected = lang == "en", onClick = { Prefs.setLang("en") }, label = { Text("English") })
            }
            Spacer(Modifier.height(6.dp))
            Text(L("Giao diện app"))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = theme == 0, onClick = { Prefs.setTheme(0) }, label = { Text(L("Theo hệ thống")) })
                FilterChip(selected = theme == 1, onClick = { Prefs.setTheme(1) }, label = { Text(L("Sáng")) })
                FilterChip(selected = theme == 2, onClick = { Prefs.setTheme(2) }, label = { Text(L("Tối")) })
            }
            SwitchRow(L("Giữ màn hình sáng khi dẫn đường"), keep) { keep = it; Prefs.keepAwake = it }
        }

        Section(L("Tuyến đường")) {
            SwitchRow(L("Tránh đường cao tốc"), avoidH) { avoidH = it; Prefs.avoidHighway = it }
            SwitchRow(L("Tránh trạm thu phí"), avoidT) { avoidT = it; Prefs.avoidToll = it }
            Text(L("Áp dụng cho lần tính đường tiếp theo. Nếu không có đường nào tránh được thì app dùng đường thường và báo trên màn hình."), fontSize = 12.sp)
        }

        Section(L("Thông báo trên màn hình board")) {
            Text(L("Board hiện pop-up tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) và cuộc gọi đến có nút Nghe / Từ chối, đồng thời điều khiển nhạc đang phát. App cần quyền đọc thông báo."), fontSize = 12.sp)
            Spacer(Modifier.height(6.dp))
            Text(if (listenerOn) L("Đã cấp quyền đọc thông báo") else L("Chưa cấp quyền đọc thông báo"),
                color = if (listenerOn) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
            Button(onClick = {
                ctx.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }) { Text(L("Cấp quyền đọc thông báo và nhạc")) }
            Spacer(Modifier.height(6.dp))
            Text(L("Android 13 trở lên: nếu hệ thống chặn, vào Cài đặt > Ứng dụng > TTS Dash > ⋮ > Cho phép cài đặt bị hạn chế, rồi cấp lại quyền đọc thông báo."), fontSize = 12.sp)
            if (ready) SwitchRow(L("Cho phép hiện thông báo tin nhắn và cuộc gọi"), bNotify) { BleLink.setBoardNotify(it) }
        }

        Section(L("Màn hình board")) {
            if (!ready) {
                Text(L("Chưa kết nối board"))
            } else {
                Text(L("Giao diện"))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = bTheme == 0, onClick = { BleLink.setBoardTheme(0) }, label = { Text(L("Tối")) })
                    FilterChip(selected = bTheme != 0, onClick = { BleLink.setBoardTheme(1) }, label = { Text(L("Sáng")) })
                }
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(value = newName, onValueChange = { newName = it }, singleLine = true,
                    label = { Text(L("Tên mới (1-20 ký tự không dấu)")) }, modifier = Modifier.fillMaxWidth())
                OutlinedButton(onClick = { BleLink.setBoardName(newName.trim()) }) { Text(L("Đổi tên thiết bị")) }
                Text(L("Board sẽ tự khởi động lại và quảng bá tên mới. Cần đang kết nối."), fontSize = 12.sp)
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(value = newPw, onValueChange = { newPw = it }, singleLine = true,
                    label = { Text(L("Mật khẩu mới (4-16 ký tự không dấu)")) }, modifier = Modifier.fillMaxWidth(),
                    visualTransformation = PasswordVisualTransformation())
                OutlinedButton(onClick = { BleLink.setBoardPassword(newPw) }) { Text(L("Đổi mật khẩu kết nối")) }
                Text(L("Mặc định 0000. Hãy đổi mật khẩu mặc định."), fontSize = 12.sp)
            }
            if (info.isNotEmpty()) Text(info, fontSize = 13.sp, color = MaterialTheme.colorScheme.secondary)
        }

        Section(L("Thông tin")) {
            Text(Lf("Phiên bản %s", BuildConfig.VERSION_NAME))
        }
        Spacer(Modifier.height(24.dp))
    }
}


/** Ban do OpenStreetMap (osmdroid): tuyen duong, diem den, vi tri xe; khi dan duong thi xoay theo huong xe. */
@Composable
fun OsmMap(plan: RoutePlan?, dest: PlaceHit?, cur: LL?, heading: Double, nav: Boolean, modifier: Modifier) {
    val ctx = LocalContext.current
    val st = remember { object { var lastPlan: RoutePlan? = null; var centered = false } }
    val map = remember {
        val conf = Configuration.getInstance()
        conf.userAgentValue = ctx.packageName
        val dir = java.io.File(ctx.cacheDir, "osmdroid")
        conf.osmdroidBasePath = dir
        conf.osmdroidTileCache = java.io.File(dir, "tiles")
        MapView(ctx).apply {
            setTileSource(TileSourceFactory.MAPNIK)
            setMultiTouchControls(true)
            isTilesScaledToDpi = true
            controller.setZoom(15.0)
            controller.setCenter(GeoPoint(10.7769, 106.7009))
        }
    }
    DisposableEffect(Unit) {
        map.onResume()
        onDispose { map.onPause(); map.onDetach() }
    }
    AndroidView(modifier = modifier, factory = { map }, update = { m ->
        m.overlays.clear()
        if (plan != null && plan.displayCoords.size >= 2) {
            val line = Polyline()
            line.setPoints(plan.displayCoords.map { GeoPoint(it.lat, it.lon) })
            line.outlinePaint.color = android.graphics.Color.rgb(30, 136, 229)
            line.outlinePaint.strokeWidth = 14f
            m.overlays.add(line)
        }
        if (dest != null) {
            val mk = Marker(m)
            mk.position = GeoPoint(dest.loc.lat, dest.loc.lon)
            mk.title = dest.name
            mk.setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_BOTTOM)
            m.overlays.add(mk)
        }
        if (cur != null) {
            val me = Marker(m)
            me.position = GeoPoint(cur.lat, cur.lon)
            me.icon = androidx.core.content.ContextCompat.getDrawable(ctx, android.R.drawable.ic_menu_mylocation)
            me.setAnchor(Marker.ANCHOR_CENTER, Marker.ANCHOR_CENTER)
            me.setInfoWindow(null)
            m.overlays.add(me)
        }
        if (nav && cur != null) {
            m.controller.setZoom(18.0)
            m.controller.setCenter(GeoPoint(cur.lat, cur.lon))
            m.mapOrientation = (-heading).toFloat()
        } else {
            m.mapOrientation = 0f
            if (!st.centered && cur != null) {
                st.centered = true
                m.controller.setZoom(15.0)
                m.controller.setCenter(GeoPoint(cur.lat, cur.lon))
            }
            if (plan != null && plan !== st.lastPlan && plan.displayCoords.size >= 2) {
                st.lastPlan = plan
                try {
                    val bb = BoundingBox.fromGeoPoints(plan.displayCoords.map { GeoPoint(it.lat, it.lon) })
                    m.post { m.zoomToBoundingBox(bb, true, 120) }
                } catch (_: Exception) { }
            }
        }
        m.invalidate()
    })
}
