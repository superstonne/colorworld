#include "CBridge.h"
#ifdef __ANDROID__
#include <jni.h>
#include <stdlib.h>
#include <string.h>

// Kotlin 的 Core.kt 里同名的那几个。
#define CORE(type, name) JNIEXPORT type JNICALL Java_com_colorworld_app_Core_##name

// 不用 NewStringUTF、GetStringUTFChars：它们用的是改过的 UTF-8，路径和中文都按字节传更稳。
static char *take(JNIEnv *env, jbyteArray from) {
    jsize n = (*env)->GetArrayLength(env, from);
    char *text = malloc(n + 1);
    (*env)->GetByteArrayRegion(env, from, 0, n, (jbyte *)text);
    text[n] = 0;
    return text;
}

static jbyteArray give(JNIEnv *env, char *text) {
    jsize n = (jsize)strlen(text);
    jbyteArray back = (*env)->NewByteArray(env, n);
    (*env)->SetByteArrayRegion(env, back, 0, n, (const jbyte *)text);
    free(text);
    return back;
}

CORE(void, start)(JNIEnv *env, jobject self, jbyteArray content, jbyteArray book) {
    char *c = take(env, content), *b = take(env, book);
    cw_start(c, b);
    free(c);
    free(b);
}

CORE(jbyteArray, worlds)(JNIEnv *env, jobject self) { return give(env, cw_worlds()); }

CORE(jbyteArray, world)(JNIEnv *env, jobject self, jbyteArray world) {
    char *w = take(env, world), *text = cw_world(w);
    free(w);
    return give(env, text);
}

CORE(jbyteArray, name)(JNIEnv *env, jobject self, jbyteArray world, jbyteArray id, jbyteArray color, jboolean waking, jboolean again) {
    char *w = take(env, world), *i = take(env, id), *c = take(env, color), *text = cw_name(w, i, c, waking, again);
    free(w);
    free(i);
    free(c);
    return give(env, text);
}

CORE(jbyteArray, color)(JNIEnv *env, jobject self, jbyteArray hex, jboolean again) {
    char *h = take(env, hex), *text = cw_color(h, again);
    free(h);
    return give(env, text);
}

CORE(void, opened)(JNIEnv *env, jobject self, jbyteArray world, jbyteArray id) {
    char *w = take(env, world), *i = take(env, id);
    cw_opened(w, i);
    free(w);
    free(i);
}

CORE(jbyteArray, colors)(JNIEnv *env, jobject self) { return give(env, cw_colors()); }

CORE(jbyteArray, lifeOpen)(JNIEnv *env, jobject self, jbyteArray world, jbyteArray seen) {
    char *w = take(env, world), *s = take(env, seen), *text = cw_life_open(w, s);
    free(w);
    free(s);
    return give(env, text);
}

CORE(void, lifeClose)(JNIEnv *env, jobject self) { cw_life_close(); }

CORE(jint, lifeStep)(JNIEnv *env, jobject self, jfloat dt, jfloatArray out) {
    float numbers[4096];
    jsize room = (*env)->GetArrayLength(env, out);
    int n = cw_life_step(dt, numbers, room < 4096 ? room : 4096);
    (*env)->SetFloatArrayRegion(env, out, 0, n, numbers);
    return n;
}

CORE(void, lifePoke)(JNIEnv *env, jobject self, jbyteArray id, jboolean waking) {
    char *i = take(env, id);
    cw_life_poke(i, waking);
    free(i);
}

CORE(void, lifeSize)(JNIEnv *env, jobject self, jfloat width, jfloat height) { cw_life_size(width, height); }

CORE(jint, lifeTouch)(JNIEnv *env, jobject self, jint kind, jint finger, jfloat x, jfloat y, jdouble time) {
    return cw_life_touch(kind, finger, x, y, time);
}

