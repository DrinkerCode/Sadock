#include "speech_to_text_windows_plugin.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <sapi.h>
#include <chrono>
#include <iomanip>
#include <iostream>
#include <optional>
#include <sstream>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace speech_to_text_windows {

namespace {

constexpr int kPartialResult = 0;
constexpr int kFinalResult = 2;

std::string Utf8FromWide(const std::wstring &wide) {
  if (wide.empty()) {
    return "";
  }
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) {
    return "";
  }
  std::string result(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      &result[0], size, nullptr, nullptr);
  return result;
}

std::wstring WideFromUtf8(const std::string &utf8) {
  if (utf8.empty()) {
    return L"";
  }
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                       static_cast<int>(utf8.size()), nullptr,
                                       0);
  if (size <= 0) {
    return L"";
  }
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      &result[0], size);
  return result;
}

std::string JsonEscape(const std::string &input) {
  std::string escaped;
  escaped.reserve(input.size() + 16);
  for (const unsigned char ch : input) {
    switch (ch) {
      case '"':
        escaped += "\\\"";
        break;
      case '\\':
        escaped += "\\\\";
        break;
      case '\b':
        escaped += "\\b";
        break;
      case '\f':
        escaped += "\\f";
        break;
      case '\n':
        escaped += "\\n";
        break;
      case '\r':
        escaped += "\\r";
        break;
      case '\t':
        escaped += "\\t";
        break;
      default:
        if (ch < 0x20) {
          std::ostringstream stream;
          stream << "\\u" << std::hex << std::setw(4) << std::setfill('0')
                 << static_cast<int>(ch);
          escaped += stream.str();
        } else {
          escaped.push_back(static_cast<char>(ch));
        }
    }
  }
  return escaped;
}

std::wstring LocaleNameFromLangId(LANGID lang_id) {
  const LCID lcid = MAKELCID(lang_id, SORT_DEFAULT);
  wchar_t buffer[LOCALE_NAME_MAX_LENGTH] = {0};
  if (LCIDToLocaleName(lcid, buffer, LOCALE_NAME_MAX_LENGTH, 0) > 0) {
    return buffer;
  }
  return L"en-US";
}

std::wstring LanguageDisplayNameFromLangId(LANGID lang_id) {
  const LCID lcid = MAKELCID(lang_id, SORT_DEFAULT);
  const int length = GetLocaleInfoW(lcid, LOCALE_SNATIVELANGNAME, nullptr, 0);
  if (length <= 0) {
    return L"";
  }
  std::wstring name(static_cast<size_t>(length - 1), L'\0');
  GetLocaleInfoW(lcid, LOCALE_SNATIVELANGNAME, &name[0], length);
  return name;
}

struct RecognizerToken {
  std::wstring id;
  LANGID lang_id;
};

std::vector<RecognizerToken> EnumerateRecognizerTokens() {
  std::vector<RecognizerToken> tokens;
  ISpObjectTokenCategory *category = nullptr;
  HRESULT category_hr = CoCreateInstance(
      CLSID_SpObjectTokenCategory, nullptr, CLSCTX_INPROC_SERVER,
      IID_ISpObjectTokenCategory, reinterpret_cast<void **>(&category));
  if (FAILED(category_hr) || category == nullptr) {
    return tokens;
  }
  category_hr = category->SetId(SPCAT_RECOGNIZERS, FALSE);
  if (FAILED(category_hr)) {
    category->Release();
    return tokens;
  }
  IEnumSpObjectTokens *enumerator = nullptr;
  const HRESULT enum_hr =
      category->EnumTokens(nullptr, nullptr, &enumerator);
  category->Release();
  if (FAILED(enum_hr) || enumerator == nullptr) {
    return tokens;
  }
  ULONG count = 0;
  const HRESULT count_hr = enumerator->GetCount(&count);
  if (FAILED(count_hr)) {
    enumerator->Release();
    return tokens;
  }
  for (ULONG index = 0; index < count; ++index) {
    ISpObjectToken *token = nullptr;
    if (FAILED(enumerator->Item(index, &token)) || token == nullptr) {
      continue;
    }
    LPWSTR token_id = nullptr;
    if (FAILED(token->GetId(&token_id)) || token_id == nullptr) {
      token->Release();
      continue;
    }
    std::wstring id(token_id);
    CoTaskMemFree(token_id);

    LPWSTR attributes = nullptr;
    LANGID lang_id = GetUserDefaultUILanguage();
    if (SUCCEEDED(token->GetStringValue(L"Attributes", &attributes)) &&
        attributes != nullptr) {
      std::wstring attribute_text(attributes);
      const size_t language_pos = attribute_text.find(L"Language=");
      if (language_pos != std::wstring::npos) {
        const std::wstring value =
            attribute_text.substr(language_pos + 9, 4);
        try {
          lang_id =
              static_cast<LANGID>(std::stoi(value, nullptr, 16));
        } catch (...) {
          // Keep the system default if the attribute is malformed.
        }
      }
      CoTaskMemFree(attributes);
    }
    token->Release();
    tokens.push_back({std::move(id), lang_id});
  }
  enumerator->Release();
  return tokens;
}

}  // namespace

void SpeechToTextWindowsPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows *registrar) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "speech_to_text_windows",
          &flutter::StandardMethodCodec::GetInstance());

  auto plugin = std::make_unique<SpeechToTextWindowsPlugin>();
  plugin->m_channel = std::move(channel);
  plugin->m_registrar = registrar;
  plugin->RegisterDispatchDelegate();

  plugin->m_channel->SetMethodCallHandler(
      [plugin_pointer = plugin.get()](const auto &call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result));
      });

  registrar->AddPlugin(std::move(plugin));
}

SpeechToTextWindowsPlugin::SpeechToTextWindowsPlugin()
    : m_cpRecognizer(nullptr),
      m_cpRecoContext(nullptr),
      m_cpRecoGrammar(nullptr),
      m_cpAudio(nullptr),
      m_dispatch_hwnd(nullptr),
      m_dispatch_message(0),
      m_window_proc_id(0),
      m_initialized(false),
      m_listening(false),
      m_sound_active(false),
      m_sound_level(0),
      m_pause_for_ms(12000) {
  std::cout << "SpeechToTextWindowsPlugin created" << std::endl;
  m_dispatch_message =
      RegisterWindowMessageW(L"SpeechToTextWindowsDispatchMessage");
}

SpeechToTextWindowsPlugin::~SpeechToTextWindowsPlugin() {
  std::cout << "SpeechToTextWindowsPlugin destroyed" << std::endl;

  m_listening.store(false);
  m_sound_active.store(false);
  m_sound_level.store(0);
  if (m_recognition_thread.joinable()) {
    m_recognition_thread.join();
  }

  {
    std::lock_guard<std::mutex> dispatch_lock(m_dispatch_mutex);
    m_dispatch_callbacks.clear();
  }

  if (m_registrar && m_window_proc_id != 0) {
    m_registrar->UnregisterTopLevelWindowProcDelegate(m_window_proc_id);
    m_window_proc_id = 0;
  }

  if (m_cpRecoGrammar) {
    m_cpRecoGrammar->Release();
    m_cpRecoGrammar = nullptr;
  }
  if (m_cpRecoContext) {
    m_cpRecoContext->Release();
    m_cpRecoContext = nullptr;
  }
  if (m_cpRecognizer) {
    m_cpRecognizer->Release();
    m_cpRecognizer = nullptr;
  }
  if (m_cpAudio) {
    m_cpAudio->Release();
    m_cpAudio = nullptr;
  }
}

void SpeechToTextWindowsPlugin::RegisterDispatchDelegate() {
  if (!m_registrar || m_window_proc_id != 0) {
    return;
  }

  if (auto view = m_registrar->GetView()) {
    m_dispatch_hwnd = view->GetNativeWindow();
    if (m_dispatch_hwnd) {
      m_dispatch_hwnd = GetAncestor(m_dispatch_hwnd, GA_ROOT);
    }
  }
  if (!m_dispatch_hwnd) {
    m_dispatch_hwnd = GetActiveWindow();
  }

  m_window_proc_id = m_registrar->RegisterTopLevelWindowProcDelegate(
      [this](HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
        if (message == m_dispatch_message) {
          DrainDispatchQueue();
          return std::optional<LRESULT>(0);
        }
        return std::optional<LRESULT>();
      });
}

