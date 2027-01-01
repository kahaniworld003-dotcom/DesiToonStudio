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
