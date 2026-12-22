#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <cstring>
#include <cwchar>
#include <optional>
#include <thread>
#include <vector>

#include "cursor_ocr.h"
#include "flutter/generated_plugin_registrant.h"
#include "splash_window.h"
#include "utils.h"
#include "win_focus.h"

namespace {

// Offset of the popup's top-left corner from the mouse cursor (physical px).
constexpr int kPopupOffsetX = 12;
constexpr int kPopupOffsetY = 16;
// Logical px limits for the popup size requested by Dart.
constexpr int kPopupMinWidth = 320;
constexpr int kPopupMaxWidth = 1200;
constexpr int kPopupMinHeight = 300;
constexpr int kPopupMaxHeight = 1000;
// Extra flag OR'ed into every RegisterHotKey call so holding a key does not
// re-fire the hotkey.
constexpr UINT kHotkeyNoRepeat = 0x4000;  // MOD_NOREPEAT
// Dummy key used to cancel Alt's menu activation (unassigned VK).
constexpr WORD kDummyVk = 0xE8;
// Time budget for the Ctrl+C fallback and key-release waits (wall-clock ms).
constexpr int kClipboardWaitMs = 150;
constexpr int kWmCopyWaitMs = 100;
constexpr int kKeyReleaseWaitMs = 50;
constexpr int kDoubleClickKeyWaitMs = 200;
// Double-click capture: timer id on the main window and the delay after the
// second click's release before onDoubleClick fires (a third click cancels).
constexpr UINT_PTR kDoubleClickTimerId = 0x4C58;
constexpr UINT kDoubleClickDelayMs = 250;
// Posted (heap CursorOcrResult* in lParam) from the captureAtCursor OCR
// worker thread back to this window.
constexpr UINT kMsgCursorCaptureDone = WM_APP + 0x43;  // WM_APP + 'C'
// Foreground windows where a double-click must not send Ctrl+C: terminals
// (Ctrl+C interrupts programs), Explorer and the desktop (Ctrl+C copies files).
const wchar_t* const kDoubleClickBlockedClasses[] = {
    L"ConsoleWindowClass",   L"CASCADIA_HOSTING_WINDOW_CLASS",
    L"PseudoConsoleWindow",  L"mintty",
    L"PuTTY",                L"VirtualConsoleClass",
    L"CabinetWClass",        L"ExploreWClass",
    L"Progman",              L"WorkerW",
    L"Shell_TrayWnd",        L"Shell_SecondaryTrayWnd"};

using EncodableMap = flutter::EncodableMap;
using EncodableValue = flutter::EncodableValue;

const EncodableValue* FindArg(const EncodableMap* args, const char* key) {
  if (!args) return nullptr;
  auto it = args->find(EncodableValue(key));
  return it == args->end() ? nullptr : &it->second;
}

bool GetIntArg(const EncodableMap* args, const char* key, int* out) {
  const EncodableValue* v = FindArg(args, key);
  if (!v) return false;
  if (const auto* i = std::get_if<int32_t>(v)) {
    *out = *i;
    return true;
  }
  if (const auto* l = std::get_if<int64_t>(v)) {
    *out = static_cast<int>(*l);
    return true;
  }
  return false;
}

bool GetBoolArg(const EncodableMap* args, const char* key, bool* out) {
  const EncodableValue* v = FindArg(args, key);
  if (!v) return false;
  if (const auto* b = std::get_if<bool>(v)) {
    *out = *b;
    return true;
  }
  return false;
}

std::string GetStringArg(const EncodableMap* args, const char* key) {
  const EncodableValue* v = FindArg(args, key);
  if (!v) return std::string();
  if (const auto* s = std::get_if<std::string>(v)) return *s;
  return std::string();
}

int Clamp(int value, int low, int high) {
  if (high < low) return low;  // Does not fit: prefer the low edge.
  if (value < low) return low;
  if (value > high) return high;
  return value;
}

RECT WorkAreaOf(HMONITOR monitor) {
  MONITORINFO info = {};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfo(monitor, &info)) {
    RECT fallback = {0, 0, 1920, 1080};
    return fallback;
  }
  return info.rcWork;
}

bool IsKeyDown(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }

bool IsBlank(const std::wstring& text) {
  for (wchar_t c : text) {
    if (c != L' ' && c != L'\t' && c != L'\r' && c != L'\n') return false;
  }
  return true;
}

// Polls until none of |keys| is held or |timeout_ms| real ms pass. Returns
// true when all are up.
bool WaitUntilKeysUp(const std::vector<int>& keys, int timeout_ms) {
  const ULONGLONG deadline =
      GetTickCount64() + static_cast<ULONGLONG>(timeout_ms);
  for (;;) {
    bool any_down = false;
    for (int vk : keys) {
      if (IsKeyDown(vk)) {
        any_down = true;
        break;
      }
    }
    if (!any_down) return true;
    if (GetTickCount64() >= deadline) return false;
    Sleep(10);
  }
}

