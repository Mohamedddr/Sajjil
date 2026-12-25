allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// SAJJIL_FORCE_COMPILE_SDK
subprojects {
    val applyFix = { p: org.gradle.api.Project ->
        p.plugins.withId("com.android.library") {
            p.extensions.configure(com.android.build.gradle.LibraryExtension::class.java) {
                compileSdk = 36
                lint {
                    checkReleaseBuilds = false
                    abortOnError = false
                }
            }
        }
    }
    if (state.executed) {
        applyFix(this)
    } else {
        afterEvaluate { applyFix(this) }
    }
}

// Disable Android Lint vital tasks (avoids Java 17 List.removeLast() crash inside AGP CommentDetector on plugins)
allprojects {
    tasks.configureEach {
        if (name.startsWith("lintVital")) {
            enabled = false
        }
    }
}
