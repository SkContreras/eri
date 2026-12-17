#include <windows.h>
#include <wrl.h>
#include <WebView2.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <memory>
#include <string>
#include "../../desktop/episode_web_policy.h"

namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using Channel = flutter::MethodChannel<Value>;

std::string Field(const Map& args, const char* key) {
  auto it = args.find(Value(key));
  auto* field = it == args.end() ? nullptr : std::get_if<std::string>(&it->second);
  return field ? *field : "";
}

int Coord(const Map& args, const char* key) {
  auto it = args.find(Value(key));
  auto* field = it == args.end() ? nullptr : std::get_if<int32_t>(&it->second);
  return field ? std::clamp(*field, 0, 65535) : 0;
}

std::wstring Wide(const std::string& value) {
  const int n = static_cast<int>(value.size());
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), n, nullptr, 0);
  std::wstring text(size, L'\0');
  if (size) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), n, text.data(), size);
  return text;
}
}  // namespace

// Child HWND composited by WebView2. No screenshot capture, texture uploads
// or render timers. Late COM callbacks own only a weak pointer and attempt ID.
class EpisodeWeb : public std::enable_shared_from_this<EpisodeWeb> {
 public:
  EpisodeWeb(flutter::BinaryMessenger* messenger, HWND parent)
      : parent_(parent), channel_(messenger, "sameeri/episode_web",
          &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, auto reply) {
      auto args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
      reply->Success(Value(args && Handle(call.method_name(), *args)));
    });
  }

  ~EpisodeWeb() {
    channel_.SetMethodCallHandler(nullptr);
    Close();
  }

 private:
  HWND parent_;
  Channel channel_;
  std::string id_;
  std::wstring prefix_, url_;
  bool observe_site_ = false;
  bool visible_ = true;
  RECT bounds_{0,0,1,1};
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> web_;

  void Close() {
    id_.clear();
    if (controller_) controller_->Close();
    web_.Reset();
    controller_.Reset();
  }

  void Notify(const char* kind, const std::string& data = "") {
    if (id_.empty()) return;
    channel_.InvokeMethod("event", std::make_unique<Value>(Map{
        {Value("id"), Value(id_)}, {Value("kind"), Value(kind)}, {Value("data"), Value(data)}}));
  }

  void SetVisible() {
    if (!controller_) return;
    controller_->put_Bounds(bounds_);
    controller_->put_IsVisible(visible_ ? TRUE : FALSE);
    ComPtr<ICoreWebView2_8> audio;
    if (SUCCEEDED(web_.As(&audio))) audio->put_IsMuted(visible_ ? FALSE : TRUE);
  }

  // The creation script can miss a player inserted after an iframe has
  // loaded. Observe exactly one child level below the selector. Never keep
  // frame references alive or register a host object on an untrusted page.
  void ObserveFrame(ICoreWebView2FrameCreatedEventArgs* args, bool nested) {
    ComPtr<ICoreWebView2Frame> frame;
    if (!args || FAILED(args->get_Frame(&frame)) || !frame) return;
    const auto weak = weak_from_this();
    const auto id = id_;
    EventRegistrationToken token{};
    if (!nested) {
      ComPtr<ICoreWebView2Frame7> selector;
      if (SUCCEEDED(frame.As(&selector))) {
        selector->add_FrameCreated(Callback<ICoreWebView2FrameChildFrameCreatedEventHandler>(
            [weak, id](ICoreWebView2Frame*, ICoreWebView2FrameCreatedEventArgs* child) -> HRESULT {
              if (auto owner = weak.lock(); owner && owner->id_ == id) owner->ObserveFrame(child, true);
              return S_OK;
            }).Get(), &token);
      }
    }
    ComPtr<ICoreWebView2Frame2> document;
    if (FAILED(frame.As(&document))) return;
    document->add_NavigationCompleted(Callback<ICoreWebView2FrameNavigationCompletedEventHandler>(
        [weak, id](ICoreWebView2Frame* sender, ICoreWebView2NavigationCompletedEventArgs*) -> HRESULT {
          auto owner = weak.lock();
          ComPtr<ICoreWebView2Frame2> loaded;
          if (owner && owner->id_ == id && sender && SUCCEEDED(sender->QueryInterface(IID_PPV_ARGS(&loaded)))) {
            // The script checks the document origin, frame depth and parent
            // before accepting any commands. Its setup is idempotent.
            loaded->ExecuteScript(Wide(episode_web::FrameScript()).c_str(),
                Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                    [](HRESULT, LPCWSTR) -> HRESULT { return S_OK; }).Get());
          }
          return S_OK;
        }).Get(), &token);
  }

  bool Attach(ICoreWebView2Controller* controller) {
    controller_ = controller;
    if (FAILED(controller_->get_CoreWebView2(&web_))) return false;
    ComPtr<ICoreWebView2Settings> settings;
    if (FAILED(web_->get_Settings(&settings))) return false;
    settings->put_AreDevToolsEnabled(FALSE);
    settings->put_AreDefaultScriptDialogsEnabled(FALSE);
    settings->put_AreDefaultContextMenusEnabled(FALSE);
    settings->put_IsStatusBarEnabled(FALSE);
    settings->put_IsWebMessageEnabled(FALSE);
    settings->put_AreHostObjectsAllowed(FALSE);
    ComPtr<ICoreWebView2Settings3> shortcuts;
    if (SUCCEEDED(settings.As(&shortcuts))) shortcuts->put_AreBrowserAcceleratorKeysEnabled(FALSE);
    ComPtr<ICoreWebView2Settings4> autofill;
    if (SUCCEEDED(settings.As(&autofill))) {
      autofill->put_IsPasswordAutosaveEnabled(FALSE);
      autofill->put_IsGeneralAutofillEnabled(FALSE);
    }
    EventRegistrationToken token{};
    const auto weak = weak_from_this();
    const auto id = id_;
    ComPtr<ICoreWebView2_8> audio;
    if (SUCCEEDED(web_.As(&audio))) {
      audio->add_IsDocumentPlayingAudioChanged(
          Callback<ICoreWebView2IsDocumentPlayingAudioChangedEventHandler>(
              [weak, id](ICoreWebView2*, IUnknown*) -> HRESULT {
                auto self = weak.lock();
                ComPtr<ICoreWebView2_8> current;
                BOOL playing = FALSE;
                if (self && self->id_ == id && SUCCEEDED(self->web_.As(&current)) &&
                    SUCCEEDED(current->get_IsDocumentPlayingAudio(&playing)) && playing) {
                  self->Notify("audio");
                }
                return S_OK;
              }).Get(), &token);
    }
    if (FAILED(web_->add_NewWindowRequested(Callback<ICoreWebView2NewWindowRequestedEventHandler>(
        [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
          return args->put_Handled(TRUE);
        }).Get(), &token))) return false;
    if (FAILED(web_->add_PermissionRequested(Callback<ICoreWebView2PermissionRequestedEventHandler>(
        [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
          return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
        }).Get(), &token))) return false;
    ComPtr<ICoreWebView2_4> web4;
    if (FAILED(web_.As(&web4)) ||
        FAILED(web4->add_DownloadStarting(Callback<ICoreWebView2DownloadStartingEventHandler>(
        [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) -> HRESULT {
          args->put_Handled(TRUE);
          return args->put_Cancel(TRUE);
        }).Get(), &token))) return false;
    if (FAILED(web_->add_NavigationStarting(Callback<ICoreWebView2NavigationStartingEventHandler>(
        [weak, id](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
          auto self = weak.lock();
          LPWSTR location = nullptr;
          args->get_Uri(&location);
          bool allow = self && self->id_ == id && location &&
              episode_web::Allowed(self->prefix_, std::wstring(location));
          CoTaskMemFree(location);
          if (allow) self->Notify("navigation");
          if (!allow) {
            args->put_Cancel(TRUE);
            if (self && self->id_ == id) self->Notify("blocked");
          }
          return S_OK;
        }).Get(), &token))) return false;
    web_->add_NavigationCompleted(Callback<ICoreWebView2NavigationCompletedEventHandler>(
        [weak, id](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
          auto self = weak.lock();
          if (self && self->id_ == id) {
            BOOL ok = FALSE;
            args->get_IsSuccess(&ok);
            COREWEBVIEW2_WEB_ERROR_STATUS error{};
            args->get_WebErrorStatus(&error);
            if (ok || error != COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
              int status = 0;
              ComPtr<ICoreWebView2NavigationCompletedEventArgs2> details;
              if (SUCCEEDED(args->QueryInterface(IID_PPV_ARGS(&details)))) {
                details->get_HttpStatusCode(&status);
              }
              self->Notify(ok || status >= 400 ? "ready" : "failed", std::to_string(status));
            }
          }
          return S_OK;
        }).Get(), &token);
    web_->add_ProcessFailed(Callback<ICoreWebView2ProcessFailedEventHandler>(
        [weak, id](ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs*) -> HRESULT {
          if (auto self = weak.lock(); self && self->id_ == id) self->Notify("failed");
          return S_OK;
        }).Get(), &token);
    SetVisible();
    if (observe_site_) {
      web4->add_FrameCreated(Callback<ICoreWebView2FrameCreatedEventHandler>(
          [weak, id](ICoreWebView2*, ICoreWebView2FrameCreatedEventArgs* args) -> HRESULT {
            if (auto owner = weak.lock(); owner && owner->id_ == id) owner->ObserveFrame(args, false);
            return S_OK;
          }).Get(), &token);
      const auto script = Wide(episode_web::FrameScript());
      const auto installed = Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
          [weak, id](HRESULT, LPCWSTR) -> HRESULT {
            auto owner = weak.lock();
            if (owner && owner->id_ == id && FAILED(owner->web_->Navigate(owner->url_.c_str()))) {
              owner->Notify("failed");
            }
            return S_OK;
          });
      if (SUCCEEDED(web_->AddScriptToExecuteOnDocumentCreated(script.c_str(), installed.Get()))) return true;
    }
    return SUCCEEDED(web_->Navigate(url_.c_str()));
  }

  bool Open(const Map& args) {
    Close();
    id_ = Field(args, "id");
    const auto prefix = Field(args, "prefix");
    prefix_ = Wide(prefix);
    observe_site_ = episode_web::ObservedSite(prefix);
    url_ = Wide(Field(args, "url"));
    const auto path = Wide(Field(args, "profile"));
    if (id_.empty() || path.empty() || !episode_web::Allowed(prefix_, url_)) return false;
    visible_ = true;
    const auto id = id_;
    const auto weak = weak_from_this();
    const bool temporary = Field(args, "mode") != "persistent";
    auto envReady = Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
        [weak, id, temporary](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
          auto self = weak.lock();
          if (!self || self->id_ != id) return S_OK;
          ComPtr<ICoreWebView2Environment10> modern;
          ComPtr<ICoreWebView2ControllerOptions> options;
          auto ready = Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
              [weak, id](HRESULT status, ICoreWebView2Controller* controller) -> HRESULT {
                auto current = weak.lock();
                if (!current || current->id_ != id) {
                  if (controller) controller->Close();
                } else if (FAILED(status) || !controller || !current->Attach(controller)) {
                  current->Notify("failed");
                }
                return S_OK;
              });
          if (FAILED(hr) || !env || FAILED(env->QueryInterface(IID_PPV_ARGS(&modern))) ||
              FAILED(modern->CreateCoreWebView2ControllerOptions(&options)) ||
              FAILED(options->put_IsInPrivateModeEnabled(temporary ? TRUE : FALSE)) ||
              FAILED(modern->CreateCoreWebView2ControllerWithOptions(self->parent_, options.Get(), ready.Get()))) {
            self->Notify("failed");
          }
          return S_OK;
        });
    return SUCCEEDED(CreateCoreWebView2EnvironmentWithOptions(nullptr, path.c_str(), nullptr, envReady.Get()));
  }

  bool Handle(const std::string& method, const Map& args) {
    if (method == "open") return Open(args);
    if (id_.empty() || id_ != Field(args, "id")) return false;
    if (method == "close") {
      Close();
    } else if (method == "bounds") {
      const int x = Coord(args, "x"), y = Coord(args, "y");
      bounds_ = RECT{x, y, x + Coord(args, "w"), y + Coord(args, "h")};
      if (controller_) controller_->put_Bounds(bounds_);
    } else if (method == "hide" || method == "show") {
      visible_ = method == "show";
      if (web_ && !visible_) web_->ExecuteScript(Wide(episode_web::kHide).c_str(), nullptr);
      ComPtr<ICoreWebView2_3> lifecycle;
      if (visible_ && web_ && SUCCEEDED(web_.As(&lifecycle))) lifecycle->Resume();
      SetVisible();
      if (web_ && visible_) web_->ExecuteScript(Wide(episode_web::kShow).c_str(), nullptr);
    } else if (method == "suspend" && web_ && !visible_) {
      ComPtr<ICoreWebView2_3> lifecycle;
      if (FAILED(web_.As(&lifecycle))) return false;
      const auto weak = weak_from_this();
      const auto id = id_;
      // A show may race the asynchronous suspension. Never resume a later page.
      return SUCCEEDED(lifecycle->TrySuspend(
          Callback<ICoreWebView2TrySuspendCompletedHandler>(
              [weak, id](HRESULT result, BOOL suspended) -> HRESULT {
                auto self = weak.lock();
                ComPtr<ICoreWebView2_3> current;
                if (SUCCEEDED(result) && suspended && self && self->id_ == id &&
                    self->visible_ && self->web_ && SUCCEEDED(self->web_.As(&current))) {
                  current->Resume();
                  self->web_->ExecuteScript(Wide(episode_web::kShow).c_str(), nullptr);
                }
                return S_OK;
              }).Get()));
    } else if (method == "back" && web_) {
      BOOL can = FALSE;
      return SUCCEEDED(web_->get_CanGoBack(&can)) && can && SUCCEEDED(web_->GoBack());
    } else if (method == "reload" && web_) {
      return SUCCEEDED(web_->Reload());
    } else if (method == "server" && web_) {
      const auto script = Wide(episode_web::PickServer(Coord(args, "server")));
      return SUCCEEDED(web_->ExecuteScript(script.c_str(), nullptr));
    } else if (method == "sample" && web_) {
      const auto id = id_;
      const auto weak = weak_from_this();
      return SUCCEEDED(web_->ExecuteScript(Wide(episode_web::kSample).c_str(),
          Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
              [weak, id](HRESULT hr, LPCWSTR json) -> HRESULT {
                auto self = weak.lock();
                if (self && self->id_ == id && SUCCEEDED(hr) && json && wcslen(json) <= 128) {
                  std::wstring text(json);
                  if (text.find_first_not_of(L"[]0123456789,- ") == std::wstring::npos) {
                    std::string ascii;
                    ascii.reserve(text.size());
                    for (const wchar_t ch : text) ascii.push_back(static_cast<char>(ch));
                    self->Notify("sample", ascii);
                  }
                }
                return S_OK;
              }).Get()));
    } else {
      return false;
    }
    return true;
  }
};

std::shared_ptr<EpisodeWeb> RegisterEpisodeWeb(flutter::BinaryMessenger* messenger, HWND parent) {
  return std::make_shared<EpisodeWeb>(messenger, parent);
}