// True when |value| is within +/- |limit| of |center|.
bool Within(LONG value, LONG center, int limit) {
  LONG delta = value - center;
  return delta >= -limit && delta <= limit;
}

// True when the window under |pt| belongs to this process (main window or
// popup). Clicks on other apps, the desktop or nothing at all return false.
bool IsOwnProcessAt(POINT pt) {
  HWND window = WindowFromPoint(pt);
  if (!window) return false;
  HWND root = GetAncestor(window, GA_ROOT);
  DWORD pid = 0;
  GetWindowThreadProcessId(root ? root : window, &pid);
  return pid == GetCurrentProcessId();
}

bool IsDoubleClickBlockedTarget(HWND root) {
  wchar_t name[256] = {};
  if (!GetClassNameW(root, name, 256)) return false;
  for (const wchar_t* blocked : kDoubleClickBlockedClasses) {
    if (wcscmp(name, blocked) == 0) return true;
  }
  return false;
}

INPUT KeyInput(WORD vk, bool up) {
  INPUT input = {};
  input.type = INPUT_KEYBOARD;
  input.ki.wVk = vk;
  input.ki.dwFlags = up ? KEYEVENTF_KEYUP : 0;
  return input;
}

void SendKeys(const std::vector<INPUT>& inputs) {
  if (inputs.empty()) return;
  SendInput(static_cast<UINT>(inputs.size()),
            const_cast<INPUT*>(inputs.data()), sizeof(INPUT));
}

bool OpenClipboardWithRetry(HWND owner) {
  for (int i = 0; i < 10; ++i) {
    if (OpenClipboard(owner)) return true;
    Sleep(10);
  }
  return false;
}

// Reads CF_UNICODETEXT. Returns false when the clipboard has no text (or
// cannot be opened).
bool ReadClipboardText(HWND owner, std::wstring* out) {
  if (!OpenClipboardWithRetry(owner)) return false;
  bool ok = false;
  HANDLE handle = IsClipboardFormatAvailable(CF_UNICODETEXT)
                      ? GetClipboardData(CF_UNICODETEXT)
                      : nullptr;
  if (handle) {
    const wchar_t* text = static_cast<const wchar_t*>(GlobalLock(handle));
    if (text) {
      size_t max_chars = GlobalSize(handle) / sizeof(wchar_t);
      size_t len = 0;
      while (len < max_chars && text[len] != L'\0') ++len;
      out->assign(text, len);
      GlobalUnlock(handle);
      ok = true;
    }
  }
  CloseClipboard();
  return ok;
}

bool WriteClipboardText(HWND owner, const std::wstring& text) {
  if (!OpenClipboardWithRetry(owner)) return false;
  EmptyClipboard();
  size_t bytes = (text.size() + 1) * sizeof(wchar_t);
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes);
  bool ok = false;
  if (memory) {
    void* dest = GlobalLock(memory);
    if (dest) {
      std::memcpy(dest, text.c_str(), bytes);
      GlobalUnlock(memory);
      // On success the system owns |memory|.
      ok = SetClipboardData(CF_UNICODETEXT, memory) != nullptr;
    }
    if (!ok) GlobalFree(memory);
  }
  CloseClipboard();
  return ok;
}

// Executable name of the window's process without ".exe" (for example
// "msedge" or "WeChat"); empty when it cannot be read.
std::string ProcessNameOfWindow(HWND hwnd) {
  if (!hwnd) return std::string();
  DWORD pid = 0;
  GetWindowThreadProcessId(hwnd, &pid);
  if (!pid) return std::string();
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return std::string();
  wchar_t path[32768];
  DWORD size = sizeof(path) / sizeof(path[0]);
  std::wstring name;
  if (QueryFullProcessImageNameW(process, 0, path, &size) && size > 0) {
    std::wstring full(path, size);
    size_t slash = full.find_last_of(L"\\/");
    name = slash == std::wstring::npos ? full : full.substr(slash + 1);
    if (name.size() > 4 &&
        _wcsicmp(name.c_str() + name.size() - 4, L".exe") == 0) {
      name.resize(name.size() - 4);
    }
  }
  CloseHandle(process);
  return Utf8FromUtf16(name.c_str());
}

// Title of the window (for a browser, the page title); empty when none.
std::string WindowTitleUtf8(HWND hwnd) {
  if (!hwnd) return std::string();
  int len = GetWindowTextLengthW(hwnd);
  if (len <= 0) return std::string();
  std::wstring title(static_cast<size_t>(len) + 1, L'\0');
  int got = GetWindowTextW(hwnd, &title[0], len + 1);
  title.resize(got > 0 ? static_cast<size_t>(got) : 0);
  return Utf8FromUtf16(title.c_str());
}

