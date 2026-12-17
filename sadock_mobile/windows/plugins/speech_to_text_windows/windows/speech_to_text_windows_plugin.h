#ifndef FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_
#define FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <sapi.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <vector>
#include <functional>
#include <string>
#include <thread>

namespace speech_to_text_windows {

class SpeechToTextWindowsPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar);

  SpeechToTextWindowsPlugin();
  virtual ~SpeechToTextWindowsPlugin();

  SpeechToTextWindowsPlugin(const SpeechToTextWindowsPlugin&) = delete;
  SpeechToTextWindowsPlugin& operator=(const SpeechToTextWindowsPlugin&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue> &method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void Initialize(const flutter::MethodCall<flutter::EncodableValue> &method_call,
                 std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Listen(const flutter::MethodCall<flutter::EncodableValue> &method_call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Stop(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void Cancel(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void GetLocales(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  std::string LocaleDisplayName(LANGID lang_id) const;

  void SendTextRecognition(const std::string& text, bool is_final = false);
  void SendError(const std::string& error);
  void SendStatus(const std::string& status);
  void SendSoundLevel(double level);

  void RegisterDispatchDelegate();
  void DrainDispatchQueue();

  // Thread-safe dispatch helper for platform channel messages. Callbacks are
  // queued and executed on the Flutter platform thread via a window message.
  template<typename Callback>
  void DispatchToUIThread(Callback&& callback);

  // SAPI Speech Recognition objects
  ISpRecognizer* m_cpRecognizer;
  ISpRecoContext* m_cpRecoContext;
  ISpRecoGrammar* m_cpRecoGrammar;
  ISpAudio* m_cpAudio;

  std::mutex m_mutex;
  std::mutex m_dispatch_mutex;
  std::vector<std::function<void()>> m_dispatch_callbacks;
  std::thread m_recognition_thread;
  HWND m_dispatch_hwnd;
  UINT m_dispatch_message;
  int m_window_proc_id;
  std::atomic<bool> m_initialized;
  std::atomic<bool> m_listening;
  std::atomic<bool> m_sound_active;
  std::atomic<double> m_sound_level;
  int64_t m_pause_for_ms;
  std::string m_locale_id;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> m_channel;
  flutter::PluginRegistrarWindows* m_registrar;
};

}  // namespace speech_to_text_windows

// C API for Flutter plugin registration
extern "C" __declspec(dllexport) void SpeechToTextWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar);

#endif  // FLUTTER_PLUGIN_SPEECH_TO_TEXT_WINDOWS_PLUGIN_H_
