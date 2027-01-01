#!/bin/bash
set -e

rm -f app/src/main/java/com/desitoon/studio/GeminiDirector.kt

cat << 'EOT' > app/src/main/AndroidManifest.xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <application
        android:label="DesiAI Hub"
        android:theme="@style/Theme.DesiToonStudio">
        <activity
            android:name=".MainActivity"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOT

cat << 'EOT' > app/src/main/java/com/desitoon/studio/AiServices.kt
package com.desitoon.studio

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import kotlin.random.Random

data class SceneItem(
    val id: Long = System.nanoTime(),
    val speaker: Int = 0,
    val expression: String = "Normal",
    val effect: String = "Zoom", // None, Zoom, Pan, Shake
    val dialogue: String = ""
)

object AiServices {

    fun generateImage(prompt: String, style: String, pollinationsKey: String = ""): Result<Bitmap> {
        return try {
            val fullPrompt = "$prompt, $style, high detail, vibrant colors"
            val encoded = URLEncoder.encode(fullPrompt, "UTF-8").replace("+", "%20")
            val seed = Random.nextInt(1, 999999)
            val endpoint = if (pollinationsKey.isNotBlank()) {
                "https://gen.pollinations.ai/image/$encoded?model=flux&width=768&height=768&seed=$seed"
            } else {
                "https://image.pollinations.ai/prompt/$encoded?width=768&height=768&seed=$seed"
            }

            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                setRequestProperty("User-Agent", "Mozilla/5.0")
                if (pollinationsKey.isNotBlank()) {
                    setRequestProperty("Authorization", "Bearer ${pollinationsKey.trim()}")
                }
                connectTimeout = 25000
                readTimeout = 45000
            }

            if (conn.responseCode !in 200..299) {
                return Result.failure(Exception("Image API Error ${conn.responseCode}"))
            }

            val bmp = conn.inputStream.use { BitmapFactory.decodeStream(it) }
                ?: return Result.failure(Exception("Image decode nahi ho payi, dubara try karo"))
            Result.success(bmp)
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    fun saveBitmapToGallery(context: Context, bitmap: Bitmap): String {
        val fileName = "DesiAI_${System.currentTimeMillis()}.png"
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val cv = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/DesiAIHub")
            }
            val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv)
            uri?.let {
                context.contentResolver.openOutputStream(it)?.use { out ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                }
            }
            "Pictures/DesiAIHub/$fileName"
        } else {
            val f = java.io.File(context.cacheDir, fileName)
            f.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            f.absolutePath
        }
    }

    fun generateScript(apiKey: String, topic: String): Result<List<SceneItem>> {
        return try {
            val endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${apiKey.trim()}"
            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                doOutput = true
                connectTimeout = 20000
                readTimeout = 25000
            }

            val prompt = """
                Write a short 5-line funny Hindi/Hinglish comedy script between two characters:
                0 = Sheru (Don style, attitude)
                1 = Golu (innocent, funny)
                Topic: $topic
                Reply ONLY in this exact format, one scene per line, no extra text:
                SPEAKER_NUMBER|EXPRESSION|EFFECT|DIALOGUE
                SPEAKER_NUMBER is 0 or 1, EXPRESSION is Normal/Angry/Laugh/Shocked, EFFECT is Zoom/Pan/Shake/None, DIALOGUE is short punchy Hinglish (max 12 words).
            """.trimIndent()

            val body = JSONObject().apply {
                put("contents", JSONArray().put(
                    JSONObject().put("parts", JSONArray().put(
                        JSONObject().put("text", prompt)
                    ))
                ))
            }

            OutputStreamWriter(conn.outputStream).use { it.write(body.toString()) }

            val stream = if (conn.responseCode in 200..299) conn.inputStream else conn.errorStream
            val responseText = BufferedReader(InputStreamReader(stream)).use { it.readText() }

            if (conn.responseCode !in 200..299) {
                return Result.failure(Exception("API Error ${conn.responseCode}: ${responseText.take(100)}"))
            }

            val text = JSONObject(responseText)
                .getJSONArray("candidates").getJSONObject(0)
                .getJSONObject("content").getJSONArray("parts").getJSONObject(0)
                .getString("text")

            val scenes = text.lines()
                .map { it.trim() }
                .filter { it.contains("|") }
                .mapNotNull { line ->
                    val p = line.split("|")
                    if (p.size >= 4) {
                        val sp = p[0].trim().toIntOrNull()?.coerceIn(0, 1) ?: 0
                        val exp = p[1].trim().ifEmpty { "Normal" }
                        val eff = p[2].trim().ifEmpty { "Zoom" }
                        val dlg = p.subList(3, p.size).joinToString(" ").trim()
                        if (dlg.isNotEmpty()) SceneItem(speaker = sp, expression = exp, effect = eff, dialogue = dlg) else null
                    } else null
                }

            if (scenes.isEmpty()) Result.failure(Exception("Script parse nahi ho paya"))
            else Result.success(scenes)
        } catch (e: Exception) {
            Result.failure(e)
        }
    }
}
EOT