// The captureAtCursor reply map ({text, context, x, y, method, error, app,
// title}); |x|/|y| are physical screen px.
EncodableValue CursorReply(int x, int y, const std::string& app,
                           const std::string& title, const std::wstring& text,
                           const std::wstring& context, const char* method,
                           const std::string& error) {
  EncodableMap reply;
  reply[EncodableValue("text")] = EncodableValue(Utf8FromUtf16(text.c_str()));
  reply[EncodableValue("context")] =
      EncodableValue(Utf8FromUtf16(context.c_str()));
  reply[EncodableValue("x")] = EncodableValue(static_cast<int32_t>(x));
  reply[EncodableValue("y")] = EncodableValue(static_cast<int32_t>(y));
  reply[EncodableValue("method")] = EncodableValue(std::string(method));
  reply[EncodableValue("error")] = EncodableValue(error);
  reply[EncodableValue("app")] = EncodableValue(app);
  reply[EncodableValue("title")] = EncodableValue(title);
  return EncodableValue(reply);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow* FlutterWindow::hook_owner_ = nullptr;

FlutterWindow::~FlutterWindow() { RemoveMouseHook(); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  tts_channel_ = std::make_unique<TtsChannel>(
      flutter_controller_->engine()->messenger());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "lingox/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Error("NO_HWND", "Window handle unavailable");
          return;
        }
        const auto& method = call.method_name();
        if (method == "startDrag") {
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "setSize") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args) {
            auto w_it = args->find(flutter::EncodableValue("width"));
            auto h_it = args->find(flutter::EncodableValue("height"));
            if (w_it != args->end() && h_it != args->end() &&
                std::holds_alternative<int>(w_it->second) &&
                std::holds_alternative<int>(h_it->second)) {
              if (IsZoomed(hwnd)) {
                ShowWindow(hwnd, SW_RESTORE);
              }
              int w = std::get<int>(w_it->second);
              int h = std::get<int>(h_it->second);
              HMONITOR monitor =
                  MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
              UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
              double scale = dpi / 96.0;
              SetWindowPos(hwnd, nullptr, 0, 0,
                           static_cast<int>(w * scale),
                           static_cast<int>(h * scale),
                           SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
            }
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  splash_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "lingox/splash",
          &flutter::StandardMethodCodec::GetInstance());
  splash_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "ready") {
          lingox_splash::Dismiss();
        }
        result->Success();
      });

  capture_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "lingox/capture",
          &flutter::StandardMethodCodec::GetInstance());
  capture_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HWND hwnd = GetHandle();
        if (!hwnd) {
          result->Error("NO_HWND", "Window handle unavailable");
          return;
        }
        const auto& method = call.method_name();
        const auto* args = std::get_if<EncodableMap>(call.arguments());
        if (method == "registerHotkeys") {
          result->Success(RegisterHotkeys(
              std::get_if<flutter::EncodableList>(call.arguments())));
        } else if (method == "captureSelection") {
          bool restore = true;
          GetBoolArg(args, "restoreClipboard", &restore);
          bool from_double_click =
              GetStringArg(args, "source") == "doubleClick";
          result->Success(CaptureSelection(restore, from_double_click));
        } else if (method == "captureAtCursor") {
          CaptureAtCursor(std::move(result));
        } else if (method == "ocrStatus") {
          const OcrStatusInfo status = GetOcrStatus();
          EncodableMap reply;
          reply[EncodableValue("available")] =
              EncodableValue(status.available);
          reply[EncodableValue("english")] = EncodableValue(status.english);
          reply[EncodableValue("language")] =
              EncodableValue(status.language);
          result->Success(EncodableValue(reply));
        } else if (method == "setDoubleClick") {
          bool enabled = false;
          GetBoolArg(args, "enabled", &enabled);
          SetDoubleClick(enabled, GetStringArg(args, "modifier"));
          result->Success();
        } else if (method == "showPopup") {
          if (!popup_) {
            result->Error("NO_POPUP", "Popup window unavailable");
            return;
          }
          bool close_on_blur = true;
          GetBoolArg(args, "closeOnBlur", &close_on_blur);
          std::string mode = GetStringArg(args, "mode");
          if (mode.empty()) mode = "translate";
          int width = kCapturePopupWidth;
          int height = kCapturePopupHeight;
          GetIntArg(args, "width", &width);
          GetIntArg(args, "height", &height);
          width = Clamp(width, kPopupMinWidth, kPopupMaxWidth);
          height = Clamp(height, kPopupMinHeight, kPopupMaxHeight);
          ShowPopup(GetStringArg(args, "text"), GetStringArg(args, "context"),
                    GetStringArg(args, "settings"),
                    GetStringArg(args, "position"), mode, width, height,
                    close_on_blur);
          result->Success();
        } else if (method == "hidePopup") {
          bool restore = true;
          GetBoolArg(args, "restoreFocus", &restore);
          HidePopup(restore);
          result->Success();
        } else if (method == "isPopupVisible") {
          result->Success(flutter::EncodableValue(
              popup_ != nullptr && popup_->IsVisible()));
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  // Warm popup: created hidden, with its own engine, once the main engine is up.
  CapturePopupWindow::Handlers handlers;
  handlers.on_close = [this]() { HidePopup(true); };
  handlers.on_click_away = [this]() { HidePopup(false); };
  // Calls |method| on the main engine with |arg| and completes |result| with
  // the main engine's reply.
  auto invoke_main = [this](const char* method, const EncodableValue& arg,
                            std::unique_ptr<CapturePopupWindow::Result> result) {
    if (!capture_channel_) {
      result->Error("NO_CHANNEL", "Main engine unavailable");
      return;
    }
    // Shared so the reply handler can be copied into the channel.
    std::shared_ptr<CapturePopupWindow::Result> shared(std::move(result));
    capture_channel_->InvokeMethod(
        method, std::make_unique<EncodableValue>(arg),
        std::make_unique<flutter::MethodResultFunctions<EncodableValue>>(
            [shared](const EncodableValue* value) {
              if (value) {
                shared->Success(*value);
              } else {
                shared->Success();
              }
            },
            [shared](const std::string& code, const std::string& message,
                     const EncodableValue* details) {
              if (details) {
                shared->Error(code, message, *details);
              } else {
                shared->Error(code, message);
              }
            },
            [shared]() { shared->NotImplemented(); }));
  };
  handlers.on_save_card =
      [invoke_main](const std::string& draft,
                    std::unique_ptr<CapturePopupWindow::Result> result) {
        invoke_main("onPopupSaveCard", EncodableValue(draft),
                    std::move(result));
      };
  handlers.on_save_query =
      [invoke_main](const std::string& record,
                    std::unique_ptr<CapturePopupWindow::Result> result) {
        invoke_main("onPopupSaveQuery", EncodableValue(record),
                    std::move(result));
      };
  handlers.on_find_card =
      [invoke_main](const std::string& front,
                    std::unique_ptr<CapturePopupWindow::Result> result) {
        invoke_main("onPopupFindCard", EncodableValue(front),
                    std::move(result));
      };
  handlers.on_load_ai_info =
      [invoke_main](const std::string& word,
                    std::unique_ptr<CapturePopupWindow::Result> result) {
        invoke_main("onPopupLoadAiInfo", EncodableValue(word),
                    std::move(result));
      };
  handlers.on_save_ai_info =
      [invoke_main](const std::string& info,
                    std::unique_ptr<CapturePopupWindow::Result> result) {
        invoke_main("onPopupSaveAiInfo", EncodableValue(info),
                    std::move(result));
      };
  handlers.on_open_in_query = [this](const std::string& text,
                                     std::optional<int64_t> record_id) {
    OpenInQuery(text, record_id);
  };
  popup_ = std::make_unique<CapturePopupWindow>(std::move(handlers));
  if (!popup_->Create()) {
    popup_.reset();
  }

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveMouseHook();
  UnregisterAllHotkeys();
  // An OCR capture may still be running on its worker thread; complete its
  // reply now, before the channel (and engine) go away. The worker's late
  // PostMessage then fails harmlessly and it deletes its own result.
  if (pending_cursor_result_) {
    TakePendingCursorResult()
        ->Success(CursorReply(pending_cursor_x_, pending_cursor_y_,
                              pending_cursor_app_, pending_cursor_title_,
                              std::wstring(), std::wstring(), "none", ""));
  }
  // Popup first: its engine must go before the main controller does.
  if (popup_) {
    popup_->Destroy();
    popup_.reset();
  }
  tts_channel_.reset();
  capture_channel_ = nullptr;
  window_channel_ = nullptr;
  splash_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::UnregisterAllHotkeys() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    for (const auto& entry : hotkey_ids_) {
      UnregisterHotKey(hwnd, entry.first);
    }
  }
  hotkey_ids_.clear();
}

