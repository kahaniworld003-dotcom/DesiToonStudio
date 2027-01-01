package com.desitoon.studio

import android.content.ContentValues
import android.content.Context
import android.graphics.*
import android.media.*
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.sin

object VideoExporter {

    private data class WavData(val pcm: ByteArray, val sampleRate: Int, val channels: Int, val durationSec: Float)

    fun exportImageToVideo(
        context: Context,
        tts: TextToSpeech?,
        isVertical: Boolean,
        image: Bitmap,
        motionEffect: String,
        voiceText: String,
        pitch: Float
    ): String {
        val scene = SceneItem(speaker = 0, expression = "AI Video", effect = motionEffect, dialogue = voiceText.ifBlank { " " })
        return encodeMp4(
            context = context,
            tts = tts,
            isVertical = isVertical,
            scenes = listOf(scene),
            pitches = listOf(pitch),
            mode = "IMAGE_VIDEO",
            bgBitmap = image,
            char1Bitmap = null,
            char2Bitmap = null
        )
    }

    fun exportTalkingAvatar(
        context: Context,
        tts: TextToSpeech?,
        isVertical: Boolean,
        bgBitmap: Bitmap?,
        char1Bitmap: Bitmap?,
        char2Bitmap: Bitmap?,
        scenes: List<SceneItem>
    ): String {
        val active = scenes.filter { it.dialogue.isNotBlank() }
        if (active.isEmpty()) return "No dialogues to export"
        val pitches = active.map { if (it.speaker == 0) 0.85f else 1.25f }
        return encodeMp4(
            context = context,
            tts = tts,
            isVertical = isVertical,
            scenes = active,
            pitches = pitches,
            mode = "AVATAR",
            bgBitmap = bgBitmap,
            char1Bitmap = char1Bitmap,
            char2Bitmap = char2Bitmap
        )
    }

