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

// BLACK HYDRA: file_picker compileSdk override
subprojects {
    if (name == "file_picker") {
        afterEvaluate {
            extensions.findByName("android")?.let { ext ->
                val method = ext.javaClass.getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                method.invoke(ext, 37)
                println("BLACK HYDRA: file_picker compileSdk overridden to API 37")
            }
        }
    }
}
