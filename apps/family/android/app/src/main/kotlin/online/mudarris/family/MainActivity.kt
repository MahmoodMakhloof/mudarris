package online.mudarris.family

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The LAN exam kiosk's protections, driven from Dart (ExamGuard):
 *  - FLAG_SECURE only while the kiosk is open (secureOn / secureOff): the rest
 *    of the app may be screenshotted.
 *  - Lock task ("screen pinning") while an exam is open.
 *  - Wi-Fi binding to the teacher's hotspot (released again by unbindWifi).
 *  - Reports split-screen and focus changes to Dart, which tells the server.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var wifiCallback: ConnectivityManager.NetworkCallback? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "online.mudarris.family/exam_guard",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "secureOn" -> {
                        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(true)
                    }
                    "secureOff" -> {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(true)
                    }
                    "startLockTask" -> {
                        try {
                            startLockTask()
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "stopLockTask" -> {
                        try {
                            stopLockTask()
                        } catch (_: Exception) {
                        }
                        result.success(true)
                    }
                    "isLocked" -> result.success(isLocked())
                    "bindToWifi" -> result.success(bindToWifi())
                    "unbindWifi" -> result.success(unbindWifi())
                    "openWifi" -> result.success(openWifi())
                    "isInMultiWindow" -> result.success(
                        Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInMultiWindowMode,
                    )
                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * The teacher's hotspot has no internet, so Android may send traffic over
     * mobile data instead and never reach the exam server. Pin this app to
     * the Wi-Fi network.
     */
    private fun bindToWifi(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        watchWifi(cm)
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                return cm.bindProcessToNetwork(network)
            }
        }
        // No Wi-Fi now: do not stay bound to one that has gone.
        cm.bindProcessToNetwork(null)
        return false
    }

    /** The phone's list of networks: a sheet over the app from Android 10, the settings page before that. */
    private fun openWifi(): Boolean {
        val pages = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            listOf(Settings.Panel.ACTION_WIFI, Settings.ACTION_WIFI_SETTINGS)
        } else {
            listOf(Settings.ACTION_WIFI_SETTINGS)
        }
        for (page in pages) {
            try {
                startActivity(Intent(page))
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    /** Stops watching Wi-Fi and releases the process binding (after the exam). */
    private fun unbindWifi(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        unwatchWifi(cm)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        return cm.bindProcessToNetwork(null)
    }

    /**
     * Keeps the binding current: when the hotspot drops and comes back it is
     * a new network, and a process bound to the old one reaches nothing.
     */
    private fun watchWifi(cm: ConnectivityManager) {
        if (wifiCallback != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            // The hotspot has no internet; still the network we want.
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
            }

            override fun onLost(network: Network) {
                if (cm.boundNetworkForProcess == network) cm.bindProcessToNetwork(null)
            }
        }
        try {
            cm.registerNetworkCallback(request, callback)
            wifiCallback = callback
        } catch (_: Exception) {
        }
    }

    private fun unwatchWifi(cm: ConnectivityManager) {
        wifiCallback?.let {
            try {
                cm.unregisterNetworkCallback(it)
            } catch (_: Exception) {
            }
        }
        wifiCallback = null
    }

    override fun onDestroy() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        unwatchWifi(cm)
        super.onDestroy()
    }

    private fun isLocked(): Boolean {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_NONE
        } else {
            @Suppress("DEPRECATION")
            am.isInLockTaskMode
        }
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        channel?.invokeMethod("multiWindow", isInMultiWindowMode)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // Losing focus without pausing: a pop-up window or the notification
        // shade over the exam.
        channel?.invokeMethod("focus", hasFocus)
    }
}
