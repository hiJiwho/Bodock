plugins {
    java
    kotlin("jvm") version "2.1.20"
}

group = "com.launcher3"
version = "1.0.0"

java {
    toolchain {
        languageVersion.set(JavaLanguageVersion.of(17))
    }
}

kotlin {
    jvmToolchain(17)
}

repositories {
    mavenCentral()
}

sourceSets {
    main {
        java.setSrcDirs(
            listOf(
                "aosp-src",
                "common-src",
                "jvm-shim-src",
                "jvm-server-src"
            )
        )
        kotlin.setSrcDirs(
            listOf(
                "aosp-src",
                "common-src",
                "jvm-shim-src",
                "jvm-server-src"
            )
        )
    }
}

dependencies {
    testImplementation("org.junit.jupiter:junit-jupiter:5.11.4")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher")
}

tasks.test {
    useJUnitPlatform()
}

tasks.register<Jar>("fatJar") {
    group = "build"
    description = "Builds standalone executable JAR bundling the AOSP Launcher3 engine and Kotlin stdlib."
    archiveFileName.set("launcher3-engine.jar")
    duplicatesStrategy = DuplicatesStrategy.EXCLUDE

    manifest {
        attributes["Main-Class"] = "com.launcher3.engine.LauncherEngineServer"
    }

    from(sourceSets.main.get().output)
    from({
        configurations.runtimeClasspath.get()
            .filter { it.name.endsWith(".jar") }
            .map { zipTree(it) }
    }) {
        exclude("META-INF/*.SF", "META-INF/*.DSA", "META-INF/*.RSA")
    }
}
