#include "crash_handler.h"

#include <windows.h>

#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>

namespace {

constexpr int kMaxFrames = 64;
constexpr size_t kCrashDirMax = MAX_PATH * 2;
constexpr size_t kJsonMax = 32768;

volatile LONG g_handling = 0;
bool g_ready = false;
wchar_t g_crash_dir[kCrashDirMax] = {0};

bool EnsureDirectory(const wchar_t* path) {
  const DWORD attrs = GetFileAttributesW(path);
  if (attrs != INVALID_FILE_ATTRIBUTES &&
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return true;
  }
  if (CreateDirectoryW(path, nullptr)) return true;
  return GetLastError() == ERROR_ALREADY_EXISTS;
}

bool ResolveCrashDirectory() {
  wchar_t profile[MAX_PATH];
  const DWORD length = GetEnvironmentVariableW(L"USERPROFILE", profile,
                                               MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return false;
  wchar_t app_dir[MAX_PATH + 32];
  _snwprintf_s(app_dir, _countof(app_dir), _TRUNCATE, L"%s\\.lingox",
               profile);
  if (!EnsureDirectory(app_dir)) return false;
  _snwprintf_s(g_crash_dir, _countof(g_crash_dir), _TRUNCATE,
               L"%s\\crashes", app_dir);
  return EnsureDirectory(g_crash_dir);
}

struct JsonBuffer {
  char data[kJsonMax];
  size_t used;
  bool failed;
};

void Append(JsonBuffer* buffer, const char* format, ...) {
  if (buffer->failed || buffer->used >= sizeof(buffer->data)) {
    buffer->failed = true;
    return;
  }
  va_list args;
  va_start(args, format);
  const int written = vsnprintf(buffer->data + buffer->used,
                                sizeof(buffer->data) - buffer->used, format,
                                args);
  va_end(args);
  if (written < 0 ||
      static_cast<size_t>(written) >= sizeof(buffer->data) - buffer->used) {
    buffer->failed = true;
    return;
  }
  buffer->used += static_cast<size_t>(written);
}

void AppendEscaped(JsonBuffer* buffer, const char* text) {
  for (const char* p = text; *p != '\0' && buffer->used + 2 < sizeof(buffer->data);
       ++p) {
    const unsigned char c = static_cast<unsigned char>(*p);
    if (c == '"' || c == '\\') {
      buffer->data[buffer->used++] = '\\';
      buffer->data[buffer->used++] = static_cast<char>(c);
    } else if (c == '\n') {
      buffer->data[buffer->used++] = '\\';
      buffer->data[buffer->used++] = 'n';
    } else if (c == '\r') {
      buffer->data[buffer->used++] = '\\';
      buffer->data[buffer->used++] = 'r';
    } else if (c == '\t') {
      buffer->data[buffer->used++] = '\\';
      buffer->data[buffer->used++] = 't';
    } else if (c < 0x20) {
      buffer->data[buffer->used++] = '?';
    } else {
      buffer->data[buffer->used++] = static_cast<char>(c);
    }
  }
  buffer->data[buffer->used] = '\0';
}

void FormatFrame(void* address, char* out, size_t out_size) {
  char module_name[128] = {0};
  uintptr_t offset = reinterpret_cast<uintptr_t>(address);

  HMODULE module = nullptr;
  if (GetModuleHandleExW(
          GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
              GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
          reinterpret_cast<LPCWSTR>(address), &module) &&
      module != nullptr) {
    wchar_t path[MAX_PATH];
    const DWORD length = GetModuleFileNameW(module, path, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
      const wchar_t* base = path;
      for (const wchar_t* p = path; *p != L'\0'; ++p) {
        if (*p == L'\\' || *p == L'/') base = p + 1;
      }
      WideCharToMultiByte(CP_UTF8, 0, base, -1, module_name,
                          static_cast<int>(sizeof(module_name)), nullptr,
                          nullptr);
      for (char* p = module_name; *p != '\0'; ++p) {
        if (*p == '"' || *p == '\\' || static_cast<unsigned char>(*p) < 0x20) {
          *p = '_';
        }
      }
      offset = reinterpret_cast<uintptr_t>(address) -
               reinterpret_cast<uintptr_t>(module);
    }
  }
  if (module_name[0] != '\0') {
    snprintf(out, out_size, "%s+0x%llx", module_name,
             static_cast<unsigned long long>(offset));
  } else {
    snprintf(out, out_size, "0x%llx",
             static_cast<unsigned long long>(
                 reinterpret_cast<uintptr_t>(address)));
  }
}

void CopyBreadcrumbs(const wchar_t* base_name) {
  wchar_t source[kCrashDirMax];
  wchar_t destination[kCrashDirMax];
  _snwprintf_s(source, _countof(source), _TRUNCATE, L"%s\\breadcrumbs.json",
               g_crash_dir);
  _snwprintf_s(destination, _countof(destination), _TRUNCATE,
               L"%s\\%s.breadcrumbs.json", g_crash_dir, base_name);
  CopyFileW(source, destination, FALSE);
}

void WriteTextFile(const wchar_t* path, const char* text, size_t length) {
  const HANDLE file = CreateFileW(path, GENERIC_WRITE, 0, nullptr,
                                  CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                                  nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  size_t offset = 0;
  while (offset < length) {
    DWORD written = 0;
    const DWORD chunk = static_cast<DWORD>(length - offset);
    if (!WriteFile(file, text + offset, chunk, &written, nullptr) ||
        written == 0) {
      break;
    }
    offset += written;
  }
  CloseHandle(file);
}

LONG WINAPI CrashFilter(EXCEPTION_POINTERS* info) {
  if (InterlockedCompareExchange(&g_handling, 1, 0) != 0) {
    return EXCEPTION_CONTINUE_SEARCH;
  }
  if (!g_ready) return EXCEPTION_CONTINUE_SEARCH;

  SYSTEMTIME now;
  GetSystemTime(&now);
  FILETIME file_time;
  GetSystemTimeAsFileTime(&file_time);
  ULARGE_INTEGER ticks;
  ticks.LowPart = file_time.dwLowDateTime;
  ticks.HighPart = file_time.dwHighDateTime;
  const unsigned long long epoch_ms =
      (ticks.QuadPart - 116444736000000000ULL) / 10000ULL;
  const DWORD pid = GetCurrentProcessId();
  const DWORD tid = GetCurrentThreadId();

  char base_ascii[128];
  snprintf(base_ascii, sizeof(base_ascii), "windows_native_%llu_%lu_%lu",
           epoch_ms, static_cast<unsigned long>(pid),
           static_cast<unsigned long>(tid));
  wchar_t base_name[128];
  _snwprintf_s(base_name, _countof(base_name), _TRUNCATE, L"%hs",
               base_ascii);
  CopyBreadcrumbs(base_name);

  DWORD exception_code = 0xC0000005;
  void* exception_address = nullptr;
  if (info != nullptr && info->ExceptionRecord != nullptr) {
    exception_code = info->ExceptionRecord->ExceptionCode;
    exception_address = info->ExceptionRecord->ExceptionAddress;
  }
  char where[256] = {0};
  FormatFrame(exception_address, where, sizeof(where));
  char error[384];
  snprintf(error, sizeof(error), "0x%08lX at %s",
           static_cast<unsigned long>(exception_code), where);

  void* frames[kMaxFrames];
  const USHORT frame_count =
      CaptureStackBackTrace(0, kMaxFrames, frames, nullptr);
  char stack_text[16384];
  size_t stack_used = 0;
  stack_text[0] = '\0';
  for (USHORT i = 0; i < frame_count; ++i) {
    char frame[256];
    FormatFrame(frames[i], frame, sizeof(frame));
    if (stack_used < sizeof(stack_text)) {
      const int written = snprintf(
          stack_text + stack_used, sizeof(stack_text) - stack_used,
          (i == 0 ? "#%02u %s" : "\n#%02u %s"), static_cast<unsigned>(i),
          frame);
      if (written > 0) {
        stack_used += static_cast<size_t>(written);
        if (stack_used >= sizeof(stack_text)) stack_used = sizeof(stack_text) - 1;
      }
    }
  }

  char timestamp[40];
  snprintf(timestamp, sizeof(timestamp),
           "%04u-%02u-%02uT%02u:%02u:%02u.%03uZ",
           static_cast<unsigned>(now.wYear),
           static_cast<unsigned>(now.wMonth),
           static_cast<unsigned>(now.wDay), static_cast<unsigned>(now.wHour),
           static_cast<unsigned>(now.wMinute),
           static_cast<unsigned>(now.wSecond),
           static_cast<unsigned>(now.wMilliseconds));

  JsonBuffer json{};
  Append(&json,
         "{\"reportId\":\"%s\",\"source\":\"windows_native\",\"fatal\":true,"
         "\"timestamp\":\"%s\",\"platform\":\"windows\",\"error\":\"",
         base_ascii, timestamp);
  AppendEscaped(&json, error);
  Append(&json, "\",\"stack\":\"");
  AppendEscaped(&json, stack_text);
  char context[160];
  snprintf(context, sizeof(context),
           "pid=%lu tid=%lu exception=0x%08lX", static_cast<unsigned long>(pid),
           static_cast<unsigned long>(tid),
           static_cast<unsigned long>(exception_code));
  Append(&json, "\",\"context\":\"");
  AppendEscaped(&json, context);
  Append(&json, "\"}");

  if (!json.failed) {
    wchar_t temp_path[kCrashDirMax];
    wchar_t final_path[kCrashDirMax];
    _snwprintf_s(temp_path, _countof(temp_path), _TRUNCATE, L"%s\\%ls.json.tmp",
                 g_crash_dir, base_name);
    _snwprintf_s(final_path, _countof(final_path), _TRUNCATE, L"%s\\%ls.json",
                 g_crash_dir, base_name);
    WriteTextFile(temp_path, json.data, json.used);
    MoveFileExW(temp_path, final_path, MOVEFILE_REPLACE_EXISTING);
  }

  // Let Windows Error Reporting / a debugger keep its normal behavior.
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

void InstallCrashHandler() {
  if (!g_ready) g_ready = ResolveCrashDirectory();
  if (g_ready) SetUnhandledExceptionFilter(CrashFilter);
}
