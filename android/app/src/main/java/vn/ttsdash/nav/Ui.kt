package vn.ttsdash.nav

import android.content.Intent
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.osmdroid.config.Configuration
import org.osmdroid.tileprovider.tilesource.TileSourceFactory
import org.osmdroid.util.BoundingBox
import org.osmdroid.util.GeoPoint
import org.osmdroid.views.MapView
import org.osmdroid.views.overlay.Marker
import org.osmdroid.views.overlay.Polyline

// Bang mau giong iOS
private val IBlue = Color(0xFF007AFF)
private val IGreen = Color(0xFF34C759)
private val IGray = Color(0xFF8E8E93)
private val IOrange = Color(0xFFFF9500)
private val IRed = Color(0xFFFF3B30)
private val IPurple = Color(0xFFAF52DE)

@Composable
fun AppTheme(mode: Int, content: @Composable () -> Unit) {
    val dark = when (mode) { 1 -> false; 2 -> true; else -> isSystemInDarkTheme() }
    val scheme = if (dark) darkColorScheme(
        primary = IBlue, background = Color.Black, surface = Color(0xFF1C1C1E), onBackground = Color.White, onSurface = Color.White,
        surfaceVariant = Color(0xFF2C2C2E), error = IRed,
    ) else lightColorScheme(
        primary = IBlue, background = Color(0xFFF2F2F7), surface = Color.White, onBackground = Color.Black, onSurface = Color.Black,
        surfaceVariant = Color(0xFFE5E5EA), error = IRed,
    )
    MaterialTheme(colorScheme = scheme, content = content)
}

enum class Screen { HOME, NAV, CONNECT, SETTINGS, DEV }