void SpeechToTextWindowsPlugin::DrainDispatchQueue() {
  std::vector<std::function<void()>> callbacks;
  {
    std::lock_guard<std::mutex> lock(m_dispatch_mutex);
    callbacks.swap(m_dispatch_callbacks);
  }
  for (auto &callback : callbacks) {
    callback();
  }
}

template <typename Callback>
void SpeechToTextWindowsPlugin::DispatchToUIThread(Callback &&callback) {
  {
    std::lock_guard<std::mutex> lock(m_dispatch_mutex);
    m_dispatch_callbacks.emplace_back(std::forward<Callback>(callback));
  }
  if (m_dispatch_hwnd && m_dispatch_message != 0) {
    PostMessageW(m_dispatch_hwnd, m_dispatch_message, 0, 0);
  } else {
    DrainDispatchQueue();
  }
}

void SpeechToTextWindowsPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {

  const std::string &method_name = method_call.method_name();
  std::cout << "Method called: " << method_name << std::endl;

  if (method_name == "hasPermission") {
    result->Success(flutter::EncodableValue(true));
  } else if (method_name == "initialize") {
    Initialize(method_call, std::move(result));
  } else if (method_name == "listen") {
    Listen(method_call, std::move(result));
  } else if (method_name == "stop") {
    Stop(std::move(result));
  } else if (method_name == "cancel") {
    Cancel(std::move(result));
  } else if (method_name == "locales") {
    GetLocales(std::move(result));
  } else {
    result->NotImplemented();
  }
}

std::string SpeechToTextWindowsPlugin::LocaleDisplayName(LANGID lang_id) const {
  const std::wstring locale = LocaleNameFromLangId(lang_id);
  std::wstring language = LanguageDisplayNameFromLangId(lang_id);
  if (language.empty()) {
    language = locale;
  }
  return Utf8FromWide(locale + L":" + language);
}

