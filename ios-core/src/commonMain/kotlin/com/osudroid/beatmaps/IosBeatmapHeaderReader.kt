package com.osudroid.beatmaps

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
    val objects: List<IosBeatmapObject>,
    val supportsPlay: Boolean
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
        val timingLines = mutableListOf<String>()
        val objectLines = mutableListOf<String>()

        for (rawLine in lines) {
            if (rawLine.startsWith(" ") || rawLine.startsWith("_")) continue
            val line = rawLine.trim()
            if (line.isEmpty() || line.startsWith("//")) continue

            if (line.startsWith("[") && line.endsWith("]")) {
                section = line.substring(1, line.lastIndex)
                continue
            }

            if (section == "HitObjects" || section == "TimingPoints") {
                if (section == "HitObjects") objectLines.add(line) else timingLines.add(line)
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
        val objectParser = IosObjectParser(
            format, od, difficulty.sliderNumber("SliderMultiplier"), difficulty.sliderNumber("SliderTickRate")
        )
        timingLines.forEach(objectParser::addTimingPoint)
        val objects = objectLines.mapNotNull(objectParser::parse).sortedBy { it.time }

        // Default (unmodded) approach timing and ScoreV1 difficulty factor from the Android game.
        val preempt = (if (ar > 5.0) 1200.0 - 150.0 * (ar - 5.0) else 1800.0 - 120.0 * ar).toInt().toDouble()
        // Same unmodded droid scale as CircleSizeCalculator.droidCSToDroidScale.
        val standardCS = cs.toFloat() - 6.855634f
        val droidScale = ((1 - 0.7f * (standardCS - 5) / 5) / 2 * 1.00041f).coerceAtLeast(0.001f)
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
            (64f * droidScale).toDouble(),
            objects,
            objects.isNotEmpty() && objects.size == objectLines.size
        )
    }

    private fun Map<String, String>.number(key: String, default: Double = 5.0) =
        get(key)?.toDoubleOrNull()?.takeIf { it.isFinite() }?.coerceIn(0.0, 10.0) ?: default

    private fun Map<String, String>.sliderNumber(key: String) =
        get(key)?.toDoubleOrNull()?.takeIf { it.isFinite() }?.coerceIn(0.1, 100.0) ?: 1.0
}
