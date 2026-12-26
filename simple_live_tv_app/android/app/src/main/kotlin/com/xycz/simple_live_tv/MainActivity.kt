package com.xycz.simple_live_tv

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var exoManager: ExoLivePlayerManager? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // 引擎没了：放掉 ExoPlayer
        exoManager?.release()
        exoManager = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // 应用内更新：调起系统安装界面（AppUpdate.kt）
        AppUpdate.attach(this, messenger)
        // ExoPlayer 播放内核（ExoLivePlayer.kt）：通道和画面
        val manager = ExoLivePlayerManager(applicationContext, messenger)
        exoManager = manager
        flutterEngine
            .platformViewsController
            .registry
            .registerViewFactory(
                "simple_live_tv/exo_player_view",
                manager.createPlatformViewFactory()
            )
        // 系统网络栈请求（同手机版）：Kick 会按 TLS 指纹拦截 Dart 自带的 HTTP 客户端
        MethodChannel(messenger, "simple_live/native_http")
            .setMethodCallHandler { call, result ->
                if (call.method != "request") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val method = call.argument<String>("method") ?: "GET"
                val url = call.argument<String>("url") ?: ""
                val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                val body = call.argument<String>("body")
                executor.execute {
                    try {
                        val connection = URL(url).openConnection() as HttpURLConnection
                        connection.requestMethod = method
                        connection.connectTimeout = 20000
                        connection.readTimeout = 20000
                        headers.forEach { (key, value) -> connection.setRequestProperty(key, value) }
                        if (body != null) {
                            connection.doOutput = true
                            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                        }
                        val status = connection.responseCode
                        val stream = if (status >= 400) connection.errorStream else connection.inputStream
                        val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
                        connection.disconnect()
                        mainHandler.post { result.success(mapOf("status" to status, "body" to text)) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("HTTP_ERROR", e.message, null) }
                    }
                }
            }
    }
}
