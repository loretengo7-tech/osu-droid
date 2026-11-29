import org.jetbrains.kotlin.gradle.plugin.mpp.apple.XCFramework

plugins {
    kotlin("multiplatform") version "2.4.21"
}

repositories {
    mavenCentral()
}

val originalHitWindows = layout.projectDirectory.dir("../src/com/osudroid/beatmaps")
val portableSources = layout.buildDirectory.dir("generated/osudroid")

val prepareHitWindows by tasks.registering(Sync::class) {
    from(originalHitWindows) {
        include("HitWindow.kt", "DroidHitWindow.kt")
        // Remove Java interoperability annotations from the generated sources.
        filter { line: String ->
            line.replace("@JvmOverloads ", "")
                .replace("@JvmField", "")
                .replace("@JvmStatic", "")
        }
    }
    into(portableSources)

    doFirst {
        for (fileName in listOf("HitWindow.kt", "DroidHitWindow.kt")) {
            check(originalHitWindows.file(fileName).asFile.isFile) {
                "Missing osu!droid source file: $fileName"
            }
        }
    }
}

kotlin {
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
        kotlin.srcDir(prepareHitWindows)
    }
}
