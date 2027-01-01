import java.security.MessageDigest
import javax.inject.Inject

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

/** 内容和 iPad 用同一份：涂色纸、世界的说明、图片、声音都从 ios 里拿，不另存一份。 */
abstract class ContentTask @Inject constructor(private val files: FileSystemOperations) : DefaultTask() {
    @get:InputDirectory abstract val from: DirectoryProperty
    /** 会念到的每一句，编规则时写出来的。录音有一万多段，只带这些。 */
    @get:InputFile abstract val lines: RegularFileProperty
    @get:OutputDirectory abstract val out: DirectoryProperty

    @TaskAction fun copy() {
        val voices = lines.get().asFile.readLines().filter { it.isNotEmpty() }.map { line ->
            val number = MessageDigest.getInstance("SHA-256").digest(line.toByteArray()).take(8).joinToString("") { "%02x".format(it) }
            val path = "voices/shared/$number.m4a"
            if (!from.file(path).get().asFile.exists()) logger.lifecycle("没有录音：$line")
            path
        }
        // 这里编的包大家都一样，只带中转的地址。哪一家的配对码由本机的装包工具最后放进去，免得跟着编译产物传到网上
        val relay = from.file("relay.json").get().asFile
        if (relay.exists() && "\"code\"" in relay.readText()) throw GradleException("relay.json 里有配对码，不能在这里编进去")
        files.sync {
            into(out)
            from(this@ContentTask.from) {
                into("content")
                include("*.json", "worlds/*/world.json", "worlds/*/stories.json", "worlds/*/elements/**", "worlds/*/lush.json", "worlds/*/lush.bin", "worlds/*/lush-ground.png", "worlds/*/lush-clouds.jpg", "worlds/*/light.png", "worlds/*/fur/*.png", "sounds/**", "ui/island-*.png", "ui/guide.png", "ui/universe-bg.jpg")
                include(voices)
            }
        }
    }
}

val content = tasks.register<ContentTask>("content") {
    from.set(rootDir.resolve("../ios/ColorWorld/Resources"))
    lines.set(file("voices.txt"))
}

androidComponents.onVariants { it.sources.assets?.addGeneratedSourceDirectory(content, ContentTask::out) }

// E 盘小：本机可以把编出来的东西放到别处（gradle.properties 里写 colorworld.build）
providers.gradleProperty("colorworld.build").orNull?.let { layout.buildDirectory.set(file(it)) }
/** 装在 App 里的听写：sherpa-onnx.aar 和 assets/hear/ 里的 SenseVoice 模型，不进仓库，用 android/tools/hear.sh 下载。 */
val hear = file(providers.gradleProperty("colorworld.hear").orNull ?: "hear")

android {
    namespace = "com.colorworld.app"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.colorworld.app"
        minSdk = 28 // 安卓 9
        targetSdk = 36
        versionCode = 3 // 每发一包给别人家就加一；签名要一直用同一把
        versionName = "0.3"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") } // x86_64 只给模拟器用，上架时去掉
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // shared/core 编出来的 libcolorworld.so 放这里，不进仓库
    sourceSets["main"].jniLibs.srcDir("libs")
    sourceSets["main"].assets.srcDir(hear.resolve("assets"))
    androidResources { noCompress += listOf("glb", "m4a") }
}

kotlin { jvmToolchain(17) }

dependencies {
    implementation(files(hear.resolve("sherpa-onnx.aar")))
    val filament = "1.71.5"
    implementation("com.google.android.filament:filament-android:$filament")
    implementation("com.google.android.filament:gltfio-android:$filament")
    implementation("com.google.android.filament:filament-utils-android:$filament")
}
