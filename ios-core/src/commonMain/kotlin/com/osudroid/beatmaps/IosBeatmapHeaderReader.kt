package com.osudroid.beatmaps

class IosBeatmapHeader(
    val title: String,
    val artist: String,
    val version: String,
    val audioFilename: String,
    val greatWindow: Double,
    val okWindow: Double,
    val mehWindow: Double
)

/** Reads the sections needed to open a song before loading its hit objects. */
class IosBeatmapHeaderReader {
    fun read(text: String): IosBeatmapHeader? {
        val lines = text.removePrefix("\uFEFF").lineSequence().iterator()
        val format = lines.asSequence().firstOrNull { it.isNotBlank() }?.trim() ?: return null
        val prefix = "osu file format v"
        if (!format.startsWith(prefix) || format.removePrefix(prefix).toIntOrNull() == null) return null

        var section = ""
        val general = mutableMapOf<String, String>()
        val metadata = mutableMapOf<String, String>()
        val difficulty = mutableMapOf<String, String>()

        for (rawLine in lines) {
            if (rawLine.startsWith(" ") || rawLine.startsWith("_")) continue
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("//")) continue

            if (line.startsWith("[") && line.endsWith("]")) {
                section = line.substring(1, line.lastIndex)
                if (section == "HitObjects") break
                continue
            }

            val separator = line.indexOf(':')
            if (separator <= 0) continue
            val properties = when (section) {
                "General" -> general
                "Metadata" -> metadata
                "Difficulty" -> difficulty
                else -> continue
            }
            properties[line.substring(0, separator).trim()] = line.substring(separator + 1).trim()
        }

        val mode = general["Mode"]?.let { it.toIntOrNull() ?: return null } ?: 0
        if (mode != 0) return null
        val audioFilename = general["AudioFilename"]?.takeIf { it.isNotBlank() } ?: return null
        val overallDifficulty = difficulty["OverallDifficulty"]?.toDoubleOrNull()?.takeIf { it.isFinite() } ?: 5.0
        val window = DroidHitWindow(overallDifficulty)

        return IosBeatmapHeader(
            metadata["TitleUnicode"].takeUnless { it.isNullOrBlank() } ?: metadata["Title"].orEmpty(),
            metadata["ArtistUnicode"].takeUnless { it.isNullOrBlank() } ?: metadata["Artist"].orEmpty(),
            metadata["Version"].orEmpty(),
            audioFilename,
            window.greatWindow,
            window.okWindow,
            window.mehWindow
        )
    }
}
