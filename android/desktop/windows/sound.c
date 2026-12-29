/*
 * CloudPlayer для Windows: звук. Зовёт отсюда `player/WindowsOutput.kt`.
 * Java выводит звук через старый DirectSound: опоздай она с порцией звука хоть на миг — тот молчит до секунды.
 * Поэтому колонки открываем сами (WASAPI): после заминки звук идёт дальше сразу, а громкость меняется, не дожидаясь, пока доиграет запас
 */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <jni.h>

typedef struct Sound {
    IAudioClient *client;
    IAudioRenderClient *writer;
    IAudioStreamVolume *volume;
    UINT32 size, channels;
} Sound;

/* ---- Колонки «по умолчанию»: выбрал человек другие или надел наушники — Windows сама переведёт звук на них. Отвечает она в чужом потоке */

static HANDLE answered;

static HRESULT WINAPI ask(IActivateAudioInterfaceCompletionHandler *me, REFIID wanted, void **answer) {
    BOOL is_ours = IsEqualIID(wanted, &IID_IUnknown) || IsEqualIID(wanted, &IID_IAgileObject) || IsEqualIID(wanted, &IID_IActivateAudioInterfaceCompletionHandler);
    *answer = is_ours ? me : NULL;
    return is_ours ? S_OK : E_NOINTERFACE;
}
static ULONG WINAPI keep(IActivateAudioInterfaceCompletionHandler *me) { (void)me; return 1; }
static HRESULT WINAPI on_answer(IActivateAudioInterfaceCompletionHandler *me, IActivateAudioInterfaceAsyncOperation *operation) {
    (void)me; (void)operation;
    SetEvent(answered);
    return S_OK;
}
static IActivateAudioInterfaceCompletionHandlerVtbl table = { ask, keep, keep, on_answer };
static IActivateAudioInterfaceCompletionHandler handler = { &table };

static HRESULT usual(IAudioClient **client) {
    WCHAR *name = NULL;
    IActivateAudioInterfaceAsyncOperation *operation = NULL;
    IUnknown *found = NULL;
    HRESULT answer = E_FAIL, result = StringFromIID(&DEVINTERFACE_AUDIO_RENDER, &name);
    if (FAILED(result)) return result;
    ResetEvent(answered);
    result = ActivateAudioInterfaceAsync(name, &IID_IAudioClient, NULL, &handler, &operation);
    CoTaskMemFree(name);
    if (FAILED(result)) return result;
    if (WaitForSingleObject(answered, 5000) == WAIT_OBJECT_0) result = IActivateAudioInterfaceAsyncOperation_GetActivateResult(operation, &answer, &found);
    else result = HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    IActivateAudioInterfaceAsyncOperation_Release(operation);
    if (SUCCEEDED(result)) result = answer;
    if (SUCCEEDED(result)) result = found ? IUnknown_QueryInterface(found, &IID_IAudioClient, (void **)client) : E_FAIL;
    if (found) IUnknown_Release(found);
    return result;
}

/* Запасной путь: те же колонки, но на другие Windows звук уже не переведёт */
static HRESULT exact(IAudioClient **client) {
    IMMDeviceEnumerator *all = NULL;
    IMMDevice *device = NULL;
    HRESULT result = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&all);
    if (SUCCEEDED(result)) result = IMMDeviceEnumerator_GetDefaultAudioEndpoint(all, eRender, eConsole, &device);
    if (SUCCEEDED(result)) result = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)client);
    if (device) IMMDevice_Release(device);
    if (all) IMMDeviceEnumerator_Release(all);
    return result;
}

static void let_go(Sound *sound) {
    if (sound->volume) IAudioStreamVolume_Release(sound->volume);
    if (sound->writer) IAudioRenderClient_Release(sound->writer);
    if (sound->client) IAudioClient_Release(sound->client);
    ZeroMemory(sound, sizeof *sound);
}

