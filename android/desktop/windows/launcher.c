/*
 * CloudPlayer.exe — запускает программу: находит рядом Java (`runtime`) и передаёт ей указания из `app\start.txt`.
 * Второй запуск не открывает второе окно, а выносит вперёд первое.
 *
 * Установщику (installer.nsi) он ещё и помощник:
 *   --close                закрыть работающую программу; код 1 — не закрылась
 *   --prepare              подготовить классы Java, чтобы программа открывалась быстрее
 *   --shortcut <файл>…     сделать ярлыки
 */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <jni.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shellapi.h>
#include <shlobj.h>
#include <stdio.h>

/* По этому имени Windows узнаёт программу: ярлык, окно, карточка с песней. Должно совпадать у запускателя и ярлыков */
#define ID L"CloudPlayer"
#define NAME L"CloudPlayer"

typedef int (JNICALL *Launch)(int, char **, int, const char **, int, const char **, const char *, const char *, const char *, const char *, jboolean, jboolean, jboolean, jint);

static WCHAR folder[MAX_PATH * 4];

static int say(const WCHAR *text) {
    MessageBoxW(NULL, text, NAME, MB_OK | MB_ICONWARNING | MB_SETFOREGROUND);
    return 1;
}

/* ---- Уже открытая программа */

/* Отметку на окно ставит helper.c. Окно, которого на экране ещё нет, трогать нельзя: вынеси его вперёд раньше времени — и Java не услышит клавиатуру */
static BOOL CALLBACK look(HWND window, LPARAM found) {
    if (!GetPropW(window, NAME) || !IsWindowVisible(window)) return TRUE;
    *(HWND *)found = window;
    return FALSE;
}

static HWND opened(void) {
    HWND found = NULL;
    EnumWindows(look, (LPARAM)&found);
    return found;
}

static BOOL wait_for(HANDLE only, DWORD time) {
    DWORD answer = WaitForSingleObject(only, time);
    return answer == WAIT_OBJECT_0 || answer == WAIT_ABANDONED;
}

static int close_running(HANDLE only) {
    for (int i = 0; i < 60; i++) {
        HWND window = opened();
        if (window) PostMessageW(window, WM_CLOSE, 0, 0);
        if (wait_for(only, 250)) return 0;
    }
    return 1;
}

/* ---- Ярлык: с тем же именем, что у окна, иначе Windows показала бы карточку песни от «неизвестного приложения» */

static HRESULT shortcut(const WCHAR *file) {
    IShellLinkW *link = NULL;
    IPropertyStore *store = NULL;
    IPersistFile *disk = NULL;
    WCHAR program[MAX_PATH * 4 + 32];
    PROPVARIANT id;
    HRESULT result = CoCreateInstance(&CLSID_ShellLink, NULL, CLSCTX_INPROC_SERVER, &IID_IShellLinkW, (void **)&link);
    if (FAILED(result)) return result;
    wsprintfW(program, L"%s\\CloudPlayer.exe", folder);
    IShellLinkW_SetPath(link, program);
    IShellLinkW_SetWorkingDirectory(link, folder);
    IShellLinkW_SetIconLocation(link, program, 0);
    IShellLinkW_SetDescription(link, L"Музыка: песни, радио и ваша медиатека");
    result = IShellLinkW_QueryInterface(link, &IID_IPropertyStore, (void **)&store);
    if (SUCCEEDED(result)) {
        id.vt = VT_LPWSTR;
        id.pwszVal = (WCHAR *)ID;
        IPropertyStore_SetValue(store, &PKEY_AppUserModel_ID, &id);
        IPropertyStore_Commit(store);
        IPropertyStore_Release(store);
    }
    result = IShellLinkW_QueryInterface(link, &IID_IPersistFile, (void **)&disk);
    if (SUCCEEDED(result)) {
        result = IPersistFile_Save(disk, file, TRUE);
        IPersistFile_Release(disk);
    }
    IShellLinkW_Release(link);
    if (SUCCEEDED(result)) SHChangeNotify(SHCNE_CREATE, SHCNF_PATHW, file, NULL);
    return result;
}