void SpeechToTextWindowsPlugin::Initialize(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {

  std::lock_guard<std::mutex> lock(m_mutex);

  if (m_initialized) {
    std::cout << "Already initialized" << std::endl;
    result->Success(flutter::EncodableValue(true));
    return;
  }

  std::cout << "Initializing SAPI speech recognition..." << std::endl;

  const auto *arguments =
      std::get_if<flutter::EncodableMap>(method_call.arguments());
  if (arguments) {
    const auto locale_it =
        arguments->find(flutter::EncodableValue("localeId"));
    if (locale_it != arguments->end()) {
      if (const auto *value = std::get_if<std::string>(&locale_it->second)) {
        m_locale_id = *value;
      }
    }
  }

  if (m_locale_id.empty()) {
    const auto tokens = EnumerateRecognizerTokens();
    const LANGID system_lang = GetUserDefaultUILanguage();
    for (const auto &token : tokens) {
      if (token.lang_id == system_lang) {
        m_locale_id = Utf8FromWide(LocaleNameFromLangId(system_lang));
        break;
      }
    }
    if (m_locale_id.empty() && !tokens.empty()) {
      m_locale_id =
          Utf8FromWide(LocaleNameFromLangId(tokens.front().lang_id));
    }
  }

  if (!m_locale_id.empty()) {
    const std::wstring requested_locale = WideFromUtf8(m_locale_id);
    const auto tokens = EnumerateRecognizerTokens();
    ISpObjectToken *token = nullptr;
    for (const auto &item : tokens) {
      if (LocaleNameFromLangId(item.lang_id) == requested_locale) {
        HRESULT token_hr = CoCreateInstance(
            CLSID_SpObjectToken, nullptr, CLSCTX_INPROC_SERVER,
            IID_ISpObjectToken, reinterpret_cast<void **>(&token));
        if (SUCCEEDED(token_hr) && token) {
          token_hr = token->SetId(SPCAT_RECOGNIZERS, item.id.c_str(), FALSE);
          if (FAILED(token_hr)) {
            token->Release();
            token = nullptr;
          }
        }
        break;
      }
    }
    if (token) {
      HRESULT recognizer_hr =
          token->CreateInstance(nullptr, CLSCTX_INPROC_SERVER,
                                IID_ISpRecognizer,
                                reinterpret_cast<void **>(&m_cpRecognizer));
      if (SUCCEEDED(recognizer_hr)) {
        std::cout << "Created recognizer for locale: " << m_locale_id
                  << std::endl;
      }
      token->Release();
    }
  }

  HRESULT hr = S_OK;
  if (m_cpRecognizer == nullptr) {
    hr = CoCreateInstance(CLSID_SpInprocRecognizer, NULL,
                          CLSCTX_INPROC_SERVER, IID_ISpRecognizer,
                          reinterpret_cast<void **>(&m_cpRecognizer));
    if (FAILED(hr)) {
      std::cout << "Failed to create speech recognizer. HRESULT: " << std::hex
                << hr << std::endl;
      result->Success(flutter::EncodableValue(false));
      return;
    }
  }

  hr = CoCreateInstance(CLSID_SpMMAudioIn, NULL, CLSCTX_INPROC_SERVER,
                        IID_ISpAudio, reinterpret_cast<void **>(&m_cpAudio));
  if (FAILED(hr)) {
    std::cout << "Failed to create audio input. HRESULT: " << std::hex << hr
              << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  hr = m_cpRecognizer->SetInput(m_cpAudio, TRUE);
  if (FAILED(hr)) {
    std::cout << "Failed to set audio input. HRESULT: " << std::hex << hr
              << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  hr = m_cpRecognizer->SetRecoState(SPRST_ACTIVE_ALWAYS);
  if (FAILED(hr)) {
    std::cout << "Failed to activate recognizer state. HRESULT: " << std::hex
              << hr << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  hr = m_cpRecognizer->CreateRecoContext(&m_cpRecoContext);
  if (FAILED(hr)) {
    std::cout << "Failed to create recognition context. HRESULT: " << std::hex
              << hr << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  const ULONGLONG event_interest =
      SPFEI(SPEI_RECOGNITION) | SPFEI(SPEI_HYPOTHESIS) |
      SPFEI(SPEI_SOUND_START) | SPFEI(SPEI_SOUND_END) |
      SPFEI(SPEI_FALSE_RECOGNITION) | SPFEI(SPEI_SR_AUDIO_LEVEL);
  hr = m_cpRecoContext->SetInterest(event_interest, event_interest);
  if (FAILED(hr)) {
    std::cout << "Failed to set recognition event interest. HRESULT: "
              << std::hex << hr << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  hr = m_cpRecoContext->CreateGrammar(0, &m_cpRecoGrammar);
  if (FAILED(hr)) {
    std::cout << "Failed to create grammar. HRESULT: " << std::hex << hr
              << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  hr = m_cpRecoGrammar->LoadDictation(NULL, SPLO_STATIC);
  if (FAILED(hr)) {
    std::cout << "Failed to load dictation grammar. HRESULT: " << std::hex << hr
              << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  m_initialized.store(true);
  std::cout << "SAPI speech recognition initialized successfully!" << std::endl;
  result->Success(flutter::EncodableValue(true));
}

void SpeechToTextWindowsPlugin::Listen(
    const flutter::MethodCall<flutter::EncodableValue> &method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {

  std::lock_guard<std::mutex> lock(m_mutex);

  if (!m_initialized || !m_cpRecoGrammar) {
    std::cout << "Speech recognition not initialized" << std::endl;
    result->Error("NOT_INITIALIZED", "Speech recognition not initialized");
    return;
  }

  if (m_listening) {
    std::cout << "Already listening" << std::endl;
    result->Success(flutter::EncodableValue(true));
    return;
  }

  m_pause_for_ms = 12000;
  const auto *arguments =
      std::get_if<flutter::EncodableMap>(method_call.arguments());
  if (arguments) {
    const auto pause_it = arguments->find(flutter::EncodableValue("pauseFor"));
    if (pause_it != arguments->end()) {
      if (const auto *value = std::get_if<int32_t>(&pause_it->second)) {
        m_pause_for_ms = static_cast<int64_t>(*value);
      }
    }
  }
  if (m_pause_for_ms < 500) {
    m_pause_for_ms = 500;
  }

  std::cout << "Starting speech recognition..." << std::endl;

  HRESULT hr = m_cpRecoGrammar->SetDictationState(SPRS_ACTIVE);
  if (FAILED(hr)) {
    std::cout << "Failed to activate dictation. HRESULT: " << std::hex << hr
              << std::endl;
    result->Success(flutter::EncodableValue(false));
    return;
  }

  m_listening.store(true);
  m_sound_active.store(false);
  m_sound_level.store(0);
  std::cout << "Speech recognition listening started!" << std::endl;
  SendStatus("listening");
  result->Success(flutter::EncodableValue(true));

  m_recognition_thread = std::thread([this]() {
    std::cout << "Recognition thread started" << std::endl;
    HRESULT com_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(com_hr)) {
      com_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    }
    if (FAILED(com_hr)) {
      std::cout << "Failed to initialize COM on recognition thread. HRESULT: "
                << std::hex << com_hr << std::endl;
    }

    SPEVENT event;
    ULONG fetched = 0;
    const auto start_time = std::chrono::steady_clock::now();
    auto last_activity = start_time;
    auto last_level_tick = start_time;
    auto last_level_sent = 0.0;

    while (m_listening.load() && m_cpRecoContext) {
      HRESULT hr = m_cpRecoContext->GetEvents(1, &event, &fetched);

      if (SUCCEEDED(hr) && fetched > 0) {
        std::cout << "Speech event received. Event ID: " << event.eEventId
                  << std::endl;
        last_activity = std::chrono::steady_clock::now();

        switch (event.eEventId) {
          case SPEI_RECOGNITION: {
            std::cout << "SPEI_RECOGNITION event" << std::endl;
            ISpRecoResult *p_result =
                reinterpret_cast<ISpRecoResult *>(event.lParam);
            if (p_result) {
              LPWSTR pwsz_text;
              hr = p_result->GetText(SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, TRUE,
                                     &pwsz_text, NULL);
              if (SUCCEEDED(hr) && pwsz_text) {
                const std::wstring wide(pwsz_text);
                const std::string utf8_text = Utf8FromWide(wide);
                std::cout << "Recognized text: " << utf8_text << std::endl;
                SendTextRecognition(utf8_text, true);
                CoTaskMemFree(pwsz_text);
              }
              p_result->Release();
            }
            break;
          }
          case SPEI_HYPOTHESIS: {
            std::cout << "SPEI_HYPOTHESIS event" << std::endl;
            ISpRecoResult *p_result =
                reinterpret_cast<ISpRecoResult *>(event.lParam);
            if (p_result) {
              LPWSTR pwsz_text;
              hr = p_result->GetText(SP_GETWHOLEPHRASE, SP_GETWHOLEPHRASE, TRUE,
                                     &pwsz_text, NULL);
              if (SUCCEEDED(hr) && pwsz_text) {
                const std::wstring wide(pwsz_text);
                const std::string utf8_text = Utf8FromWide(wide);
                std::cout << "Hypothesis text: " << utf8_text << std::endl;
                SendTextRecognition(utf8_text, false);
        m_sound_active.store(true);
        m_sound_level.store(0.72);
                CoTaskMemFree(pwsz_text);
              }
              p_result->Release();
            }
            break;
          }
          case SPEI_SOUND_START:
            std::cout << "Sound detected!" << std::endl;
            m_sound_active.store(true);
            m_sound_level.store(0.7);
            break;
          case SPEI_SOUND_END:
            std::cout << "Sound ended" << std::endl;
            m_sound_active.store(false);
            break;
        }
      }

      const auto now = std::chrono::steady_clock::now();
      const auto elapsed_since_activity =
          std::chrono::duration_cast<std::chrono::milliseconds>(
              now - last_activity)
              .count();
      if (m_listening.load() && elapsed_since_activity > m_pause_for_ms) {
        std::cout << "No speech within pause timeout, stopping" << std::endl;
        m_cpRecoGrammar->SetDictationState(SPRS_INACTIVE);
        m_listening.store(false);
        m_sound_active.store(false);
        m_sound_level.store(0);
        SendSoundLevel(0);
        SendStatus("notListening");
        break;
      }

      if (m_sound_active.load()) {
        const auto elapsed_level =
            std::chrono::duration_cast<std::chrono::milliseconds>(
                now - last_level_tick)
                .count();
        if (elapsed_level >= 160) {
          last_level_tick = now;
          double next_level = m_sound_level.load() - 0.08;
          if (next_level < 0.12) {
            next_level = 0.12;
          }
          m_sound_level.store(next_level);
          if (std::abs(next_level - last_level_sent) > 0.02) {
            last_level_sent = next_level;
            SendSoundLevel(next_level);
          }
        }
      } else if (m_sound_level.load() > 0.02) {
        m_sound_level.store(0);
        last_level_sent = 0;
        SendSoundLevel(0);
      }

      Sleep(50);
    }

    if (m_listening.exchange(false)) {
      if (m_cpRecoGrammar) {
        m_cpRecoGrammar->SetDictationState(SPRS_INACTIVE);
      }
      m_sound_active.store(false);
      m_sound_level.store(0);
      SendSoundLevel(0);
      SendStatus("notListening");
    }
    if (SUCCEEDED(com_hr)) {
      CoUninitialize();
    }
    std::cout << "Recognition thread ended" << std::endl;
  });
}

void SpeechToTextWindowsPlugin::Stop(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {

  std::lock_guard<std::mutex> lock(m_mutex);

  if (m_listening.exchange(false) && m_cpRecoGrammar) {
    std::cout << "Stopping speech recognition..." << std::endl;
    m_cpRecoGrammar->SetDictationState(SPRS_INACTIVE);
    m_sound_active.store(false);
    m_sound_level.store(0);
    SendSoundLevel(0);
    SendStatus("notListening");
    std::cout << "Speech recognition stopped" << std::endl;
  }

  if (result) {
    result->Success(flutter::EncodableValue(nullptr));
  }
}

void SpeechToTextWindowsPlugin::Cancel(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  std::cout << "Canceling speech recognition..." << std::endl;
  Stop(std::move(result));
}

void SpeechToTextWindowsPlugin::GetLocales(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {

  flutter::EncodableList locales;
  const auto tokens = EnumerateRecognizerTokens();
  if (tokens.empty()) {
    locales.push_back(flutter::EncodableValue("en-US:English (United States)"));
  } else {
    for (const auto &token : tokens) {
      locales.push_back(flutter::EncodableValue(LocaleDisplayName(token.lang_id)));
    }
  }

  result->Success(flutter::EncodableValue(locales));
}

void SpeechToTextWindowsPlugin::SendTextRecognition(const std::string &text,
                                                    bool is_final) {
  if (!m_channel) {
    return;
  }
  const std::string escaped = JsonEscape(text);
  const std::string json_result =
      "{\"recognizedWords\":\"" + escaped +
      "\",\"finalResult\":" + (is_final ? "true" : "false") +
      ",\"alternates\":[{\"recognizedWords\":\"" + escaped +
      "\",\"confidence\":0.85}],\"resultType\":" +
      (is_final ? std::to_string(kFinalResult)
                : std::to_string(kPartialResult)) +
      "}";
  std::cout << "Sending to Flutter: " << json_result << std::endl;

  auto channel = m_channel.get();
  DispatchToUIThread([channel, json_result]() {
    channel->InvokeMethod(
        "textRecognition",
        std::make_unique<flutter::EncodableValue>(json_result));
  });
}

void SpeechToTextWindowsPlugin::SendSoundLevel(double level) {
  if (!m_channel) {
    return;
  }
  auto channel = m_channel.get();
  DispatchToUIThread([channel, level]() {
    channel->InvokeMethod(
        "soundLevelChange",
        std::make_unique<flutter::EncodableValue>(level));
  });
}

void SpeechToTextWindowsPlugin::SendError(const std::string &error) {
  if (!m_channel) {
    return;
  }
  std::cout << "Sending error: " << error << std::endl;
  auto channel = m_channel.get();
  DispatchToUIThread([channel, error]() {
    channel->InvokeMethod(
        "notifyError", std::make_unique<flutter::EncodableValue>(error));
  });
}

void SpeechToTextWindowsPlugin::SendStatus(const std::string &status) {
  if (!m_channel) {
    return;
  }
  std::cout << "Sending status: " << status << std::endl;
  auto channel = m_channel.get();
  DispatchToUIThread([channel, status]() {
    channel->InvokeMethod(
        "notifyStatus",
        std::make_unique<flutter::EncodableValue>(status));
  });
}

}  // namespace speech_to_text_windows

// C API export for Flutter plugin registration
extern "C" __declspec(dllexport) void SpeechToTextWindowsPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  speech_to_text_windows::SpeechToTextWindowsPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
