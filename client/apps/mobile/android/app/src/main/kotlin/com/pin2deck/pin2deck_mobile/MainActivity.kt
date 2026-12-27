package com.pin2deck.pin2deck_mobile

import com.pin2deck.adb.PairingProvider
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

class MainActivity : FlutterActivity() {
    private var pairingReceiver: PairingProvider.Receiver? = null

    override fun onResume() {
        super.onResume()
        pairingReceiver?.let { PairingProvider.listen(it) }
    }

    override fun onPause() {
        pairingReceiver?.let { PairingProvider.remove(it) }
        super.onPause()
    }

    @Suppress("DEPRECATION")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val adb = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pin2deck/adb")
        adb.setMethodCallHandler { call, result ->
            if (call.method != "ready") {
                result.notImplemented()
            } else {
                val receiver = PairingProvider.Receiver { id, payload ->
                    adb.invokeMethod("pair", payload, object : MethodChannel.Result {
                        override fun success(value: Any?) = PairingProvider.finish(id, value == true)
                        override fun error(code: String, message: String?, details: Any?) =
                            PairingProvider.finish(id, false)
                        override fun notImplemented() = PairingProvider.finish(id, false)
                    })
                }
                pairingReceiver = receiver
                if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) {
                    PairingProvider.listen(receiver)
                }
                result.success(null)
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pin2deck/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "info") {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    result.success(mapOf("model" to Build.MODEL, "version" to info.versionName.orEmpty()))
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pin2deck/webview")
            .setMethodCallHandler { call, result ->
                if (call.method != "awaitLayout") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val identifier = (call.arguments as? Number)?.toLong()
                val view = identifier?.let {
                    WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, it)
                }
                if (view == null) {
                    result.error("webview_unavailable", null, null)
                    return@setMethodCallHandler
                }
                awaitWebViewLayout(view, result)
            }
    }

    private fun awaitWebViewLayout(view: View, result: MethodChannel.Result) {
        if (view.width > 0 && view.height > 0 && !view.isLayoutRequested) {
            result.success(null)
            return
        }
        val decor = window.decorView
        lateinit var timeout: Runnable
        val listener = object : View.OnLayoutChangeListener {
            override fun onLayoutChange(
                view: View, left: Int, top: Int, right: Int, bottom: Int,
                oldLeft: Int, oldTop: Int, oldRight: Int, oldBottom: Int,
            ) {
                if (right <= left || bottom <= top) return
                view.removeOnLayoutChangeListener(this)
                decor.removeCallbacks(timeout)
                result.success(null)
            }
        }
        timeout = Runnable {
            view.removeOnLayoutChangeListener(listener)
            result.error("webview_layout_timeout", null, null)
        }
        view.addOnLayoutChangeListener(listener)
        decor.postDelayed(timeout, 10_000L)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onPostResume() {
        super.onPostResume()
        enterFullscreen()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) enterFullscreen()
    }

    @Suppress("DEPRECATION")
    private fun enterFullscreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.apply {
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsets.Type.systemBars())
            }
        } else {
            window.decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                    View.SYSTEM_UI_FLAG_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                    View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                    View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
    }
}
