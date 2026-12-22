#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <windows.h>

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <cstdint>
#include <map>
#include <memory>
#include <optional>
#include <string>

#include "capture_popup_window.h"
#include "tts_windows.h"
#include "uia_selection.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  using EncodableMap = flutter::EncodableMap;
  using EncodableValue = flutter::EncodableValue;

  // Capture (selection translate) native helpers. Each returns the reply value (null for
  // void methods).
  EncodableValue RegisterHotkeys(const flutter::EncodableList* list);
  void UnregisterAllHotkeys();
  // |from_double_click| selects the 'doubleClick' source (no clipboard fallback
  // in terminals or the shell).
  EncodableValue CaptureSelection(bool restore_clipboard, bool from_double_click);
  // Word under the cursor: UIA first, OCR on a worker thread as fallback.
  // Takes over |result|; the OCR reply arrives via kMsgCursorCaptureDone.
  void CaptureAtCursor(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Double-click capture (see flutter_window.cpp). The mouse hook is a global
  // WH_MOUSE_LL hook installed on the UI thread only while enabled. The hook
  // proc is static, so it reaches this instance through |hook_owner_|.
  void SetDoubleClick(bool enabled, const std::string& modifier);
  void InstallMouseHook();
  void RemoveMouseHook();
  // Click state machine; called from the hook proc for every non-injected event.
  void HandleMouseEvent(WPARAM message, const MSLLHOOKSTRUCT& info);
  // Cancels a pending double-click and kills its timer.
  void ResetClickTracking();
  // True when the modifier required by the setting is held ('none' = always).
  bool ModifierSatisfied() const;
  // WM_TIMER for the double-click timer: emits onDoubleClick.
  void OnDoubleClickTimer();
  static LRESULT CALLBACK MouseHookProc(int code, WPARAM wparam, LPARAM lparam);
  static FlutterWindow* hook_owner_;

  enum class ClickPhase { kIdle, kFirstDown, kSecondDown, kPending };

  // Popup helpers (see CapturePopupWindow).
  // |width| and |height| are logical px.
  void ShowPopup(const std::string& text, const std::string& context,
                 const std::string& settings, const std::string& position,
                 const std::string& mode, int width, int height,
                 bool close_on_blur);
  // Hides the popup and tells the main engine (onPopupClosed). Restores focus
  // to the previous app when |restore_focus| is set.
  void HidePopup(bool restore_focus);
  // Shows the main window with AI query. |record_id| is set for a saved record.
  void OpenInQuery(const std::string& text, std::optional<int64_t> record_id);
  // Target rect for a popup of |width|x|height| logical px.
  RECT PopupTargetRect(const std::string& position, int width,
                       int height) const;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Channel for custom title bar window controls.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Channel for the native launch splash ("lingox/splash"): Dart signals
  // 'ready' after its first frame so the native splash can hand over.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      splash_channel_;

  // Channel for global hotkeys, selection capture and popup control.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      capture_channel_;

  // Speech channel for the main engine ("lingox/tts").
  std::unique_ptr<TtsChannel> tts_channel_;

  // Registered global hotkeys: RegisterHotKey id -> our string id.
  std::map<int, std::string> hotkey_ids_;
  int next_hotkey_id_ = 1;
  // Virtual key of the hotkey that fired last (letter key of the combo).
  UINT last_hotkey_vk_ = 0;

  // Separate popup window with its own Flutter engine. Null if creation failed.
  std::unique_ptr<CapturePopupWindow> popup_;
  // Foreground app (top-level window) the popup was opened from.
  HWND previous_app_ = nullptr;

  // UIA word-at-point reader (created lazily, on this thread).
  UiaSelectionReader uia_;
  // A captureAtCursor whose OCR is still running on a worker thread. The
  // worker posts its result back and MessageHandler completes this.
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      pending_cursor_result_;
  // Takes |pending_cursor_result_| (leaving it null) so the next
  // captureAtCursor is not refused as busy.
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
  TakePendingCursorResult() { return std::move(pending_cursor_result_); }
  int pending_cursor_x_ = 0;
  int pending_cursor_y_ = 0;
  std::string pending_cursor_app_;
  std::string pending_cursor_title_;

  // Double-click capture state.
  HHOOK mouse_hook_ = nullptr;
  std::string double_click_modifier_ = "none";
  ClickPhase click_phase_ = ClickPhase::kIdle;
  DWORD first_click_time_ = 0;
  POINT first_click_pt_ = {0, 0};
  POINT second_click_pt_ = {0, 0};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
