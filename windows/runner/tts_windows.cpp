#include "tts_windows.h"

#include <windows.h>
#include <flutter/method_result.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Windows.Media.SpeechSynthesis.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <optional>
#include <string>

namespace {

namespace wf = winrt::Windows::Foundation;
namespace synth = winrt::Windows::Media::SpeechSynthesis;
namespace playback = winrt::Windows::Media::Playback;
namespace mcore = winrt::Windows::Media::Core;

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr wchar_t kMessageWindowClass[] = L"LingoXTtsMessageWindow";
// Posted (heap PendingEvent* in lParam) from WinRT callbacks to the UI thread.
constexpr UINT kMsgTtsEvent = WM_APP + 0x54;  // WM_APP + 'T'
// WinRT SpeakingRate range; Dart sends the user multiplier 0.5-1.5.
constexpr double kMinRate = 0.5;
constexpr double kMaxRate = 6.0;

enum class EventKind { kStreamReady, kStreamFailed, kMediaEnded, kMediaFailed };

// Work handed from a WinRT callback thread to the UI thread.
struct PendingEvent {
  EventKind kind = EventKind::kStreamFailed;
  uint64_t seq = 0;
  synth::SpeechSynthesisStream stream{nullptr};
  std::string message;
};

struct Utterance {
  uint64_t seq;
  std::string id;
  TtsChannel* owner;
};

struct State {
  HWND window = nullptr;
  uint64_t next_seq = 1;
  std::optional<Utterance> current;
  synth::SpeechSynthesizer synthesizer{nullptr};
  playback::MediaPlayer player{nullptr};
  winrt::event_token ended_token{};
  winrt::event_token failed_token{};
};

// Process-wide and never destroyed, so WinRT objects are not torn down at
// exit while other threads may still post to the window.
State& GetState() {
  static State* state = new State();
  return *state;
}

std::string NormalizeLocale(const std::string& locale) {
  std::string out = locale;
  for (char& c : out) {
    c = c == '_' ? '-'
                 : static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  }
  return out;
}

std::string PrimaryLocale(const std::string& locale) {
  const std::string normalized = NormalizeLocale(locale);
  return normalized.substr(0, normalized.find('-'));
}

const EncodableValue* FindArg(const EncodableMap* args, const char* key) {
  if (!args) return nullptr;
  auto it = args->find(EncodableValue(key));
  return it == args->end() ? nullptr : &it->second;
}

std::string StringArg(const EncodableMap* args, const char* key) {
  const EncodableValue* value = FindArg(args, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? *text : std::string();
}

double DoubleArg(const EncodableMap* args, const char* key, double fallback) {
  const EncodableValue* value = FindArg(args, key);
  if (!value) return fallback;
  if (const auto* d = std::get_if<double>(value)) return *d;
  if (const auto* i = std::get_if<int32_t>(value)) return *i;
  if (const auto* l = std::get_if<int64_t>(value)) return static_cast<double>(*l);
  return fallback;
}

void PostPending(HWND hwnd, std::unique_ptr<PendingEvent> event) {
  if (!hwnd) return;
  // On success the window procedure owns and deletes the event.
  if (PostMessageW(hwnd, kMsgTtsEvent, 0, reinterpret_cast<LPARAM>(event.get()))) {
    event.release();
  }
}

// Clears the player's end/failure handlers and drops the current source.
void ResetPlayback(State& s) {
  if (!s.player) return;
  try {
    s.player.MediaEnded(s.ended_token);
    s.player.MediaFailed(s.failed_token);
    s.ended_token = {};
    s.failed_token = {};
    s.player.Pause();
    s.player.Source(nullptr);
  } catch (const winrt::hresult_error&) {
    // The player is in a state we cannot reset; the seq check drops late events.
  }
}

// Ends the current utterance. With |notify| the owner gets onCancel.
void StopCurrent(bool notify) {
  State& s = GetState();
  if (!s.current) return;
  const Utterance old = *s.current;
  s.current.reset();
  ResetPlayback(s);
  if (notify && old.owner) old.owner->SendEvent("onCancel", old.id, nullptr);
}

// Ends the utterance owned by |owner| when its engine is going away.
void ReleaseOwner(TtsChannel* owner) {
  State& s = GetState();
  if (s.current && s.current->owner == owner) {
    StopCurrent(false);
  }
}

// Ends |owner|'s utterance on request from Dart.
void StopFor(TtsChannel* owner) {
  State& s = GetState();
  if (s.current && s.current->owner == owner) {
    StopCurrent(true);
  }
}

// Installed voices, as WinRT reports them (OneCore voices included).
synth::VoiceInformation PickVoice(const std::string& name,
                                  const std::string& language) {
  const auto voices = synth::SpeechSynthesizer::AllVoices();
  const std::string locale = NormalizeLocale(language);
  const std::string primary = PrimaryLocale(language);
  // An exact name counts only when its language matches the request, so an
  // English voice is never used for Chinese text.
  if (!name.empty()) {
    for (auto voice : voices) {
      if (winrt::to_string(voice.DisplayName()) == name &&
          PrimaryLocale(winrt::to_string(voice.Language())) == primary) {
        return voice;
      }
    }
  }
  for (auto voice : voices) {
    if (NormalizeLocale(winrt::to_string(voice.Language())) == locale) {
      return voice;
    }
  }
  for (auto voice : voices) {
    if (PrimaryLocale(winrt::to_string(voice.Language())) == primary) {
      return voice;
    }
  }
  return nullptr;
}

bool LanguageAvailable(const std::string& language) {
  const std::string locale = NormalizeLocale(language);
  for (auto voice : synth::SpeechSynthesizer::AllVoices()) {
    if (NormalizeLocale(winrt::to_string(voice.Language())) == locale) {
      return true;
    }
  }
  return false;
}

// Runs on the UI thread. Handles a WinRT result for the utterance |e.seq|
// if it is still the current one.
void HandleEvent(const PendingEvent& e) {
  State& s = GetState();
  if (!s.current || s.current->seq != e.seq) return;
  const Utterance current = *s.current;
  auto finish = [&s, &current](const char* method, const std::string* message) {
    s.current.reset();
    ResetPlayback(s);
    if (current.owner) current.owner->SendEvent(method, current.id, message);
  };

  try {
    switch (e.kind) {
      case EventKind::kStreamReady: {
        const HWND hwnd = s.window;
        const uint64_t seq = e.seq;
        auto source = mcore::MediaSource::CreateFromStream(
            e.stream, e.stream.ContentType());
        s.ended_token = s.player.MediaEnded(
            [hwnd, seq](const playback::MediaPlayer&,
                        const wf::IInspectable&) {
              auto event = std::make_unique<PendingEvent>();
              event->kind = EventKind::kMediaEnded;
              event->seq = seq;
              PostPending(hwnd, std::move(event));
            });
        s.failed_token = s.player.MediaFailed(
            [hwnd, seq](const playback::MediaPlayer&,
                        const playback::MediaPlayerFailedEventArgs& args) {
              auto event = std::make_unique<PendingEvent>();
              event->kind = EventKind::kMediaFailed;
              event->seq = seq;
              event->message = winrt::to_string(args.ErrorMessage());
              PostPending(hwnd, std::move(event));
            });
        current.owner->SendEvent("onStart", current.id, nullptr);
        s.player.Source(source);
        s.player.Play();
        break;
      }
      case EventKind::kStreamFailed:
        finish("onError", &e.message);
        break;
      case EventKind::kMediaEnded:
        finish("onComplete", nullptr);
        break;
      case EventKind::kMediaFailed:
        finish("onError", &e.message);
        break;
    }
  } catch (const winrt::hresult_error& error) {
    const std::string message = winrt::to_string(error.message());
    finish("onError", &message);
  }
}

LRESULT CALLBACK MessageWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                LPARAM lparam) {
  if (message == kMsgTtsEvent) {
    std::unique_ptr<PendingEvent> event(
        reinterpret_cast<PendingEvent*>(lparam));
    HandleEvent(*event);
    return 0;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

// Creates the hidden window that receives WinRT callbacks (UI thread).
void EnsureWindow() {
  State& s = GetState();
  if (s.window) return;
  const HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSEXW window_class = {};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = MessageWndProc;
  window_class.hInstance = instance;
  window_class.lpszClassName = kMessageWindowClass;
  // Fails harmlessly when the class already exists.
  RegisterClassExW(&window_class);
  s.window = CreateWindowExW(0, kMessageWindowClass, L"", 0, 0, 0, 0, 0,
                             HWND_MESSAGE, nullptr, instance, nullptr);
}

// Starts speaking |text| for |owner|, cancelling any current utterance.
// False when no installed voice matches |language|.
bool Speak(TtsChannel* owner, const std::string& id, const std::string& text,
           const std::string& language, const std::string& voice_name,
           double rate) {
  State& s = GetState();
  EnsureWindow();
  StopCurrent(true);
  try {
    const auto voice = PickVoice(voice_name, language);
    if (!voice) return false;
    if (!s.synthesizer) s.synthesizer = synth::SpeechSynthesizer();
    if (!s.player) s.player = playback::MediaPlayer();
    s.synthesizer.Voice(voice);
    s.synthesizer.Options().SpeakingRate(std::clamp(rate, kMinRate, kMaxRate));

    const uint64_t seq = s.next_seq++;
    s.current = Utterance{seq, id, owner};
    const HWND hwnd = s.window;
    auto operation = s.synthesizer.SynthesizeTextToStreamAsync(
        winrt::to_hstring(text));
    operation.Completed(
        [hwnd, seq](
            const wf::IAsyncOperation<synth::SpeechSynthesisStream>& done,
            wf::AsyncStatus status) {
          // Background thread: only record the result and post it.
          auto event = std::make_unique<PendingEvent>();
          event->seq = seq;
          if (status == wf::AsyncStatus::Completed) {
            try {
              event->kind = EventKind::kStreamReady;
              event->stream = done.GetResults();
            } catch (const winrt::hresult_error& error) {
              event->kind = EventKind::kStreamFailed;
              event->message = winrt::to_string(error.message());
            }
          } else {
            event->kind = EventKind::kStreamFailed;
            event->message = "Speech synthesis did not complete.";
          }
          PostPending(hwnd, std::move(event));
        });
    return true;
  } catch (const winrt::hresult_error&) {
    s.current.reset();
    return false;
  }
}

EncodableList Voices() {
  EncodableList out;
  try {
    for (auto voice : synth::SpeechSynthesizer::AllVoices()) {
      EncodableMap row{
          {EncodableValue("name"),
           EncodableValue(winrt::to_string(voice.DisplayName()))},
          {EncodableValue("locale"),
           EncodableValue(winrt::to_string(voice.Language()))},
      };
      out.push_back(EncodableValue(row));
    }
  } catch (const winrt::hresult_error&) {
    out.clear();
  }
  return out;
}

}  // namespace

TtsChannel::TtsChannel(flutter::BinaryMessenger* messenger) {
  EnsureWindow();
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "lingox/tts", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleCall(call, std::move(result));
      });
}

TtsChannel::~TtsChannel() { ReleaseOwner(this); }

void TtsChannel::SendEvent(const char* method, const std::string& id,
                           const std::string* message) {
  if (!channel_) return;
  EncodableMap args{{EncodableValue("id"), EncodableValue(id)}};
  if (message) {
    args[EncodableValue("message")] = EncodableValue(*message);
  }
  channel_->InvokeMethod(method, std::make_unique<EncodableValue>(args));
}

void TtsChannel::HandleCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto& method = call.method_name();
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (method == "speak") {
    const std::string id = StringArg(args, "id");
    const std::string text = StringArg(args, "text");
    if (id.empty() || text.empty()) {
      result->Success(EncodableValue(false));
      return;
    }
    const bool started =
        Speak(this, id, text, StringArg(args, "language"),
              StringArg(args, "voice"), DoubleArg(args, "rate", 1.0));
    result->Success(EncodableValue(started));
  } else if (method == "stop") {
    StopFor(this);
    result->Success();
  } else if (method == "voices") {
    result->Success(EncodableValue(Voices()));
  } else if (method == "isLanguageAvailable") {
    result->Success(
        EncodableValue(LanguageAvailable(StringArg(args, "language"))));
  } else {
    result->NotImplemented();
  }
}
