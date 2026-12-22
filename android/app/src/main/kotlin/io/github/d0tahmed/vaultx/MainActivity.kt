package io.github.d0tahmed.vaultx

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {

    // Activity results must be registered before the activity starts.
    private val requests = ActivityRequests(this)
    private var device: DeviceChannel? = null

    private val screenOff = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            device?.notifyScreenOff()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Applies to every window of the app: no screenshots, no recording, and
        // an empty card in the recents screen.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Other apps cannot draw over the keypad to read or steer taps.
            window.setHideOverlayWindows(true)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        }
        registerReceiver(screenOff, IntentFilter(Intent.ACTION_SCREEN_OFF))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        device = DeviceChannel(this, messenger, requests)
        flutterEngine.platformViewsController.registry
            .registerViewFactory(DialView.TYPE, DialView.Factory(messenger))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        device?.close()
        device = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        unregisterReceiver(screenOff)
        super.onDestroy()
    }
}
