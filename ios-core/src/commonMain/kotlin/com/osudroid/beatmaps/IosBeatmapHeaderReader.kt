package com.osudroid.beatmaps

class IosBeatmapCircle(
    val x: Double,
    val y: Double,
    val time: Double,
    val comboNumber: Int
)

class IosBeatmapHeader(
    val title: String,
    val artist: String,
    val version: String,
    val audioFilename: String,
    val greatWindow: Double,
    val okWindow: Double,
    val mehWindow: Double,
    val audioLeadIn: Double,
    val preempt: Double,
    val scoreMultiplier: Double,
    val circleRadius: Double,
    val circles: List<IosBeatmapCircle>,
    val supportsCirclePlay: Boolean
)

/** Loads the map data used by the iOS circle gameplay adapter. */
class IosBeatmapHeaderReader {
    fun read(text: String): IosBeatmapHeader? {
        val lines = text.removePrefix("\uFEFF").lineSequence().iterator()
        val header = lines.asSequence().firstOrNull { it.isNotBlank() }?.trim() ?: return null
        val prefix = "osu file format v"
        if (!header.startsWith(prefix)) return null
        val format = header.removePrefix(prefix).toIntOrNull() ?: return null

        var section = ""
        val general = mutableMapOf<String, String>()
        val metadata = mutableMapOf<String, String>()
        val difficulty = mutableMapOf<String, String>()
        val circles = mutableListOf<IosBeatmapCircle>()
        var hasUnsupportedObjects = false
        var comboNumber = 0

        for (rawLine in lines) {
            if (rawLine.startsWith(" ") || rawLine.startsWith("_")) continue
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("//")) continue

            if (line.startsWith("[") && line.endsWith("]")) {
                section = line.substring(1, line.lastIndex)
                continue
            }

            if (section == "HitObjects") {
                val parts = line.split(',', limit = 5)
                val type = parts.getOrNull(3)?.trim()?.toIntOrNull()
                val x = parts.getOrNull(0)?.trim()?.toDoubleOrNull()
                val y = parts.getOrNull(1)?.trim()?.toDoubleOrNull()
                val time = parts.getOrNull(2)?.trim()?.toDoubleOrNull()
                if (type == null || (type and 0b10001011) != 1 ||
                    x == null || !x.isFinite() || y == null || !y.isFinite() ||
                    time == null || !time.isFinite() || time !in 0.0..86_400_000.0) {
                    hasUnsupportedObjects = true
                    continue
                }
                comboNumber = if ((type and 4) != 0) 1 else comboNumber + 1
                val offsetTime = time + if (format < 5) 24.0 else 0.0
                circles.add(IosBeatmapCircle(x.coerceIn(0.0, 512.0), y.coerceIn(0.0, 512.0), offsetTime, comboNumber))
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
        val od = difficulty.number("OverallDifficulty")
        val ar = difficulty.number("ApproachRate", od)
        val cs = difficulty.number("CircleSize")
        val hp = difficulty.number("HPDrainRate")
        val window = DroidHitWindow(od)

        // Default (unmodded) approach timing and ScoreV1 difficulty factor from the Android game.
        val preempt = if (ar > 5.0) 1200.0 - 150.0 * (ar - 5.0) else 1800.0 - 120.0 * ar
        val scoreMultiplier = 1.0 + od / 10.0 + hp / 10.0 + (cs - 3.0) / 4.0

        return IosBeatmapHeader(
            metadata["TitleUnicode"].takeUnless { it.isNullOrBlank() } ?: metadata["Title"].orEmpty(),
            metadata["ArtistUnicode"].takeUnless { it.isNullOrBlank() } ?: metadata["Artist"].orEmpty(),
            metadata["Version"].orEmpty(),
            audioFilename,
            window.greatWindow,
            window.okWindow,
            window.mehWindow,
            general["AudioLeadIn"]?.toDoubleOrNull()?.takeIf { it.isFinite() }?.coerceIn(0.0, 30_000.0) ?: 0.0,
            preempt,
            scoreMultiplier,
            32.0 * (1.0 - 0.7 * (cs - 5.0) / 5.0),
            circles.sortedBy { it.time },
            circles.isNotEmpty() && !hasUnsupportedObjects
        )
    }

    private fun Map<String, String>.number(key: String, default: Double = 5.0) =
        get(key)?.toDoubleOrNull()?.takeIf { it.isFinite() }?.coerceIn(0.0, 10.0) ?: default
}