CORE(jbyteArray, isleOpen)(JNIEnv *env, jobject self, jbyteArray painted, jint taught) {
    char *p = take(env, painted), *text = cw_isle_open(p, taught);
    free(p);
    return give(env, text);
}
CORE(void, isleClose)(JNIEnv *env, jobject self) { cw_isle_close(); }
CORE(jboolean, isleWelcome)(JNIEnv *env, jobject self, jbyteArray key, jfloatArray box) {
    char *k = take(env, key);
    float b[6];
    (*env)->GetFloatArrayRegion(env, box, 0, 6, b);
    jboolean stays = cw_isle_welcome(k, b) != 0;
    free(k);
    return stays;
}
CORE(void, isleSize)(JNIEnv *env, jobject self, jfloat width, jfloat height) { cw_isle_size(width, height); }
CORE(jint, isleStep)(JNIEnv *env, jobject self, jfloat dt, jfloatArray out) {
    jfloat *o = (*env)->GetFloatArrayElements(env, out, 0);
    jint n = cw_isle_step(dt, o, (*env)->GetArrayLength(env, out));
    (*env)->ReleaseFloatArrayElements(env, out, o, 0);
    return n;
}
CORE(jbyteArray, isleNext)(JNIEnv *env, jobject self) {
    char *text = cw_isle_next();
    return text ? give(env, text) : 0;
}
CORE(jfloatArray, isleShape)(JNIEnv *env, jobject self, jint id) {
    int count = 0;
    float *all = cw_isle_shape(id, &count);
    if (!all) return 0;
    jfloatArray back = (*env)->NewFloatArray(env, count);
    (*env)->SetFloatArrayRegion(env, back, 0, count, all);
    free(all);
    return back;
}
CORE(void, isleTouch)(JNIEnv *env, jobject self, jint kind, jint finger, jfloat x, jfloat y, jdouble time) { cw_isle_touch(kind, finger, x, y, time); }
CORE(void, isleCarry)(JNIEnv *env, jobject self, jbyteArray kind, jfloat x, jfloat y, jint what) {
    char *k = take(env, kind);
    cw_isle_carry(k, x, y, what);
    free(k);
}
CORE(void, isleTell)(JNIEnv *env, jobject self, jint what, jbyteArray text) {
    char *t = take(env, text);
    cw_isle_tell(what, t);
    free(t);
}
CORE(jbyteArray, isleIcon)(JNIEnv *env, jobject self, jbyteArray kind, jbyteArray dots) {
    const int side = 192 * 192 * 4;
    char *k = take(env, kind);
    jbyte *d = (*env)->GetByteArrayElements(env, dots, 0), *out = malloc(side);
    jbyteArray back = 0;
    if (cw_isle_icon(k, (const unsigned char *)d, (unsigned char *)out)) {
        back = (*env)->NewByteArray(env, side);
        (*env)->SetByteArrayRegion(env, back, 0, side, out);
    }
    (*env)->ReleaseByteArrayElements(env, dots, d, JNI_ABORT);
    free(out);
    free(k);
    return back;
}
#endif

CORE(jbyteArray, playNext)(JNIEnv *env, jobject self) {
    char *text = cw_play_next();
    return text ? give(env, text) : NULL;
}

CORE(jboolean, playTap)(JNIEnv *env, jobject self, jbyteArray id) {
    char *i = take(env, id);
    int is = cw_play_tap(i);
    free(i);
    return is != 0;
}

CORE(void, playTell)(JNIEnv *env, jobject self, jint what) { cw_play_tell(what); }

CORE(void, setHours)(JNIEnv *env, jobject self, jdouble hour, jboolean isDay, jdouble bed, jint preview) { cw_hours(hour, isDay, bed, preview); }

CORE(jbyteArray, moonAt)(JNIEnv *env, jobject self, jbyteArray world) {
    char *w = take(env, world), *text = cw_moon(w);
    free(w);
    return text ? give(env, text) : NULL;
}

CORE(void, playPaint)(JNIEnv *env, jobject self, jbyteArray id, jbyteArray color, jbyteArray used) {
    char *i = take(env, id), *c = take(env, color), *u = take(env, used);
    cw_play_paint(i, c, u);
    free(i);
    free(c);
    free(u);
}

CORE(jboolean, playActs)(JNIEnv *env, jobject self, jbyteArray id) {
    char *i = take(env, id);
    int is = cw_play_acts(i);
    free(i);
    return is != 0;
}

CORE(jbyteArray, unlocked)(JNIEnv *env, jobject self) { return give(env, cw_unlocked()); }

CORE(void, playServe)(JNIEnv *env, jobject self, jbyteArray color) {
    char *c = take(env, color);
    cw_play_serve(c);
    free(c);
}

CORE(jfloatArray, puff)(JNIEnv *env, jobject self, jfloatArray mask, jfloat size, jfloat skip, jfloat thin) {
    jfloat *m = (*env)->GetFloatArrayElements(env, mask, 0);
    int count = 0;
    float *all = cw_puff(m, size, skip, thin, &count);
    (*env)->ReleaseFloatArrayElements(env, mask, m, JNI_ABORT);
    if (!all) return 0;
    jfloatArray back = (*env)->NewFloatArray(env, count);
    (*env)->SetFloatArrayRegion(env, back, 0, count, all);
    free(all);
    return back;
}