/* ---- Java */

/* Указания: по одному на строке, UTF-8. Кончаются пустым местом: этого просит JLI_Launch */
static char **options(int *count) {
    char **all = calloc(256, sizeof *all);
    char *text = NULL, *line;
    long size;
    FILE *file = _wfopen(L"app\\start.txt", L"rb");
    if (!file) return NULL;
    fseek(file, 0, SEEK_END);
    size = ftell(file);
    rewind(file);
    text = calloc(size + 1, 1);
    size = (long)fread(text, 1, size, file);
    fclose(file);
    text[size] = 0;
    all[(*count)++] = "CloudPlayer";
    for (line = strtok(text, "\r\n"); line && *count < 255; line = strtok(NULL, "\r\n")) all[(*count)++] = line;
    return all;
}

/* `isQuiet` — без окон с ошибками: установщик может работать сам, и нажать «ОК» будет некому */
static int java(int count, char **all, jboolean isQuiet) {
    /* Чужие настройки Java с этого компьютера могут нам только навредить */
    static const WCHAR *foreign[] = { L"_JAVA_OPTIONS", L"JAVA_TOOL_OPTIONS", L"JDK_JAVA_OPTIONS", L"CLASSPATH", L"JAVA_HOME" };
    WCHAR library[MAX_PATH * 4 + 32];
    HMODULE jli;
    Launch launch;
    for (size_t i = 0; i < ARRAYSIZE(foreign); i++) SetEnvironmentVariableW(foreign[i], NULL);
    /* Часть своих библиотек Java зовёт без пути: искать их — у неё же, а не в папке, откуда нас запустили */
    wsprintfW(library, L"%s\\runtime\\bin", folder);
    SetDllDirectoryW(library);
    lstrcatW(library, L"\\jli.dll");
    jli = LoadLibraryExW(library, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    launch = jli ? (Launch)(void *)GetProcAddress(jli, "JLI_Launch") : NULL;
    if ((!launch || !all) && isQuiet) return 1;
    if (!launch || !all) return say(L"Не хватает файлов программы. Установите CloudPlayer заново — песни и настройки останутся.");
    return launch(count, all, 0, NULL, 0, NULL, "", "", "java", "java", JNI_FALSE, JNI_FALSE, !isQuiet, 0);
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE before, PWSTR line, int show) {
    int count = 0, words = 0;
    char **all;
    WCHAR **said = CommandLineToArgvW(GetCommandLineW(), &words);
    const WCHAR *order = words > 1 ? said[1] : L"";
    HANDLE only;
    (void)instance; (void)before; (void)line; (void)show;

    GetModuleFileNameW(NULL, folder, ARRAYSIZE(folder));
    *wcsrchr(folder, L'\\') = 0;
    /* Все пути в start.txt — от папки программы */
    SetCurrentDirectoryW(folder);
    SetCurrentProcessExplicitAppUserModelID(ID);

    if (!lstrcmpW(order, L"--shortcut")) {
        HRESULT result = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
        for (int i = 2; i < words && SUCCEEDED(result); i++) result = shortcut(said[i]);
        return SUCCEEDED(result) ? 0 : 1;
    }
    if (!lstrcmpW(order, L"--prepare")) {
        char *orders[] = { "CloudPlayer", "-Xshare:dump", "-XX:+UseG1GC", "-Xlog:disable", NULL };
        return java(4, orders, JNI_TRUE);
    }

    only = CreateMutexW(NULL, FALSE, L"Local\\CloudPlayer");
    if (!lstrcmpW(order, L"--close")) return close_running(only);
    /* Первая ещё открывается или уже закрывается — подождём, чем это кончится */
    for (int i = 0; !wait_for(only, 200); i++) {
        HWND window = opened();
        if (window) {
            if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
            SetForegroundWindow(window);
            return 0;
        }
        if (i == 150) return say(L"CloudPlayer уже запущен, но не отвечает. Закройте его в диспетчере задач и откройте снова.");
    }

    all = options(&count);
    return java(count, all, JNI_FALSE);
}
