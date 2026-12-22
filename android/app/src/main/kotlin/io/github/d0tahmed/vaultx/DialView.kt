package io.github.d0tahmed.vaultx

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream

/**
 * The 3D lock, drawn by three.js in a WebView that is cut off from everything.
 *
 * It loads one page from the app's own assets, has no network, no file access
 * and no storage, and is told only that a key was pressed — never which one.
 */
@SuppressLint("SetJavaScriptEnabled")
internal class DialView(
    context: Context,
    messenger: BinaryMessenger,
    id: Int,
    private val theme: String
) : PlatformView, MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "$TYPE/$id").also {
        it.setMethodCallHandler(this)
    }
    private val main = Handler(Looper.getMainLooper())

    private val web = WebView(context).apply {
        setBackgroundColor(Color.TRANSPARENT)
        isVerticalScrollBarEnabled = false
        isHorizontalScrollBarEnabled = false
        overScrollMode = View.OVER_SCROLL_NEVER
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        settings.apply {
            javaScriptEnabled = true
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
            setGeolocationEnabled(false)
        }
        webViewClient = Client()
        addJavascriptInterface(Host(), "Host")
        loadDataWithBaseURL(null, page(context), "text/html", "utf-8", null)
    }

    override fun getView(): View = web

    override fun dispose() {
        channel.setMethodCallHandler(null)
        web.destroy()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // Only fixed words reach the page, so nothing can be injected.
        if (call.method in COMMANDS) web.evaluateJavascript("dial.${call.method}()", null)
        result.success(null)
    }

    private inner class Host {
        @JavascriptInterface
        fun theme(): String = theme

        @JavascriptInterface
        fun post(event: String) {
            main.post { channel.invokeMethod(event, null) }
        }
    }

    private inner class Client : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest) =
            WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            channel.invokeMethod("gone", null)
            return true
        }
    }

    class Factory(private val messenger: BinaryMessenger) :
        PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
            DialView(context, messenger, viewId, args as? String ?: "light")
    }

    companion object {
        const val TYPE = "vaultx/dial"
        private val COMMANDS =
            setOf("press", "erase", "work", "refuse", "open", "rest", "pause", "resume")

        private fun page(context: Context): String {
            val asset = FlutterInjector.instance().flutterLoader()
                .getLookupKeyForAsset("assets/dial/index.html")
            return context.assets.open(asset).bufferedReader().use { it.readText() }
        }
    }
}
