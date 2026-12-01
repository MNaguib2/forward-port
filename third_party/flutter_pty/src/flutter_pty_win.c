#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <Windows.h>

#include "flutter_pty.h"

#include "include/dart_api.h"
#include "include/dart_api_dl.h"
#include "include/dart_native_api.h"

/* etolv patch: UTF-8 -> UTF-16 conversion. Returns NULL on failure. */
static LPWSTR utf8_to_wide(const char *text, int length)
{
    int wide_length = MultiByteToWideChar(CP_UTF8, 0, text, length, NULL, 0);
    if (wide_length <= 0 && length != 0)
    {
        return NULL;
    }
    LPWSTR wide = malloc((wide_length + 1) * sizeof(WCHAR));
    if (wide == NULL)
    {
        return NULL;
    }
    if (length != 0)
    {
        MultiByteToWideChar(CP_UTF8, 0, text, length, wide, wide_length);
    }
    wide[wide_length] = 0;
    return wide;
}

/* etolv patch: appends one argument quoted per the MSVCRT / CommandLineToArgvW
 * rules, so arguments containing spaces, quotes or backslashes survive. */
static size_t append_quoted(char *out, size_t pos, const char *arg)
{
    int needs_quotes = arg[0] == 0 || strpbrk(arg, " \t\n\v\"") != NULL;
    if (!needs_quotes)
    {
        size_t len = strlen(arg);
        if (out != NULL)
        {
            memcpy(out + pos, arg, len);
        }
        return pos + len;
    }
    if (out != NULL)
    {
        out[pos] = '"';
    }
    pos++;
    for (const char *p = arg;; p++)
    {
        size_t backslashes = 0;
        while (*p == '\\')
        {
            backslashes++;
            p++;
        }
        size_t emit = backslashes;
        if (*p == 0)
        {
            emit = backslashes * 2; /* escape before the closing quote */
        }
        else if (*p == '"')
        {
            emit = backslashes * 2 + 1; /* escape the quote itself */
        }
        for (size_t i = 0; i < emit; i++)
        {
            if (out != NULL)
            {
                out[pos] = '\\';
            }
            pos++;
        }
        if (*p == 0)
        {
            break;
        }
        if (out != NULL)
        {
            out[pos] = *p;
        }
        pos++;
    }
    if (out != NULL)
    {
        out[pos] = '"';
    }
    return pos + 1;
}

/* etolv patch: the upstream version repeated the executable (arguments[0] is
 * already argv[0]), did not quote, and truncated non-ASCII characters. */
static LPWSTR build_command(char *executable, char **arguments)
{
    char *argv0 = executable;
    int first = 0;
    if (arguments != NULL && arguments[0] != NULL)
    {
        argv0 = arguments[0];
        first = 1;
    }
    if (argv0 == NULL)
    {
        return NULL;
    }

    /* First pass measures, second pass writes. */
    char *buffer = NULL;
    size_t length = 0;
    for (int pass = 0; pass < 2; pass++)
    {
        size_t pos = append_quoted(buffer, 0, argv0);
        if (arguments != NULL)
        {
            for (int i = first; arguments[i] != NULL; i++)
            {
                if (buffer != NULL)
                {
                    buffer[pos] = ' ';
                }
                pos++;
                pos = append_quoted(buffer, pos, arguments[i]);
            }
        }
        if (pass == 0)
        {
            length = pos;
            buffer = malloc(length + 1);
            if (buffer == NULL)
            {
                return NULL;
            }
        }
    }
    buffer[length] = 0;
    LPWSTR command = utf8_to_wide(buffer, (int)length);
    free(buffer);
    return command;
}

/* etolv patch: entries are converted from UTF-8 instead of truncated. */
static LPWSTR build_environment(char **environment)
{
    if (environment == NULL)
    {
        return NULL;
    }
    size_t total = 1;
    for (int i = 0; environment[i] != NULL; i++)
    {
        int n = MultiByteToWideChar(CP_UTF8, 0, environment[i], -1, NULL, 0);
        if (n <= 0)
        {
            return NULL;
        }
        total += (size_t)n;
    }
    LPWSTR block = malloc(total * sizeof(WCHAR));
    if (block == NULL)
    {
        return NULL;
    }
    size_t pos = 0;
    for (int i = 0; environment[i] != NULL; i++)
    {
        int n = MultiByteToWideChar(CP_UTF8, 0, environment[i], -1, block + pos, (int)(total - pos));
        pos += (size_t)n; /* n includes the terminating NUL */
    }
    block[pos] = 0;
    return block;
}

