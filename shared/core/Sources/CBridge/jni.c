#include "CBridge.h"
#ifdef __ANDROID__
#include <jni.h>
#include <stdlib.h>

// Kotlin 的 Core.world(folder, world)
JNIEXPORT jstring JNICALL Java_com_colorworld_app_Core_world(JNIEnv *env, jobject self, jstring folder, jstring world) {
    const char *f = (*env)->GetStringUTFChars(env, folder, 0), *w = (*env)->GetStringUTFChars(env, world, 0);
    char *text = cw_world(f, w);
    (*env)->ReleaseStringUTFChars(env, folder, f);
    (*env)->ReleaseStringUTFChars(env, world, w);
    jstring back = (*env)->NewStringUTF(env, text);
    free(text);
    return back;
}

JNIEXPORT jstring JNICALL Java_com_colorworld_app_Core_colors(JNIEnv *env, jobject self) {
    char *text = cw_colors();
    jstring back = (*env)->NewStringUTF(env, text);
    free(text);
    return back;
}
#endif
