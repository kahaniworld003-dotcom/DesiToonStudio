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
