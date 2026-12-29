/*
 * CloudPlayer для Windows: то, чего не умеет Java. Зовёт отсюда `phone/Windows.kt`.
 *  - карточка с песней рядом с громкостью и на экране блокировки, кнопки на клавиатуре и наушниках;
 *  - цвет рамки окна;
 *  - шифрование ключей (DPAPI): прочитать их сможет только тот же человек на том же компьютере;
 *  - страна и номер установки Windows, прокси из её параметров.
 * Собирает `build.sh`. Интерфейсы карточки описаны здесь сами: в заголовках mingw их нет, порядок функций — из Windows SDK 10.0.28000
 */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <dpapi.h>
#include <dwmapi.h>
#include <roapi.h>
#include <shcore.h>
#include <shlwapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winhttp.h>
#include <winstring.h>
#include <jni.h>

static JavaVM *vm;
static jclass owner;
static jmethodID pressed;

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *running, void *unused) {
    JNIEnv *env;
    (void)unused;
    vm = running;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_8) != JNI_OK) return JNI_ERR;
    jclass found = (*env)->FindClass(env, "com/samvel/cloudmusicplayer/phone/Windows");
    if (!found) return JNI_ERR;
    owner = (*env)->NewGlobalRef(env, found);
    pressed = (*env)->GetStaticMethodID(env, owner, "pressed", "(IJ)V");
    return pressed ? JNI_VERSION_1_8 : JNI_ERR;
}

/* ---- Карточка: интерфейсы. `_n` — функции, которые нам не нужны, но место в таблице занимают */

typedef struct Thing { const struct ThingTable *table; } Thing;
#define BASE(Type) \
    HRESULT (WINAPI *QueryInterface)(Type *, REFIID, void **); ULONG (WINAPI *AddRef)(Type *); ULONG (WINAPI *Release)(Type *); \
    void *GetIids, *GetRuntimeClassName, *GetTrustLevel;
struct ThingTable { BASE(Thing) };

typedef struct Token { INT64 value; } Token;
typedef struct Span { INT64 duration; } Span;

typedef struct Music { const struct MusicTable *table; } Music;
struct MusicTable {
    BASE(Music)
    void *get_Title; HRESULT (WINAPI *put_Title)(Music *, HSTRING);
    void *get_AlbumArtist; HRESULT (WINAPI *put_AlbumArtist)(Music *, HSTRING);
    void *get_Artist; HRESULT (WINAPI *put_Artist)(Music *, HSTRING);
};
typedef struct Music2 { const struct Music2Table *table; } Music2;
struct Music2Table { BASE(Music2) void *get_AlbumTitle; HRESULT (WINAPI *put_AlbumTitle)(Music2 *, HSTRING); void *_1, *_2, *_3; };

typedef struct Label { const struct LabelTable *table; } Label;
struct LabelTable {
    BASE(Label)
    void *get_Type; HRESULT (WINAPI *put_Type)(Label *, int);
    void *get_AppMediaId; HRESULT (WINAPI *put_AppMediaId)(Label *, HSTRING);
    void *get_Thumbnail; HRESULT (WINAPI *put_Thumbnail)(Label *, Thing *);
    HRESULT (WINAPI *get_MusicProperties)(Label *, Music **);
    void *get_VideoProperties, *get_ImageProperties, *CopyFromFileAsync;
    HRESULT (WINAPI *ClearAll)(Label *);
    HRESULT (WINAPI *Update)(Label *);
};

