#include "capture_popup_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "tts_windows.h"
#include "win_focus.h"

namespace {

constexpr wchar_t kPopupClassName[] = L"LINGOX_CAPTURE_POPUP";
constexpr UINT_PTR kReadyTimerId = 1;
// Fallback: move the popup into place even if the engine never reports ready.
constexpr UINT kReadyTimeoutMs = 400;
// Off-screen position used while the popup renders its new content.
constexpr int kOffscreen = -32000;

// DWM window attributes (Windows 11). Older systems ignore them.
constexpr DWORD kDwmwaWindowCornerPreference = 33;
constexpr DWORD kDwmwcpRound = 2;

using EncodableMap = flutter::EncodableMap;
using EncodableValue = flutter::EncodableValue;

bool g_popup_class_registered = false;

// Integer argument of either width (Dart ints arrive as int32 or int64).
std::optional<int64_t> OptionalIntArg(const EncodableMap* args,
                                      const char* key) {
  if (!args) return std::nullopt;
  auto it = args->find(EncodableValue(key));
  if (it == args->end()) return std::nullopt;
  if (const auto* i = std::get_if<int32_t>(&it->second)) return *i;
  if (const auto* l = std::get_if<int64_t>(&it->second)) return *l;
  return std::nullopt;
}

}  // namespace

int CapturePopupPixels(int logical, UINT dpi) {
  double scale = dpi / 96.0;
  return static_cast<int>(logical * scale + 0.5);
}

CapturePopupWindow::CapturePopupWindow(Handlers handlers)
    : handlers_(std::move(handlers)) {}

CapturePopupWindow::~CapturePopupWindow() { Destroy(); }

bool CapturePopupWindow::Create() {
  if (hwnd_) return true;
  HINSTANCE instance = GetModuleHandle(nullptr);

  if (!g_popup_class_registered) {
    WNDCLASSEX window_class = {};
    window_class.cbSize = sizeof(window_class);
    window_class.style = CS_DROPSHADOW;
    window_class.lpfnWndProc = WndProc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kPopupClassName;
    if (!RegisterClassEx(&window_class)) return false;
    g_popup_class_registered = true;
  }

  POINT origin = {0, 0};
  HMONITOR primary = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
  UINT dpi = FlutterDesktopGetDpiForMonitor(primary);
  int width = CapturePopupPixels(kCapturePopupWidth, dpi);
  int height = CapturePopupPixels(kCapturePopupHeight, dpi);

  // Created without WS_VISIBLE: the window stays hidden until ShowAt.
  HWND hwnd = CreateWindowEx(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, kPopupClassName,
                             L"LingoX capture", WS_POPUP | WS_CLIPCHILDREN, 0,
                             0, width, height, nullptr, nullptr, instance,
                             this);
  if (!hwnd) return false;

  // Rounded corners on Windows 11; the call fails harmlessly on older builds.
  DWORD corner = kDwmwcpRound;
  DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner,
                        sizeof(corner));

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint("captureWindowMain");

  controller_ = std::make_unique<flutter::FlutterViewController>(
      width, height, project);
  if (!controller_->engine() || !controller_->view()) {
    Destroy();
    return false;
  }
  RegisterPlugins(controller_->engine());
  tts_channel_ = std::make_unique<TtsChannel>(controller_->engine()->messenger());

  child_view_ = controller_->view()->GetNativeWindow();
  SetParent(child_view_, hwnd_);
  MoveWindow(child_view_, 0, 0, width, height, TRUE);

  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      controller_->engine()->messenger(), "lingox/capture_popup",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<Result> result) {
        HandleCall(call, std::move(result));
      });
  return true;
}

void CapturePopupWindow::Destroy() {
  visible_ = false;
  awaiting_ready_ = false;
  attached_ = false;
  pending_show_.reset();
  // Release the channel and engine first so nothing calls back into a
  // half-destroyed window.
  channel_ = nullptr;
  tts_channel_ = nullptr;
  controller_ = nullptr;
  child_view_ = nullptr;
  if (hwnd_) {
    SetWindowLongPtr(hwnd_, GWLP_USERDATA, 0);
    KillTimer(hwnd_, kReadyTimerId);
    DestroyWindow(hwnd_);
    hwnd_ = nullptr;
  }
  if (g_popup_class_registered) {
    UnregisterClass(kPopupClassName, GetModuleHandle(nullptr));
    g_popup_class_registered = false;
  }
}

