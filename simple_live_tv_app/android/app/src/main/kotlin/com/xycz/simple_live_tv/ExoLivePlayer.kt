// 移植自上游 PR #910（ryanrhu）：电视版的 Media3 ExoPlayer 播放内核
package com.xycz.simple_live_tv

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.TextureView
import android.view.View
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.extractor.DefaultExtractorsFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.atomic.AtomicLong

/**
 * media_kit 出问题时 Dart 端换用的播放器（lib/modules/live_room/player/player_kernel.dart）。
 *
 * - HLS 用 HlsMediaSource；FLV 等连续的流用 ProgressiveMediaSource，DefaultExtractorsFactory 里有 FlvExtractor
 * - 请求头（User-Agent、Referer、Cookie）经 DefaultHttpDataSource 带上
 * - 画面是 TextureView，Flutter 用 AndroidView 显示，弹幕和控制栏画在它上面
 * - 事件带着 Dart 端打开时给的序号（seq），Dart 端不用之前那次的事件
 */
@OptIn(UnstableApi::class)
class ExoLivePlayerManager(
    private val context: Context,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, "simple_live_tv/exo_player")
    private val eventChannel = EventChannel(messenger, "simple_live_tv/exo_player_events")
    private var eventSink: EventChannel.EventSink? = null

    private var player: ExoPlayer? = null
    private var textureView: TextureView? = null

    private val renderedFrames = AtomicLong(0)
    private val droppedFrames = AtomicLong(0)
    private var firstFrameRendered = false
    private var videoWidth = 0
    private var videoHeight = 0
    private var videoFps = 0.0f
    private var active = false
    private var seq = 0

    private val statsRunnable = object : Runnable {
        override fun run() {
            if (!active) return
            emitState()
            mainHandler.postDelayed(this, 500)
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun createPlatformViewFactory(): PlatformViewFactory {
        return object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
            override fun create(ctx: Context, viewId: Int, args: Any?): PlatformView {
                val tv = TextureView(ctx)
                textureView = tv
                player?.setVideoTextureView(tv)
                return object : PlatformView {
                    override fun getView(): View = tv
                    override fun dispose() {
                        if (textureView === tv) {
                            player?.clearVideoTextureView(tv)
                            textureView = null
                        }
                    }
                }
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "Missing url", null)
                    return
                }
                val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
                val hls = call.argument<Boolean>("hls") ?: url.contains(".m3u8", ignoreCase = true)
                seq = (call.argument<Any>("seq") as? Number)?.toInt() ?: (seq + 1)
                try {
                    open(url, headers, hls)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("OPEN_FAILED", e.message, null)
                }
            }
            "stop" -> {
                stop()
                result.success(null)
            }
            "pause" -> {
                player?.playWhenReady = false
                result.success(null)
            }
            "play" -> {
                player?.playWhenReady = true
                result.success(null)
            }
            "dispose" -> {
                releasePlayer()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        // 首选的解码器打不开时换下一个（电视的硬件解码器常有问题）
        val renderersFactory = DefaultRenderersFactory(context).setEnableDecoderFallback(true)
        val exo = ExoPlayer.Builder(context, renderersFactory).build()
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                val stateName = when (playbackState) {
                    Player.STATE_IDLE -> "IDLE"
                    Player.STATE_BUFFERING -> "BUFFERING"
                    Player.STATE_READY -> "READY"
                    Player.STATE_ENDED -> "ENDED"
                    else -> playbackState.toString()
                }
                emitLog("state=$stateName")
                emitState()
                if (playbackState == Player.STATE_ENDED && active) {
                    // 直播流断开（如 FLV 的连接被关）：交给 Dart 端重连
                    emit(mapOf("type" to "ended"))
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                emitState()
            }

            override fun onVideoSizeChanged(videoSize: VideoSize) {
                videoWidth = videoSize.width
                videoHeight = videoSize.height
                emitState()
            }

            override fun onPlayerError(error: PlaybackException) {
                val current = player
                if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW && current != null) {
                    // 落后直播太多（HLS 列表里已经没有要的分段）：回到直播的位置接着播
                    emitLog("behind live window, seek to live edge")
                    current.seekToDefaultPosition()
                    current.prepare()
                    return
                }
                emit(
                    mapOf(
                        "type" to "error",
                        "code" to error.errorCodeName,
                        "message" to (error.message ?: "Playback error")
                    )
                )
            }
        })
        exo.addAnalyticsListener(object : AnalyticsListener {
            override fun onDroppedVideoFrames(
                eventTime: AnalyticsListener.EventTime,
                droppedCount: Int,
                elapsedMs: Long
            ) {
                droppedFrames.addAndGet(droppedCount.toLong())
            }

            override fun onRenderedFirstFrame(
                eventTime: AnalyticsListener.EventTime,
                output: Any,
                renderTimeMs: Long
            ) {
                firstFrameRendered = true
                emitLog("firstFrameRendered (${videoWidth}x${videoHeight})")
                emitState()
            }

            override fun onVideoDecoderInitialized(
                eventTime: AnalyticsListener.EventTime,
                decoderName: String,
                initializedTimestampMs: Long,
                initializationDurationMs: Long
            ) {
                emitLog("decoder=$decoderName (${initializationDurationMs}ms)")
            }

            override fun onVideoInputFormatChanged(
                eventTime: AnalyticsListener.EventTime,
                format: Format,
                decoderReuseEvaluation: DecoderReuseEvaluation?
            ) {
                if (format.frameRate > 0) {
                    videoFps = format.frameRate
                }
                emitLog("format=${format.sampleMimeType} ${format.codecs ?: ""} ${format.width}x${format.height}@${format.frameRate}")
            }
        })
        exo.setVideoFrameMetadataListener { _, _, _, _ ->
            renderedFrames.incrementAndGet()
        }
        textureView?.let { exo.setVideoTextureView(it) }
        player = exo
        return exo
    }

    private fun open(url: String, headers: Map<String, String>, hls: Boolean) {
        val exo = ensurePlayer()
        renderedFrames.set(0)
        droppedFrames.set(0)
        firstFrameRendered = false
        videoWidth = 0
        videoHeight = 0
        videoFps = 0.0f

        // User-Agent 单独设置，其余请求头（Referer、Cookie 等）原样带上
        var userAgent: String? = null
        val properties = HashMap<String, String>()
        for ((key, value) in headers) {
            if (key.equals("User-Agent", ignoreCase = true)) {
                userAgent = value
            } else {
                properties[key] = value
            }
        }
        val dataSourceFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(10000)
            .setReadTimeoutMs(15000)
        if (properties.isNotEmpty()) {
            dataSourceFactory.setDefaultRequestProperties(properties)
        }

        val mediaItem = MediaItem.fromUri(url)
        val mediaSource: MediaSource = if (hls) {
            HlsMediaSource.Factory(dataSourceFactory).createMediaSource(mediaItem)
        } else {
            // FLV 等连续的流
            ProgressiveMediaSource.Factory(dataSourceFactory, DefaultExtractorsFactory())
                .createMediaSource(mediaItem)
        }

        exo.setMediaSource(mediaSource)
        exo.prepare()
        exo.playWhenReady = true

        if (!active) {
            active = true
            mainHandler.removeCallbacks(statsRunnable)
            mainHandler.postDelayed(statsRunnable, 500)
        }
        emitState()
    }

    private fun stop() {
        active = false
        mainHandler.removeCallbacks(statsRunnable)
        player?.stop()
        player?.clearMediaItems()
        firstFrameRendered = false
    }

    private fun releasePlayer() {
        active = false
        mainHandler.removeCallbacks(statsRunnable)
        player?.release()
        player = null
        firstFrameRendered = false
    }

    /** 引擎没了（Activity 销毁）：放掉播放器，不再接收调用 */
    fun release() {
        releasePlayer()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
    }

    private fun emitState() {
        val exo = player ?: return
        emit(
            mapOf(
                "type" to "state",
                "isPlaying" to exo.isPlaying,
                "isBuffering" to (exo.playbackState == Player.STATE_BUFFERING),
                "firstFrameRendered" to firstFrameRendered,
                "renderedFrames" to renderedFrames.get(),
                "droppedFrames" to droppedFrames.get(),
                "width" to videoWidth,
                "height" to videoHeight,
                "fps" to videoFps.toDouble(),
                "positionMs" to exo.currentPosition
            )
        )
    }

    private fun emitLog(message: String) {
        emit(mapOf("type" to "log", "message" to message))
    }

    private fun emit(payload: Map<String, Any?>) {
        val event = HashMap<String, Any?>(payload)
        event["seq"] = seq
        mainHandler.post {
            eventSink?.success(event)
        }
    }
}