#define SWITCH(Type, Name) void *get_##Name; HRESULT (WINAPI *put_##Name)(Type *, boolean);
typedef struct Card { const struct CardTable *table; } Card;
struct CardTable {
    BASE(Card)
    void *get_PlaybackStatus; HRESULT (WINAPI *put_PlaybackStatus)(Card *, int);
    HRESULT (WINAPI *get_DisplayUpdater)(Card *, Label **);
    void *get_SoundLevel;
    SWITCH(Card, IsEnabled) SWITCH(Card, IsPlayEnabled) SWITCH(Card, IsStopEnabled) SWITCH(Card, IsPauseEnabled) SWITCH(Card, IsRecordEnabled)
    SWITCH(Card, IsFastForwardEnabled) SWITCH(Card, IsRewindEnabled) SWITCH(Card, IsPreviousEnabled) SWITCH(Card, IsNextEnabled)
    SWITCH(Card, IsChannelUpEnabled) SWITCH(Card, IsChannelDownEnabled)
    HRESULT (WINAPI *add_ButtonPressed)(Card *, void *handler, Token *);
    void *remove_ButtonPressed, *add_PropertyChanged, *remove_PropertyChanged;
};

typedef struct Times { const struct TimesTable *table; } Times;
#define TIME(Name) void *get_##Name; HRESULT (WINAPI *put_##Name)(Times *, Span);
struct TimesTable { BASE(Times) TIME(StartTime) TIME(EndTime) TIME(MinSeekTime) TIME(MaxSeekTime) TIME(Position) };

typedef struct Card2 { const struct Card2Table *table; } Card2;
struct Card2Table {
    BASE(Card2)
    void *_1, *_2, *_3, *_4, *_5, *_6;
    HRESULT (WINAPI *UpdateTimelineProperties)(Card2 *, Times *);
    HRESULT (WINAPI *add_PlaybackPositionChangeRequested)(Card2 *, void *handler, Token *);
    void *_7, *_8, *_9, *_10, *_11, *_12, *_13;
};

typedef struct ButtonArgs { const struct ButtonArgsTable *table; } ButtonArgs;
struct ButtonArgsTable { BASE(ButtonArgs) HRESULT (WINAPI *get_Button)(ButtonArgs *, int *); };
typedef struct SeekArgs { const struct SeekArgsTable *table; } SeekArgs;
struct SeekArgsTable { BASE(SeekArgs) HRESULT (WINAPI *get_RequestedPlaybackPosition)(SeekArgs *, Span *); };

typedef struct Pictures { const struct PicturesTable *table; } Pictures;
struct PicturesTable { BASE(Pictures) void *CreateFromFile, *CreateFromUri; HRESULT (WINAPI *CreateFromStream)(Pictures *, Thing *stream, Thing **); };

DEFINE_GUID(IID_Card, 0x99fa3ff4, 0x1742, 0x42a6, 0x90, 0x2e, 0x08, 0x7d, 0x41, 0xf9, 0x65, 0xec);
DEFINE_GUID(IID_Card2, 0xea98d2f6, 0x7f3c, 0x4af2, 0xa5, 0x86, 0x72, 0x88, 0x98, 0x08, 0xef, 0xb1);
DEFINE_GUID(IID_Music2, 0x00368462, 0x97d3, 0x44b9, 0xb0, 0x0f, 0x00, 0x8a, 0xfc, 0xef, 0xaf, 0x18);
DEFINE_GUID(IID_Times, 0x5125316a, 0xc3a2, 0x475b, 0x85, 0x07, 0x93, 0x53, 0x4d, 0xc8, 0x8f, 0x15);
DEFINE_GUID(IID_Pictures, 0x857309dc, 0x3fbf, 0x4e7d, 0x98, 0x6f, 0xef, 0x3b, 0x1a, 0x07, 0xa9, 0x64);
DEFINE_GUID(IID_Stream, 0x905a0fe1, 0xbc53, 0x11df, 0x8c, 0x49, 0x00, 0x1e, 0x4f, 0xc6, 0x86, 0xda);
DEFINE_GUID(IID_OnButton, 0x0557e996, 0x7b23, 0x5bae, 0xaa, 0x81, 0xea, 0x0d, 0x67, 0x11, 0x43, 0xa4);
DEFINE_GUID(IID_OnSeek, 0x44e34f15, 0xbdc0, 0x50a7, 0xac, 0xe4, 0x39, 0xe9, 0x1f, 0xb7, 0x53, 0xf1);
DEFINE_GUID(IID_Agile, 0x94ea2b94, 0xe9cc, 0x49e0, 0xc0, 0xff, 0xee, 0x64, 0xca, 0x8f, 0x5b, 0x90);

