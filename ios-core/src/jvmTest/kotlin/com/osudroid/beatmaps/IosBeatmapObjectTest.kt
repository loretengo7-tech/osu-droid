package com.osudroid.beatmaps

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class IosBeatmapObjectTest {
    @Test
    fun parsesCircleSliderAndSpinnerWithInheritedTiming() {
        val map = IosBeatmapHeaderReader().read(chart)!!
        assertTrue(map.supportsPlay)
        assertEquals("audio.mp3", map.audioFilename)
        assertEquals(75.0, map.greatWindow, 0.0)
        assertEquals(62.738, map.circleRadius, 0.01)
        assertEquals(3, map.objects.size)

        val circle = map.objects[0]
        assertEquals(800.0, circle.time, 0.0)
        assertEquals(1, circle.comboNumber)

        val slider = map.objects[1].slider!!
        assertEquals(500.0, slider.duration, 1e-6)
        assertEquals(140.0, slider.pointAt(250.0).x.toDouble(), 1e-2)
        assertEquals(0.0, slider.pointAt(500.0).x.toDouble(), 1e-2)
        assertEquals(listOf(30, 0), slider.checkpoints.map { it.kind })
        assertEquals(250.0, slider.checkpoints.first().time, 1e-6)

        val spinner = map.objects[2].spinner!!
        assertEquals(1_000.0, spinner.duration, 0.0)
        assertEquals(3.0, spinner.requiredTurns, 0.0)
    }

    @Test
    fun preservesMetadataWhenAnObjectCannotBeParsed() {
        val map = IosBeatmapHeaderReader().read(chart + "\n256,192,3600,128,0,4200:0:0:0:0:")!!
        assertNotNull(map.objects[1].slider)
        assertFalse(map.supportsPlay)
        assertEquals(3, map.objects.size)
    }

    @Test
    fun ignoresNonFiniteAndOutOfRangeTimingPoints() {
        val malformedTiming = chart.replace(
            "1000,-50,4,1,0,100,0,0",
            "NaN,500,4,1,0,100,1,0\n" +
                "2000,Infinity,4,1,0,100,1,0\n" +
                "3000,-Infinity,4,1,0,100,0,0\n" +
                "4000,-50,4,1,0,100,0,0"
        )
        val map = IosBeatmapHeaderReader().read(malformedTiming)!!
        assertTrue(map.supportsPlay)
        assertEquals(3, map.objects.size)
        assertEquals(500.0, map.objects[1].slider!!.duration, 1e-6)
    }

    private val chart = """
        osu file format v14
        [General]
        AudioFilename: audio.mp3
        Mode: 0
        [Difficulty]
        OverallDifficulty: 5
        SliderMultiplier: 1.4
        SliderTickRate: 1
        [TimingPoints]
        0,500,4,1,0,100,1,0
        1000,-50,4,1,0,100,0,0
        [HitObjects]
        128,192,800,1,0
        128,192,2000,6,0,L|268:192,2,140
        256,192,3500,8,0,4500
    """.trimIndent()
}
