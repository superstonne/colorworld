plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

val ios = rootDir.resolve("../ios/ColorWorld/Resources")

// 内容和 iPad 用同一份：涂色纸、世界的说明都从 ios 里拿，不另存一份
val content = tasks.register<Sync>("content") {
    into(layout.buildDirectory.dir("content"))
    from(ios) {
        into("content")
        include("*.json", "worlds/forest/world.json", "worlds/forest/elements/**")
    }
}

android {
    namespace = "com.colorworld.app"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.colorworld.app"
        minSdk = 28 // 安卓 9
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") } // x86_64 只给模拟器用，上架时去掉
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets["main"].assets.srcDir(content.map { it.destinationDir })
    // shared/core 编出来的 libcolorworld.so 放这里，不进仓库
    sourceSets["main"].jniLibs.srcDir("libs")
    androidResources { noCompress += "glb" }
}

kotlin { jvmToolchain(17) }

dependencies {
    val filament = "1.71.5"
    implementation("com.google.android.filament:filament-android:$filament")
    implementation("com.google.android.filament:gltfio-android:$filament")
    implementation("com.google.android.filament:filament-utils-android:$filament")
}
