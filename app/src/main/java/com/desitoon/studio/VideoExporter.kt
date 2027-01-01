package com.desitoon.studio

import android.content.ContentValues
import android.content.Context
import android.graphics.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import kotlin.math.sin

object VideoExporter {
    fun exportMp4(
        context: Context,
        isVertical: Boolean,
        bgIndex: Int,
        characters: List<ToonCharacter>,
        dialogue: String,
        durationSec: Int = 5
    ): String {
        val width = if (isVertical) 720 else 1280
        val height = if (isVertical) 1280 else 720
        val fps = 30
        val totalFrames = durationSec * fps

        val tempFile = File(context.cacheDir, "toon_${System.currentTimeMillis()}.mp4")
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 3_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = codec.createInputSurface()
        codec.start()

        val muxer = MediaMuxer(tempFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val bufferInfo = MediaCodec.BufferInfo()
        var trackIndex = -1
        var muxerStarted = false

        fun drain(endOfStream: Boolean) {
            if (endOfStream) codec.signalEndOfInputStream()
            while (true) {
                val outIndex = codec.dequeueOutputBuffer(bufferInfo, 10_000)
                if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!endOfStream) break
                } else if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    trackIndex = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                    muxerStarted = true
                } else if (outIndex >= 0) {
                    val data = codec.getOutputBuffer(outIndex) ?: continue
                    if (bufferInfo.size > 0 && muxerStarted) {
                        data.position(bufferInfo.offset)
                        data.limit(bufferInfo.offset + bufferInfo.size)
                        muxer.writeSampleData(trackIndex, data, bufferInfo)
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
        }

        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        for (f in 0 until totalFrames) {
            val canvas = surface.lockCanvas(null)
            drawSceneOnAndroidCanvas(canvas, paint, width.toFloat(), height.toFloat(), bgIndex, characters, dialogue, f)
            surface.unlockCanvasAndPost(canvas)
            drain(false)
        }
        drain(true)

        codec.stop()
        codec.release()
        muxer.stop()
        muxer.release()

        val fileName = "DesiToon_${System.currentTimeMillis()}.mp4"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val cv = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/DesiToonStudio")
            }
            val uri = context.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, cv)
            uri?.let {
                context.contentResolver.openOutputStream(it)?.use { out ->
                    tempFile.inputStream().use { inp -> inp.copyTo(out) }
                }
            }
            tempFile.delete()
            return "Movies/DesiToonStudio/$fileName"
        }
        return tempFile.absolutePath
    }

    private fun drawSceneOnAndroidCanvas(
        canvas: Canvas, paint: Paint, w: Float, h: Float,
        bgIndex: Int, characters: List<ToonCharacter>, dialogue: String, frame: Int
    ) {
        val bgColors = listOf(Color.parseColor("#1E293B"), Color.parseColor("#3B2F2F"), Color.parseColor("#0F172A"), Color.parseColor("#00B140"))
        canvas.drawColor(bgColors[bgIndex % bgColors.size])

        // Ground
        paint.color = Color.parseColor("#334155")
        canvas.drawRect(0f, h * 0.72f, w, h, paint)

        val mouthOpen = (sin(frame * 0.45) + 1.0).toFloat() * 14f

        characters.forEach { ch ->
            val cx = ch.x * w
            val cy = ch.y * h
            val r = w * 0.12f

            // Body
            paint.color = ch.shirtColor
            canvas.drawRoundRect(cx - r * 0.9f, cy + r * 0.6f, cx + r * 0.9f, cy + r * 2.4f, 30f, 30f, paint)

            // Head
            paint.color = Color.parseColor("#F1C27D")
            canvas.drawCircle(cx, cy, r, paint)

            // Hair / Shades
            paint.color = Color.BLACK
            canvas.drawArc(cx - r, cy - r, cx + r, cy + r * 0.2f, 180f, 180f, true, paint)
            if (ch.hasShades) {
                canvas.drawRect(cx - r * 0.7f, cy - r * 0.25f, cx - r * 0.1f, cy + r * 0.1f, paint)
                canvas.drawRect(cx + r * 0.1f, cy - r * 0.25f, cx + r * 0.7f, cy + r * 0.1f, paint)
            } else {
                paint.color = Color.WHITE
                canvas.drawCircle(cx - r * 0.35f, cy - r * 0.1f, r * 0.18f, paint)
                canvas.drawCircle(cx + r * 0.35f, cy - r * 0.1f, r * 0.18f, paint)
                paint.color = Color.BLACK
                canvas.drawCircle(cx - r * 0.35f, cy - r * 0.1f, r * 0.08f, paint)
                canvas.drawCircle(cx + r * 0.35f, cy - r * 0.1f, r * 0.08f, paint)
            }

            // Mouth (Lip-sync)
            paint.color = Color.parseColor("#7F1D1D")
            canvas.drawOval(cx - r * 0.3f, cy + r * 0.3f, cx + r * 0.3f, cy + r * 0.35f + mouthOpen, paint)
        }

        if (dialogue.isNotBlank()) {
            paint.color = Color.argb(180, 0, 0, 0)
            canvas.drawRoundRect(w * 0.06f, h * 0.80f, w * 0.94f, h * 0.93f, 20f, 20f, paint)
            paint.color = Color.YELLOW
            paint.textSize = w * 0.045f
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(dialogue.take(45), w / 2f, h * 0.88f, paint)
        }
    }
}
