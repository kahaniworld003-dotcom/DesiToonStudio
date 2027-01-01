#!/bin/bash
set -e

cat << 'EOT' > app/src/main/AndroidManifest.xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <application
        android:label="Desi Animaker AI"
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

cat << 'EOT' > app/src/main/java/com/desitoon/studio/GeminiDirector.kt
package com.desitoon.studio

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL

data class SceneItem(
    val id: Long = System.nanoTime(),
    val speaker: Int = 0, // 0 = Char 1, 1 = Char 2
    val expression: String = "Normal",
    val effect: String = "None", // None, Zoom, Shake
    val dialogue: String = ""
)

object GeminiDirector {
    fun generateScript(apiKey: String, topic: String): Result<List<SceneItem>> {
        return try {
            val endpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=${apiKey.trim()}"
            val url = URL(endpoint)
            val conn = (url.openConnection() as HttpURLConnection).apply {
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
                Reply ONLY in this exact format, one scene per line, no extra text or markdown:
                SPEAKER_NUMBER|EXPRESSION|EFFECT|DIALOGUE
                Where SPEAKER_NUMBER is 0 or 1, EXPRESSION is Normal/Angry/Laugh/Shocked, EFFECT is None/Zoom/Shake, and DIALOGUE is short punchy Hindi/Hinglish (max 12 words).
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
                return Result.failure(Exception("API Error ${conn.responseCode}: ${responseText.take(120)}"))
            }

            val json = JSONObject(responseText)
            val text = json.getJSONArray("candidates")
                .getJSONObject(0)
                .getJSONObject("content")
                .getJSONArray("parts")
                .getJSONObject(0)
                .getString("text")

            val scenes = text.lines()
                .map { it.trim() }
                .filter { it.contains("|") }
                .mapNotNull { line ->
                    val parts = line.split("|")
                    if (parts.size >= 4) {
                        val sp = parts[0].trim().toIntOrNull()?.coerceIn(0, 1) ?: 0
                        val exp = parts[1].trim().ifEmpty { "Normal" }
                        val eff = parts[2].trim().ifEmpty { "None" }
                        val dlg = parts.subList(3, parts.size).joinToString(" ").trim()
                        if (dlg.isNotEmpty()) SceneItem(speaker = sp, expression = exp, effect = eff, dialogue = dlg) else null
                    } else null
                }

            if (scenes.isEmpty()) Result.failure(Exception("Script parse nahi ho paya, dubara try karo"))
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

    fun exportMp4(
        context: Context,
        tts: TextToSpeech?,
        isVertical: Boolean,
        bgBitmap: Bitmap?,
        char1Bitmap: Bitmap?,
        char2Bitmap: Bitmap?,
        scenes: List<SceneItem>
    ): String {
        val activeScenes = scenes.filter { it.dialogue.isNotBlank() }
        if (activeScenes.isEmpty()) return "No scenes to export"

        val width = if (isVertical) 720 else 1280
        val height = if (isVertical) 1280 else 720
        val fps = 30

        // 1. Synthesize TTS audio per scene
        val sceneAudios = activeScenes.mapIndexed { idx, sc ->
            synthesizeSceneWav(context, tts, sc.dialogue, if (sc.speaker == 0) 0.85f else 1.25f, idx)
        }

        val hasAudio = sceneAudios.any { it != null && it.pcm.isNotEmpty() }
        val targetSampleRate = sceneAudios.firstOrNull { it != null }?.sampleRate ?: 22050
        val targetChannels = sceneAudios.firstOrNull { it != null }?.channels ?: 1

        val tempFile = File(context.cacheDir, "animaker_${System.currentTimeMillis()}.mp4")
        val muxer = MediaMuxer(tempFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

        // Video Encoder
        val vFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 3_500_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val vCodec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        vCodec.configure(vFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = vCodec.createInputSurface()
        vCodec.start()

        // Audio Encoder (if TTS audio available)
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
                pendingVideo.forEach { (bytes, info) -> muxer.writeSampleData(vTrack, ByteBuffer.wrap(bytes), info) }
                pendingAudio.forEach { (bytes, info) -> muxer.writeSampleData(aTrack, ByteBuffer.wrap(bytes), info) }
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

        // Feed Audio PCM
        if (hasAudio && aCodec != null) {
            var totalSamples = 0L
            val bytesPerSample = 2 * targetChannels
            sceneAudios.forEachIndexed { idx, wav ->
                val pcm = wav?.pcm ?: ByteArray((targetSampleRate * 2.5f).toInt() * bytesPerSample)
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

        // Render Video Frames
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        var globalFrame = 0
        activeScenes.forEachIndexed { idx, sc ->
            val dur = (sceneAudios[idx]?.durationSec ?: 2.8f).coerceAtLeast(1.8f)
            val frames = (dur * fps).toInt()
            for (f in 0 until frames) {
                val canvas = surface.lockCanvas(null)
                drawScene(canvas, paint, width.toFloat(), height.toFloat(), bgBitmap, char1Bitmap, char2Bitmap, sc, f)
                surface.unlockCanvasAndPost(canvas)
                drainVideo(false)
                globalFrame++
            }
        }
        drainVideo(true)

        vCodec.stop(); vCodec.release()
        aCodec?.stop(); aCodec?.release()
        if (muxerStarted) muxer.stop()
        muxer.release()

        val fileName = "DesiAnimaker_${System.currentTimeMillis()}.mp4"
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

    private fun synthesizeSceneWav(context: Context, tts: TextToSpeech?, text: String, pitch: Float, idx: Int): WavData? {
        if (tts == null) return null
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
            val durationSec = pcmSize.toFloat() / (sampleRate * channels * 2)
            WavData(pcm, sampleRate, channels, durationSec)
        } catch (e: Exception) {
            null
        }
    }

    private fun drawScene(
        canvas: Canvas, paint: Paint, w: Float, h: Float,
        bg: Bitmap?, c1: Bitmap?, c2: Bitmap?, scene: SceneItem, frame: Int
    ) {
        canvas.save()
        if (scene.effect == "Zoom") {
            val scale = 1.0f + (frame * 0.002f).coerceAtMost(0.15f)
            canvas.scale(scale, scale, w / 2f, h / 2f)
        } else if (scene.effect == "Shake") {
            val dx = (sin(frame * 2.5) * 14f).toFloat()
            val dy = (sin(frame * 3.1) * 10f).toFloat()
            canvas.translate(dx, dy)
        }

        // Background
        if (bg != null) {
            canvas.drawBitmap(bg, null, RectF(0f, 0f, w, h), paint)
        } else {
            canvas.drawColor(Color.parseColor("#111827"))
            paint.color = Color.parseColor("#1F2937")
            canvas.drawRect(0f, h * 0.72f, w, h, paint)
        }

        val bounce = abs(sin(frame * 0.35)).toFloat() * 18f
        val charW = w * 0.38f
        val charH = h * 0.44f
        val baseY = h * 0.32f

        // Character 1 (Left - Sheru)
        val c1Bounce = if (scene.speaker == 0) bounce else 0f
        paint.alpha = if (scene.speaker == 0) 255 else 190
        drawChar(canvas, paint, c1, w * 0.08f, baseY - c1Bounce, charW, charH, "SHERU", Color.parseColor("#DC2626"))

        // Character 2 (Right - Golu)
        val c2Bounce = if (scene.speaker == 1) bounce else 0f
        paint.alpha = if (scene.speaker == 1) 255 else 190
        drawChar(canvas, paint, c2, w * 0.54f, baseY - c2Bounce, charW, charH, "GOLU", Color.parseColor("#2563EB"))

        paint.alpha = 255
        canvas.restore()

        // Expression Badge
        paint.color = Color.argb(180, 0, 0, 0)
        canvas.drawRoundRect(w * 0.04f, h * 0.04f, w * 0.38f, h * 0.10f, 16f, 16f, paint)
        paint.color = Color.WHITE
        paint.textSize = w * 0.035f
        paint.textAlign = Paint.Align.LEFT
        canvas.drawText("${if (scene.speaker == 0) "Sheru" else "Golu"} • ${scene.expression}", w * 0.07f, h * 0.08f, paint)

        // Subtitles Box
        paint.color = Color.argb(200, 0, 0, 0)
        canvas.drawRoundRect(w * 0.05f, h * 0.79f, w * 0.95f, h * 0.94f, 22f, 22f, paint)
        paint.color = Color.parseColor("#FACC15")
        paint.textSize = w * 0.042f
        paint.textAlign = Paint.Align.CENTER
        paint.typeface = Typeface.DEFAULT_BOLD

        val words = scene.dialogue.split(" ")
        val line1 = words.take(6).joinToString(" ")
        val line2 = words.drop(6).take(6).joinToString(" ")
        canvas.drawText(line1, w / 2f, h * 0.855f, paint)
        if (line2.isNotEmpty()) {
            canvas.drawText(line2, w / 2f, h * 0.91f, paint)
        }
    }

    private fun drawChar(
        canvas: Canvas, paint: Paint, bmp: Bitmap?,
        x: Float, y: Float, w: Float, h: Float, label: String, fallbackColor: Int
    ) {
        if (bmp != null) {
            canvas.drawBitmap(bmp, null, RectF(x, y, x + w, y + h), paint)
        } else {
            paint.color = fallbackColor
            canvas.drawRoundRect(x + w * 0.1f, y + h * 0.25f, x + w * 0.9f, y + h, 36f, 36f, paint)
            paint.color = Color.parseColor("#F1C27D")
            canvas.drawCircle(x + w / 2f, y + h * 0.22f, w * 0.26f, paint)
            paint.color = Color.WHITE
            paint.textSize = w * 0.15f
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText(label, x + w / 2f, y + h * 0.65f, paint)
        }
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
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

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
            MaterialTheme(colorScheme = darkColorScheme()) {
                DesiAnimakerApp(tts = tts)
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
fun DesiAnimakerApp(tts: TextToSpeech?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { context.getSharedPreferences("animaker_prefs", Context.MODE_PRIVATE) }

    var apiKey by remember { mutableStateOf(prefs.getString("gemini_key", "") ?: "") }
    var topic by remember { mutableStateOf("Sheru Bhai aur Golu chai tapri par bill ke liye lad rahe hain") }
    var isVertical by remember { mutableStateOf(true) }
    var isGenerating by remember { mutableStateOf(false) }
    var isExporting by remember { mutableStateOf(false) }

    var bgBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var char1Bitmap by remember { mutableStateOf<Bitmap?>(null) }
    var char2Bitmap by remember { mutableStateOf<Bitmap?>(null) }

    var scenes by remember {
        mutableStateOf(
            listOf(
                SceneItem(speaker = 0, expression = "Angry", effect = "Zoom", dialogue = "Oye Golu! Chai ka bill kaun dega?"),
                SceneItem(speaker = 1, expression = "Shocked", effect = "Shake", dialogue = "Bhai mera batua toh ghar pe reh gaya!"),
                SceneItem(speaker = 0, expression = "Laugh", effect = "None", dialogue = "Chal phir bartan dhone ke liye ready ho ja!")
            )
        )
    }

    val pickBg = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        uri?.let { bgBitmap = loadBitmap(context, it) }
    }
    val pickChar1 = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        uri?.let { char1Bitmap = loadBitmap(context, it) }
    }
    val pickChar2 = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        uri?.let { char2Bitmap = loadBitmap(context, it) }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0xFF0B0F19))
            .padding(12.dp)
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Text("DESI ANIMAKER AI (V2)", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color(0xFFFACC15))

        // Preview Box
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(210.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(Color(0xFF1E293B)),
            contentAlignment = Alignment.Center
        ) {
            bgBitmap?.let {
                Image(it.asImageBitmap(), contentDescription = "BG", modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            }
            Row(
                modifier = Modifier.fillMaxSize().padding(12.dp),
                horizontalArrangement = Arrangement.SpaceEvenly,
                verticalAlignment = Alignment.Bottom
            ) {
                Box(modifier = Modifier.size(110.dp), contentAlignment = Alignment.Center) {
                    if (char1Bitmap != null) Image(char1Bitmap!!.asImageBitmap(), "Sheru", modifier = Modifier.fillMaxSize())
                    else Text("Sheru PNG", color = Color.White)
                }
                Box(modifier = Modifier.size(110.dp), contentAlignment = Alignment.Center) {
                    if (char2Bitmap != null) Image(char2Bitmap!!.asImageBitmap(), "Golu", modifier = Modifier.fillMaxSize())
                    else Text("Golu PNG", color = Color.White)
                }
            }
        }

        // Asset Pickers
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
            OutlinedButton(onClick = { pickBg.launch("image/*") }, modifier = Modifier.weight(1f)) { Text("BG", maxLines = 1) }
            OutlinedButton(onClick = { pickChar1.launch("image/*") }, modifier = Modifier.weight(1f)) { Text("Sheru PNG", maxLines = 1) }
            OutlinedButton(onClick = { pickChar2.launch("image/*") }, modifier = Modifier.weight(1f)) { Text("Golu PNG", maxLines = 1) }
        }

        // AI Director Section
        Card(colors = CardDefaults.cardColors(containerColor = Color(0xFF111827))) {
            Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("AI Script Director (Optional)", color = Color(0xFF38BDF8), fontWeight = FontWeight.SemiBold)
                OutlinedTextField(
                    value = apiKey,
                    onValueChange = {
                        apiKey = it
                        prefs.edit().putString("gemini_key", it).apply()
                    },
                    label = { Text("Gemini Free API Key (aistudio.google.com)") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = topic,
                    onValueChange = { topic = it },
                    label = { Text("Video Topic / Story Idea") },
                    modifier = Modifier.fillMaxWidth()
                )
                Button(
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !isGenerating && apiKey.isNotBlank(),
                    onClick = {
                        isGenerating = true
                        scope.launch {
                            val res = withContext(Dispatchers.IO) { GeminiDirector.generateScript(apiKey, topic) }
                            isGenerating = false
                            res.onSuccess { scenes = it }
                                .onFailure { Toast.makeText(context, it.message, Toast.LENGTH_LONG).show() }
                        }
                    }
                ) { Text(if (isGenerating) "AI Script Bana Raha Hai..." else "Generate AI Scenes") }
            }
        }

        // Scenes Editor (Offline Manual Mode bhi)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
            Text("Scenes (${scenes.size})", color = Color.White, fontWeight = FontWeight.Bold)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                OutlinedButton(onClick = { isVertical = !isVertical }) { Text(if (isVertical) "9:16" else "16:9") }
                Button(onClick = { scenes = scenes + SceneItem(speaker = scenes.size % 2, dialogue = "Naya dialogue...") }) { Text("+ Scene") }
            }
        }

        scenes.forEachIndexed { index, sc ->
            Card(colors = CardDefaults.cardColors(containerColor = Color(0xFF1E293B))) {
                Column(modifier = Modifier.padding(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("#${index + 1}", color = Color(0xFFFACC15), fontWeight = FontWeight.Bold)
                        OutlinedButton(onClick = {
                            scenes = scenes.mapIndexed { i, item -> if (i == index) item.copy(speaker = 1 - item.speaker) else item }
                        }) { Text(if (sc.speaker == 0) "Sheru" else "Golu") }
                        OutlinedButton(onClick = {
                            val nextEff = when (sc.effect) { "None" -> "Zoom"; "Zoom" -> "Shake"; else -> "None" }
                            scenes = scenes.mapIndexed { i, item -> if (i == index) item.copy(effect = nextEff) else item }
                        }) { Text(sc.effect) }
                        if (scenes.size > 1) {
                            TextButton(onClick = { scenes = scenes.filterIndexed { i, _ -> i != index } }) { Text("Del", color = Color(0xFFF87171)) }
                        }
                    }
                    OutlinedTextField(
                        value = sc.dialogue,
                        onValueChange = { txt ->
                            scenes = scenes.mapIndexed { i, item -> if (i == index) item.copy(dialogue = txt) else item }
                        },
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            }
        }

        // Export Button
        Button(
            modifier = Modifier.fillMaxWidth().height(52.dp),
            enabled = !isExporting,
            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF16A34A)),
            onClick = {
                isExporting = true
                scope.launch {
                    val result = withContext(Dispatchers.IO) {
                        VideoExporter.exportMp4(context, tts, isVertical, bgBitmap, char1Bitmap, char2Bitmap, scenes)
                    }
                    isExporting = false
                    Toast.makeText(context, "Saved: $result", Toast.LENGTH_LONG).show()
                }
            }
        ) {
            Text(if (isExporting) "Rendering Audio + Video MP4..." else "Export Full Video (MP4)", fontWeight = FontWeight.Bold)
        }
    }
}
EOT

echo "✅ V2 code updated!"