static LPWSTR build_working_directory(char *working_directory)
{
    if (working_directory == NULL)
    {
        return NULL;
    }

    int working_directory_length = (int)strlen(working_directory);

    LPWSTR working_directory_block = malloc((working_directory_length + 1) * sizeof(WCHAR));

    if (working_directory_block == NULL)
    {
        return NULL;
    }

    int i = 0;

    while (working_directory[i] != 0)
    {
        working_directory_block[i] = (WCHAR)working_directory[i++];
    }

    working_directory_block[i] = 0;

    return working_directory_block;
}

typedef struct ReadLoopOptions
{
    HANDLE fd;

    Dart_Port port;

    HANDLE hMutex;

    BOOL ackRead;

} ReadLoopOptions;

static DWORD WINAPI read_loop(LPVOID arg)
{
    ReadLoopOptions *options = (ReadLoopOptions *)arg;

    char buffer[1024];

    while (1)
    {
        DWORD readlen = 0;

        if (options->ackRead)
        {
            WaitForSingleObject(options->hMutex, INFINITE);
        }

        BOOL ok = ReadFile(options->fd, buffer, sizeof(buffer), &readlen, NULL);

        if (!ok)
        {
            break;
        }

        if (readlen <= 0)
        {
            break;
        }

        Dart_CObject result;
        result.type = Dart_CObject_kTypedData;
        result.value.as_typed_data.type = Dart_TypedData_kUint8;
        result.value.as_typed_data.length = readlen;
        result.value.as_typed_data.values = (uint8_t *)buffer;

        Dart_PostCObject_DL(options->port, &result);
    }

    return 0;
}

static void start_read_thread(HANDLE fd, Dart_Port port, HANDLE mutex, BOOL ackRead)
{
    ReadLoopOptions *options = malloc(sizeof(ReadLoopOptions));

    options->fd = fd;
    options->port = port;
    options->hMutex = mutex;
    options->ackRead = ackRead;

    DWORD thread_id;

    HANDLE thread = CreateThread(NULL, 0, read_loop, options, 0, &thread_id);

    if (thread == NULL)
    {
        free(options);
    }
}

typedef struct WaitExitOptions
{
    HANDLE pid;

    Dart_Port port;

    HANDLE hMutex;
} WaitExitOptions;

static DWORD WINAPI wait_exit_thread(LPVOID arg)
{
    WaitExitOptions *options = (WaitExitOptions *)arg;

    DWORD exit_code = 0;

    WaitForSingleObject(options->pid, INFINITE);

    GetExitCodeProcess(options->pid, &exit_code);

    CloseHandle(options->pid);
    CloseHandle(options->hMutex);

    Dart_PostInteger_DL(options->port, exit_code);

    return 0;
}

static void start_wait_exit_thread(HANDLE pid, Dart_Port port, HANDLE mutex)
{
    WaitExitOptions *options = malloc(sizeof(WaitExitOptions));

    options->pid = pid;
    options->port = port;
    options->hMutex = mutex;

    DWORD thread_id;

    HANDLE thread = CreateThread(NULL, 0, wait_exit_thread, options, 0, &thread_id);

    if (thread == NULL)
    {
        free(options);
    }
}

typedef struct PtyHandle
{
    PHANDLE inputWriteSide;

    PHANDLE outputReadSide;

    HPCON hPty;

    DWORD dwProcessId;

    BOOL ackRead;

    HANDLE hMutex;

} PtyHandle;

char *error_message = NULL;

