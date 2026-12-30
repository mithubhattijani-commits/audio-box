/* TinyASR JNI bridge (v1.0.30): session-mode only (file mode drops
 * real voice notes with long silence — 2026-12-30 test). Adapted
 * from the TinyASR test app JNI. Engine: dkaraush/tinyasr
 * (Apache-2.0), model trained primarily on YODAS (CC BY), Silero
 * VAD (MIT). Rebuild: tools/build-tinyasr-jni.sh. The pub.dev
 * tinyasr_flutter package is GPL and is NOT used. */
#define _GNU_SOURCE
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <sched.h>
#include <stdio.h>
#include "tinyasr.h"

static tinyasr_models *g_models = NULL;
static tinyasr_session *g_session = NULL;
static int g_prepared = 0;

static int pin_big_cores(void) {
    int cap[128], n = 0, max = 0, big = 0;
    for (; n < 128; n++) {
        char path[64]; snprintf(path, sizeof path, "/sys/devices/system/cpu/cpu%d/cpu_capacity", n);
        FILE *f = fopen(path, "r"); if (!f) break;
        if (fscanf(f, "%d", &cap[n]) != 1) cap[n] = 0;
        fclose(f); if (cap[n] > max) max = cap[n];
    }
    cpu_set_t set; CPU_ZERO(&set);
    for (int i = 0; i < n; i++) if (max > 0 && cap[i] * 10 >= max * 9) { CPU_SET(i, &set); big++; }
    if (big > 0) sched_setaffinity(0, sizeof set, &set);
    return big;
}

JNIEXPORT jstring JNICALL
Java_com_nigraantv_audiobox_TinyAsrNative_nativeLoad(JNIEnv *env, jobject thiz, jstring asr, jstring vad) {
    if (g_models) return (*env)->NewStringUTF(env, "OK");
    const char *a = (*env)->GetStringUTFChars(env, asr, NULL);
    const char *v = (*env)->GetStringUTFChars(env, vad, NULL);
    char err[512] = {0};
    g_models = tinyasr_load_file(a, v, err, sizeof err);
    (*env)->ReleaseStringUTFChars(env, asr, a);
    (*env)->ReleaseStringUTFChars(env, vad, v);
    if (!g_models) {
        char buf[600]; snprintf(buf, sizeof buf, "ERR: %s", err[0] ? err : "load fail");
        return (*env)->NewStringUTF(env, buf);
    }
    return (*env)->NewStringUTF(env, "OK");
}

JNIEXPORT jstring JNICALL
Java_com_nigraantv_audiobox_TinyAsrNative_nativeSessionStart(JNIEnv *env, jobject thiz) {
    if (!g_models) return (*env)->NewStringUTF(env, "ERR: model load nahi hua");
    if (g_session) { tinyasr_session_free(g_session); g_session = NULL; }
    if (!g_prepared) {
        int big = pin_big_cores();
        int threads = big > 0 ? (big > 4 ? 4 : big) : 2;
        tinyasr_set_threads(g_models, threads);
        g_prepared = 1;
    }
    char err[512] = {0};
    g_session = tinyasr_session_new(g_models, "ur", NULL, 0, 0, err, sizeof err);
    if (!g_session) {
        char buf[600]; snprintf(buf, sizeof buf, "ERR: %s", err[0] ? err : "session fail");
        return (*env)->NewStringUTF(env, buf);
    }
    return (*env)->NewStringUTF(env, "OK");
}

JNIEXPORT jstring JNICALL
Java_com_nigraantv_audiobox_TinyAsrNative_nativePush(JNIEnv *env, jobject thiz, jfloatArray pcm) {
    if (!g_session) return (*env)->NewStringUTF(env, "[]");
    jsize n = (*env)->GetArrayLength(env, pcm);
    jfloat *buf = (*env)->GetFloatArrayElements(env, pcm, NULL);
    const char *json = tinyasr_session_push(g_session, buf, (size_t)n);
    jstring out = (*env)->NewStringUTF(env, json ? json : "[]");
    (*env)->ReleaseFloatArrayElements(env, pcm, buf, JNI_ABORT);
    return out;
}

JNIEXPORT jstring JNICALL
Java_com_nigraantv_audiobox_TinyAsrNative_nativeFinish(JNIEnv *env, jobject thiz) {
    if (!g_session) return (*env)->NewStringUTF(env, "[]");
    const char *json = tinyasr_session_finish(g_session);
    jstring out = (*env)->NewStringUTF(env, json ? json : "[]");
    tinyasr_session_free(g_session); g_session = NULL;
    return out;
}
