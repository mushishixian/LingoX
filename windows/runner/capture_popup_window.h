#ifndef RUNNER_CAPTURE_POPUP_WINDOW_H_
#define RUNNER_CAPTURE_POPUP_WINDOW_H_

#include <windows.h>

#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "tts_windows.h"

// Popup size in logical (96 dpi) pixels.
constexpr int kCapturePopupWidth = 420;
constexpr int kCapturePopupHeight = 460;

// Scales a logical size to physical pixels for |dpi|.
int CapturePopupPixels(int logical, UINT dpi);

// Borderless popup window hosting a second Flutter engine (entrypoint
// captureWindowMain). Created hidden at startup and kept alive until the app
// quits. Talks to the popup engine over "lingox/capture_popup" and reports
// user actions back through |Handlers|.
class CapturePopupWindow {
 public:
  using EncodableValue = flutter::EncodableValue;
  using Result = flutter::MethodResult<EncodableValue>;

  // Callbacks into the main window. All run on the platform thread.
  struct Handlers {
    // Esc / close button / WM_CLOSE: hide and restore the previous app.
    std::function<void()> on_close;
    // Lost focus while visible with closeOnBlur on and not pinned.
    std::function<void()> on_click_away;
    // saveCard: forward |draft| to the main engine; complete |result| with
    // the main engine's reply.
    std::function<void(const std::string& draft,
                       std::unique_ptr<Result> result)>
        on_save_card;
    // saveQuery: forward |record| to the main engine; complete |result| with
    // the main engine's reply (the saved record id).
    std::function<void(const std::string& record,
                       std::unique_ptr<Result> result)>
        on_save_query;
    // findCard: look up the card with the draft front |front|; complete
    // |result| with the main engine's reply (a map, or null when none).
    std::function<void(const std::string& front,
                       std::unique_ptr<Result> result)>
        on_find_card;
    // loadAiInfo: look up stored AI info for |word|; complete |result| with
    // the main engine's reply (JSON string, or null when none).
    std::function<void(const std::string& word,
                       std::unique_ptr<Result> result)>
        on_load_ai_info;
    // saveAiInfo: forward |info| (JSON) to the main engine; complete
    // |result| with the main engine's reply.
    std::function<void(const std::string& info,
                       std::unique_ptr<Result> result)>
        on_save_ai_info;
    // openInQuery: the main window takes over with |text|. |record_id| is set
    // when the popup opened an already saved record.
    std::function<void(const std::string& text,
                       std::optional<int64_t> record_id)>
        on_open_in_query;
  };

  explicit CapturePopupWindow(Handlers handlers);
  ~CapturePopupWindow();

  CapturePopupWindow(const CapturePopupWindow&) = delete;
  CapturePopupWindow& operator=(const CapturePopupWindow&) = delete;

  // Creates the window (hidden) and its Flutter engine. Returns false on
  // failure; the object is then unusable.
  bool Create();

  // Hides and releases the engine and window. Safe to call more than once.
  void Destroy();

  HWND GetHandle() const { return hwnd_; }
  bool IsVisible() const { return visible_; }

  // Shows the popup in |mode| ("translate" or "query") with |text| and
  // |settings| at |target| (physical px; its size is the window size). The
  // window is placed off-screen until the popup engine reports ready, or the
  // fallback timer fires.
  void ShowAt(const RECT& target, const std::string& text,
              const std::string& context, const std::string& settings,
              const std::string& mode, bool close_on_blur);

  // Popup is already visible: sends new content. A different |mode| re-places
  // the window at |target| like ShowAt. The same mode keeps the position and
  // only resizes to |target|'s size.
  void UpdateContent(const RECT& target, const std::string& text,
                     const std::string& context, const std::string& settings,
                     const std::string& mode, bool close_on_blur);

  // Hides the window, resets pinned state and tells the popup engine.
  // Does not restore focus; the caller decides that.
  void Hide();

 private:
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept;
  LRESULT HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                        LPARAM lparam);

  void HandleCall(const flutter::MethodCall<EncodableValue>& call,
                  std::unique_ptr<Result> result);
  // One "show" message for the popup engine.
  struct PopupShow {
    std::string text;
    std::string context;
    std::string settings;
    std::string mode;
  };

  void DeliverShow(const PopupShow& show);
  void SendShowNow(const PopupShow& show);
  // Sizes and places the window at |target| off-screen, waits for ready and
  // resets pinned state (the same as a fresh show).
  void Reposition(const RECT& target);
  // Moves the window on-screen and focuses it (ready arrived or timer fired).
  void MoveIntoPlace();

  Handlers handlers_;
  HWND hwnd_ = nullptr;
  HWND child_view_ = nullptr;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  // Speech channel for the popup engine ("lingox/tts").
  std::unique_ptr<TtsChannel> tts_channel_;

  bool attached_ = false;
  std::optional<PopupShow> pending_show_;

  bool visible_ = false;
  bool awaiting_ready_ = false;
  bool pinned_ = false;
  bool close_on_blur_ = true;
  std::string mode_ = "translate";
  RECT target_ = {0, 0, 0, 0};
};

#endif  // RUNNER_CAPTURE_POPUP_WINDOW_H_