FFI_PLUGIN_EXPORT PtyHandle *pty_create(PtyOptions *options)
{
    HANDLE inputReadSide = NULL;
    HANDLE inputWriteSide = NULL;

    HANDLE outputReadSide = NULL;
    HANDLE outputWriteSide = NULL;

    if (!CreatePipe(&inputReadSide, &inputWriteSide, NULL, 0))
    {
        error_message = "Failed to create input pipe";
        return NULL;
    }

    if (!CreatePipe(&outputReadSide, &outputWriteSide, NULL, 0))
    {
        error_message = "Failed to create output pipe";
        return NULL;
    }

    COORD size;

    size.X = options->cols;
    size.Y = options->rows;

    HPCON hPty;

    HRESULT result = CreatePseudoConsole(size, inputReadSide, outputWriteSide, 0, &hPty);

    if (FAILED(result))
    {
        error_message = "Failed to create pseudo console";
        return NULL;
    }

    STARTUPINFOEX startupInfo;

    ZeroMemory(&startupInfo, sizeof(startupInfo));
    startupInfo.StartupInfo.cb = sizeof(startupInfo);

    startupInfo.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    startupInfo.StartupInfo.hStdInput = NULL;
    startupInfo.StartupInfo.hStdOutput = NULL;
    startupInfo.StartupInfo.hStdError = NULL;

    SIZE_T bytesRequired;
    InitializeProcThreadAttributeList(NULL, 1, 0, &bytesRequired);
    startupInfo.lpAttributeList = (PPROC_THREAD_ATTRIBUTE_LIST)malloc(bytesRequired);

    BOOL ok = InitializeProcThreadAttributeList(startupInfo.lpAttributeList, 1, 0, &bytesRequired);

    if (!ok)
    {
        error_message = "Failed to initialize proc thread attribute list";
        return NULL;
    }

    ok = UpdateProcThreadAttribute(startupInfo.lpAttributeList,
                                   0,
                                   PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
                                   hPty,
                                   sizeof(hPty),
                                   NULL,
                                   NULL);

    if (!ok)
    {
        error_message = "Failed to update proc thread attribute list";
        return NULL;
    }

    LPWSTR command = build_command(options->executable, options->arguments);

    LPWSTR environment_block = build_environment(options->environment);

    LPWSTR working_directory = build_working_directory(options->working_directory);

    PROCESS_INFORMATION processInfo;
    ZeroMemory(&processInfo, sizeof(processInfo));

    Sleep(1000);

    ok = CreateProcessW(NULL,
                        command,
                        NULL,
                        NULL,
                        FALSE,
                        EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT,
                        environment_block,
                        working_directory,
                        &startupInfo.StartupInfo,
                        &processInfo);

    if (command != NULL)
    {
        free(command);
    }

    if (environment_block != NULL)
    {
        free(environment_block);
    }

    if (working_directory != NULL)
    {
        free(working_directory);
    }

    if (!ok)
    {
        error_message = "Failed to create process";
        DWORD error = GetLastError();
        printf("error no: %d\n", error);
        return NULL;
    }

    // free(startupInfo.lpAttributeList);

    // CloseHandle(processInfo.hThread);

    HANDLE mutex = CreateSemaphore(
        NULL, // default security attributes
        1,    // initial count
        1,    // maximum count
        NULL);

    start_read_thread(outputReadSide, options->stdout_port, mutex, options->ackRead);

    start_wait_exit_thread(processInfo.hProcess, options->exit_port, mutex);

    PtyHandle *pty = malloc(sizeof(PtyHandle));

    if (pty == NULL)
    {
        error_message = "Failed to allocate pty handle";
        return NULL;
    }

    pty->inputWriteSide = inputWriteSide;
    pty->outputReadSide = outputReadSide;
    pty->hPty = hPty;
    pty->dwProcessId = processInfo.dwProcessId;
    pty->ackRead = options->ackRead;
    pty->hMutex = mutex;

    return pty;
}

FFI_PLUGIN_EXPORT void pty_write(PtyHandle *handle, char *buffer, int length)
{
    DWORD bytesWritten;

    WriteFile(handle->inputWriteSide, buffer, length, &bytesWritten, NULL);

    FlushFileBuffers(handle->inputWriteSide);

    return;
}

FFI_PLUGIN_EXPORT void pty_ack_read(PtyHandle *handle)
{
    if (handle->ackRead)
    {
        ReleaseSemaphore(handle->hMutex, 1, NULL);
    }
}

FFI_PLUGIN_EXPORT int pty_resize(PtyHandle *handle, int rows, int cols)
{
    COORD size;

    size.X = cols;
    size.Y = rows;

    return ResizePseudoConsole(handle->hPty, size);
}

FFI_PLUGIN_EXPORT int pty_getpid(PtyHandle *handle)
{
    return (int)handle->dwProcessId;
}

FFI_PLUGIN_EXPORT char *pty_error()
{
    return error_message;
}
