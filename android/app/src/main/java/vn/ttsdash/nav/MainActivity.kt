package vn.ttsdash.nav

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.key
import androidx.core.content.ContextCompat

class MainActivity : ComponentActivity() {
    private fun needed(): Array<String> {
        val l = ArrayList<String>()
        l.add(Manifest.permission.ACCESS_FINE_LOCATION)
        l.add(Manifest.permission.ACCESS_COARSE_LOCATION)
        if (Build.VERSION.SDK_INT >= 31) {
            l.add(Manifest.permission.BLUETOOTH_SCAN)
            l.add(Manifest.permission.BLUETOOTH_CONNECT)
        }
        if (Build.VERSION.SDK_INT >= 33) l.add(Manifest.permission.POST_NOTIFICATIONS)
        if (Build.VERSION.SDK_INT >= 26) l.add(Manifest.permission.ANSWER_PHONE_CALLS)
        return l.toTypedArray()
    }

    private fun coreGranted(): Boolean {
        fun ok(p: String) = ContextCompat.checkSelfPermission(this, p) == PackageManager.PERMISSION_GRANTED
        val loc = ok(Manifest.permission.ACCESS_FINE_LOCATION)
        val bt = Build.VERSION.SDK_INT < 31 || (ok(Manifest.permission.BLUETOOTH_SCAN) && ok(Manifest.permission.BLUETOOTH_CONNECT))
        return loc && bt
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            val granted = remember { mutableStateOf(coreGranted()) }
            val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
                granted.value = coreGranted()
            }
            LaunchedEffect(Unit) {
                if (!coreGranted()) launcher.launch(needed())
            }
            LaunchedEffect(granted.value) {
                if (granted.value) {
                    CoreService.start(this@MainActivity)
                    BleLink.refreshRadio()
                    BleLink.autoConnectOrScan()
                }
            }
            val lang by Prefs.lang.collectAsState()
            val theme by Prefs.theme.collectAsState()
            key(lang) {
                AppTheme(theme) {
                    RootScreen(granted.value) { launcher.launch(needed()) }
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        BleLink.refreshRadio()
        if (coreGranted()) BleLink.autoConnectOrScan()
    }
}
