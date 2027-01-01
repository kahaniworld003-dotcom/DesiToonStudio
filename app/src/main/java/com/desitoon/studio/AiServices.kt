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