@Composable
fun RootScreen(granted: Boolean, askPermissions: () -> Unit) {
    var screen by remember { mutableStateOf(Screen.HOME) }
    val navigating by NavEngine.isNavigating.collectAsState()
    val view = LocalView.current
    DisposableEffect(navigating) {
        if (navigating && Prefs.keepAwake) view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
    BackHandler(enabled = screen != Screen.HOME) { screen = Screen.HOME }
    Scaffold(containerColor = MaterialTheme.colorScheme.background) { pad ->
        Box(Modifier.fillMaxSize().padding(pad)) {
            if (!granted) {
                PermissionGate(askPermissions)
            } else when (screen) {
                Screen.HOME -> HomeScreen { screen = it }
                Screen.NAV -> NavigateScreen(back = { screen = Screen.HOME })
                Screen.CONNECT -> ConnectScreen(back = { screen = Screen.HOME })
                Screen.SETTINGS -> SettingsScreen(back = { screen = Screen.HOME })
                Screen.DEV -> DevScreen(back = { screen = Screen.HOME })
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
        Text(L("Ứng dụng cần Bluetooth để nói chuyện với board trên xe."), textAlign = TextAlign.Center)
        Spacer(Modifier.height(16.dp))
        Button(onClick = ask) { Text(L("Cấp quyền")) }
        TextButton(onClick = {
            ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:" + ctx.packageName)))
        }) { Text(L("Mở cài đặt")) }
    }
}

// ============================ Man hinh chinh ============================

@Composable
private fun Tile(title: String, symbol: String, color: Color, modifier: Modifier, enabled: Boolean = true, badge: String? = null, onClick: () -> Unit) {
    Column(
        modifier
            .alpha(if (enabled) 1f else 0.5f)
            .clip(RoundedCornerShape(18.dp))
            .background(MaterialTheme.colorScheme.surface)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(14.dp),
    ) {
        Box(
            Modifier.size(52.dp).clip(RoundedCornerShape(14.dp))
                .background(Brush.verticalGradient(listOf(color.copy(alpha = 0.78f), color))),
            contentAlignment = Alignment.Center,
        ) { Text(symbol, color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.SemiBold) }
        Spacer(Modifier.height(10.dp))
        Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)
        Text(badge ?: " ", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = IGray)
    }
}

@Composable
fun HomeScreen(go: (Screen) -> Unit) {
    val ctx = LocalContext.current
    val link by BleLink.link.collectAsState()
    val name by BleLink.boardName.collectAsState()
    val navigating by NavEngine.isNavigating.collectAsState()
    val dest by NavEngine.destination.collectAsState()
    val listenerOn by NotifService.connectedFlow.collectAsState()
    val wifi by WifiLink.ready.collectAsState()
    val unlocked by Prefs.devUnlocked.collectAsState()
    val trial by Prefs.devTrial.collectAsState()
    val bleReady = link == LinkState.READY
    val ready = bleReady || wifi
    var showNeed by remember { mutableStateOf(false) }
    var taps by remember { mutableIntStateOf(0) }
    var lastTap by remember { mutableStateOf(0L) }

    // Bam logo 10 lan lien tiep (moi lan cach nhau duoi 2 giay) de mo Dev mode, giong app iPhone
    val logoTapped: () -> Unit = {
        val now = System.currentTimeMillis()
        taps = if (now - lastTap < 2000) taps + 1 else 1
        lastTap = now
        if (taps >= 10) {
            taps = 0
            if (!Prefs.devUnlocked.value) {
                Prefs.setDevUnlocked(true)
                AppLog.add("APP", "Da bat Dev mode")
                Toast.makeText(ctx, L("Đã bật Dev mode"), Toast.LENGTH_SHORT).show()
            }
            go(Screen.DEV)
        } else if (taps >= 5 && !Prefs.devUnlocked.value) {
            Toast.makeText(ctx, Lf("Còn %d lần nữa để bật Dev mode", 10 - taps), Toast.LENGTH_SHORT).show()
        }
    }

    val statusColor = if (ready) IGreen else if (trial) IOrange else IRed
    val statusTitle = when {
        wifi -> L("Đã kết nối PC giả lập (Wi-Fi)")
        bleReady -> Lf("Đã kết nối %s", name)
        trial -> L("Chế độ dùng thử")
        else -> L("Chưa kết nối board")
    }
    val statusDetail = if (ready) L("Sẵn sàng dẫn đường") else if (trial) L("Không có board, dữ liệu chỉ ghi vào nhật ký") else when (link) {
        LinkState.SCANNING -> L("Đang tìm board gần đây...")
        LinkState.CONNECTING, LinkState.DISCOVERING, LinkState.AUTHENTICATING -> L("Đang kết nối...")
        LinkState.WRONG_PASSWORD -> L("Sai mật khẩu kết nối")
        else -> L("Bật nguồn board rồi bấm Kết nối")
    }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
        // Dau trang: logo tren nen den, goc duoi bo tron
        Box(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(bottomStart = 28.dp, bottomEnd = 28.dp)).background(Color.Black),
            contentAlignment = Alignment.Center,
        ) {
            Image(
                painterResource(R.drawable.logo), contentDescription = null, contentScale = ContentScale.Fit,
                modifier = Modifier.heightIn(max = 190.dp).padding(vertical = 28.dp)
                    .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { logoTapped() },
            )
        }
        Spacer(Modifier.height(16.dp))

        // The trang thai
        Row(
            Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp))
                .background(MaterialTheme.colorScheme.surface).padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(12.dp).clip(CircleShape).background(statusColor))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(statusTitle, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                Text(statusDetail, fontSize = 12.sp, color = IGray)
            }
            if (!ready) {
                Button(
                    onClick = { go(Screen.CONNECT) },
                    colors = ButtonDefaults.buttonColors(containerColor = IRed),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                    modifier = Modifier.defaultMinSize(minHeight = 32.dp),
                ) { Text(L("Kết nối"), fontSize = 14.sp) }
            }
        }

        if (navigating) {
            Spacer(Modifier.height(16.dp))
            Row(
                Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(IBlue)
                    .clickable { go(Screen.NAV) }.padding(14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("➤", color = Color.White, fontSize = 20.sp)
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(L("Đang dẫn đường"), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    Text(dest?.name ?: "", color = Color.White, fontSize = 12.sp, maxLines = 1)
                }
                Text(L("Quay lại bản đồ"), color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            }
        }

        Spacer(Modifier.height(16.dp))
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(L("Dẫn đường"), "➤", IBlue, Modifier.weight(1f)) { if (ready || trial) go(Screen.NAV) else showNeed = true }
                Tile(L("Kết nối board"), "⇄", IGreen, Modifier.weight(1f)) { go(Screen.CONNECT) }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Tile(L("Cài đặt"), "⚙\uFE0E", IGray, Modifier.weight(1f)) { go(Screen.SETTINGS) }
                Tile(L("Tin nhắn & nhạc"), "✉\uFE0E", IOrange, Modifier.weight(1f),
                    badge = if (listenerOn) L("Đã cấp quyền đọc thông báo") else L("Chưa cấp quyền đọc thông báo")) {
                    ctx.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            }
            if (unlocked) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Tile("Dev mode", "⚒\uFE0E", IPurple, Modifier.weight(1f)) { go(Screen.DEV) }
                    Spacer(Modifier.weight(1f))
                }
            }
        }
        Text(
            Lf("Phiên bản %s", BuildConfig.VERSION_NAME), fontSize = 11.sp, color = IGray,
            modifier = Modifier.fillMaxWidth().padding(top = 16.dp), textAlign = TextAlign.Center,
        )
    }

    if (showNeed) {
        AlertDialog(
            onDismissRequest = { showNeed = false },
            title = { Text(L("Chưa kết nối board")) },
            text = { Text(L("Hãy kết nối với board TTS Dash trước khi dùng chức năng dẫn đường.")) },
            confirmButton = { TextButton(onClick = { showNeed = false; go(Screen.CONNECT) }) { Text(L("Kết nối ngay")) } },
            dismissButton = { TextButton(onClick = { showNeed = false }) { Text(L("Để sau")) } },
        )
    }
}

