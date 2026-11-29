package com.osudroid.beatmaps

import com.osudroid.beatmaps.hitobjects.SliderPath
import com.osudroid.beatmaps.hitobjects.SliderPathType
import com.osudroid.beatmaps.timings.DifficultyControlPoint
import com.osudroid.beatmaps.timings.DifficultyControlPointManager
import com.osudroid.beatmaps.timings.TimingControlPoint
import com.osudroid.beatmaps.timings.TimingControlPointManager
import com.osudroid.math.Precision.almostEquals
import com.osudroid.math.Vector2
import kotlin.math.floor

class IosBeatmapObject(
    val x: Double,
    val y: Double,
    val time: Double,
    val comboNumber: Int,
    val slider: IosSlider?,
    val spinner: IosSpinner?
)

class IosSliderCheckpoint(val time: Double, val kind: Int)

class IosSlider internal constructor(
    private val path: SliderPath,
    private val spanDuration: Double,
    val duration: Double,
    val checkpoints: List<IosSliderCheckpoint>
) {
    val vertices: List<Vector2> get() = path.calculatedPath

    fun pointAt(elapsed: Double): Vector2 {
        val span = elapsed.coerceIn(0.0, duration) / spanDuration
        val index = floor(span).toInt()
        val fraction = span - index
        return path.positionAt(if (index % 2 == 0) fraction else 1.0 - fraction)
    }
}

class IosSpinner(val duration: Double, val requiredTurns: Double)