cat << 'EOT' > app/src/main/java/com/desitoon/studio/VideoExporter.kt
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
EOT

cat << 'EOT' > app/src/main/java/com/desitoon/studio/MainActivity.kt
package com.desitoon.studio

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

private val BgDark = Color(0xFF0A0D12)
private val CardDark = Color(0xFF151A22)
private val MintAccent = Color(0xFF10E88A)
private val TextGray = Color(0xFF9CA3AF)

class MainActivity : ComponentActivity() {
    private var tts: TextToSpeech? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        tts = TextToSpeech(this) { status ->
            if (status == TextToSpeech.SUCCESS) {
                tts?.language = Locale("hi", "IN")
            }
        }
        setContent {
            MaterialTheme(
                colorScheme = darkColorScheme(
                    background = BgDark,
                    surface = CardDark,
                    primary = MintAccent,
                    onPrimary = Color.Black
                )
            ) {
                DesiAiHubApp(tts = tts)
            }
        }
    }

    override fun onDestroy() {
        tts?.shutdown()
        super.onDestroy()
    }
}

private fun loadBitmap(context: Context, uri: Uri): Bitmap? {
    return try {
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) }
    } catch (e: Exception) { null }
}

@Composable
fun DesiAiHubApp(tts: TextToSpeech?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { context.getSharedPreferences("desiai_prefs", Context.MODE_PRIVATE) }

    // Navigation: 0=Home, 1=Create, 2=Agent, 3=Assets
    var currentTab by remember { mutableIntStateOf(0) }
    // Create sub-mode: 0=AI Image, 1=AI Video, 2=Talking Avatar
    var createMode by remember { mutableIntStateOf(0) }

    // Keys
    var geminiKey by remember { mutableStateOf(prefs.getString("gemini_key", "") ?: "") }
    var pollinationsKey by remember { mutableStateOf(prefs.getString("pollinations_key", "") ?: "") }

    // Shared Bitmaps
    var generatedBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var bgBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var char1Bitmap by remember { mutableStateOf<Bitmap?>(null) }
    var char2Bitmap by remember { mutableStateOf<Bitmap?>(null) }

    // Shared Scenes
    var scenes by remember {
        mutableStateOf(
            listOf(
                SceneItem(speaker = 0, expression = "Angry", effect = "Zoom", dialogue = "Oye Golu! Chai ka bill kaun dega?"),
                SceneItem(speaker = 1, expression = "Shocked", effect = "Shake", dialogue = "Bhai mera batua toh ghar pe reh gaya!"),
                SceneItem(speaker = 0, expression = "Laugh", effect = "Pan", dialogue = "Chal phir bartan dhone ke liye ready ho ja!")
            )
        )
    }

    val pickBg = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri -> uri?.let { bgBitmap = loadBitmap(context, it) } }
    val pickC1 = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri -> uri?.let { char1Bitmap = loadBitmap(context, it) } }
    val pickC2 = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri -> uri?.let { char2Bitmap = loadBitmap(context, it) } }
    val pickVideoImg = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri -> uri?.let { generatedBitmap = loadBitmap(context, it) } }

    Scaffold(
        containerColor = BgDark,
        bottomBar = {
            NavigationBar(containerColor = Color(0xFF0E131A)) {
                val items = listOf(
                    Triple("Home", Icons.Default.Home, 0),
                    Triple("Create", Icons.Default.Add, 1),
                    Triple("Agent", Icons.Default.Star, 2),
                    Triple("Assets", Icons.Default.Settings, 3)
                )
                items.forEach { (label, icon, idx) ->
                    NavigationBarItem(
                        selected = currentTab == idx,
                        onClick = { currentTab = idx },
                        icon = { Icon(icon, contentDescription = label) },
                        label = { Text(label, fontSize = 11.sp) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = MintAccent,
                            selectedTextColor = MintAccent,
                            unselectedIconColor = TextGray,
                            unselectedTextColor = TextGray,
                            indicatorColor = Color(0xFF162722)
                        )
                    )
                }
            }
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 14.dp, vertical = 10.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // Top Bar (DomoAI style)
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(MintAccent),
                        contentAlignment = Alignment.Center
                    ) {
                        Text("D", color = Color.Black, fontWeight = FontWeight.ExtraBold, fontSize = 18.sp)
                    }
                    Text("DesiAI Hub", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
                }
                Button(
                    onClick = { currentTab = 1; createMode = 0 },
                    colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                    shape = RoundedCornerShape(50),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp)
                ) {
                    Text("Create Now →", fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
            }

            when (currentTab) {
                0 -> HomeDashboard(
                    onOpenAgent = { currentTab = 2 },
                    onOpenVideo = { currentTab = 1; createMode = 1 },
                    onOpenImage = { currentTab = 1; createMode = 0 },
                    onOpenAvatar = { currentTab = 1; createMode = 2 }
                )
                1 -> CreateStudioScreen(
                    tts = tts,
                    createMode = createMode,
                    onModeChange = { createMode = it },
                    pollinationsKey = pollinationsKey,
                    generatedBitmap = generatedBitmap,
                    onBitmapGenerated = { generatedBitmap = it },
                    bgBitmap = bgBitmap,
                    char1Bitmap = char1Bitmap,
                    char2Bitmap = char2Bitmap,
                    scenes = scenes,
                    onScenesChange = { scenes = it },
                    onPickVideoImg = { pickVideoImg.launch("image/*") },
                    onPickBg = { pickBg.launch("image/*") },
                    onPickC1 = { pickC1.launch("image/*") },
                    onPickC2 = { pickC2.launch("image/*") }
                )
                2 -> AgentScreen(
                    geminiKey = geminiKey,
                    scenes = scenes,
                    onScenesGenerated = {
                        scenes = it
                        currentTab = 1
                        createMode = 2
                    },
                    onOpenKeys = { currentTab = 3 }
                )
                3 -> AssetsAndKeysScreen(
                    geminiKey = geminiKey,
                    pollinationsKey = pollinationsKey,
                    onSaveKeys = { g, p ->
                        geminiKey = g
                        pollinationsKey = p
                        prefs.edit().putString("gemini_key", g).putString("pollinations_key", p).apply()
                        Toast.makeText(context, "Keys Saved!", Toast.LENGTH_SHORT).show()
                    },
                    bgBitmap = bgBitmap,
                    char1Bitmap = char1Bitmap,
                    char2Bitmap = char2Bitmap,
                    onPickBg = { pickBg.launch("image/*") },
                    onPickC1 = { pickC1.launch("image/*") },
                    onPickC2 = { pickC2.launch("image/*") }
                )
            }
        }
    }
}