EncodableValue FlutterWindow::RegisterHotkeys(
    const flutter::EncodableList* list) {
  UnregisterAllHotkeys();
  HWND hwnd = GetHandle();
  EncodableMap registered;
  if (list) {
    for (const auto& item : *list) {
      const auto* map = std::get_if<EncodableMap>(&item);
      if (!map) continue;
      std::string id = GetStringArg(map, "id");
      int modifiers = 0;
      int vk = 0;
      bool ok = !id.empty() && GetIntArg(map, "modifiers", &modifiers) &&
                GetIntArg(map, "vk", &vk);
      if (ok) {
        int native_id = next_hotkey_id_++;
        ok = RegisterHotKey(hwnd, native_id,
                            static_cast<UINT>(modifiers) | kHotkeyNoRepeat,
                            static_cast<UINT>(vk)) != FALSE;
        if (ok) hotkey_ids_[native_id] = id;
      }
      if (!id.empty()) {
        registered[EncodableValue(id)] = EncodableValue(ok);
      }
    }
  }
  return EncodableValue(registered);
}

EncodableValue FlutterWindow::CaptureSelection(bool restore_clipboard,
                                               bool from_double_click) {
  HWND hwnd = GetHandle();
  HWND popup_hwnd = popup_ ? popup_->GetHandle() : nullptr;

  // (a) A visible popup is closed first; focus goes back to the previous app.
  if (popup_ && popup_->IsVisible()) {
    HidePopup(true);
    Sleep(60);
  }

  // (b) The target is the foreground window. LingoX's own windows are handled
  // in Dart.
  HWND target = GetForegroundWindow();
  HWND target_root = target ? GetAncestor(target, GA_ROOT) : nullptr;
  bool target_is_ours = !target_root || target_root == hwnd ||
                        (popup_hwnd && target_root == popup_hwnd);

  POINT cursor = {0, 0};
  GetCursorPos(&cursor);
  // Where the text came from (card origin): app name and window title only.
  // LingoX's own windows report "LingoX"; Dart adds the page name.
  const std::string origin_app =
      target_is_ours ? std::string("LingoX") : ProcessNameOfWindow(target_root);
  const std::string origin_title = WindowTitleUtf8(
      target_is_ours ? (target_root ? target_root : hwnd) : target_root);
  auto reply = [&cursor, &origin_app, &origin_title](
                   const std::wstring& text, const char* method,
                   const std::wstring& context = std::wstring()) {
    EncodableMap reply_map;
    reply_map[EncodableValue("text")] =
        EncodableValue(Utf8FromUtf16(text.c_str()));
    reply_map[EncodableValue("context")] =
        EncodableValue(Utf8FromUtf16(context.c_str()));
    reply_map[EncodableValue("x")] =
        EncodableValue(static_cast<int32_t>(cursor.x));
    reply_map[EncodableValue("y")] =
        EncodableValue(static_cast<int32_t>(cursor.y));
    reply_map[EncodableValue("method")] = EncodableValue(std::string(method));
    reply_map[EncodableValue("app")] = EncodableValue(origin_app);
    reply_map[EncodableValue("title")] = EncodableValue(origin_title);
    return EncodableValue(reply_map);
  };
  if (target_is_ours) {
    // LingoX's own main window: Dart reads its selection itself. A synthesized
    // Ctrl+C cannot work here, because this call blocks the thread Flutter
    // would handle the key on.
    if (target_root == hwnd) {
      previous_app_ = hwnd;
      return reply(std::wstring(), "own");
    }
    return reply(std::wstring(), "none");
  }
  previous_app_ = target_root;

  // (c) Ctrl+C fallback. Terminals and the shell are skipped for double-click.
  if (from_double_click && IsDoubleClickBlockedTarget(target_root)) {
    return reply(std::wstring(), "none");
  }
  const std::vector<int> kModifiers = {VK_CONTROL, VK_MENU, VK_SHIFT,
                                       VK_LWIN, VK_RWIN};
  if (from_double_click) {
    // No hotkey involved. Wait for the user's modifiers and mouse button to be
    // released so the target sees a plain Ctrl+C; skip if still held.
    std::vector<int> held = kModifiers;
    held.push_back(VK_LBUTTON);
    if (!WaitUntilKeysUp(held, kDoubleClickKeyWaitMs)) {
      return reply(std::wstring(), "none");
    }
  } else {
    // Give a brief grace window for the hotkey's modifiers and letter to be
    // released; if still held, synthesize key-ups so the target sees Ctrl+C.
    auto anyHeld = [&kModifiers, this]() {
      if (last_hotkey_vk_ != 0 && IsKeyDown(static_cast<int>(last_hotkey_vk_))) {
        return true;
      }
      for (int vk : kModifiers) {
        if (IsKeyDown(vk)) return true;
      }
      return false;
    };
    const ULONGLONG key_deadline =
        GetTickCount64() + static_cast<ULONGLONG>(kKeyReleaseWaitMs);
    while (anyHeld() && GetTickCount64() < key_deadline) {
      Sleep(10);
    }
    if (anyHeld()) {
      // Still held: synthesize key-ups so Ctrl+C is not seen as Ctrl+Alt+C etc.
      std::vector<INPUT> releases;
      if (IsKeyDown(VK_MENU)) {
        // Harmless keystroke so the target app does not activate its menu bar.
        releases.push_back(KeyInput(kDummyVk, false));
        releases.push_back(KeyInput(kDummyVk, true));
      }
      if (last_hotkey_vk_ != 0 &&
          IsKeyDown(static_cast<int>(last_hotkey_vk_))) {
        releases.push_back(
            KeyInput(static_cast<WORD>(last_hotkey_vk_), true));
      }
      for (int vk : kModifiers) {
        if (IsKeyDown(vk)) {
          releases.push_back(KeyInput(static_cast<WORD>(vk), true));
        }
      }
      SendKeys(releases);
    }
  }

  // Save the current text clipboard so it can be restored afterwards.
  std::wstring saved_text;
  bool had_saved_text = ReadClipboardText(hwnd, &saved_text);

  DWORD sequence_before = GetClipboardSequenceNumber();
  SendKeys({KeyInput(VK_CONTROL, false), KeyInput('C', false),
            KeyInput('C', true), KeyInput(VK_CONTROL, true)});

  auto clipboardChanged = [sequence_before](int wait_ms) {
    const ULONGLONG deadline =
        GetTickCount64() + static_cast<ULONGLONG>(wait_ms);
    for (;;) {
      Sleep(5);
      if (GetClipboardSequenceNumber() != sequence_before) return true;
      if (GetTickCount64() >= deadline) return false;
    }
  };
  bool changed = clipboardChanged(kClipboardWaitMs);

  // Ctrl+C did nothing (some apps ignore synthesized keys): ask the focused
  // control of the target directly.
  if (!changed) {
    HWND focus = target_root;
    DWORD target_thread = GetWindowThreadProcessId(target_root, nullptr);
    GUITHREADINFO gui = {};
    gui.cbSize = sizeof(gui);
    if (target_thread && GetGUIThreadInfo(target_thread, &gui) &&
        gui.hwndFocus) {
      focus = gui.hwndFocus;
    }
    DWORD_PTR ignored = 0;
    SendMessageTimeout(focus, WM_COPY, 0, 0, SMTO_ABORTIFHUNG, kWmCopyWaitMs,
                       &ignored);
    changed = clipboardChanged(kWmCopyWaitMs);
  }

  std::wstring text;
  if (changed) {
    ReadClipboardText(hwnd, &text);
    if (restore_clipboard && had_saved_text) {
      WriteClipboardText(hwnd, saved_text);
    }
  }
  // Paragraph around the copied selection, for the card's origin context.
  // Only reached on the non-own path, with text copied from another app.
  std::wstring context;
  if (!text.empty()) {
    context = uia_.ReadSelectionContext();
  }
  return reply(text, IsBlank(text) ? "none" : "clipboard", context);
}