CORE(void, playFeed)(JNIEnv *env, jobject self, jbyteArray food, jbyteArray who) {
    char *f = take(env, food), *w = take(env, who);
    cw_play_feed(f, w);
    free(f);
    free(w);
}

CORE(jboolean, playCall)(JNIEnv *env, jobject self, jfloat x, jfloat y) { return cw_play_call(x, y) != 0; }
CORE(jboolean, giftTap)(JNIEnv *env, jobject self, jint slot) { return cw_gift_tap(slot) != 0; }
CORE(void, giftMade)(JNIEnv *env, jobject self, jint slot) { cw_gift_made(slot); }
CORE(void, giftPainted)(JNIEnv *env, jobject self, jbyteArray id) {
    char *c = take(env, id);
    cw_gift_painted(c);
    free(c);
}

CORE(void, farmChoose)(JNIEnv *env, jobject self, jbyteArray word) {
    char *w = take(env, word);
    cw_farm_choose(w);
    free(w);
}
CORE(void, farmPainted)(JNIEnv *env, jobject self, jbyteArray id, jbyteArray color) {
    char *i = take(env, id), *c = take(env, color);
    cw_farm_painted(i, c);
    free(i);
    free(c);
}
CORE(jint, farmDemo)(JNIEnv *env, jobject self, jboolean wrong) { return cw_farm_demo(wrong); }

CORE(jint, stage)(JNIEnv *env, jobject self, jfloatArray out) {
    jfloat *o = (*env)->GetFloatArrayElements(env, out, NULL);
    int n = cw_stage(o, (*env)->GetArrayLength(env, out));
    (*env)->ReleaseFloatArrayElements(env, out, o, 0);
    return n;
}
CORE(jbyteArray, stageShape)(JNIEnv *env, jobject self, jint id) { return give(env, cw_stage_shape(id)); }
CORE(void, setPainted)(JNIEnv *env, jobject self, jbyteArray all) {
    char *a = take(env, all);
    cw_painted(a);
    free(a);
}
CORE(void, setTall)(JNIEnv *env, jobject self, jbyteArray key, jfloat share) {
    char *k = take(env, key);
    cw_tall(k, share);
    free(k);
}
CORE(jboolean, gameTouch)(JNIEnv *env, jobject self, jfloat x, jfloat y, jbyteArray id) {
    char *i = take(env, id);
    int done = cw_game_touch(x, y, i);
    free(i);
    return done != 0;
}
CORE(void, gamePick)(JNIEnv *env, jobject self, jbyteArray id) {
    char *i = take(env, id);
    cw_game_pick(i);
    free(i);
}
CORE(jboolean, gameDrop)(JNIEnv *env, jobject self, jint piece, jdouble x, jdouble y) { return cw_game_drop(piece, x, y) != 0; }
CORE(jbyteArray, buddyNews)(JNIEnv *env, jobject self) { return give(env, cw_buddy_news()); }
CORE(jbyteArray, buddyPage)(JNIEnv *env, jobject self) { return give(env, cw_buddy_page()); }
CORE(void, buddyTell)(JNIEnv *env, jobject self, jbyteArray what, jbyteArray body) {
    char *w = take(env, what), *b = take(env, body);
    cw_buddy_tell(w, b);
    free(w);
    free(b);
}
CORE(void, chatStart)(JNIEnv *env, jobject self, jbyteArray world, jbyteArray element) {
    char *w = take(env, world), *e = take(env, element);
    cw_chat_start(w, e);
    free(w);
    free(e);
}
CORE(void, chatPainted)(JNIEnv *env, jobject self, jint region, jbyteArray color) {
    char *c = take(env, color);
    cw_chat_painted(region, c);
    free(c);
}
CORE(jbyteArray, chatNext)(JNIEnv *env, jobject self, jboolean isDrawing, jboolean isTalking, jbyteArray fills) {
    char *f = take(env, fills);
    jbyteArray out = give(env, cw_chat_next(isDrawing, isTalking, f));
    free(f);
    return out;
}
CORE(void, fieldAdd)(JNIEnv *env, jobject self, jbyteArray id, jfloatArray corners) {
    char *i = take(env, id);
    jfloat *c = (*env)->GetFloatArrayElements(env, corners, NULL);
    cw_field_add(i, c, (*env)->GetArrayLength(env, corners));
    (*env)->ReleaseFloatArrayElements(env, corners, c, JNI_ABORT);
    free(i);
}
CORE(void, fieldMake)(JNIEnv *env, jobject self, jbyteArray grounds) {
    char *g = take(env, grounds);
    cw_field_make(g);
    free(g);
}
CORE(void, fieldUse)(JNIEnv *env, jobject self) { cw_field_use(); }
CORE(jbyteArray, fieldWhat)(JNIEnv *env, jobject self) { return give(env, cw_field_what()); }
CORE(jbyteArray, draw)(JNIEnv *env, jobject self, jint what, jbyteArray id) {
    char *i = take(env, id), *text = cw_draw(what, i);
    free(i);
    return give(env, text);
}
CORE(void, setInk)(JNIEnv *env, jobject self, jbyteArray id, jfloatArray ink, jfloatArray colors) {
    char *i = take(env, id);
    jfloat *k = (*env)->GetFloatArrayElements(env, ink, NULL), *c = (*env)->GetFloatArrayElements(env, colors, NULL);
    cw_ink(i, k, (*env)->GetArrayLength(env, ink), c, (*env)->GetArrayLength(env, colors));
    (*env)->ReleaseFloatArrayElements(env, ink, k, JNI_ABORT);
    (*env)->ReleaseFloatArrayElements(env, colors, c, JNI_ABORT);
    free(i);
}
CORE(void, setDots)(JNIEnv *env, jobject self, jbyteArray key, jintArray dots) {
    char *k = take(env, key);
    jint *d = (*env)->GetIntArrayElements(env, dots, NULL);
    cw_dots(k, (const int *)d, (*env)->GetArrayLength(env, dots));
    (*env)->ReleaseIntArrayElements(env, dots, d, JNI_ABORT);
    free(k);
}
CORE(jboolean, gameDemo)(JNIEnv *env, jobject self, jbyteArray what, jboolean wrong) {
    char *w = take(env, what);
    int isOn = cw_game_demo(w, wrong);
    free(w);
    return isOn != 0;
}

