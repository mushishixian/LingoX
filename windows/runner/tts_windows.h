#ifndef RUNNER_TTS_WINDOWS_H_
#define RUNNER_TTS_WINDOWS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

// Speech for the "lingox/tts" channel (Windows only; Dart uses flutter_tts on
// other platforms).
//
// The synthesizer (WinRT SpeechSynthesizer + MediaPlayer) is process-wide and
// speaks one utterance at a time. Every Flutter engine (main window and the
// capture popup) owns a TtsChannel. An utterance belongs to the channel whose
// speak call started it, and its events go back to that channel only. Calls
// and events all run on the platform thread; WinRT callbacks hop onto it
// through a hidden message window.
class TtsChannel {
 public:
  explicit TtsChannel(flutter::BinaryMessenger* messenger);
  // Silently ends this channel's utterance, if any, so no event can reach a
  // destroyed engine.
  ~TtsChannel();

  TtsChannel(const TtsChannel&) = delete;
  TtsChannel& operator=(const TtsChannel&) = delete;

  // Invokes |method| ("onStart", "onComplete", "onCancel", "onError") on
  // Dart with {id, message?}. Platform thread only.
  void SendEvent(const char* method, const std::string& id,
                 const std::string* message);

 private:
  void HandleCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                      result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_TTS_WINDOWS_H_
