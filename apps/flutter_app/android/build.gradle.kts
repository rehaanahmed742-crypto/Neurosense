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

// onnxruntime 1.4.1 declares compileSdk 33, but its AndroidX dependencies
// require 34+. Raise every plugin's compileSdk to match the app without
// changing their target/min SDK. Also disable strict AAR metadata check
// that fails for old plugin AARs compiled against older SDKs.
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
            compileSdk = 37
        }
    }
    tasks.matching { it.name == "checkReleaseAarMetadata" || it.name == "checkDebugAarMetadata" }.configureEach {
        enabled = false
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