void FlutterWindow::CaptureAtCursor(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  HWND hwnd = GetHandle();

  // (1) One OCR capture at a time; a second call is told off immediately.
  // (The cursor position is still reported so Dart logs where it fired.)
  if (pending_cursor_result_) {
    POINT busy_pt = {0, 0};
    GetCursorPos(&busy_pt);
    result->Success(CursorReply(busy_pt.x, busy_pt.y, std::string(),
                                std::string(), std::wstring(), std::wstring(),
                                "none", "busy"));
    return;
  }

  // (2) A visible popup would cover the text (and the screenshot); hide it
  // and give it a moment to repaint away, as in CaptureSelection.
  if (popup_ && popup_->IsVisible()) {
    HidePopup(true);
    Sleep(60);
  }

  // (3) The window under the pointer and where it came from.
  POINT pt = {0, 0};
  GetCursorPos(&pt);
  HWND target = WindowFromPoint(pt);
  HWND root = target ? GetAncestor(target, GA_ROOT) : nullptr;
  const bool ours = root && (root == hwnd ||
                             (popup_ && root == popup_->GetHandle()));
  const std::string app =
      ours ? std::string("LingoX") : ProcessNameOfWindow(root);
  const std::string title = WindowTitleUtf8(root);
  if (!ours && root) {
    previous_app_ = root;
  }

  // (4) UIA first -- skipped for our own windows: a UIA client call into
  // this same thread can deadlock.
  if (!ours) {
    std::wstring word;
    std::wstring context;
    if (uia_.ReadWordAtPoint(pt, &word, &context) && !IsBlank(word)) {
      result->Success(
          CursorReply(pt.x, pt.y, app, title, word, context, "uia", ""));
      return;
    }
  }

  // (5) OCR fallback: screenshot here (fast GDI), recognition on a worker
  // thread, reply posted back to MessageHandler.
  HMONITOR monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  ScreenShot shot;
  if (!CaptureScreenStrip(pt, dpi, &shot)) {
    result->Success(CursorReply(pt.x, pt.y, app, title, std::wstring(),
                                std::wstring(), "none", "ocr-failed"));
    return;
  }

  pending_cursor_result_ = std::move(result);
  pending_cursor_x_ = pt.x;
  pending_cursor_y_ = pt.y;
  pending_cursor_app_ = app;
  pending_cursor_title_ = title;
  try {
    std::thread([hwnd, shot = std::move(shot)]() {
      auto* payload = new CursorOcrResult(RecognizeWordAt(shot));
      if (!PostMessageW(hwnd, kMsgCursorCaptureDone, 0,
                        reinterpret_cast<LPARAM>(payload))) {
        delete payload;
      }
    }).detach();
  } catch (...) {
    TakePendingCursorResult()
        ->Success(CursorReply(pending_cursor_x_, pending_cursor_y_,
                              pending_cursor_app_, pending_cursor_title_,
                              std::wstring(), std::wstring(), "none",
                              "ocr-failed"));
  }
}

