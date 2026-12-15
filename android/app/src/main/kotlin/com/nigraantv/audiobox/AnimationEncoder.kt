package com.nigraantv.audiobox

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer

/**
 * Animation Clips video encoder (v1.0.23).
 *
 * Hardware AVC (H.264) via MediaCodec + MediaMuxer. Dart renders
 * each 720x1280 frame (CustomPainter), converts RGBA -> YUV420
 * planes, and streams them over the `audio_box/animation_encoder`
 * MethodChannel with synthetic timestamps (frameIndex / 24fps).
 * The silent MP4 is then muxed with the voice audio by ffmpeg
 * (-c copy) on the Dart side.
 *
 * Protocol:
 *  - start {path, width, height, fps, bitrate}
 *  - frame {y: ByteArray, u: ByteArray, v: ByteArray, ptsUs: Long}
 *  - finish {} -> output path (String)
 *  - cancel {}
 */
class AnimationEncoder : MethodChannel.MethodCallHandler {
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var trackIndex = -1
    private var muxerStarted = false
    private var outputPath: String? = null
    private var width = 720
    private var height = 1280
    private var lastPtsUs = 0L
    private var frameDurationUs = 41_667L
    private val bufferInfo = MediaCodec.BufferInfo()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "start" -> {
                    start(
                        call.argument<String>("path")
                            ?: throw IllegalArgumentException("path missing"),
                        call.argument<Int>("width") ?: 720,
                        call.argument<Int>("height") ?: 1280,
                        call.argument<Int>("fps") ?: 24,
                        call.argument<Int>("bitrate") ?: 4_000_000,
                    )
                    result.success(true)
                }
                "frame" -> {
                    val y = call.argument<ByteArray>("y")
                        ?: throw IllegalArgumentException("y missing")
                    val u = call.argument<ByteArray>("u")
                        ?: throw IllegalArgumentException("u missing")
                    val v = call.argument<ByteArray>("v")
                        ?: throw IllegalArgumentException("v missing")
                    val ptsUs = (call.argument<Number>("ptsUs") ?: 0).toLong()
                    encodeFrame(y, u, v, ptsUs)
                    result.success(true)
                }
                "finish" -> result.success(finish())
                "cancel" -> {
                    release(deleteOutput = true)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            release(deleteOutput = true)
            result.error("animation_encoder", e.message ?: e.toString(), null)
        }
    }

    private fun start(path: String, w: Int, h: Int, fps: Int, bitrate: Int) {
        release(deleteOutput = false)
        width = w
        height = h
        lastPtsUs = 0L
        frameDurationUs = if (fps > 0) 1_000_000L / fps else 41_667L
        outputPath = path
        File(path).parentFile?.mkdirs()
        val format = MediaFormat.createVideoFormat(
            MediaFormat.MIMETYPE_VIDEO_AVC, w, h,
        ).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
        }
        codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            .apply {
                configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                start()
            }
        muxer = MediaMuxer(path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        trackIndex = -1
        muxerStarted = false
    }

    private fun encodeFrame(y: ByteArray, u: ByteArray, v: ByteArray, ptsUs: Long) {
        val enc = codec ?: throw IllegalStateException("encoder not started")
        var inputIndex = enc.dequeueInputBuffer(10_000)
        while (inputIndex < 0) {
            drain(endOfStream = false)
            inputIndex = enc.dequeueInputBuffer(10_000)
        }
        val image = enc.getInputImage(inputIndex)
            ?: throw IllegalStateException("no input image")
        fillPlane(image.planes[0], y, width, height)
        fillPlane(image.planes[1], u, width / 2, height / 2)
        fillPlane(image.planes[2], v, width / 2, height / 2)
        // Image API: offset/size are 0 per MediaCodec docs; the
        // filled planes are the input.
        lastPtsUs = ptsUs
        enc.queueInputBuffer(inputIndex, 0, 0, ptsUs, 0)
        drain(endOfStream = false)
    }

    /** Copy one tightly-packed plane into a codec plane,
     *  respecting row/pixel strides (NV12/NV21/planar alike). */
    private fun fillPlane(
        plane: android.media.Image.Plane,
        src: ByteArray,
        w: Int,
        h: Int,
    ) {
        val buffer: ByteBuffer = plane.buffer
        val rowStride = plane.rowStride
        val pixelStride = plane.pixelStride
        if (pixelStride == 1 && rowStride == w) {
            buffer.position(0)
            buffer.put(src, 0, minOf(src.size, buffer.remaining()))
            return
        }
        for (row in 0 until h) {
            var pos = row * rowStride
            val srcRow = row * w
            if (pixelStride == 1) {
                buffer.position(pos)
                buffer.put(src, srcRow, w)
            } else {
                for (col in 0 until w) {
                    buffer.put(pos, src[srcRow + col])
                    pos += pixelStride
                }
            }
        }
    }

    private fun drain(endOfStream: Boolean) {
        val enc = codec ?: return
        val mux = muxer ?: return
        // v1.0.27: finish par pehle 10ms mein output na mile to
        // drain wapas aa jata tha aur muxer adhoori file band
        // kar deta tha — aisi MP4 player nahi kholta (100% ke
        // baad error). Ab EOS flag milne tak deadline ke andar
        // intezaar hota hai.
        val deadline = System.currentTimeMillis() + 15_000
        while (true) {
            val outIndex = enc.dequeueOutputBuffer(
                bufferInfo, if (endOfStream) 10_000 else 0,
            )
            when {
                outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream) return
                    if (System.currentTimeMillis() > deadline) {
                        throw IllegalStateException("encoder drain timeout")
                    }
                }
                outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (muxerStarted) {
                        throw IllegalStateException("format changed twice")
                    }
                    trackIndex = mux.addTrack(enc.outputFormat)
                    mux.start()
                    muxerStarted = true
                }
                outIndex >= 0 -> {
                    val data = enc.getOutputBuffer(outIndex)
                        ?: throw IllegalStateException("no output buffer")
                    if (bufferInfo.flags and
                        MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                    ) {
                        bufferInfo.size = 0
                    }
                    if (bufferInfo.size > 0) {
                        if (!muxerStarted) {
                            throw IllegalStateException("muxer not started")
                        }
                        data.position(bufferInfo.offset)
                        data.limit(bufferInfo.offset + bufferInfo.size)
                        mux.writeSampleData(trackIndex, data, bufferInfo)
                    }
                    val eos = bufferInfo.flags and
                        MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    enc.releaseOutputBuffer(outIndex, false)
                    if (eos) return
                }
                else -> return
            }
        }
    }

    private fun finish(): String {
        val enc = codec ?: throw IllegalStateException("encoder not started")
        var inputIndex = enc.dequeueInputBuffer(10_000)
        while (inputIndex < 0) {
            drain(endOfStream = false)
            inputIndex = enc.dequeueInputBuffer(10_000)
        }
        // EOS ka timestamp aakhri frame ke baad ka ho, 0 nahi —
        // kuch encoder 0 par aakhri frame gira dete hain.
        enc.queueInputBuffer(
            inputIndex, 0, 0, lastPtsUs + frameDurationUs,
            MediaCodec.BUFFER_FLAG_END_OF_STREAM,
        )
        drain(endOfStream = true)
        if (!muxerStarted) {
            throw IllegalStateException("encoder produced no frames")
        }
        val path = outputPath ?: throw IllegalStateException("no output")
        release(deleteOutput = false)
        val file = File(path)
        if (!file.exists() || file.length() == 0L) {
            throw IllegalStateException("encoder produced no file")
        }
        return path
    }

    private fun release(deleteOutput: Boolean) {
        try {
            codec?.stop()
        } catch (_: Exception) {
        }
        try {
            codec?.release()
        } catch (_: Exception) {
        }
        codec = null
        try {
            if (muxerStarted) muxer?.stop()
        } catch (_: Exception) {
        }
        try {
            muxer?.release()
        } catch (_: Exception) {
        }
        muxer = null
        muxerStarted = false
        trackIndex = -1
        if (deleteOutput) {
            outputPath?.let { try { File(it).delete() } catch (_: Exception) {} }
        }
        outputPath = null
    }
}
