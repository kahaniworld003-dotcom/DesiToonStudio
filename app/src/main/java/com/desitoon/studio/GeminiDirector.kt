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