#define DROP(thing) do { if (thing) { (thing)->table->Release(thing); (thing) = NULL; } } while (0)

/* ---- Кнопки: Windows зовёт нас из своего потока */

/* Порядок — как у `Windows.Button`: Play, Pause, Stop, Next, Previous, Forward, Back, Seek */
static void tell(int button, INT64 place) {
    JNIEnv *env;
    int isNew = (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_8) == JNI_EDETACHED;
    if (isNew && (*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, NULL) != JNI_OK) return;
    (*env)->CallStaticVoidMethod(env, owner, pressed, (jint)button, (jlong)place);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    if (isNew) (*vm)->DetachCurrentThread(vm);
}

typedef struct Listener { const struct ListenerTable *table; } Listener;
struct ListenerTable {
    HRESULT (WINAPI *QueryInterface)(Listener *, REFIID, void **); ULONG (WINAPI *AddRef)(Listener *); ULONG (WINAPI *Release)(Listener *);
    HRESULT (WINAPI *Invoke)(Listener *, void *sender, void *args);
};

static HRESULT WINAPI on_button(Listener *me, void *sender, void *args) {
    /* Play, Pause, Stop, Record, FastForward, Rewind, Next, Previous */
    static const int names[] = { 0, 1, 2, -1, 5, 6, 3, 4 };
    int button = -1;
    (void)me; (void)sender;
    ButtonArgs *event = args;
    if (SUCCEEDED(event->table->get_Button(event, &button)) && button >= 0 && button < 8 && names[button] >= 0) tell(names[button], 0);
    return S_OK;
}

static HRESULT WINAPI on_seek(Listener *me, void *sender, void *args) {
    Span place = { 0 };
    (void)me; (void)sender;
    SeekArgs *event = args;
    if (SUCCEEDED(event->table->get_RequestedPlaybackPosition(event, &place))) tell(7, place.duration / 10000);
    return S_OK;
}

/* Слушатели живут столько же, сколько программа, поэтому считать ссылки на них незачем */
static ULONG WINAPI keep(Listener *me) { (void)me; return 1; }
static HRESULT ask(Listener *me, REFIID wanted, void **answer, const IID *own) {
    if (!IsEqualIID(wanted, own) && !IsEqualIID(wanted, &IID_IUnknown) && !IsEqualIID(wanted, &IID_Agile)) { *answer = NULL; return E_NOINTERFACE; }
    *answer = me;
    return S_OK;
}
static HRESULT WINAPI ask_button(Listener *me, REFIID wanted, void **answer) { return ask(me, wanted, answer, &IID_OnButton); }
static HRESULT WINAPI ask_seek(Listener *me, REFIID wanted, void **answer) { return ask(me, wanted, answer, &IID_OnSeek); }
static const struct ListenerTable button_table = { ask_button, keep, keep, on_button }, seek_table = { ask_seek, keep, keep, on_seek };
static Listener button_listener = { &button_table }, seek_listener = { &seek_table };

/* ---- Карточка */

static Card *card;
static Card2 *card2;
static Label *label;

static HRESULT factory(const WCHAR *name, REFIID wanted, void **answer) {
    HSTRING_HEADER header;
    HSTRING text;
    HRESULT result = WindowsCreateStringReference(name, (UINT32)lstrlenW(name), &header, &text);
    return FAILED(result) ? result : RoGetActivationFactory(text, wanted, answer);
}