internal class IosObjectParser(
    private val format: Int,
    private val od: Double,
    private val sliderMultiplier: Double,
    private val tickRate: Double
) {
    private val timing = TimingControlPointManager()
    private val difficulty = DifficultyControlPointManager()
    private val offset = if (format < 5) 24.0 else 0.0
    private var comboNumber = 0
    private var previousSpinner = false

    fun addTimingPoint(line: String) {
        val columns = line.split(',', limit = 8)
        val time = columns.getOrNull(0)?.trim()?.toDoubleOrNull()
            ?.takeIf { it.isFinite() && it in -86_400_000.0..86_400_000.0 } ?: return
        val beat = columns.getOrNull(1)?.trim()?.toDoubleOrNull()
            ?.takeIf { it.isFinite() && it != 0.0 && it in -60_000.0..60_000.0 } ?: return
        val effectiveTime = time + offset
        val uninherited = columns.getOrNull(6)?.trim()?.let { it == "1" } ?: true

        if (uninherited && beat > 0) {
            val meter = columns.getOrNull(2)?.trim()?.toIntOrNull()?.coerceIn(1, 64) ?: 4
            timing.add(TimingControlPoint(effectiveTime, beat, meter))
        }

        val speedMultiplier = if (beat < 0) (-100 / beat).coerceIn(0.1, 10.0) else 1.0
        difficulty.add(DifficultyControlPoint(effectiveTime, speedMultiplier, true))
    }

    fun parse(line: String): IosBeatmapObject? {
        val parts = line.split(',', limit = 9)
        val type = parts.getOrNull(3)?.trim()?.toIntOrNull()?.and(0b10001011) ?: return null
        val start = position(parts.getOrNull(0), parts.getOrNull(1)) ?: return null
        start.x = start.x.coerceIn(0f, 512f)
        start.y = start.y.coerceIn(0f, 512f)
        val time = parts.getOrNull(2)?.trim()?.toDoubleOrNull()
            ?.takeIf { it.isFinite() && it in 0.0..86_400_000.0 }?.plus(offset) ?: return null

        val slider = if (type == 2) parseSlider(parts, time, start) else null
        val spinner = if (type == 8) parseSpinner(parts.getOrNull(5), time) else null
        if (type != 1 && slider == null && spinner == null) return null

        val rawType = parts[3].trim().toInt()
        comboNumber = if (comboNumber == 0 || (rawType and 4) != 0 || previousSpinner) 1 else comboNumber + 1
        previousSpinner = spinner != null
        return IosBeatmapObject(start.x.toDouble(), start.y.toDouble(), time, comboNumber, slider, spinner)
    }

    private fun parseSpinner(endTime: String?, start: Double): IosSpinner? {
        val end = endTime?.trim()?.toDoubleOrNull()
            ?.takeIf { it.isFinite() && it in 0.0..86_400_000.0 }?.plus(offset) ?: return null
        if (end < start) return null
        val duration = end - start
        val turns = if (duration < 50) 0.1 else (2 + 2 * od / 10) * duration / 1000
        return IosSpinner(duration, turns)
    }

    private fun position(x: String?, y: String?): Vector2? {
        val pointX = x?.trim()?.toFloatOrNull()?.takeIf { it.isFinite() && it in -4096f..4096f } ?: return null
        val pointY = y?.trim()?.toFloatOrNull()?.takeIf { it.isFinite() && it in -4096f..4096f } ?: return null
        return if (format < 128) Vector2(pointX.toInt(), pointY.toInt()) else Vector2(pointX, pointY)
    }

    private fun parseSlider(parts: List<String>, time: Double, head: Vector2): IosSlider? {
        val pathParts = parts.getOrNull(5)?.split('|')?.dropLastWhile { it.isEmpty() } ?: return null
        if (pathParts.size !in 2..129) return null
        val pathCode = pathParts[0].singleOrNull() ?: return null
        val spanCount = parts.getOrNull(6)?.trim()?.toIntOrNull()?.takeIf { it in 1..256 } ?: return null
        val length = parts.getOrNull(7)?.trim()?.toDoubleOrNull()?.takeIf { it in 0.01..100_000.0 } ?: return null
        val points = mutableListOf(Vector2(0))
        for (entry in pathParts.drop(1)) {
            val coordinate = entry.split(':', limit = 2)
            points += (position(coordinate.getOrNull(0), coordinate.getOrNull(1)) ?: return null) - head
        }
        var type = SliderPathType.parse(pathCode)
        if (type == SliderPathType.Catmull && points[0] == points[1]) points.removeAt(0)
        if (type == SliderPathType.PerfectCurve) {
            if ((format < 128 && points.size != 3) || points.size > 3) type = SliderPathType.Bezier
            else if (format < 128 && points.size == 3) {
                val first = points[1] - points[0]
                val second = points[2] - points[0]
                if (almostEquals(0f, first.y * second.x - first.x * second.y)) type = SliderPathType.Linear
            }
        }

        val beatLength = timing.controlPointAt(time).msPerBeat
        val velocityPoint = difficulty.controlPointAt(time)
        val bpmMultiplier = (100 / velocityPoint.speedMultiplier).toFloat().coerceIn(10f, 1000f) / 100.0
        val velocity = 100 * sliderMultiplier / (beatLength * bpmMultiplier)
        val spanDuration = length / velocity
        val duration = spanDuration * spanCount
        if (!duration.isFinite() || duration !in 1.0..600_000.0) return null

        val tickFactor = if (format < 8) 1 / velocityPoint.speedMultiplier else 1.0
        val step = velocity * beatLength / tickRate * tickFactor
        val tickLimit = length - velocity * 10
        val offsets = mutableListOf<IosSliderCheckpoint>()
        for (span in 0 until spanCount) {
            if (velocityPoint.generateTicks && step > 0) {
                var distance = step
                while (distance < tickLimit) {
                    if (offsets.size >= 16_384) return null
                    val offset = if (span % 2 == 0) distance else length - distance
                    offsets += IosSliderCheckpoint(span * spanDuration + offset / velocity, 10)
                    distance += step
                }
            }
            val isLast = span == spanCount - 1
            val end = if (isLast) maxOf(duration / 2, duration - 36) else (span + 1) * spanDuration
            offsets += IosSliderCheckpoint(end, if (isLast) 0 else 30)
        }
        return IosSlider(SliderPath(type, points, length), spanDuration, duration, offsets.sortedBy { it.time })
    }
}
