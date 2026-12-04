/* OS calls missing from Goose v2026.4's os module. The UI and game lifecycle
 * remain in Goose. Process arguments never pass through a command shell. */
#define _POSIX_C_SOURCE 200809L
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <direct.h>
#include <process.h>
#include <windows.h>
#include <wchar.h>
#else
#include <errno.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#endif

#ifdef _WIN32
static wchar_t *wide(const char *text) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
    if (!count) return NULL;
    wchar_t *result = calloc((size_t)count, sizeof(*result));
    if (result) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, result, count);
    return result;
}

/* _wspawnvp uses the Windows command-line parser. Quote each argument and
 * double backslashes that precede a quote or the closing delimiter. */
static wchar_t *quoted(const char *text) {
    wchar_t *source = wide(text);
    if (!source) return NULL;
    wchar_t *result = calloc(2 * wcslen(source) + 3, sizeof(*result));
    if (result) {
        wchar_t *out = result;
        *out++ = L'"';
        for (const wchar_t *in = source;; in++) {
            size_t slashes = 0;
            while (*in == L'\\') { slashes++; in++; }
            if (*in == L'"' || !*in) slashes *= 2;
            while (slashes--) *out++ = L'\\';
            if (!*in) break;
            if (*in == L'"') *out++ = L'\\';
            *out++ = *in;
        }
        *out = L'"';
    }
    free(source);
    return result;
}

bool termcade_new_dir(const uint8_t *path) {
    wchar_t *name = wide((const char *)path);
    bool created = name && _wmkdir(name) == 0;
    free(name);
    return created;
}

static volatile LONG stopping;
static BOOL WINAPI on_signal(DWORD event) {
    if (event != CTRL_C_EVENT && event != CTRL_BREAK_EVENT) return FALSE;
    InterlockedExchange(&stopping, 1);
    return TRUE;
}

void termcade_start_signals(void) {
    InterlockedExchange(&stopping, 0);
    SetConsoleCtrlHandler(on_signal, TRUE);
}

void termcade_stop_signals(void) { SetConsoleCtrlHandler(on_signal, FALSE); }
bool termcade_interrupted(void) { return InterlockedCompareExchange(&stopping, 0, 0) != 0; }
#else
bool termcade_new_dir(const uint8_t *path) { return mkdir((const char *)path, 0755) == 0; }

static volatile sig_atomic_t stopping;
static const int handled_signals[] = { SIGINT, SIGTERM, SIGHUP };
static struct sigaction previous[3];
static bool installed[3];

static void on_signal(int number) {
    (void)number;
    stopping = 1;
}

void termcade_start_signals(void) {
    struct sigaction handler = { 0 };
    stopping = 0;
    handler.sa_handler = on_signal;
    sigemptyset(&handler.sa_mask);
    for (size_t i = 0; i < sizeof(handled_signals) / sizeof(*handled_signals); i++) {
        installed[i] = sigaction(handled_signals[i], &handler, &previous[i]) == 0;
    }
}

void termcade_stop_signals(void) {
    for (size_t i = 0; i < sizeof(handled_signals) / sizeof(*handled_signals); i++) {
        if (installed[i]) sigaction(handled_signals[i], &previous[i], NULL);
    }
}

bool termcade_interrupted(void) { return stopping != 0; }
#endif

int32_t termcade_process(const uint8_t *executable, const uint8_t *arguments, int64_t size,
                        const uint8_t *recovery, int64_t recovery_size) {
    const char *file = (const char *)executable;
    const char *bytes = (const char *)arguments;
    size_t count = 1;
    for (int64_t i = 0; i < size; i++) if (bytes[i] == '\0') count++;
#ifdef _WIN32
    wchar_t *path = wide(file);
    wchar_t **args = calloc(count + 1, sizeof(*args));
    int32_t status = 127;
    if (path && args) {
        args[0] = quoted(file);
        const char *at = bytes;
        for (size_t i = 1; i < count; i++) {
            args[i] = quoted(at);
            at += strlen(at) + 1;
        }
        bool valid = true;
        for (size_t i = 0; i < count; i++) valid = valid && args[i];
        if (valid) {
            HANDLE input = GetStdHandle(STD_INPUT_HANDLE);
            HANDLE output = GetStdHandle(STD_OUTPUT_HANDLE);
            DWORD saved_input = 0, saved_output = 0;
            bool terminal = recovery_size > 0 && GetConsoleMode(input, &saved_input) && GetConsoleMode(output, &saved_output);
            intptr_t code = _wspawnvp(_P_WAIT, path, (const wchar_t *const *)args);
            if (code != -1) status = (int32_t)code;
            if (status && terminal) {
                DWORD current_input = 0, current_output = 0, written = 0;
                GetConsoleMode(input, &current_input);
                GetConsoleMode(output, &current_output);
                if (current_input != saved_input || current_output != saved_output) {
                    WriteFile(output, recovery, (DWORD)recovery_size, &written, NULL);
                    SetConsoleMode(input, saved_input);
                    SetConsoleMode(output, saved_output);
                }
            }
        }
        for (size_t i = 0; i < count; i++) free(args[i]);
    }
    free(args);
    free(path);
    return status;
#else
    char **args = calloc(count + 1, sizeof(*args));
    if (!args) return 127;
    args[0] = (char *)file;
    const char *at = bytes;
    for (size_t i = 1; i < count; i++) {
        args[i] = (char *)at;
        at += strlen(at) + 1;
    }
    struct termios saved = { 0 };
    bool terminal = recovery_size > 0 && isatty(STDOUT_FILENO) && tcgetattr(STDIN_FILENO, &saved) == 0;
    if (terminal) termcade_start_signals();
    pid_t child = fork();
    if (child == 0) {
        execvp(file, args);
        _exit(127);
    }
    free(args);
    int32_t code = 127;
    if (child > 0) {
        int shutdown_polls = 0;
        const struct timespec idle = { .tv_nsec = 20000000 };
        while (true) {
            int status;
            if (terminal && termcade_interrupted()) {
                if (shutdown_polls == 0) kill(child, SIGTERM);
                if (shutdown_polls == 100) kill(child, SIGKILL);
                shutdown_polls++;
            }
            pid_t waited = waitpid(child, &status, terminal ? WNOHANG : 0);
            if (waited == child) {
                code = WIFEXITED(status) ? WEXITSTATUS(status) : WIFSIGNALED(status) ? 128 + WTERMSIG(status) : 1;
                break;
            }
            if (waited < 0 && errno != EINTR) break;
            if (waited == 0) nanosleep(&idle, NULL);
        }
    }
    if (terminal) {
        struct termios current = { 0 };
        if (code && tcgetattr(STDIN_FILENO, &current) == 0 && memcmp(&current, &saved, sizeof(saved))) {
            ssize_t written = write(STDOUT_FILENO, recovery, (size_t)recovery_size);
            (void)written;
            tcsetattr(STDIN_FILENO, TCSANOW, &saved);
        }
        termcade_stop_signals();
    }
    return code;
#endif
}

void termcade_exit(int32_t status) { exit(status); }