JNIEXPORT jboolean JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_card(JNIEnv *env, jclass type, jlong window) {
    ISystemMediaTransportControlsInterop *place = NULL;
    Token token;
    (void)env; (void)type;
    if (card) return JNI_TRUE;
    RoInitialize(RO_INIT_MULTITHREADED);
    if (FAILED(factory(L"Windows.Media.SystemMediaTransportControls", &IID_ISystemMediaTransportControlsInterop, (void **)&place))) return JNI_FALSE;
    HRESULT result = place->lpVtbl->GetForWindow(place, (HWND)(INT_PTR)window, &IID_Card, (void **)&card);
    place->lpVtbl->Release(place);
    if (FAILED(result)) { card = NULL; return JNI_FALSE; }
    if (FAILED(card->table->get_DisplayUpdater(card, &label))) { DROP(card); return JNI_FALSE; }
    card->table->put_IsPlayEnabled(card, TRUE);
    card->table->put_IsPauseEnabled(card, TRUE);
    card->table->put_IsStopEnabled(card, TRUE);
    card->table->add_ButtonPressed(card, &button_listener, &token);
    /* Полоса времени есть не во всех Windows 10 — без неё карточка просто короче */
    if (SUCCEEDED(card->table->QueryInterface(card, &IID_Card2, (void **)&card2))) card2->table->add_PlaybackPositionChangeRequested(card2, &seek_listener, &token);
    else card2 = NULL;
    return JNI_TRUE;
}

static HSTRING text_of(JNIEnv *env, jstring text) {
    HSTRING copy = NULL;
    const jchar *letters = (*env)->GetStringChars(env, text, NULL);
    if (letters) { WindowsCreateString((const WCHAR *)letters, (UINT32)(*env)->GetStringLength(env, text), &copy); (*env)->ReleaseStringChars(env, text, letters); }
    return copy;
}

/* Картинка для Windows — это поток с файлом внутри */
static Thing *picture_of(JNIEnv *env, jbyteArray picture) {
    Thing *stream = NULL, *reference = NULL;
    Pictures *pictures = NULL;
    IStream *memory;
    jbyte *bytes = (*env)->GetByteArrayElements(env, picture, NULL);
    if (!bytes) return NULL;
    memory = SHCreateMemStream((const BYTE *)bytes, (UINT)(*env)->GetArrayLength(env, picture));
    (*env)->ReleaseByteArrayElements(env, picture, bytes, JNI_ABORT);
    if (!memory) return NULL;
    if (SUCCEEDED(CreateRandomAccessStreamOverStream(memory, BSOS_DEFAULT, &IID_Stream, (void **)&stream))
        && SUCCEEDED(factory(L"Windows.Storage.Streams.RandomAccessStreamReference", &IID_Pictures, (void **)&pictures))
        && FAILED(pictures->table->CreateFromStream(pictures, stream, &reference))) reference = NULL;
    DROP(pictures);
    DROP(stream);
    IStream_Release(memory);
    return reference;
}

JNIEXPORT void JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_song(JNIEnv *env, jclass type, jstring title, jstring artist, jstring album, jbyteArray picture) {
    Music *music = NULL;
    Music2 *more = NULL;
    (void)type;
    if (!card) return;
    label->table->ClearAll(label);
    label->table->put_Type(label, 1);
    if (SUCCEEDED(label->table->get_MusicProperties(label, &music))) {
        HSTRING text = text_of(env, title);
        music->table->put_Title(music, text);
        WindowsDeleteString(text);
        text = text_of(env, artist);
        music->table->put_Artist(music, text);
        WindowsDeleteString(text);
        if (SUCCEEDED(music->table->QueryInterface(music, &IID_Music2, (void **)&more))) {
            text = text_of(env, album);
            more->table->put_AlbumTitle(more, text);
            WindowsDeleteString(text);
            DROP(more);
        }
        DROP(music);
    }
    if (picture) {
        Thing *image = picture_of(env, picture);
        if (image) label->table->put_Thumbnail(label, image);
        DROP(image);
    }
    label->table->Update(label);
}

static Span span(jlong milliseconds) { Span time = { milliseconds * 10000 }; return time; }

