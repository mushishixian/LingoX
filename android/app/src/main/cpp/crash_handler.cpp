// Minimal Android native crash handler: installs signal handlers for fatal
// signals, writes a small JSON report (signals + stack addresses with module
// offsets) into <filesDir>/crashes/, copies the latest Dart breadcrumbs and
// /proc/self/maps next to it, then chains the previous handler (Android's
// debuggerd) so the system tombstone / crash dialog still works.

#include <dlfcn.h>
#include <fcntl.h>
#include <jni.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
#include <unwind.h>

namespace {

constexpr int kMaxFrames = 64;
constexpr int kMaxSignals = 5;
constexpr size_t kCrashDirMax = 400;
constexpr size_t kAltStackSize = 64 * 1024;

const int kCaughtSignals[kMaxSignals] = {SIGSEGV, SIGABRT, SIGFPE, SIGILL,
                                         SIGBUS};

volatile sig_atomic_t g_handling = 0;
volatile sig_atomic_t g_installed = 0;
char g_crash_dir[kCrashDirMax + 1] = {0};
struct sigaction g_previous[kMaxSignals];
alignas(16) char g_alt_stack[kAltStackSize];

struct UnwindState {
  uintptr_t frames[kMaxFrames];
  int count;
};

_Unwind_Reason_Code UnwindCallback(struct _Unwind_Context* context,
                                   void* arg) {
  auto* state = static_cast<UnwindState*>(arg);
  if (state->count >= kMaxFrames) return _URC_END_OF_STACK;
  const uintptr_t ip =
      static_cast<uintptr_t>(_Unwind_GetIP(context));
  if (ip != 0) state->frames[state->count++] = ip;
  return _URC_NO_REASON;
}

void Append(char* buffer, size_t size, size_t* used, const char* format, ...) {
  if (*used >= size) return;
  va_list args;
  va_start(args, format);
  const int written = vsnprintf(buffer + *used, size - *used, format, args);
  va_end(args);
  if (written > 0) {
    *used += static_cast<size_t>(written);
    if (*used >= size) *used = size - 1;
  }
}

void AppendEscaped(char* buffer, size_t size, size_t* used, const char* text) {
  for (const char* p = text; *p != '\0' && *used + 2 < size; ++p) {
    const unsigned char c = static_cast<unsigned char>(*p);
    if (c == '"' || c == '\\') {
      buffer[(*used)++] = '\\';
      buffer[(*used)++] = static_cast<char>(c);
    } else if (c == '\n') {
      buffer[(*used)++] = '\\';
      buffer[(*used)++] = 'n';
    } else if (c == '\r') {
      buffer[(*used)++] = '\\';
      buffer[(*used)++] = 'r';
    } else if (c == '\t') {
      buffer[(*used)++] = '\\';
      buffer[(*used)++] = 't';
    } else if (c < 0x20) {
      buffer[(*used)++] = '?';
    } else {
      buffer[(*used)++] = static_cast<char>(c);
    }
  }
  buffer[*used] = '\0';
}

void CopyFile(const char* source, const char* destination) {
  const int in = open(source, O_RDONLY | O_CLOEXEC);
  if (in < 0) return;
  const int out =
      open(destination, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (out >= 0) {
    char buf[4096];
    ssize_t count;
    while ((count = read(in, buf, sizeof(buf))) > 0) {
      ssize_t offset = 0;
      while (offset < count) {
        const ssize_t written =
            write(out, buf + offset, static_cast<size_t>(count - offset));
        if (written <= 0) break;
        offset += written;
      }
    }
    close(out);
  }
  close(in);
}

void FormatFrame(uintptr_t address, char* out, size_t out_size) {
  Dl_info info;
  if (dladdr(reinterpret_cast<void*>(address), &info) != 0 &&
      info.dli_fname != nullptr) {
    const char* name = strrchr(info.dli_fname, '/');
    name = name != nullptr ? name + 1 : info.dli_fname;
    const uintptr_t base = reinterpret_cast<uintptr_t>(info.dli_fbase);
    const uintptr_t offset = address >= base ? address - base : address;
    snprintf(out, out_size, "%s+0x%lx", name,
             static_cast<unsigned long>(offset));
  } else {
    snprintf(out, out_size, "0x%lx", static_cast<unsigned long>(address));
  }
}

const char* SignalName(int sig) {
  switch (sig) {
    case SIGSEGV:
      return "SIGSEGV";
    case SIGABRT:
      return "SIGABRT";
    case SIGFPE:
      return "SIGFPE";
    case SIGILL:
      return "SIGILL";
    case SIGBUS:
      return "SIGBUS";
    default:
      return "SIG";
  }
}

int SignalIndex(int sig) {
  for (int i = 0; i < kMaxSignals; ++i) {
    if (kCaughtSignals[i] == sig) return i;
  }
  return -1;
}

void WriteReport(const char* base_name, int sig, const siginfo_t* info,
                 const UnwindState& state) {
  char stack[16384];
  size_t stack_used = 0;
  stack[0] = '\0';
  for (int i = 0; i < state.count; ++i) {
    char frame[256];
    FormatFrame(state.frames[i], frame, sizeof(frame));
    Append(stack, sizeof(stack), &stack_used, i == 0 ? "#%02d %s" : "\n#%02d %s",
           i, frame);
  }

  char error[256];
  const void* fault = info != nullptr ? info->si_addr : nullptr;
  snprintf(error, sizeof(error), "%s (%d) at %p", SignalName(sig), sig, fault);

  char json[32768];
  size_t used = 0;
  json[0] = '\0';
  const long long epoch_ms =
      static_cast<long long>(time(nullptr)) * 1000LL;
  Append(&json[0], sizeof(json), &used,
         "{\"reportId\":\"%s\",\"source\":\"android_native\",\"fatal\":true,"
         "\"timestampMs\":%lld,\"platform\":\"android\",\"error\":\"",
         base_name, epoch_ms);
  AppendEscaped(json, sizeof(json), &used, error);
  Append(json, sizeof(json), &used, "\",\"stack\":\"");
  AppendEscaped(json, sizeof(json), &used, stack);
  Append(json, sizeof(json), &used,
         "\",\"context\":\"signal=%d pid=%d tid=%d\"}",
         sig, static_cast<int>(getpid()),
         static_cast<int>(syscall(SYS_gettid)));

  char tmp_path[kCrashDirMax + 200];
  char final_path[kCrashDirMax + 200];
  snprintf(tmp_path, sizeof(tmp_path), "%s/%s.json.tmp", g_crash_dir,
           base_name);
  snprintf(final_path, sizeof(final_path), "%s/%s.json", g_crash_dir,
           base_name);
  const int fd =
      open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
  if (fd >= 0) {
    ssize_t offset = 0;
    const ssize_t total = static_cast<ssize_t>(used);
    while (offset < total) {
      const ssize_t written =
          write(fd, json + offset, static_cast<size_t>(total - offset));
      if (written <= 0) break;
      offset += written;
    }
    close(fd);
    rename(tmp_path, final_path);
  }
}

void CrashHandler(int sig, siginfo_t* info, void* ucontext) {
  if (g_handling) {
    signal(sig, SIG_DFL);
    raise(sig);
    _exit(128 + sig);
  }
  g_handling = 1;

  const long long seconds = static_cast<long long>(time(nullptr));
  const pid_t pid = getpid();
  char base_name[96];
  snprintf(base_name, sizeof(base_name), "native_%lld_%d_%d", seconds,
           static_cast<int>(pid), sig);

  char breadcrumbs_src[kCrashDirMax + 64];
  char breadcrumbs_dst[kCrashDirMax + 200];
  snprintf(breadcrumbs_src, sizeof(breadcrumbs_src), "%s/breadcrumbs.json",
           g_crash_dir);
  snprintf(breadcrumbs_dst, sizeof(breadcrumbs_dst), "%s/%s.breadcrumbs.json",
           g_crash_dir, base_name);
  CopyFile(breadcrumbs_src, breadcrumbs_dst);

  char maps_dst[kCrashDirMax + 200];
  snprintf(maps_dst, sizeof(maps_dst), "%s/%s.maps", g_crash_dir, base_name);
  CopyFile("/proc/self/maps", maps_dst);

  UnwindState state;
  state.count = 0;
  _Unwind_Backtrace(UnwindCallback, &state);
  WriteReport(base_name, sig, info, state);

  const int index = SignalIndex(sig);
  if (index >= 0) {
    const struct sigaction& previous = g_previous[index];
    if ((previous.sa_flags & SA_SIGINFO) != 0 &&
        previous.sa_sigaction != nullptr) {
      previous.sa_sigaction(sig, info, ucontext);
    } else if (previous.sa_handler != SIG_DFL &&
               previous.sa_handler != SIG_IGN &&
               previous.sa_handler != nullptr) {
      previous.sa_handler(sig);
    }
  }
  signal(sig, SIG_DFL);
  raise(sig);
  _exit(128 + sig);
}

void Install(const char* dir) {
  if (g_installed) return;
  if (dir == nullptr || *dir == '\0') return;
  strncpy(g_crash_dir, dir, kCrashDirMax);
  g_crash_dir[kCrashDirMax] = '\0';

  stack_t alt_stack;
  alt_stack.ss_sp = g_alt_stack;
  alt_stack.ss_size = sizeof(g_alt_stack);
  alt_stack.ss_flags = 0;
  sigaltstack(&alt_stack, nullptr);

  for (int i = 0; i < kMaxSignals; ++i) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = CrashHandler;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigaction(kCaughtSignals[i], &action, &g_previous[i]);
  }
  g_installed = 1;
}

}  // namespace

extern "C" JNIEXPORT void JNICALL
Java_com_lingox_lingox_NativeCrash_install(JNIEnv* env, jobject /*thiz*/,
                                           jstring dir) {
  if (dir == nullptr) return;
  const char* utf = env->GetStringUTFChars(dir, nullptr);
  if (utf == nullptr) return;
  Install(utf);
  env->ReleaseStringUTFChars(dir, utf);
}