void CapturePopupWindow::Reposition(const RECT& target) {
  if (!hwnd_) return;
  target_ = target;
  pinned_ = false;
  visible_ = true;
  awaiting_ready_ = true;

  int width = target.right - target.left;
  int height = target.bottom - target.top;
  SetWindowPos(hwnd_, HWND_TOPMOST, kOffscreen, kOffscreen, width, height,
               SWP_SHOWWINDOW | SWP_NOACTIVATE);
  SetTimer(hwnd_, kReadyTimerId, kReadyTimeoutMs, nullptr);
}

void CapturePopupWindow::ShowAt(const RECT& target, const std::string& text,
                                const std::string& context,
                                const std::string& settings,
                                const std::string& mode, bool close_on_blur) {
  if (!hwnd_) return;
  close_on_blur_ = close_on_blur;
  mode_ = mode;
  Reposition(target);
  DeliverShow(PopupShow{text, context, settings, mode});
}

void CapturePopupWindow::UpdateContent(const RECT& target,
                                       const std::string& text,
                                       const std::string& context,
                                       const std::string& settings,
                                       const std::string& mode,
                                       bool close_on_blur) {
  if (!hwnd_) return;
  close_on_blur_ = close_on_blur;
  if (mode != mode_) {
    mode_ = mode;
    Reposition(target);
  } else {
    int width = target.right - target.left;
    int height = target.bottom - target.top;
    // While waiting for ready the window is still off-screen: keep the
    // destination position and only record the new size.
    RECT current = target_;
    if (!awaiting_ready_) GetWindowRect(hwnd_, &current);
    target_ = {current.left, current.top, current.left + width,
               current.top + height};
    if (!awaiting_ready_) {
      SetWindowPos(hwnd_, nullptr, target_.left, target_.top, width, height,
                   SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }
  DeliverShow(PopupShow{text, context, settings, mode});
}

void CapturePopupWindow::Hide() {
  if (!visible_) return;
  // Clear state before hiding: deactivation caused by the hide must not be
  // seen as a click-away.
  visible_ = false;
  awaiting_ready_ = false;
  pinned_ = false;
  if (hwnd_) {
    KillTimer(hwnd_, kReadyTimerId);
    ShowWindow(hwnd_, SW_HIDE);
  }
  if (attached_ && channel_) {
    channel_->InvokeMethod("hidden", nullptr);
  }
}

void CapturePopupWindow::DeliverShow(const PopupShow& show) {
  if (!attached_) {
    pending_show_ = show;
    return;
  }
  SendShowNow(show);
}

void CapturePopupWindow::SendShowNow(const PopupShow& show) {
  if (!channel_) return;
  EncodableMap args;
  args[EncodableValue("text")] = EncodableValue(show.text);
  args[EncodableValue("context")] = EncodableValue(show.context);
  args[EncodableValue("settings")] = EncodableValue(show.settings);
  args[EncodableValue("mode")] = EncodableValue(show.mode);
  channel_->InvokeMethod("show",
                         std::make_unique<EncodableValue>(std::move(args)));
}

void CapturePopupWindow::MoveIntoPlace() {
  if (!awaiting_ready_ || !hwnd_) return;
  awaiting_ready_ = false;
  KillTimer(hwnd_, kReadyTimerId);
  int width = target_.right - target_.left;
  int height = target_.bottom - target_.top;
  SetWindowPos(hwnd_, HWND_TOPMOST, target_.left, target_.top, width, height,
               SWP_SHOWWINDOW);
  ForceForeground(hwnd_);
}

void CapturePopupWindow::HandleCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  const auto* args = std::get_if<EncodableMap>(call.arguments());

  auto string_arg = [args](const char* key) {
    if (args) {
      auto it = args->find(EncodableValue(key));
      if (it != args->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
      }
    }
    return std::string();
  };

  if (method == "attach") {
    attached_ = true;
    if (pending_show_) {
      SendShowNow(*pending_show_);
      pending_show_.reset();
    }
    result->Success();
  } else if (method == "ready") {
    MoveIntoPlace();
    result->Success();
  } else if (method == "close") {
    if (handlers_.on_close) handlers_.on_close();
    result->Success();
  } else if (method == "saveCard") {
    if (handlers_.on_save_card) {
      handlers_.on_save_card(string_arg("draft"), std::move(result));
    } else {
      result->Error("UNAVAILABLE", "saveCard is not handled");
    }
  } else if (method == "saveQuery") {
    if (handlers_.on_save_query) {
      handlers_.on_save_query(string_arg("record"), std::move(result));
    } else {
      result->Error("UNAVAILABLE", "saveQuery is not handled");
    }
  } else if (method == "findCard") {
    if (handlers_.on_find_card) {
      handlers_.on_find_card(string_arg("front"), std::move(result));
    } else {
      result->Error("UNAVAILABLE", "findCard is not handled");
    }
  } else if (method == "loadAiInfo") {
    if (handlers_.on_load_ai_info) {
      handlers_.on_load_ai_info(string_arg("word"), std::move(result));
    } else {
      result->Error("UNAVAILABLE", "loadAiInfo is not handled");
    }
  } else if (method == "saveAiInfo") {
    if (handlers_.on_save_ai_info) {
      handlers_.on_save_ai_info(string_arg("info"), std::move(result));
    } else {
      result->Error("UNAVAILABLE", "saveAiInfo is not handled");
    }
  } else if (method == "openInQuery") {
    if (handlers_.on_open_in_query) {
      handlers_.on_open_in_query(string_arg("text"),
                                 OptionalIntArg(args, "recordId"));
    }
    result->Success();
  } else if (method == "setPinned") {
    bool pinned = false;
    if (args) {
      auto it = args->find(EncodableValue("pinned"));
      if (it != args->end()) {
        if (const auto* b = std::get_if<bool>(&it->second)) pinned = *b;
      }
    }
    pinned_ = pinned;
    result->Success();
  } else if (method == "startDrag") {
    ReleaseCapture();
    SendMessage(hwnd_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
    result->Success();
  } else {
    result->NotImplemented();
  }
}

// static
LRESULT CALLBACK CapturePopupWindow::WndProc(HWND hwnd, UINT message,
                                             WPARAM wparam,
                                             LPARAM lparam) noexcept {
  CapturePopupWindow* self = nullptr;
  if (message == WM_NCCREATE) {
    auto* create = reinterpret_cast<CREATESTRUCT*>(lparam);
    self = static_cast<CapturePopupWindow*>(create->lpCreateParams);
    SetWindowLongPtr(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->hwnd_ = hwnd;
  } else {
    self = reinterpret_cast<CapturePopupWindow*>(
        GetWindowLongPtr(hwnd, GWLP_USERDATA));
  }
  if (self) return self->HandleMessage(hwnd, message, wparam, lparam);
  return DefWindowProc(hwnd, message, wparam, lparam);
}

LRESULT CapturePopupWindow::HandleMessage(HWND hwnd, UINT message,
                                          WPARAM wparam, LPARAM lparam) {
  // Let Flutter (and its plugins) see the message first.
  if (controller_) {
    std::optional<LRESULT> handled =
        controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (handled) return *handled;
  }

  switch (message) {
    case WM_SIZE: {
      if (child_view_) {
        RECT rect = {};
        GetClientRect(hwnd, &rect);
        MoveWindow(child_view_, 0, 0, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }
    case WM_DPICHANGED: {
      const RECT* suggested = reinterpret_cast<RECT*>(lparam);
      SetWindowPos(hwnd, nullptr, suggested->left, suggested->top,
                   suggested->right - suggested->left,
                   suggested->bottom - suggested->top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_ACTIVATE:
      if (LOWORD(wparam) == WA_INACTIVE && visible_ && close_on_blur_ &&
          !pinned_ && handlers_.on_click_away) {
        handlers_.on_click_away();
      }
      break;
    case WM_TIMER:
      if (wparam == kReadyTimerId) MoveIntoPlace();
      return 0;
    case WM_FONTCHANGE:
      if (controller_) controller_->engine()->ReloadSystemFonts();
      return 0;
    case WM_CLOSE:
      // Never destroy: the popup is warm for the next hotkey.
      if (handlers_.on_close) {
        handlers_.on_close();
      } else {
        Hide();
      }
      return 0;
  }
  return DefWindowProc(hwnd, message, wparam, lparam);
}