static HRESULT prepare(Sound *sound, DWORD rate, int milliseconds) {
    WAVEFORMATEX format = { WAVE_FORMAT_PCM, 2, rate, rate * 4, 4, 16, 0 };
    /* Под колонки (частота, сколько их) звук подгоняет сама Windows */
    HRESULT result = IAudioClient_Initialize(sound->client, AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                             (REFERENCE_TIME)milliseconds * 10000, 0, &format, NULL);
    if (SUCCEEDED(result)) result = IAudioClient_GetBufferSize(sound->client, &sound->size);
    if (SUCCEEDED(result)) result = IAudioClient_GetService(sound->client, &IID_IAudioRenderClient, (void **)&sound->writer);
    if (SUCCEEDED(result)) result = IAudioClient_GetService(sound->client, &IID_IAudioStreamVolume, (void **)&sound->volume);
    if (SUCCEEDED(result)) result = IAudioStreamVolume_GetChannelCount(sound->volume, &sound->channels);
    return result;
}

/* ---- Что зовёт программа */

#define JNI(Type, name) JNIEXPORT Type JNICALL Java_com_samvel_cloudmusicplayer_player_WindowsSound_##name
#define SOUND ((Sound *)(INT_PTR)handle)

JNI(jlong, open)(JNIEnv *env, jclass type, jint rate, jint milliseconds) {
    static SRWLOCK one = SRWLOCK_INIT;
    static HRESULT (*const ways[])(IAudioClient **) = { usual, exact };
    Sound *sound = calloc(1, sizeof *sound);
    HRESULT result = E_OUTOFMEMORY;
    (void)type;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    AcquireSRWLockExclusive(&one);
    if (!answered) answered = CreateEventW(NULL, FALSE, FALSE, NULL);
    for (size_t i = 0; sound && i < ARRAYSIZE(ways); i++) {
        result = ways[i](&sound->client);
        if (SUCCEEDED(result)) result = prepare(sound, rate, milliseconds);
        if (SUCCEEDED(result)) break;
        let_go(sound);
    }
    ReleaseSRWLockExclusive(&one);
    if (SUCCEEDED(result)) return (jlong)(INT_PTR)sound;
    free(sound);
    char text[64];
    wsprintfA(text, "WASAPI 0x%08lX", result);
    (*env)->ThrowNew(env, (*env)->FindClass(env, "java/io/IOException"), text);
    return 0;
}

JNI(void, close)(JNIEnv *env, jclass type, jlong handle) { (void)env; (void)type; let_go(SOUND); free(SOUND); }
JNI(void, start)(JNIEnv *env, jclass type, jlong handle) { (void)env; (void)type; IAudioClient_Start(SOUND->client); }
JNI(void, stop)(JNIEnv *env, jclass type, jlong handle) { (void)env; (void)type; IAudioClient_Stop(SOUND->client); }
/* Забыть то, что ещё не прозвучало. Перед этим — `stop` */
JNI(void, clear)(JNIEnv *env, jclass type, jlong handle) { (void)env; (void)type; IAudioClient_Reset(SOUND->client); }
JNI(jint, size)(JNIEnv *env, jclass type, jlong handle) { (void)env; (void)type; return (jint)SOUND->size; }

/* Сколько отсчётов ещё не прозвучало; -1 — колонки пропали */
JNI(jint, left)(JNIEnv *env, jclass type, jlong handle) {
    UINT32 left = 0;
    (void)env; (void)type;
    return SUCCEEDED(IAudioClient_GetCurrentPadding(SOUND->client, &left)) ? (jint)left : -1;
}

JNI(jboolean, write)(JNIEnv *env, jclass type, jlong handle, jbyteArray data, jint size) {
    BYTE *place = NULL;
    (void)type;
    if (FAILED(IAudioRenderClient_GetBuffer(SOUND->writer, size / 4, &place))) return JNI_FALSE;
    (*env)->GetByteArrayRegion(env, data, 0, size, (jbyte *)place);
    return SUCCEEDED(IAudioRenderClient_ReleaseBuffer(SOUND->writer, size / 4, 0));
}

/* Громкость только нашего звука: ползунок программы в Windows остаётся там, где его поставил человек */
JNI(void, volume)(JNIEnv *env, jclass type, jlong handle, jfloat level) {
    float all[64];
    (void)env; (void)type;
    if (SOUND->channels > ARRAYSIZE(all)) return;
    for (UINT32 i = 0; i < SOUND->channels; i++) all[i] = level;
    IAudioStreamVolume_SetAllVolumes(SOUND->volume, SOUND->channels, all);
}