@Composable
fun HomeDashboard(
    onOpenAgent: () -> Unit,
    onOpenVideo: () -> Unit,
    onOpenImage: () -> Unit,
    onOpenAvatar: () -> Unit
) {
    // Hero Banner (DomoAI style)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(175.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(
                Brush.linearGradient(listOf(Color(0xFF132A2E), Color(0xFF0F172A), Color(0xFF1E1B4B)))
            )
            .padding(18.dp)
    ) {
        Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.SpaceBetween) {
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .background(Color(0x33FFFFFF))
                    .padding(horizontal = 10.dp, vertical = 3.dp)
            ) {
                Text("V3 • 100% Free", color = MintAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold)
            }
            Column {
                Text("DesiAI Studio V3 is Here", color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold)
                Text("AI Images, Image-to-Video & Talking Avatars — Unlimited", color = TextGray, fontSize = 12.sp)
            }
            Button(
                onClick = onOpenImage,
                colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black),
                shape = RoundedCornerShape(50),
                contentPadding = PaddingValues(horizontal = 18.dp, vertical = 6.dp)
            ) {
                Text("↗ Try Now", fontWeight = FontWeight.Bold, fontSize = 13.sp)
            }
        }
    }

    // 2x2 Grid (DomoAI style)
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        HubCard("AI Agent", Icons.Default.Star, Modifier.weight(1f), onOpenAgent)
        HubCard("AI Video", Icons.Default.PlayArrow, Modifier.weight(1f), onOpenVideo)
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        HubCard("AI Image", Icons.Default.Create, Modifier.weight(1f), onOpenImage)
        HubCard("Talking Avatar", Icons.Default.Face, Modifier.weight(1f), onOpenAvatar)
    }

    // Quick Apps section
    Text("Quick Apps", color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)

    QuickAppRow(
        title = "Image to Video",
        desc = "Convert any AI or Gallery image into animated MP4 with motion & Hindi voice.",
        onClick = onOpenVideo
    )
    QuickAppRow(
        title = "Sheru Bhai Talking Studio",
        desc = "Create multi-scene 2D cartoon comedy reels with auto voiceover & subtitles.",
        onClick = onOpenAvatar
    )
}

