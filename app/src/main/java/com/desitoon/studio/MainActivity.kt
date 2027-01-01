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
