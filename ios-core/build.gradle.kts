import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    kotlin("multiplatform") version "2.4.21"
}

repositories {
    mavenCentral()
}

val upstreamSources = layout.projectDirectory.dir("../src")
val upstreamTests = layout.projectDirectory.dir("../tests/test/kotlin")
val sharedFiles = listOf(
    "com/osudroid/beatmaps/HitWindow.kt",
    "com/osudroid/beatmaps/DroidHitWindow.kt",
    "com/osudroid/beatmaps/hitobjects/SliderPath.kt",
    "com/osudroid/beatmaps/hitobjects/SliderPathType.kt",
    "com/osudroid/beatmaps/timings/ControlPoint.kt",
    "com/osudroid/beatmaps/timings/ControlPointManager.kt",
    "com/osudroid/beatmaps/timings/TimingControlPoint.kt",
    "com/osudroid/beatmaps/timings/TimingControlPointManager.kt",
    "com/osudroid/beatmaps/timings/DifficultyControlPoint.kt",
    "com/osudroid/beatmaps/timings/DifficultyControlPointManager.kt",
    "com/osudroid/math/Precision.kt",
    "com/osudroid/math/Vector2.kt",
    "com/osudroid/utils/PathApproximation.kt"
)
val sliderTestPath = "com/osudroid/beatmaps/hitobject/SliderPathTest.kt"

val prepareSharedSources by tasks.registering(Sync::class) {
    from(upstreamSources) {
        include(sharedFiles)
        filter { line: String ->
            line.replace("@JvmOverloads ", "")
                .replace("@JvmOverloads", "")
                .replace("@JvmField", "")
                .replace("@JvmStatic", "")
        }
    }
    eachFile {
        when (name) {
            "Vector2.kt" -> filter { line: String ->
                val code = line.trimStart()
                if (code == "import android.graphics.PointF" ||
                    code.startsWith("constructor(pointF: PointF)") ||
                    code.startsWith("fun toPointF(")
                ) "" else line
            }
            "DifficultyControlPoint.kt" -> filter { line: String ->
                if (line == "import com.osudroid.beatmaps.hitobjects.sliderobject.SliderTick") "" else line
            }
            "PathApproximation.kt" -> filter { line: String ->
                if (line == "import java.util.*") "" else line
                    .replace("toFlatten.push(", "toFlatten.addFirst(")
                    .replace("toFlatten.pop()", "toFlatten.removeFirst()")
                    .replace("freeBuffers.push(", "freeBuffers.addFirst(")
                    .replace("freeBuffers.pop()", "freeBuffers.removeFirst()")
                    .replace("Math.PI", "PI")
                    .replace(
                        "System.arraycopy(subdivisionBuffer1, 1, subdivisionBuffer2, count, count - 1)",
                        "subdivisionBuffer1.copyInto(subdivisionBuffer2, count, 1, count)"
                    )
            }
        }
    }
    into(layout.buildDirectory.dir("generated/osudroid/main"))

    doFirst {
        sharedFiles.forEach { path ->
            check(upstreamSources.file(path).asFile.isFile) { "Missing osu!droid source file: $path" }
        }
    }
}

val prepareSliderTests by tasks.registering(Sync::class) {
    from(upstreamTests) { include(sliderTestPath) }
    into(layout.buildDirectory.dir("generated/osudroid/test"))
    doFirst {
        check(upstreamTests.file(sliderTestPath).asFile.isFile) { "Missing upstream slider geometry tests" }
    }
}

kotlin {
    jvm()
    val framework = XCFramework("OsuDroidCore")
    listOf(iosArm64(), iosSimulatorArm64()).forEach { target ->
        target.binaries.framework {
            baseName = "OsuDroidCore"
            isStatic = true
            binaryOption("bundleId", "tech.loretengo7.osudroid.core")
            framework.add(this)
        }
    }

    sourceSets.commonMain {
        kotlin.srcDir(prepareSharedSources)
        dependencies {
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.10.1")
        }
    }
    sourceSets.jvmTest {
        kotlin.srcDir(prepareSliderTests)
        dependencies {
            implementation("junit:junit:4.13.2")
        }
    }
}