@Composable
fun HubCard(title: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Column(
        modifier = modifier
            .height(96.dp)
            .clip(RoundedCornerShape(16.dp))
            .background(CardDark)
            .clickable { onClick() }
            .padding(14.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Icon(icon, contentDescription = title, tint = Color.White, modifier = Modifier.size(28.dp))
        Spacer(Modifier.height(8.dp))
        Text(title, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
fun QuickAppRow(title: String, desc: String, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(CardDark)
            .clickable { onClick() }
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            Spacer(Modifier.height(3.dp))
            Text(desc, color = TextGray, fontSize = 12.sp)
        }
        Icon(Icons.Default.ArrowForward, contentDescription = null, tint = MintAccent)
    }
}

@Composable
fun CreateStudioScreen(
    tts: TextToSpeech?,
    createMode: Int,
    onModeChange: (Int) -> Unit,
    pollinationsKey: String,
    generatedBitmap: Bitmap?,
    onBitmapGenerated: (Bitmap) -> Unit,
    bgBitmap: Bitmap?,
    char1Bitmap: Bitmap?,
    char2Bitmap: Bitmap?,
    scenes: List<SceneItem>,
    onScenesChange: (List<SceneItem>) -> Unit,
    onPickVideoImg: () -> Unit,
    onPickBg: () -> Unit,
    onPickC1: () -> Unit,
    onPickC2: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    // Mode Pills
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        listOf("AI Image" to 0, "AI Video" to 1, "Avatar" to 2).forEach { (label, idx) ->
            Button(
                modifier = Modifier.weight(1f),
                onClick = { onModeChange(idx) },
                colors = ButtonDefaults.buttonColors(
                    containerColor = if (createMode == idx) MintAccent else CardDark,
                    contentColor = if (createMode == idx) Color.Black else Color.White
                ),
                contentPadding = PaddingValues(vertical = 8.dp)
            ) { Text(label, fontSize = 12.sp, fontWeight = FontWeight.Bold) }
        }
    }

    when (createMode) {
        // 0: AI IMAGE GENERATOR
        0 -> {
            var prompt by remember { mutableStateOf("2D Indian cartoon funny man wearing sunglasses at chai tapri") }
            var style by remember { mutableStateOf("2D cartoon illustration") }
            var isLoading by remember { mutableStateOf(false) }

            OutlinedTextField(
                value = prompt,
                onValueChange = { prompt = it },
                label = { Text("Image Prompt (English mein likho)") },
                modifier = Modifier.fillMaxWidth()
            )
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                listOf("2D cartoon", "Anime style", "Cinematic 3D").forEach { st ->
                    OutlinedButton(
                        onClick = { style = st },
                        modifier = Modifier.weight(1f),
                        contentPadding = PaddingValues(4.dp)
                    ) { Text(st, fontSize = 11.sp, color = if (style == st) MintAccent else Color.White) }
                }
            }
            Button(
                modifier = Modifier.fillMaxWidth().height(48.dp),
                enabled = !isLoading && prompt.isNotBlank(),
                colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                onClick = {
                    isLoading = true
                    scope.launch {
                        val res = withContext(Dispatchers.IO) { AiServices.generateImage(prompt, style, pollinationsKey) }
                        isLoading = false
                        res.onSuccess { onBitmapGenerated(it) }
                            .onFailure { Toast.makeText(context, it.message, Toast.LENGTH_LONG).show() }
                    }
                }
            ) { Text(if (isLoading) "Generating AI Image..." else "Generate Free AI Image", fontWeight = FontWeight.Bold) }

            generatedBitmap?.let { bmp ->
                Image(
                    bmp.asImageBitmap(),
                    contentDescription = "Generated",
                    modifier = Modifier.fillMaxWidth().height(280.dp).clip(RoundedCornerShape(14.dp)),
                    contentScale = ContentScale.Crop
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(
                        modifier = Modifier.weight(1f),
                        onClick = {
                            val path = AiServices.saveBitmapToGallery(context, bmp)
                            Toast.makeText(context, "Saved: $path", Toast.LENGTH_LONG).show()
                        }
                    ) { Text("Save Gallery") }
                    Button(
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                        onClick = { onModeChange(1) }
                    ) { Text("Animate → Video", fontWeight = FontWeight.Bold) }
                }
            }
        }

        // 1: IMAGE TO VIDEO
        1 -> {
            var motion by remember { mutableStateOf("Zoom") }
            var voiceText by remember { mutableStateOf("Sheru Bhai ka swag sabse alag hai!") }
            var isVertical by remember { mutableStateOf(true) }
            var isExporting by remember { mutableStateOf(false) }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(220.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(CardDark)
                    .clickable { onPickVideoImg() },
                contentAlignment = Alignment.Center
            ) {
                if (generatedBitmap != null) {
                    Image(generatedBitmap.asImageBitmap(), "Video Image", modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                } else {
                    Text("Tap to Pick Image (or Generate in AI Image)", color = TextGray)
                }
            }

            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                listOf("Zoom", "Pan", "Shake").forEach { m ->
                    OutlinedButton(onClick = { motion = m }, modifier = Modifier.weight(1f)) {
                        Text(m, color = if (motion == m) MintAccent else Color.White)
                    }
                }
                OutlinedButton(onClick = { isVertical = !isVertical }) {
                    Text(if (isVertical) "9:16" else "16:9", color = MintAccent)
                }
            }

            OutlinedTextField(
                value = voiceText,
                onValueChange = { voiceText = it },
                label = { Text("Hindi Voiceover + Subtitle (Optional)") },
                modifier = Modifier.fillMaxWidth()
            )

            Button(
                modifier = Modifier.fillMaxWidth().height(50.dp),
                enabled = !isExporting && generatedBitmap != null,
                colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                onClick = {
                    isExporting = true
                    scope.launch {
                        val path = withContext(Dispatchers.IO) {
                            VideoExporter.exportImageToVideo(context, tts, isVertical, generatedBitmap!!, motion, voiceText, 0.95f)
                        }
                        isExporting = false
                        Toast.makeText(context, "Saved: $path", Toast.LENGTH_LONG).show()
                    }
                }
            ) { Text(if (isExporting) "Rendering MP4 Video..." else "Export AI Video (MP4)", fontWeight = FontWeight.Bold) }
        }

        // 2: TALKING AVATAR STUDIO
        2 -> {
            var isVertical by remember { mutableStateOf(true) }
            var isExporting by remember { mutableStateOf(false) }

            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
                OutlinedButton(onClick = onPickBg, modifier = Modifier.weight(1f)) { Text("BG", maxLines = 1) }
                OutlinedButton(onClick = onPickC1, modifier = Modifier.weight(1f)) { Text("Sheru", maxLines = 1) }
                OutlinedButton(onClick = onPickC2, modifier = Modifier.weight(1f)) { Text("Golu", maxLines = 1) }
                OutlinedButton(onClick = { isVertical = !isVertical }) { Text(if (isVertical) "9:16" else "16:9") }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("Scenes (${scenes.size})", color = Color.White, fontWeight = FontWeight.Bold)
                Button(
                    onClick = { onScenesChange(scenes + SceneItem(speaker = scenes.size % 2, dialogue = "Naya dialogue...")) },
                    colors = ButtonDefaults.buttonColors(containerColor = CardDark, contentColor = MintAccent)
                ) { Text("+ Add Scene") }
            }

            scenes.forEachIndexed { index, sc ->
                Card(colors = CardDefaults.cardColors(containerColor = CardDark)) {
                    Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("#${index + 1}", color = MintAccent, fontWeight = FontWeight.Bold)
                            OutlinedButton(onClick = {
                                onScenesChange(scenes.mapIndexed { i, it -> if (i == index) it.copy(speaker = 1 - it.speaker) else it })
                            }) { Text(if (sc.speaker == 0) "Sheru" else "Golu") }
                            OutlinedButton(onClick = {
                                val next = when (sc.effect) { "Zoom" -> "Pan"; "Pan" -> "Shake"; "Shake" -> "None"; else -> "Zoom" }
                                onScenesChange(scenes.mapIndexed { i, it -> if (i == index) it.copy(effect = next) else it })
                            }) { Text(sc.effect) }
                            if (scenes.size > 1) {
                                IconButton(onClick = { onScenesChange(scenes.filterIndexed { i, _ -> i != index }) }) {
                                    Icon(Icons.Default.Delete, "Del", tint = Color(0xFFF87171))
                                }
                            }
                        }
                        OutlinedTextField(
                            value = sc.dialogue,
                            onValueChange = { txt ->
                                onScenesChange(scenes.mapIndexed { i, it -> if (i == index) it.copy(dialogue = txt) else it })
                            },
                            modifier = Modifier.fillMaxWidth()
                        )
                    }
                }
            }

            Button(
                modifier = Modifier.fillMaxWidth().height(50.dp),
                enabled = !isExporting,
                colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                onClick = {
                    isExporting = true
                    scope.launch {
                        val path = withContext(Dispatchers.IO) {
                            VideoExporter.exportTalkingAvatar(context, tts, isVertical, bgBitmap, char1Bitmap, char2Bitmap, scenes)
                        }
                        isExporting = false
                        Toast.makeText(context, "Saved: $path", Toast.LENGTH_LONG).show()
                    }
                }
            ) { Text(if (isExporting) "Rendering Avatar Video..." else "Export Talking Avatar (MP4)", fontWeight = FontWeight.Bold) }
        }
    }
}