/* `state` — как у `Windows.State`: Closed, Stopped, Paused, Playing, Changing */
JNIEXPORT void JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_state(JNIEnv *env, jclass type, jint state, jboolean canNext, jboolean canPrevious, jlong place, jlong length) {
    static const int names[] = { 0, 2, 4, 3, 1 };
    (void)env; (void)type;
    if (!card) return;
    card->table->put_IsEnabled(card, state != 0);
    card->table->put_IsNextEnabled(card, canNext);
    card->table->put_IsPreviousEnabled(card, canPrevious);
    card->table->put_IsFastForwardEnabled(card, length > 0);
    card->table->put_IsRewindEnabled(card, length > 0);
    card->table->put_PlaybackStatus(card, names[state]);
    if (card2) {
        HSTRING_HEADER header;
        HSTRING name;
        Thing *made = NULL;
        Times *times = NULL;
        static const WCHAR text[] = L"Windows.Media.SystemMediaTransportControlsTimelineProperties";
        if (SUCCEEDED(WindowsCreateStringReference(text, ARRAYSIZE(text) - 1, &header, &name)) && SUCCEEDED(RoActivateInstance(name, (IInspectable **)&made))
            && SUCCEEDED(made->table->QueryInterface(made, &IID_Times, (void **)&times))) {
            times->table->put_StartTime(times, span(0));
            times->table->put_MinSeekTime(times, span(0));
            times->table->put_Position(times, span(place < length ? place : length));
            times->table->put_MaxSeekTime(times, span(length));
            times->table->put_EndTime(times, span(length));
            card2->table->UpdateTimelineProperties(card2, times);
            DROP(times);
        }
        DROP(made);
    }
}

/* ---- Окно */

static COLORREF color_of(jint argb) { return RGB((argb >> 16) & 0xFF, (argb >> 8) & 0xFF, argb & 0xFF); }

JNIEXPORT void JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_frame(JNIEnv *env, jclass type, jlong window, jboolean isNight, jint back, jint text) {
    HWND place = (HWND)(INT_PTR)window;
    BOOL isDark = isNight;
    COLORREF fill = color_of(back), ink = color_of(text);
    (void)env; (void)type;
    /* По этой отметке программу находит её второй запуск (launcher.c) */
    SetPropW(place, L"CloudPlayer", (HANDLE)1);
    /* 20 — тёмная рамка (в первых Windows 10 — 19), 35 — цвет рамки, 36 — букв в ней: Windows 11. Чего нет, то не действует */
    if (FAILED(DwmSetWindowAttribute(place, 20, &isDark, sizeof isDark))) DwmSetWindowAttribute(place, 19, &isDark, sizeof isDark);
    DwmSetWindowAttribute(place, 35, &fill, sizeof fill);
    DwmSetWindowAttribute(place, 36, &ink, sizeof ink);
}

/* ---- Ключи, страна и номер */

JNIEXPORT jbyteArray JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_protect(JNIEnv *env, jclass type, jbyteArray bytes, jboolean isLock) {
    DATA_BLOB from, to = { 0, NULL };
    jbyteArray answer = NULL;
    jbyte *data = (*env)->GetByteArrayElements(env, bytes, NULL);
    (void)type;
    if (!data) return NULL;
    from.cbData = (DWORD)(*env)->GetArrayLength(env, bytes);
    from.pbData = (BYTE *)data;
    BOOL isDone = isLock ? CryptProtectData(&from, L"CloudPlayer", NULL, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &to) : CryptUnprotectData(&from, NULL, NULL, NULL, NULL, CRYPTPROTECT_UI_FORBIDDEN, &to);
    (*env)->ReleaseByteArrayElements(env, bytes, data, JNI_ABORT);
    if (!isDone) return NULL;
    answer = (*env)->NewByteArray(env, (jsize)to.cbData);
    if (answer) (*env)->SetByteArrayRegion(env, answer, 0, (jsize)to.cbData, (const jbyte *)to.pbData);
    SecureZeroMemory(to.pbData, to.cbData);
    LocalFree(to.pbData);
    return answer;
}

