#!/bin/bash
set -e

mkdir -p .github/workflows
mkdir -p app/src/main/java/com/desitoon/studio
mkdir -p app/src/main/res/values

cat << 'EOT' > settings.gradle.kts
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "DesiToonStudio"
include(":app")
EOT

cat << 'EOT' > build.gradle.kts
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOT

cat << 'EOT' > gradle.properties
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.useAndroidX=true
kotlin.code.style=official
android.nonTransitiveRClass=true
EOT

cat << 'EOT' > app/build.gradle.kts
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.desitoon.studio"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.desitoon.studio"
        minSdk = 26
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
    composeOptions {
        kotlinCompilerExtensionVersion = "1.5.14"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.activity:activity-compose:1.9.0")
    implementation(platform("androidx.compose:compose-bom:2024.06.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui-tooling-preview")
}
EOT

cat << 'EOT' > app/src/main/res/values/themes.xml
<resources>
    <style name="Theme.DesiToonStudio" parent="android:Theme.Material.NoActionBar" />
</resources>
EOT

cat << 'EOT' > app/src/main/AndroidManifest.xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application
        android:label="Desi Toon Studio"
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

cat << 'EOT' > app/src/main/java/com/desitoon/studio/VideoExporter.kt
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
EOT

cat << 'EOT' > app/src/main/java/com/desitoon/studio/MainActivity.kt
package com.desitoon.studio

import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale
import kotlin.math.sin

data class ToonCharacter(
    val id: Int,
    val name: String,
    val x: Float,
    val y: Float,
    val shirtColor: Int,
    val hasShades: Boolean,
    val expression: String = "Normal"
)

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
                DesiToonApp(
                    onSpeak = { text, pitch ->
                        tts?.setPitch(pitch)
                        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "toon_line")
                    }
                )
            }
        }
    }

    override fun onDestroy() {
        tts?.shutdown()
        super.onDestroy()
    }
}