// ============================ Dan duong ============================

@Composable
private fun Glass(modifier: Modifier = Modifier, shape: androidx.compose.ui.graphics.Shape = RoundedCornerShape(12.dp), content: @Composable () -> Unit) {
    Box(modifier.clip(shape).background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f))) { content() }
}

private fun distanceText(m: Double): String = if (m >= 1000) "%.1f km".format(m / 1000) else "${Math.round(m)} m"

@Composable
fun NavigateScreen(back: () -> Unit) {
    val plan by NavEngine.plan.collectAsState()
    val dest by NavEngine.destination.collectAsState()
    val nav by NavEngine.isNavigating.collectAsState()
    val sim by NavEngine.simulate.collectAsState()
    val pk by NavEngine.packet.collectAsState()
    val msg by NavEngine.message.collectAsState()
    val busy by NavEngine.busyRoute.collectAsState()
    val off by NavEngine.offRoute.collectAsState()
    val cur by NavEngine.current.collectAsState()
    val head by NavEngine.heading.collectAsState()
    val fix by Tracker.last.collectAsState()
    val scope = rememberCoroutineScope()

    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<PlaceHit>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var recenter by remember { mutableIntStateOf(0) }

    fun doSearch() {
        val q = query.trim()
        if (q.isEmpty()) return
        searching = true
        NavEngine.message.value = ""
        scope.launch {
            try {
                val near = Tracker.last.value?.ll
                val hits = withContext(Dispatchers.IO) { OsmApi.search(q, near) }
                results = hits
                if (hits.isEmpty()) NavEngine.message.value = Lf("Không tìm thấy kết quả cho \"%s\".", q)
            } catch (e: Exception) {
                results = emptyList()
                NavEngine.message.value = Lf("Lỗi tìm kiếm: %s", e.message ?: "")
            }
            searching = false
        }
    }

    Box(Modifier.fillMaxSize()) {
        OsmMap(plan, dest, cur ?: fix?.ll, head, nav, recenter, Modifier.fillMaxSize())

        Column(Modifier.fillMaxSize().padding(horizontal = 10.dp).padding(top = 6.dp, bottom = 10.dp)) {
            // Thanh tren
            Row(verticalAlignment = Alignment.CenterVertically) {
                Glass(shape = CircleShape, modifier = Modifier.size(44.dp).clickable { back() }) {
                    Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) { Text("‹", fontSize = 28.sp, fontWeight = FontWeight.Bold) }
                }
                Spacer(Modifier.width(8.dp))
                if (nav) {
                    Glass(shape = RoundedCornerShape(50)) {
                        Text(L("Đang dẫn đường"), fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp))
                    }
                } else {
                    Glass(Modifier.weight(1f)) {
                        Row(Modifier.padding(horizontal = 12.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("🔍", fontSize = 16.sp, modifier = Modifier.alpha(0.6f))
                            TextField(
                                value = query, onValueChange = { query = it }, singleLine = true,
                                modifier = Modifier.weight(1f),
                                placeholder = { Text(L("Tìm điểm đến (địa chỉ, quán, địa danh)"), fontSize = 14.sp, maxLines = 1) },
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                                keyboardActions = KeyboardActions(onSearch = { doSearch() }),
                                colors = TextFieldDefaults.colors(
                                    focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent,
                                    focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent,
                                ),
                            )
                            if (searching) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                            else if (query.isNotEmpty()) {
                                Text("✕", fontSize = 16.sp, color = IGray, modifier = Modifier.clickable { query = ""; results = emptyList() }.padding(8.dp))
                            }
                        }
                    }
                }
            }

            // Ket qua tim kiem
            if (results.isNotEmpty() && !nav) {
                Spacer(Modifier.height(8.dp))
                Glass(Modifier.fillMaxWidth().heightIn(max = 280.dp)) {
                    LazyColumn {
                        items(results) { r ->
                            Column(Modifier.fillMaxWidth().clickable {
                                results = emptyList()
                                query = r.name
                                NavEngine.setDestination(r)
                                NavEngine.computeRoute(Tracker.last.value?.ll)
                            }.padding(10.dp)) {
                                Text(r.name.ifEmpty { L("Không tên") }, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                                Text(r.address, fontSize = 12.sp, color = IGray, maxLines = 2)
                            }
                            HorizontalDivider(thickness = 0.5.dp)
                        }
                    }
                }
            }

            Spacer(Modifier.weight(1f))

            // Nut ve vi tri hien tai
            if (!nav) {
                Row(Modifier.fillMaxWidth().padding(bottom = 8.dp), horizontalArrangement = Arrangement.End) {
                    Glass(shape = CircleShape, modifier = Modifier.size(44.dp).clickable { recenter++ }) {
                        Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) { Text("◎", fontSize = 22.sp, color = IBlue) }
                    }
                }
            }

            // Bang duoi
            if (plan != null || msg.isNotEmpty() || busy) {
                Glass(Modifier.fillMaxWidth(), RoundedCornerShape(16.dp)) {
                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (msg.isNotEmpty()) Text(msg, fontSize = 13.sp, color = IGray)
                        if (busy) Text(L("Đang tính đường..."), fontSize = 14.sp)
                        if (nav) {
                            val p = pk
                            if (p != null) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(p.turn.symbol, fontSize = 44.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(56.dp), textAlign = TextAlign.Center)
                                    Spacer(Modifier.width(14.dp))
                                    Column(Modifier.weight(1f)) {
                                        Text(distanceText(p.distanceToTurn.toDouble()), fontSize = 30.sp, fontWeight = FontWeight.Bold)
                                        Text(L(p.turn.label), fontSize = 14.sp, color = IGray)
                                    }
                                    Column(horizontalAlignment = Alignment.End) {
                                        Text(Lf("%d phút", p.etaMinutes), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                                        Text(distanceText(p.remainingMeters.toDouble()), fontSize = 14.sp, color = IGray)
                                    }
                                }
                                Text(if (p.street.isEmpty()) " " else p.street, fontSize = 13.sp, maxLines = 2)
                            } else {
                                Text(L("Đang chờ vị trí GPS..."), fontSize = 14.sp)
                            }
                            if (off) Text(L("Lệch tuyến, đang tính lại..."), fontSize = 13.sp, color = IOrange)
                            Button(onClick = { NavEngine.stop() }, modifier = Modifier.fillMaxWidth(),
                                colors = ButtonDefaults.buttonColors(containerColor = IBlue)) { Text(L("Dừng dẫn đường")) }
                        } else {
                            val p = plan
                            if (p != null) {
                                Text("${distanceText(p.total)} • ${Lf("%d phút", Math.ceil(p.travelTime / 60).toInt())}", fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(Lf("Mô phỏng chạy %d km/h", Prefs.simSpeedKmh.toInt()), fontSize = 14.sp, modifier = Modifier.weight(1f))
                                    Switch(checked = sim, onCheckedChange = { NavEngine.simulate.value = it })
                                }
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Button(onClick = { NavEngine.start() }, enabled = !busy,
                                        colors = ButtonDefaults.buttonColors(containerColor = IBlue)) { Text(L("Bắt đầu dẫn đường")) }
                                    OutlinedButton(onClick = { NavEngine.clearRoute(); query = "" },
                                        border = BorderStroke(1.dp, IRed)) { Text(L("Hủy tuyến"), color = IRed) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Ban do OpenStreetMap (osmdroid): tuyen duong, diem den, vi tri xe; khi dan duong thi xoay theo huong xe. */
@Composable
fun OsmMap(plan: RoutePlan?, dest: PlaceHit?, cur: LL?, heading: Double, nav: Boolean, recenter: Int, modifier: Modifier) {
    val ctx = LocalContext.current
    val st = remember { object { var lastPlan: RoutePlan? = null; var centered = false; var lastRecenter = 0 } }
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
            zoomController.setVisibility(org.osmdroid.views.CustomZoomButtonsController.Visibility.NEVER)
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
            line.outlinePaint.color = android.graphics.Color.rgb(0, 122, 255)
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
            if ((!st.centered || st.lastRecenter != recenter) && cur != null) {
                st.centered = true
                st.lastRecenter = recenter
                m.controller.setZoom(16.0)
                m.controller.setCenter(GeoPoint(cur.lat, cur.lon))
            }
            if (plan != null && plan !== st.lastPlan && plan.displayCoords.size >= 2) {
                st.lastPlan = plan
                try {
                    val bb = BoundingBox.fromGeoPoints(plan.displayCoords.map { GeoPoint(it.lat, it.lon) })
                    m.post { m.zoomToBoundingBox(bb, true, 160) }
                } catch (_: Exception) { }
            }
        }
        m.invalidate()
    })
}

// ============================ Ket noi ============================

@Composable
fun ConnectScreen(back: () -> Unit) {
    val link by BleLink.link.collectAsState()
    val found by BleLink.found.collectAsState()
    val info by BleLink.info.collectAsState()
    val radio by BleLink.radioOn.collectAsState()
    var pw by remember { mutableStateOf("") }

    LaunchedEffect(link) { if (link == LinkState.READY) back() }
    LaunchedEffect(Unit) {
        BleLink.refreshRadio()
        if (link == LinkState.IDLE) BleLink.startScan()
    }

    @Composable
    fun step(t: String) = Text(L(t), fontSize = 14.sp, color = Color.Gray, textAlign = TextAlign.Center)

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Column(Modifier.fillMaxSize().padding(20.dp).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.fillMaxWidth()) {
                Text("‹", color = Color.White, fontSize = 30.sp, modifier = Modifier.clickable { back() }.padding(end = 16.dp))
            }
            Image(painterResource(R.drawable.logo), contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.heightIn(max = 200.dp))
            Text(L("Kết nối board để bắt đầu"), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White)
            if (!radio) {
                step("Bluetooth của điện thoại đang tắt. Hãy bật Bluetooth rồi quay lại đây.")
                Button(onClick = { BleLink.refreshRadio(); BleLink.autoConnectOrScan() }, colors = ButtonDefaults.buttonColors(containerColor = IRed)) { Text(L("Thử lại")) }
            } else when (link) {
                LinkState.WRONG_PASSWORD -> {
                    step("Sai mật khẩu kết nối (mặc định là 0000). Nhập lại:")
                    TextField(value = pw, onValueChange = { pw = it }, singleLine = true, placeholder = { Text(L("Mật khẩu board")) },
                        visualTransformation = PasswordVisualTransformation(), modifier = Modifier.widthIn(max = 260.dp),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
                    Button(onClick = { BleLink.retryAuth(pw) }, enabled = pw.isNotEmpty(), colors = ButtonDefaults.buttonColors(containerColor = IRed)) { Text(L("Thử lại")) }
                }
                LinkState.CONNECTING, LinkState.DISCOVERING, LinkState.AUTHENTICATING, LinkState.READY -> {
                    CircularProgressIndicator(color = Color.White)
                    step(if (link == LinkState.AUTHENTICATING) "Đang xác thực..." else "Đang kết nối tới board...")
                    if (info.isNotEmpty()) Text(info, fontSize = 14.sp, color = Color.Gray, textAlign = TextAlign.Center)
                    OutlinedButton(onClick = { BleLink.disconnect(false) }) { Text(L("Ngắt kết nối"), color = IRed) }
                }
                else -> {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        CircularProgressIndicator(Modifier.size(20.dp), color = Color.White, strokeWidth = 2.dp)
                        Text(L("Đang tìm board TTS Dash gần đây..."), color = Color.White)
                    }
                    if (found.isEmpty()) {
                        step("Bật nguồn board và đưa điện thoại lại gần.")
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            for (b in found) {
                                Row(
                                    Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Color.White.copy(alpha = 0.12f))
                                        .clickable { BleLink.connect(b.device) }.padding(12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text("⇄", color = Color.White, fontSize = 18.sp)
                                    Spacer(Modifier.width(10.dp))
                                    Text(b.name, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                                    Text("${b.rssi} dBm", color = Color.White, fontSize = 12.sp)
                                }
                            }
                        }
                    }
                    TextButton(onClick = { BleLink.startScan() }) { Text(L("Quét lại"), color = IRed) }
                    if (info.isNotEmpty()) Text(info, fontSize = 14.sp, color = Color.Gray, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

// ============================ Cai dat (kieu Form cua iOS) ============================

@Composable
private fun FormSection(header: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    if (header != null) {
        Text(header.uppercase(), fontSize = 12.sp, color = IGray, modifier = Modifier.padding(start = 32.dp, top = 22.dp, bottom = 6.dp))
    } else {
        Spacer(Modifier.height(22.dp))
    }
    Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surface)) { content() }
    if (footer != null) Text(footer, fontSize = 12.sp, color = IGray, modifier = Modifier.padding(horizontal = 32.dp, vertical = 6.dp))
}

@Composable
private fun FormDivider() = HorizontalDivider(Modifier.padding(start = 16.dp), thickness = 0.5.dp, color = IGray.copy(alpha = 0.35f))

@Composable
private fun FormRow(onClick: (() -> Unit)? = null, enabled: Boolean = true, content: @Composable RowScope.() -> Unit) {
    Row(
        Modifier.fillMaxWidth().defaultMinSize(minHeight = 48.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .then(if (onClick != null && enabled) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

@Composable
private fun ToggleRow(label: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) =
    FormRow(enabled = enabled) {
        Text(label, Modifier.weight(1f), fontSize = 16.sp)
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
    }

@Composable
private fun Segmented(options: List<String>, selected: Int, enabled: Boolean = true, onSelect: (Int) -> Unit) {
    Row(
        Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.4f).clip(RoundedCornerShape(9.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant).padding(2.dp),
    ) {
        options.forEachIndexed { i, t ->
            Box(
                Modifier.weight(1f).clip(RoundedCornerShape(8.dp))
                    .background(if (i == selected) MaterialTheme.colorScheme.surface else Color.Transparent)
                    .clickable(enabled = enabled) { onSelect(i) }.padding(vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) { Text(t, fontSize = 14.sp, fontWeight = if (i == selected) FontWeight.SemiBold else FontWeight.Normal) }
        }
    }
}

@Composable
private fun PlainField(value: String, onChange: (String) -> Unit, hint: String, password: Boolean = false, modifier: Modifier = Modifier.fillMaxWidth()) {
    TextField(
        value = value, onValueChange = onChange, singleLine = true, modifier = modifier,
        placeholder = { Text(hint, fontSize = 15.sp, maxLines = 1) },
        visualTransformation = if (password) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
        colors = TextFieldDefaults.colors(
            focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent,
            focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent,
        ),
    )
}

@Composable
fun SettingsScreen(back: () -> Unit) {
    val ctx = LocalContext.current
    val link by BleLink.link.collectAsState()
    val info by BleLink.info.collectAsState()
    val boardName by BleLink.boardName.collectAsState()
    val lang by Prefs.lang.collectAsState()
    val theme by Prefs.theme.collectAsState()
    val bTheme by BleLink.boardTheme.collectAsState()
    val bNotify by BleLink.boardNotify.collectAsState()
    val listenerOn by NotifService.connectedFlow.collectAsState()
    val connected = link == LinkState.READY

    var newName by remember { mutableStateOf("") }
    var newPw by remember { mutableStateOf("") }
    var savedPw by remember { mutableStateOf(Prefs.boardPassword) }
    var avoidC by remember { mutableStateOf(Prefs.avoidCarOnly) }
    var avoidH by remember { mutableStateOf(Prefs.avoidHighway) }
    var avoidT by remember { mutableStateOf(Prefs.avoidToll) }
    var keep by remember { mutableStateOf(Prefs.keepAwake) }

    val statusText = when (link) {
        LinkState.READY -> Lf("Đã kết nối %s", boardName)
        LinkState.SCANNING -> L("Đang quét")
        LinkState.CONNECTING, LinkState.DISCOVERING -> L("Đang kết nối")
        LinkState.AUTHENTICATING -> L("Đang xác thực")
        LinkState.WRONG_PASSWORD -> L("Sai mật khẩu")
        LinkState.IDLE -> L("Chưa kết nối")
    }

    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().padding(vertical = 10.dp, horizontal = 8.dp)) {
            Text("‹", fontSize = 30.sp, color = IBlue, modifier = Modifier.clickable { back() }.padding(horizontal = 12.dp).align(Alignment.CenterStart))
            Text(L("Cài đặt"), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.align(Alignment.Center))
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            FormSection(L("Kết nối board")) {
                FormRow {
                    Text(L("Trạng thái"), Modifier.weight(1f), fontSize = 16.sp)
                    Text(statusText, fontSize = 15.sp, color = if (connected) IGreen else IGray)
                }
                FormDivider()
                if (connected) {
                    FormRow(onClick = { BleLink.disconnect(false) }) { Text(L("Ngắt kết nối"), color = IBlue, fontSize = 16.sp) }
                    FormDivider()
                    FormRow(onClick = { BleLink.disconnect(true) }) { Text(L("Quên board này"), color = IRed, fontSize = 16.sp) }
                } else {
                    FormRow(onClick = { BleLink.refreshRadio(); BleLink.startScan() }) { Text(L("Quét và kết nối lại"), color = IBlue, fontSize = 16.sp) }
                }
                if (info.isNotEmpty()) { FormDivider(); FormRow { Text(info, fontSize = 13.sp, color = IGray) } }
            }

            FormSection(L("Tên thiết bị"), L("Board sẽ tự khởi động lại và quảng bá tên mới. Cần đang kết nối.")) {
                FormRow(enabled = connected) { PlainField(newName, { newName = it }, L("Tên mới (1-20 ký tự không dấu)")) }
                FormDivider()
                FormRow(onClick = { BleLink.setBoardName(newName.trim()) }, enabled = connected && newName.isNotBlank()) {
                    Text(L("Đổi tên thiết bị"), color = IBlue, fontSize = 16.sp)
                }
            }

            FormSection(L("Mật khẩu kết nối"), L("Mặc định 0000. Nếu sửa ô cuối cùng thì lần kết nối sau app dùng mật khẩu đó. Hãy đổi mật khẩu mặc định.")) {
                FormRow(enabled = connected) { PlainField(newPw, { newPw = it }, L("Mật khẩu mới (4-16 ký tự không dấu)"), password = true) }
                FormDivider()
                FormRow(onClick = { BleLink.setBoardPassword(newPw); newPw = "" }, enabled = connected && newPw.isNotEmpty()) {
                    Text(L("Đổi mật khẩu kết nối"), color = IBlue, fontSize = 16.sp)
                }
                FormDivider()
                FormRow {
                    Text(L("Mật khẩu app đang dùng"), Modifier.weight(1f), fontSize = 16.sp)
                    PlainField(savedPw, { savedPw = it; Prefs.boardPassword = it }, "0000", password = true, modifier = Modifier.widthIn(max = 130.dp))
                }
            }

            FormSection(
                L("Dẫn đường"),
                L("Không bắt buộc: bạn có thể thoát app hoặc khóa màn hình, app vẫn chạy nền nhờ dịch vụ nền (có thông báo trên thanh trạng thái), nhận GPS và gửi chỉ dẫn tới board."),
            ) {
                ToggleRow(L("Giữ màn hình sáng khi dẫn đường"), keep) { keep = it; Prefs.keepAwake = it }
            }

            FormSection(
                L("Tuyến đường"),
                L("Tránh đường cấm xe máy: tính đường theo xe máy thay vì ô tô, không đi cao tốc, đường trên cao và những đường chỉ dành cho ô tô. Đường nào bản đồ chưa ghi cấm thì app không biết, nên vẫn phải để ý biển báo. Áp dụng cho lần tính đường tiếp theo (chọn lại đích hoặc dừng rồi dẫn đường lại)."),
            ) {
                ToggleRow(L("Tránh đường cấm xe máy"), avoidC) { avoidC = it; Prefs.avoidCarOnly = it }
                FormDivider()
                if (!avoidC) {      // duong cho xe may thi khong bao gio vao cao toc
                    ToggleRow(L("Tránh đường cao tốc"), avoidH) { avoidH = it; Prefs.avoidHighway = it }
                    FormDivider()
                }
                ToggleRow(L("Tránh trạm thu phí"), avoidT) { avoidT = it; Prefs.avoidToll = it }
            }

            FormSection(L("Giao diện")) {
                FormRow {
                    Text(L("Ngôn ngữ"), Modifier.weight(1f), fontSize = 16.sp)
                    Box(Modifier.width(190.dp)) { Segmented(listOf("Tiếng Việt", "English"), if (lang == "en") 1 else 0) { Prefs.setLang(if (it == 1) "en" else "vi") } }
                }
                FormDivider()
                FormRow {
                    Text(L("Giao diện app"), Modifier.weight(1f), fontSize = 16.sp)
                    Box(Modifier.width(230.dp)) { Segmented(listOf(L("Theo hệ thống"), L("Sáng"), L("Tối")), theme) { Prefs.setTheme(it) } }
                }
                FormDivider()
                FormRow(enabled = connected) {
                    Text(L("Màn hình board"), Modifier.weight(1f), fontSize = 16.sp)
                    Box(Modifier.width(150.dp)) { Segmented(listOf(L("Tối"), L("Sáng")), if (bTheme == 0) 0 else 1, connected) { BleLink.setBoardTheme(it) } }
                }
            }

            FormSection(
                L("Thông báo trên màn hình board"),
                L("Board hiện pop-up tin nhắn (SMS, Messenger, Zalo, Telegram, WhatsApp, Viber…) và cuộc gọi đến có nút Nghe / Từ chối, đồng thời điều khiển nhạc đang phát. App cần quyền đọc thông báo. Android 13 trở lên: nếu hệ thống chặn, vào Cài đặt > Ứng dụng > TTS Dash > ⋮ > Cho phép cài đặt bị hạn chế, rồi cấp lại quyền."),
            ) {
                FormRow {
                    Text(if (listenerOn) L("Đã cấp quyền đọc thông báo") else L("Chưa cấp quyền đọc thông báo"), Modifier.weight(1f), fontSize = 16.sp,
                        color = if (listenerOn) IGreen else IRed)
                }
                FormDivider()
                FormRow(onClick = { ctx.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }) {
                    Text(L("Cấp quyền đọc thông báo và nhạc"), color = IBlue, fontSize = 16.sp)
                }
                FormDivider()
                ToggleRow(L("Cho phép hiện thông báo tin nhắn và cuộc gọi"), bNotify, connected) { BleLink.setBoardNotify(it) }
            }

            FormSection(L("Thông tin")) {
                FormRow {
                    Text(L("Phiên bản"), Modifier.weight(1f), fontSize = 16.sp)
                    Text(BuildConfig.VERSION_NAME, fontSize = 15.sp, color = IGray)
                }
            }
        }
    }
}


// ============================ Dev mode ============================

@Composable
fun DevScreen(back: () -> Unit) {
    val link by BleLink.link.collectAsState()
    val boardName by BleLink.boardName.collectAsState()
    val wifi by WifiLink.ready.collectAsState()
    val wifiStatus by WifiLink.status.collectAsState()
    val trial by Prefs.devTrial.collectAsState()
    val navigating by NavEngine.isNavigating.collectAsState()
    val sim by NavEngine.simulate.collectAsState()

    var host1 by remember { mutableStateOf(Prefs.wifiHost) }
    var host2 by remember { mutableStateOf(Prefs.wifiHost2) }
    var speed by remember { mutableStateOf(Prefs.simSpeedKmh.toFloat()) }
    var logText by remember { mutableStateOf(AppLog.text()) }
    LaunchedEffect(Unit) {
        while (true) {
            logText = AppLog.text()
            kotlinx.coroutines.delay(1000)
        }
    }

    val bleText = when (link) {
        LinkState.READY -> Lf("đã kết nối %s", boardName)
        LinkState.SCANNING -> L("đang quét")
        LinkState.CONNECTING, LinkState.DISCOVERING -> L("đang kết nối")
        LinkState.AUTHENTICATING -> L("đang xác thực")
        LinkState.WRONG_PASSWORD -> L("sai mật khẩu")
        LinkState.IDLE -> L("chưa kết nối")
    }

    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().padding(vertical = 10.dp, horizontal = 8.dp)) {
            Text("‹", fontSize = 30.sp, color = IBlue, modifier = Modifier.clickable { back() }.padding(horizontal = 12.dp).align(Alignment.CenterStart))
            Text("Dev mode", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.align(Alignment.Center))
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            FormSection(
                L("Chế độ dùng thử"),
                L("Bật lên thì mục Dẫn đường mở được dù chưa kết nối board. Dữ liệu vẫn được tính và ghi vào nhật ký nhưng không có nơi nhận."),
            ) {
                ToggleRow(L("Dùng thử khi chưa có board"), trial) { Prefs.setDevTrial(it) }
            }

            FormSection(
                L("Thử nghiệm qua Wi-Fi (bản PC giả lập board)"),
                L("Điện thoại và máy tính dùng chung Wi-Fi, nhập địa chỉ IP hiện trong cửa sổ TTS Dash trên máy tính (cổng 8765). Có thể nhập 2 IP (vd mạng nhà và mạng điện thoại phát ra): app thử cả hai cùng lúc, IP nào thông thì dùng."),
            ) {
                FormRow { PlainField(host1, { host1 = it }, L("IP máy tính 1, vd 192.168.1.20")) }
                FormDivider()
                FormRow { PlainField(host2, { host2 = it }, L("IP máy tính 2 (dự phòng)")) }
                FormDivider()
                if (wifi) {
                    FormRow(onClick = { WifiLink.disconnect() }) { Text(L("Ngắt kết nối Wi-Fi"), color = IRed, fontSize = 16.sp) }
                } else {
                    FormRow(onClick = { WifiLink.connect(host1, host2) }, enabled = host1.isNotBlank() || host2.isNotBlank()) {
                        Text(L("Kết nối qua Wi-Fi"), color = IBlue, fontSize = 16.sp)
                    }
                }
                if (wifiStatus.isNotEmpty()) {
                    FormDivider()
                    FormRow { Text(wifiStatus, fontSize = 12.sp, color = if (wifi) IGreen else IOrange) }
                }
            }

            FormSection(
                L("Thử chỉ đường"),
                L("Bật mô phỏng trong màn hình Dẫn đường (công tắc \"Mô phỏng chạy\" hiện khi đã chọn tuyến). Tốc độ này cũng được gửi tới board và quyết định mức zoom bản đồ."),
            ) {
                FormRow {
                    Column(Modifier.fillMaxWidth()) {
                        Row {
                            Text(L("Tốc độ xe giả lập"), Modifier.weight(1f), fontSize = 16.sp)
                            Text("${speed.toInt()} km/h", fontSize = 16.sp, fontWeight = FontWeight.Bold)
                        }
                        Slider(value = speed, onValueChange = { speed = it; Prefs.simSpeedKmh = it.toInt().toDouble() }, valueRange = 5f..120f)
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (v in listOf(15, 30, 50, 80, 100)) {
                                OutlinedButton(
                                    onClick = { speed = v.toFloat(); Prefs.simSpeedKmh = v.toDouble() },
                                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 10.dp, vertical = 0.dp),
                                    modifier = Modifier.defaultMinSize(minWidth = 1.dp, minHeight = 32.dp),
                                ) { Text("$v", fontSize = 13.sp) }
                            }
                        }
                    }
                }
            }

            FormSection(L("Trạng thái")) {
                DevRow("Bluetooth", bleText)
                FormDivider()
                DevRow("Wi-Fi (PC)", if (wifi) L("đã kết nối") else L("chưa kết nối"))
                FormDivider()
                DevRow(L("Đang dẫn đường"), if (navigating) (if (sim) L("có (mô phỏng)") else L("có")) else L("không"))
                FormDivider()
                DevRow(L("Gói đã gửi"), "${NavEngine.sentTotal}")
            }

            FormSection(L("Nhật ký")) {
                FormRow {
                    Text(
                        logText.lines().takeLast(40).joinToString("\n").ifEmpty { "-" },
                        fontSize = 10.sp, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace, color = IGray,
                    )
                }
            }

            FormSection(null, L("Mở lại bằng cách bấm logo TTS Dash 10 lần liên tục ở màn hình chính.")) {
                FormRow(onClick = {
                    Prefs.setDevTrial(false)
                    Prefs.setDevUnlocked(false)
                    WifiLink.disconnect()
                    back()
                }) { Text(L("Tắt Dev mode"), color = IRed, fontSize = 16.sp) }
            }
        }
    }
}

@Composable
private fun DevRow(a: String, b: String) = FormRow {
    Text(a, Modifier.weight(1f), fontSize = 15.sp)
    Text(b, fontSize = 15.sp, color = IGray, textAlign = TextAlign.End)
}