void FlutterWindow::SetDoubleClick(bool enabled, const std::string& modifier) {
  double_click_modifier_ = (modifier == "ctrl" || modifier == "alt" ||
                            modifier == "shift")
                               ? modifier
                               : std::string("none");
  if (enabled) {
    InstallMouseHook();
  } else {
    RemoveMouseHook();
  }
}

void FlutterWindow::InstallMouseHook() {
  if (mouse_hook_) return;
  hook_owner_ = this;
  mouse_hook_ = SetWindowsHookEx(WH_MOUSE_LL, MouseHookProc,
                                 GetModuleHandle(nullptr), 0);
  if (!mouse_hook_) hook_owner_ = nullptr;
}

void FlutterWindow::RemoveMouseHook() {
  ResetClickTracking();
  if (mouse_hook_) {
    UnhookWindowsHookEx(mouse_hook_);
    mouse_hook_ = nullptr;
  }
  if (hook_owner_ == this) hook_owner_ = nullptr;
}

void FlutterWindow::ResetClickTracking() {
  if (click_phase_ == ClickPhase::kPending) {
    HWND hwnd = GetHandle();
    if (hwnd) KillTimer(hwnd, kDoubleClickTimerId);
  }
  click_phase_ = ClickPhase::kIdle;
}

bool FlutterWindow::ModifierSatisfied() const {
  if (double_click_modifier_ == "ctrl") return IsKeyDown(VK_CONTROL);
  if (double_click_modifier_ == "alt") return IsKeyDown(VK_MENU);
  if (double_click_modifier_ == "shift") return IsKeyDown(VK_SHIFT);
  return true;
}

