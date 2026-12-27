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
// require 34+ (the app itself compiles against 37). Raise every library
// plugin's compileSdk to 37. Timing matters: plugins.withId fires before the
// plugin's own android{} block (which overwrites the value), projectsEvaluated
// is too late (AGP has already read compileSdk), and registering afterEvaluate
// from subprojects{} fails because :app is already evaluated by then. So
// register our afterEvaluate from beforeProject, which fires before each
// project evaluates; afterEvaluate actions run in registration order, ours
// first — before AGP reads compileSdk in its own afterEvaluate.
gradle.beforeProject(object : Action<Project> {
    override fun execute(project: Project) {
        project.afterEvaluate(object : Action<Project> {
            override fun execute(p: Project) {
                if (p.plugins.hasPlugin("com.android.library")) {
                    p.extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                        compileSdk = 37
                    }
                }
            }
        })
    }
})

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
