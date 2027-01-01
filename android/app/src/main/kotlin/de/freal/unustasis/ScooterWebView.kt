package de.freal.unustasis

import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

/**
 * Keeps the app alive when the process behind the 3D scooter's web view dies.
 *
 * Android ends the app with it unless the view's client handles the loss, and
 * the one webview_flutter installs does not. See scooter_3d_engine.dart.
 */
object ScooterWebView {
    private const val CHANNEL = "de.freal.unustasis/scooter_3d"

    fun register(engine: FlutterEngine) {
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            if (call.method != "guard") return@setMethodCallHandler result.notImplemented()
            val id = (call.arguments as Number).toLong()
            WebViewFlutterAndroidExternalApi.getWebView(engine, id)?.webViewClient = Client { channel.invokeMethod("gone", id) }
            result.success(null)
        }
    }

    private class Client(private val onGone: () -> Unit) : WebViewClient() {
        // The page is handed to the view and has nowhere to go.
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            (view.parent as? ViewGroup)?.removeView(view)
            view.destroy()
            onGone()
            return true
        }
    }
}