LRESULT CALLBACK FlutterWindow::MouseHookProc(int code, WPARAM wparam,
                                              LPARAM lparam) {
  // Runs for every mouse event: keep it short and always pass it on.
  if (code == HC_ACTION && hook_owner_ && lparam) {
    const auto* info = reinterpret_cast<const MSLLHOOKSTRUCT*>(lparam);
    if (!(info->flags & LLMHF_INJECTED)) {
      hook_owner_->HandleMouseEvent(wparam, *info);
    }
  }
  return CallNextHookEx(nullptr, code, wparam, lparam);
}

void FlutterWindow::HandleMouseEvent(WPARAM message,
                                     const MSLLHOOKSTRUCT& info) {
  POINT pt = info.pt;

  if (message == WM_LBUTTONUP) {
    if (click_phase_ != ClickPhase::kSecondDown) return;
    // A drag selection (moved beyond the drag threshold) is not a word pick.
    if (!Within(pt.x, second_click_pt_.x, GetSystemMetrics(SM_CXDRAG)) ||
        !Within(pt.y, second_click_pt_.y, GetSystemMetrics(SM_CYDRAG))) {
      click_phase_ = ClickPhase::kIdle;
      return;
    }
    HWND hwnd = GetHandle();
    if (!hwnd || !SetTimer(hwnd, kDoubleClickTimerId, kDoubleClickDelayMs,
                           nullptr)) {
      click_phase_ = ClickPhase::kIdle;
      return;
    }
    click_phase_ = ClickPhase::kPending;
    return;
  }

  if (message != WM_LBUTTONDOWN) return;

  // A click while a double-click is pending is a triple-click: cancel.
  if (click_phase_ == ClickPhase::kPending) {
    ResetClickTracking();
    return;
  }

  // Clicks inside our own windows never start a capture.
  if (IsOwnProcessAt(pt)) {
    click_phase_ = ClickPhase::kIdle;
    return;
  }

  bool is_second_click =
      click_phase_ == ClickPhase::kFirstDown &&
      info.time - first_click_time_ <= GetDoubleClickTime() &&
      Within(pt.x, first_click_pt_.x, GetSystemMetrics(SM_CXDOUBLECLK) / 2) &&
      Within(pt.y, first_click_pt_.y, GetSystemMetrics(SM_CYDOUBLECLK) / 2);
  if (is_second_click && ModifierSatisfied()) {
    click_phase_ = ClickPhase::kSecondDown;
    second_click_pt_ = pt;
    return;
  }

  // First click (or a double-click without the required modifier): start over.
  click_phase_ = ClickPhase::kFirstDown;
  first_click_time_ = info.time;
  first_click_pt_ = pt;
}