@Composable
fun AgentScreen(
    geminiKey: String,
    scenes: List<SceneItem>,
    onScenesGenerated: (List<SceneItem>) -> Unit,
    onOpenKeys: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var topic by remember { mutableStateOf("Sheru Bhai ne naya iPhone liya jo nakli nikla") }
    var isLoading by remember { mutableStateOf(false) }

    Text("AI Script Agent", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
    Text("Topic likho aur AI poora comedy video script bana kar Talking Avatar studio mein load kar dega.", color = TextGray, fontSize = 13.sp)

    OutlinedTextField(
        value = topic,
        onValueChange = { topic = it },
        label = { Text("Comedy Video Topic") },
        modifier = Modifier.fillMaxWidth()
    )

    if (geminiKey.isBlank()) {
        OutlinedButton(onClick = onOpenKeys, modifier = Modifier.fillMaxWidth()) {
            Text("Add Gemini Free API Key in Assets Tab", color = MintAccent)
        }
    }

    Button(
        modifier = Modifier.fillMaxWidth().height(48.dp),
        enabled = !isLoading && geminiKey.isNotBlank(),
        colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
        onClick = {
            isLoading = true
            scope.launch {
                val res = withContext(Dispatchers.IO) { AiServices.generateScript(geminiKey, topic) }
                isLoading = false
                res.onSuccess {
                    Toast.makeText(context, "${it.size} Scenes Ready!", Toast.LENGTH_SHORT).show()
                    onScenesGenerated(it)
                }.onFailure {
                    Toast.makeText(context, it.message, Toast.LENGTH_LONG).show()
                }
            }
        }
    ) { Text(if (isLoading) "Agent Script Likh Raha Hai..." else "Generate Script with AI Agent", fontWeight = FontWeight.Bold) }

    Divider(color = Color(0xFF1F2937))
    Text("Offline Quick Templates (No API Needed)", color = Color.White, fontWeight = FontWeight.Bold)
    OutlinedButton(
        modifier = Modifier.fillMaxWidth(),
        onClick = {
            onScenesGenerated(
                listOf(
                    SceneItem(speaker = 0, effect = "Zoom", dialogue = "Oye Golu! Dekh tere bhai ne naya iPhone le liya!"),
                    SceneItem(speaker = 1, effect = "Shake", dialogue = "Arre baap re! Bhai itne paise kahan se aaye?"),
                    SceneItem(speaker = 0, effect = "Pan", dialogue = "Sheru Bhai ka jalwa hai, cash mein uthaya hai!"),
                    SceneItem(speaker = 1, effect = "Zoom", dialogue = "Par bhai iske peeche toh aam bana hai, seb nahi!"),
                    SceneItem(speaker = 0, effect = "Shake", dialogue = "Chup kar! Chor Bazaar wale ne naya model bola tha!")
                )
            )
        }
    ) { Text("Load Template: Sheru ka Nakli iPhone", color = MintAccent) }
}

@Composable
fun AssetsAndKeysScreen(
    geminiKey: String,
    pollinationsKey: String,
    onSaveKeys: (String, String) -> Unit,
    bgBitmap: Bitmap?,
    char1Bitmap: Bitmap?,
    char2Bitmap: Bitmap?,
    onPickBg: () -> Unit,
    onPickC1: () -> Unit,
    onPickC2: () -> Unit
) {
    var gKey by remember { mutableStateOf(geminiKey) }
    var pKey by remember { mutableStateOf(pollinationsKey) }

    Text("API Keys & Studio Assets", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)

    Card(colors = CardDefaults.cardColors(containerColor = CardDark)) {
        Column(modifier = Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = gKey,
                onValueChange = { gKey = it },
                label = { Text("Gemini Free API Key (For AI Agent)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            OutlinedTextField(
                value = pKey,
                onValueChange = { pKey = it },
                label = { Text("Pollinations Key (Optional — works free without key)") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth()
            )
            Button(
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.buttonColors(containerColor = MintAccent, contentColor = Color.Black),
                onClick = { onSaveKeys(gKey, pKey) }
            ) { Text("Save Keys", fontWeight = FontWeight.Bold) }
        }
    }

    Text("Default Cartoon Assets", color = Color.White, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        OutlinedButton(onClick = onPickBg, modifier = Modifier.weight(1f)) {
            Text(if (bgBitmap != null) "BG ✓" else "Pick BG")
        }
        OutlinedButton(onClick = onPickC1, modifier = Modifier.weight(1f)) {
            Text(if (char1Bitmap != null) "Sheru ✓" else "Sheru PNG")
        }
        OutlinedButton(onClick = onPickC2, modifier = Modifier.weight(1f)) {
            Text(if (char2Bitmap != null) "Golu ✓" else "Golu PNG")
        }
    }
}
EOT

echo "✅ V3 DesiAI Hub code updated!"