CORE(jbyteArray, works)(JNIEnv *env, jobject self, jbyteArray world) {
    char *w = take(env, world), *text = cw_works(w);
    free(w);
    return give(env, text);
}
CORE(void, talkChoose)(JNIEnv *env, jobject self, jbyteArray word) {
    char *w = take(env, word);
    cw_talk_choose(w);
    free(w);
}
CORE(void, talkHear)(JNIEnv *env, jobject self, jbyteArray lines, jfloat loud, jdouble seconds) {
    char *w = take(env, lines);
    cw_talk_hear(w, loud, seconds);
    free(w);
}
CORE(void, talkTry)(JNIEnv *env, jobject self, jbyteArray what) {
    char *w = take(env, what);
    cw_talk_try(w);
    free(w);
}
CORE(void, wearEnter)(JNIEnv *env, jobject self, jbyteArray have) {
    char *w = take(env, have);
    cw_wear_enter(w);
    free(w);
}
CORE(void, wearEdit)(JNIEnv *env, jobject self, jbyteArray garment) {
    char *w = take(env, garment);
    cw_wear_edit(w);
    free(w);
}
CORE(void, wearChoose)(JNIEnv *env, jobject self, jbyteArray print) {
    char *w = take(env, print);
    cw_wear_choose(w);
    free(w);
}
CORE(jboolean, wearPainted)(JNIEnv *env, jobject self, jbyteArray garment, jbyteArray print, jbyteArray color, jboolean isNew) {
    char *g = take(env, garment), *p = take(env, print), *c = take(env, color);
    jboolean kept = cw_wear_painted(g, p, c, isNew) != 0;
    free(g);
    free(p);
    free(c);
    return kept;
}
CORE(jboolean, wearTap)(JNIEnv *env, jobject self, jbyteArray garment, jbyteArray print) {
    char *g = take(env, garment), *p = take(env, print);
    jboolean kept = cw_wear_tap(g, p) != 0;
    free(g);
    free(p);
    return kept;
}
CORE(jbyteArray, report)(JNIEnv *env, jobject self, jint awake) { return give(env, cw_report(awake)); }

CORE(void, choose)(JNIEnv *env, jobject self, jbyteArray chinese, jboolean silent) {
    char *c = take(env, chinese);
    cw_choose(c, silent);
    free(c);
}

CORE(void, unlockAll)(JNIEnv *env, jobject self) { cw_unlock_all(); }
CORE(void, forget)(JNIEnv *env, jobject self) { cw_forget(); }