@Composable
fun DesiToonApp(onSpeak: (String, Float) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var isVertical by remember { mutableStateOf(true) }
    var bgIndex by remember { mutableIntStateOf(0) }
    var dialogue by remember { mutableStateOf("Sheru Bhai ka swag alag hai!") }
    var pitch by remember { mutableFloatStateOf(0.85f) }
    var isTalking by remember { mutableStateOf(false) }
    var isExporting by remember { mutableStateOf(false) }
    var animTick by remember { mutableIntStateOf(0) }
    var selectedCharId by remember { mutableIntStateOf(0) }

    var characters by remember {
        mutableStateOf(
            listOf(
                ToonCharacter(0, "Sheru", 0.32f, 0.48f, android.graphics.Color.parseColor("#DC2626"), true),
                ToonCharacter(1, "Golu", 0.68f, 0.50f, android.graphics.Color.parseColor("#2563EB"), false)
            )
        )
    }

    LaunchedEffect(isTalking) {
        while (isTalking) {
            animTick++
            delay(50)
        }
    }

    val bgColors = listOf(Color(0xFF1E293B), Color(0xFF3B2F2F), Color(0xFF0F172A), Color(0xFF00B140))

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0xFF0B0F19))
            .padding(12.dp)
            .verticalScroll(rememberScrollState()),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text("DESI TOON STUDIO", style = MaterialTheme.typography.titleLarge, color = Color(0xFFFACC15))
        Spacer(Modifier.height(8.dp))

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(if (isVertical) 340.dp else 210.dp)
                .background(bgColors[bgIndex % bgColors.size])
                .pointerInput(selectedCharId) {
                    detectDragGestures { change, dragAmount ->
                        change.consume()
                        characters = characters.map { ch ->
                            if (ch.id == selectedCharId) {
                                ch.copy(
                                    x = (ch.x + dragAmount.x / size.width).coerceIn(0.15f, 0.85f),
                                    y = (ch.y + dragAmount.y / size.height).coerceIn(0.2f, 0.75f)
                                )
                            } else ch
                        }
                    }
                }
        ) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                val w = size.width
                val h = size.height
                drawRect(Color(0xFF334155), topLeft = Offset(0f, h * 0.72f), size = Size(w, h * 0.28f))

                val mouthOpen = if (isTalking) ((sin(animTick * 0.8) + 1.0).toFloat() * 10f) else 2f

                characters.forEach { ch ->
                    val cx = ch.x * w
                    val cy = ch.y * h
                    val r = w * 0.09f

                    drawRoundRect(
                        color = Color(ch.shirtColor),
                        topLeft = Offset(cx - r * 0.9f, cy + r * 0.6f),
                        size = Size(r * 1.8f, r * 2.0f),
                        cornerRadius = CornerRadius(18f, 18f)
                    )
                    drawCircle(Color(0xFFF1C27D), radius = r, center = Offset(cx, cy))
                    if (ch.hasShades) {
                        drawRect(Color.Black, Offset(cx - r * 0.65f, cy - r * 0.2f), Size(r * 0.55f, r * 0.3f))
                        drawRect(Color.Black, Offset(cx + r * 0.1f, cy - r * 0.2f), Size(r * 0.55f, r * 0.3f))
                    } else {
                        drawCircle(Color.White, r * 0.18f, Offset(cx - r * 0.35f, cy - r * 0.1f))
                        drawCircle(Color.White, r * 0.18f, Offset(cx + r * 0.35f, cy - r * 0.1f))
                        drawCircle(Color.Black, r * 0.08f, Offset(cx - r * 0.35f, cy - r * 0.1f))
                        drawCircle(Color.Black, r * 0.08f, Offset(cx + r * 0.35f, cy - r * 0.1f))
                    }
                    drawOval(
                        color = Color(0xFF7F1D1D),
                        topLeft = Offset(cx - r * 0.3f, cy + r * 0.3f),
                        size = Size(r * 0.6f, 6f + mouthOpen)
                    )
                }
            }
        }

        Spacer(Modifier.height(10.dp))

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = { selectedCharId = 0 }) { Text("Move Sheru") }
            Button(onClick = { selectedCharId = 1 }) { Text("Move Golu") }
            OutlinedButton(onClick = { bgIndex++ }) { Text("BG") }
            OutlinedButton(onClick = { isVertical = !isVertical }) { Text(if (isVertical) "9:16" else "16:9") }
        }

        Spacer(Modifier.height(10.dp))

        OutlinedTextField(
            value = dialogue,
            onValueChange = { dialogue = it },
            label = { Text("Dialogue (Hindi / Marathi)") },
            modifier = Modifier.fillMaxWidth()
        )

        Spacer(Modifier.height(6.dp))
        Text("Voice Pitch: ${String.format("%.2f", pitch)} (Low = Don, High = Funny)", color = Color.LightGray)
        Slider(value = pitch, onValueChange = { pitch = it }, valueRange = 0.5f..1.8f)

        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
            Button(
                modifier = Modifier.weight(1f),
                onClick = {
                    isTalking = true
                    onSpeak(dialogue, pitch)
                    scope.launch {
                        delay(3500)
                        isTalking = false
                    }
                }
            ) { Text("Play + Lip-Sync") }

            Button(
                modifier = Modifier.weight(1f),
                enabled = !isExporting,
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF16A34A)),
                onClick = {
                    isExporting = true
                    scope.launch {
                        val path = withContext(Dispatchers.IO) {
                            VideoExporter.exportMp4(context, isVertical, bgIndex, characters, dialogue, 5)
                        }
                        isExporting = false
                        Toast.makeText(context, "Saved: $path", Toast.LENGTH_LONG).show()
                    }
                }
            ) { Text(if (isExporting) "Exporting..." else "Export MP4") }
        }
    }
}
EOT

cat << 'EOT' > .github/workflows/build.yml
name: Build DesiToonStudio APK
on:
  push:
    branches: [ main ]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: 17
      - uses: gradle/actions/setup-gradle@v4
        with:
          gradle-version: 8.7
      - name: Build Debug APK
        run: gradle assembleDebug
      - name: Upload APK
        uses: actions/upload-artifact@v4
        with:
          name: DesiToonStudio-APK
          path: app/build/outputs/apk/debug/app-debug.apk
EOT

echo "✅ DesiToonStudio project ready!"