JNIEXPORT jstring JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_machine(JNIEnv *env, jclass type) {
    WCHAR text[64];
    DWORD size = sizeof text;
    (void)type;
    if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Cryptography", L"MachineGuid", RRF_RT_REG_SZ, NULL, text, &size) != ERROR_SUCCESS) return NULL;
    return (*env)->NewString(env, (const jchar *)text, (jsize)lstrlenW(text));
}

JNIEXPORT jstring JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_region(JNIEnv *env, jclass type) {
    WCHAR text[8];
    GEOID place = GetUserGeoID(GEOCLASS_NATION);
    (void)type;
    if (place == GEOID_NOT_AVAILABLE || GetGeoInfoW(place, GEO_ISO2, text, ARRAYSIZE(text), 0) != 3) return NULL;
    return (*env)->NewString(env, (const jchar *)text, 2);
}

/* ---- Прокси */

static jstring letters_of(JNIEnv *env, WCHAR *text) {
    jstring answer = text ? (*env)->NewString(env, (const jchar *)text, (jsize)lstrlenW(text)) : NULL;
    if (text) GlobalFree(text);
    return answer;
}

/* Как записано в параметрах Windows: адрес сценария, прокси и сайты, которым он не нужен. Галочку «Определять параметры
   автоматически» пропускаем: она стоит у всех, находит что-то редко, а поиск отнимает секунды */
JNIEXPORT jobjectArray JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_settings(JNIEnv *env, jclass type) {
    WINHTTP_CURRENT_USER_IE_PROXY_CONFIG found = { 0 };
    jobjectArray all = (*env)->NewObjectArray(env, 3, (*env)->FindClass(env, "java/lang/String"), NULL);
    (void)type;
    if (!all || !WinHttpGetIEProxyConfigForCurrentUser(&found)) return NULL;
    (*env)->SetObjectArrayElement(env, all, 0, letters_of(env, found.lpszAutoConfigUrl));
    (*env)->SetObjectArrayElement(env, all, 1, letters_of(env, found.lpszProxy));
    (*env)->SetObjectArrayElement(env, all, 2, letters_of(env, found.lpszProxyBypass));
    return all;
}

/* Что говорит сценарий о сайте: прокси, пустая строка — «напрямую», NULL — сценарий не открылся */
JNIEXPORT jstring JNICALL Java_com_samvel_cloudmusicplayer_phone_Windows_ask(JNIEnv *env, jclass type, jstring script, jstring site) {
    static HINTERNET session;
    WCHAR from[2048], to[2048];
    WINHTTP_AUTOPROXY_OPTIONS how = { 0 };
    WINHTTP_PROXY_INFO answer = { 0 };
    jsize fromSize = (*env)->GetStringLength(env, script), toSize = (*env)->GetStringLength(env, site);
    (void)type;
    if (fromSize >= (jsize)ARRAYSIZE(from) || toSize >= (jsize)ARRAYSIZE(to)) return NULL;
    (*env)->GetStringRegion(env, script, 0, fromSize, (jchar *)from);
    (*env)->GetStringRegion(env, site, 0, toSize, (jchar *)to);
    from[fromSize] = to[toSize] = 0;
    if (!session) {
        HINTERNET opened = WinHttpOpen(L"CloudPlayer", WINHTTP_ACCESS_TYPE_NO_PROXY, NULL, NULL, 0);
        if (opened && InterlockedCompareExchangePointer(&session, opened, NULL)) WinHttpCloseHandle(opened);
        if (!session) return NULL;
        WinHttpSetTimeouts(session, 5000, 5000, 5000, 5000);
    }
    how.dwFlags = WINHTTP_AUTOPROXY_CONFIG_URL;
    how.lpszAutoConfigUrl = from;
    how.fAutoLogonIfChallenged = TRUE;
    if (!WinHttpGetProxyForUrl(session, to, &how, &answer)) return NULL;
    if (answer.lpszProxyBypass) GlobalFree(answer.lpszProxyBypass);
    return answer.lpszProxy ? letters_of(env, answer.lpszProxy) : (*env)->NewString(env, (const jchar *)L"", 0);
}