void FlutterWindow::OnDoubleClickTimer() {
  HWND hwnd = GetHandle();
  if (hwnd) KillTimer(hwnd, kDoubleClickTimerId);
  if (click_phase_ != ClickPhase::kPending) return;
  click_phase_ = ClickPhase::kIdle;
  if (!capture_channel_) return;
  EncodableMap args;
  args[EncodableValue("x")] =
      EncodableValue(static_cast<int32_t>(second_click_pt_.x));
  args[EncodableValue("y")] =
      EncodableValue(static_cast<int32_t>(second_click_pt_.y));
  capture_channel_->InvokeMethod("onDoubleClick",
                                 std::make_unique<EncodableValue>(args));
}

void FlutterWindow::ShowPopup(const std::string& text,
                              const std::string& context,
                              const std::string& settings,
                              const std::string& position,
                              const std::string& mode, int width, int height,
                              bool close_on_blur) {
  if (popup_->IsVisible()) {
    // Same mode: new content, the window keeps its position (resized if the
    // size changed). A new mode is placed like a fresh show.
    popup_->UpdateContent(PopupTargetRect(position, width, height), text,
                          context, settings, mode, close_on_blur);
    return;
  }
  HWND fg = GetForegroundWindow();
  HWND root = fg ? GetAncestor(fg, GA_ROOT) : nullptr;
  if (root && root != GetHandle() && root != popup_->GetHandle()) {
    previous_app_ = root;
  }
  popup_->ShowAt(PopupTargetRect(position, width, height), text, context,
                 settings, mode, close_on_blur);
}

RECT FlutterWindow::PopupTargetRect(const std::string& position, int width,
                                    int height) const {
  POINT cursor = {0, 0};
  GetCursorPos(&cursor);
  HMONITOR monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
  RECT work = WorkAreaOf(monitor);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  int w = CapturePopupPixels(width, dpi);
  int h = CapturePopupPixels(height, dpi);

  int x = 0;
  int y = 0;
  if (position == "center") {
    x = work.left + (work.right - work.left - w) / 2;
    y = work.top + (work.bottom - work.top - h) / 2;
  } else {
    x = cursor.x + kPopupOffsetX;
    y = cursor.y + kPopupOffsetY;
    if (x + w > work.right) x = cursor.x - kPopupOffsetX - w;
    if (y + h > work.bottom) y = cursor.y - kPopupOffsetY - h;
  }
  x = Clamp(x, work.left, work.right - w);
  y = Clamp(y, work.top, work.bottom - h);

  RECT target = {x, y, x + w, y + h};
  return target;
}

void FlutterWindow::HidePopup(bool restore_focus) {
  if (!popup_ || !popup_->IsVisible()) return;
  popup_->Hide();
  if (capture_channel_) {
    capture_channel_->InvokeMethod("onPopupClosed", nullptr);
  }
  if (restore_focus && previous_app_ && IsWindow(previous_app_)) {
    ForceForeground(previous_app_);
  }
  previous_app_ = nullptr;
}

void FlutterWindow::OpenInQuery(const std::string& text,
                                std::optional<int64_t> record_id) {
  HidePopup(false);
  HWND hwnd = GetHandle();
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, SW_SHOW);
  ForceForeground(hwnd);
  if (capture_channel_) {
    if (record_id) {
      EncodableMap args;
      args[EncodableValue("text")] = EncodableValue(text);
      args[EncodableValue("recordId")] = EncodableValue(*record_id);
      capture_channel_->InvokeMethod(
          "onPopupOpenInQuery", std::make_unique<EncodableValue>(args));
    } else {
      capture_channel_->InvokeMethod(
          "onPopupOpenInQuery", std::make_unique<EncodableValue>(text));
    }
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_ACTIVATE:
      if (flutter_controller_) {
        flutter_controller_->ForceRedraw();
      }
      break;
    case WM_TIMER:
      if (wparam == kDoubleClickTimerId) {
        OnDoubleClickTimer();
        return 0;
      }
      break;
    case kMsgCursorCaptureDone: {
      std::unique_ptr<CursorOcrResult> ocr_result(
          reinterpret_cast<CursorOcrResult*>(lparam));
      if (pending_cursor_result_) {
        const std::wstring text = ocr_result ? ocr_result->word : std::wstring();
        const std::wstring context =
            ocr_result ? ocr_result->context : std::wstring();
        const std::string error =
            ocr_result ? ocr_result->error : std::string("ocr-failed");
        const char* method = text.empty() ? "none" : "ocr";
        TakePendingCursorResult()
            ->Success(CursorReply(pending_cursor_x_, pending_cursor_y_,
                                  pending_cursor_app_, pending_cursor_title_,
                                  text, context, method, error));
      }
      return 0;
    }
    case WM_HOTKEY: {
      auto it = hotkey_ids_.find(static_cast<int>(wparam));
      if (it != hotkey_ids_.end()) {
        // For WM_HOTKEY the high word of lParam is the virtual key.
        last_hotkey_vk_ = static_cast<UINT>(HIWORD(lparam));
        if (capture_channel_) {
          capture_channel_->InvokeMethod(
              "onHotkey",
              std::make_unique<flutter::EncodableValue>(it->second));
        }
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