    private fun encodeMp4(
        context: Context,
        tts: TextToSpeech?,
        isVertical: Boolean,
        scenes: List<SceneItem>,
        pitches: List<Float>,
        mode: String,
        bgBitmap: Bitmap?,
        char1Bitmap: Bitmap?,
        char2Bitmap: Bitmap?
    ): String {
        val width = if (isVertical) 720 else 1280
        val height = if (isVertical) 1280 else 720
        val fps = 30

        val sceneAudios = scenes.mapIndexed { idx, sc ->
            if (sc.dialogue.isNotBlank()) synthesizeSceneWav(context, tts, sc.dialogue, pitches[idx], idx) else null
        }

        val hasAudio = sceneAudios.any { it != null && it.pcm.isNotEmpty() }
        val targetSampleRate = sceneAudios.firstOrNull { it != null }?.sampleRate ?: 22050
        val targetChannels = sceneAudios.firstOrNull { it != null }?.channels ?: 1

        val tempFile = File(context.cacheDir, "desiai_${System.currentTimeMillis()}.mp4")
        val muxer = MediaMuxer(tempFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

        val vFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 4_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val vCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        vCodec.configure(vFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = vCodec.createInputSurface()
        vCodec.start()

        var aCodec: MediaCodec? = null
        if (hasAudio) {
            val aFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, targetSampleRate, targetChannels).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 96_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
            }
            aCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
                configure(aFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                start()
            }
        }

        var vTrack = -1
        var aTrack = -1
        var muxerStarted = false
        val vInfo = MediaCodec.BufferInfo()
        val aInfo = MediaCodec.BufferInfo()

        val pendingVideo = mutableListOf<Pair<ByteArray, MediaCodec.BufferInfo>>()
        val pendingAudio = mutableListOf<Pair<ByteArray, MediaCodec.BufferInfo>>()

        fun tryStartMuxer() {
            if (!muxerStarted && vTrack >= 0 && (!hasAudio || aTrack >= 0)) {
                muxer.start()
                muxerStarted = true
                pendingVideo.forEach { (b, i) -> muxer.writeSampleData(vTrack, ByteBuffer.wrap(b), i) }
                pendingAudio.forEach { (b, i) -> muxer.writeSampleData(aTrack, ByteBuffer.wrap(b), i) }
                pendingVideo.clear()
                pendingAudio.clear()
            }
        }

        fun drainVideo(eos: Boolean) {
            if (eos) vCodec.signalEndOfInputStream()
            while (true) {
                val outIdx = vCodec.dequeueOutputBuffer(vInfo, 5000)
                if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!eos) break
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    vTrack = muxer.addTrack(vCodec.outputFormat)
                    tryStartMuxer()
                } else if (outIdx >= 0) {
                    val buf = vCodec.getOutputBuffer(outIdx)
                    if (buf != null && vInfo.size > 0 && (vInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                        buf.position(vInfo.offset)
                        buf.limit(vInfo.offset + vInfo.size)
                        if (muxerStarted) {
                            muxer.writeSampleData(vTrack, buf, vInfo)
                        } else {
                            val copy = ByteArray(vInfo.size)
                            buf.get(copy)
                            val ci = MediaCodec.BufferInfo().apply { set(0, vInfo.size, vInfo.presentationTimeUs, vInfo.flags) }
                            pendingVideo.add(copy to ci)
                        }
                    }
                    vCodec.releaseOutputBuffer(outIdx, false)
                    if ((vInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
        }

        fun drainAudio(eos: Boolean) {
            val codec = aCodec ?: return
            while (true) {
                val outIdx = codec.dequeueOutputBuffer(aInfo, 5000)
                if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!eos) break
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    aTrack = muxer.addTrack(codec.outputFormat)
                    tryStartMuxer()
                } else if (outIdx >= 0) {
                    val buf = codec.getOutputBuffer(outIdx)
                    if (buf != null && aInfo.size > 0 && (aInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                        buf.position(aInfo.offset)
                        buf.limit(aInfo.offset + aInfo.size)
                        if (muxerStarted) {
                            muxer.writeSampleData(aTrack, buf, aInfo)
                        } else {
                            val copy = ByteArray(aInfo.size)
                            buf.get(copy)
                            val ci = MediaCodec.BufferInfo().apply { set(0, aInfo.size, aInfo.presentationTimeUs, aInfo.flags) }
                            pendingAudio.add(copy to ci)
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((aInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
        }

        if (hasAudio && aCodec != null) {
            var totalSamples = 0L
            val bytesPerSample = 2 * targetChannels
            sceneAudios.forEach { wav ->
                val pcm = wav?.pcm ?: ByteArray((targetSampleRate * 3.0f).toInt() * bytesPerSample)
                var offset = 0
                while (offset < pcm.size) {
                    val inIdx = aCodec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = aCodec.getInputBuffer(inIdx)!!
                        inBuf.clear()
                        val chunk = minOf(inBuf.remaining(), pcm.size - offset)
                        inBuf.put(pcm, offset, chunk)
                        val ptsUs = (totalSamples * 1_000_000L) / targetSampleRate
                        aCodec.queueInputBuffer(inIdx, 0, chunk, ptsUs, 0)
                        offset += chunk
                        totalSamples += chunk / bytesPerSample
                    }
                    drainAudio(false)
                }
            }
            val inIdx = aCodec.dequeueInputBuffer(10_000)
            if (inIdx >= 0) {
                aCodec.queueInputBuffer(inIdx, 0, 0, (totalSamples * 1_000_000L) / targetSampleRate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            }
            drainAudio(true)
        }

        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        scenes.forEachIndexed { idx, sc ->
            val dur = (sceneAudios[idx]?.durationSec ?: 4.0f).coerceAtLeast(2.2f)
            val frames = (dur * fps).toInt()
            for (f in 0 until frames) {
                val canvas = surface.lockCanvas(null)
                val progress = f.toFloat() / frames.coerceAtLeast(1)
                if (mode == "IMAGE_VIDEO") {
                    drawImageVideoFrame(canvas, paint, width.toFloat(), height.toFloat(), bgBitmap, sc, f, progress)
                } else {
                    drawAvatarFrame(canvas, paint, width.toFloat(), height.toFloat(), bgBitmap, char1Bitmap, char2Bitmap, sc, f, progress)
                }
                surface.unlockCanvasAndPost(canvas)
                drainVideo(false)
            }
        }
        drainVideo(true)

        vCodec.stop(); vCodec.release()
        aCodec?.stop(); aCodec?.release()
        if (muxerStarted) muxer.stop()
        muxer.release()

        val fileName = "DesiAI_${mode}_${System.currentTimeMillis()}.mp4"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val cv = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/DesiAIHub")
            }
            val uri = context.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, cv)
            uri?.let {
                context.contentResolver.openOutputStream(it)?.use { out ->
                    tempFile.inputStream().use { inp -> inp.copyTo(out) }
                }
            }
            tempFile.delete()
            return "Movies/DesiAIHub/$fileName"
        }
        return tempFile.absolutePath
    }

    private fun synthesizeSceneWav(context: Context, tts: TextToSpeech?, text: String, pitch: Float, idx: Int): WavData? {
        if (tts == null || text.isBlank()) return null
        return try {
            val outFile = File(context.cacheDir, "tts_$idx.wav")
            if (outFile.exists()) outFile.delete()
            val latch = CountDownLatch(1)
            val uttId = "utt_$idx"
            tts.setPitch(pitch)
            tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) { if (utteranceId == uttId) latch.countDown() }
                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) { if (utteranceId == uttId) latch.countDown() }
            })
            tts.synthesizeToFile(text, null, outFile, uttId)
            latch.await(12, TimeUnit.SECONDS)
            if (!outFile.exists() || outFile.length() < 44) return null

            val raf = RandomAccessFile(outFile, "r")
            val header = ByteArray(44)
            raf.readFully(header)
            val bb = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
            val channels = bb.getShort(22).toInt().coerceIn(1, 2)
            val sampleRate = bb.getInt(24).coerceIn(8000, 48000)
            val pcmSize = (outFile.length() - 44).toInt().coerceAtLeast(0)
            val pcm = ByteArray(pcmSize)
            raf.readFully(pcm)
            raf.close()
            outFile.delete()
            WavData(pcm, sampleRate, channels, pcmSize.toFloat() / (sampleRate * channels * 2))
        } catch (e: Exception) { null }
    }

    private fun drawImageVideoFrame(
        canvas: Canvas, paint: Paint, w: Float, h: Float,
        img: Bitmap?, sc: SceneItem, frame: Int, progress: Float
    ) {
        canvas.drawColor(Color.BLACK)
        canvas.save()
        when (sc.effect) {
            "Zoom" -> {
                val scale = 1.0f + progress * 0.22f
                canvas.scale(scale, scale, w / 2f, h / 2f)
            }
            "Pan" -> {
                canvas.scale(1.22f, 1.22f, w / 2f, h / 2f)
                canvas.translate((progress - 0.5f) * w * 0.16f, 0f)
            }
            "Shake" -> {
                canvas.scale(1.12f, 1.12f, w / 2f, h / 2f)
                canvas.translate((sin(frame * 2.2) * 14f).toFloat(), (sin(frame * 2.9) * 10f).toFloat())
            }
        }
        img?.let {
            val imgRatio = it.width.toFloat() / it.height.toFloat()
            val viewRatio = w / h
            val rect = if (imgRatio > viewRatio) {
                val scaledW = h * imgRatio
                RectF((w - scaledW) / 2f, 0f, (w + scaledW) / 2f, h)
            } else {
                val scaledH = w / imgRatio
                RectF(0f, (h - scaledH) / 2f, w, (h + scaledH) / 2f)
            }
            canvas.drawBitmap(it, null, rect, paint)
        }
        canvas.restore()

        if (sc.dialogue.isNotBlank()) {
            drawSubtitles(canvas, paint, w, h, sc.dialogue)
        }
    }

    private fun drawAvatarFrame(
        canvas: Canvas, paint: Paint, w: Float, h: Float,
        bg: Bitmap?, c1: Bitmap?, c2: Bitmap?, sc: SceneItem, frame: Int, progress: Float
    ) {
        canvas.save()
        when (sc.effect) {
            "Zoom" -> {
                val scale = 1.0f + progress * 0.15f
                canvas.scale(scale, scale, w / 2f, h / 2f)
            }
            "Pan" -> {
                canvas.scale(1.12f, 1.12f, w / 2f, h / 2f)
                canvas.translate((progress - 0.5f) * w * 0.08f, 0f)
            }
            "Shake" -> {
                canvas.translate((sin(frame * 2.4) * 14f).toFloat(), (sin(frame * 3.1) * 10f).toFloat())
            }
        }

        if (bg != null) {
            canvas.drawBitmap(bg, null, RectF(0f, 0f, w, h), paint)
        } else {
            canvas.drawColor(Color.parseColor("#0F172A"))
            paint.color = Color.parseColor("#1E293B")
            canvas.drawRect(0f, h * 0.72f, w, h, paint)
        }

        val bounce = abs(sin(frame * 0.35)).toFloat() * 18f
        val charW = w * 0.40f
        val charH = h * 0.44f
        val baseY = h * 0.32f

        paint.alpha = if (sc.speaker == 0) 255 else 185
        drawChar(canvas, paint, c1, w * 0.06f, baseY - if (sc.speaker == 0) bounce else 0f, charW, charH, "SHERU", Color.parseColor("#DC2626"))

        paint.alpha = if (sc.speaker == 1) 255 else 185
        drawChar(canvas, paint, c2, w * 0.54f, baseY - if (sc.speaker == 1) bounce else 0f, charW, charH, "GOLU", Color.parseColor("#2563EB"))

        paint.alpha = 255
        canvas.restore()

        drawSubtitles(canvas, paint, w, h, sc.dialogue)
    }

    private fun drawChar(canvas: Canvas, paint: Paint, bmp: Bitmap?, x: Float, y: Float, w: Float, h: Float, label: String, color: Int) {
        if (bmp != null) {
            canvas.drawBitmap(bmp, null, RectF(x, y, x + w, y + h), paint)
        } else {
            paint.color = color
            canvas.drawRoundRect(x + w * 0.1f, y + h * 0.25f, x + w * 0.9f, y + h, 36f, 36f, paint)
            paint.color = Color.parseColor("#F1C27D")
            canvas.drawCircle(x + w / 2f, y + h * 0.22f, w * 0.25f, paint)
            paint.color = Color.WHITE
            paint.textSize = w * 0.15f
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(label, x + w / 2f, y + h * 0.65f, paint)
        }
    }

    private fun drawSubtitles(canvas: Canvas, paint: Paint, w: Float, h: Float, text: String) {
        paint.color = Color.argb(200, 0, 0, 0)
        canvas.drawRoundRect(w * 0.05f, h * 0.80f, w * 0.95f, h * 0.94f, 22f, 22f, paint)
        paint.color = Color.parseColor("#10E88A")
        paint.textSize = w * 0.042f
        paint.textAlign = Paint.Align.CENTER
        paint.typeface = Typeface.DEFAULT_BOLD
        val words = text.trim().split(" ")
        canvas.drawText(words.take(6).joinToString(" "), w / 2f, h * 0.86f, paint)
        val line2 = words.drop(6).take(6).joinToString(" ")
        if (line2.isNotEmpty()) canvas.drawText(line2, w / 2f, h * 0.915f, paint)
    }
}
