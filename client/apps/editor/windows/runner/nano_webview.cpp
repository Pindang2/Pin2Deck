#include "nano_webview.h"

#include <WebView2.h>
#include <dcomp.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlwapi.h>
#include <wrl.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <map>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Args = flutter::EncodableMap;
using Reply = flutter::MethodResult<Value>;
using CallbackReply = std::unique_ptr<Reply>;
using Clock = std::chrono::steady_clock;

constexpr wchar_t kEditableTapObserver[] = LR"js(
(() => {
  const textTypes = new Set(['text', 'search', 'email', 'password', 'tel', 'url', 'number']);
  function isTextControl(node) {
    return (node instanceof HTMLTextAreaElement ||
            (node instanceof HTMLInputElement && textTypes.has(node.type))) &&
           !node.readOnly && !node.matches(':disabled');
  }
  const notify = () => window.chrome?.webview?.postMessage('nano-editable-tap');
  window.addEventListener('click', (event) => {
    if (!event.isTrusted) return;
    for (const node of event.composedPath()) {
      if (!(node instanceof HTMLElement)) continue;
      if (node.closest('button, select') || node.matches('[contenteditable="false"]')) return;
      if (node instanceof HTMLInputElement || node instanceof HTMLTextAreaElement) {
        if (isTextControl(node)) notify();
        return;
      }
      if ((node instanceof HTMLLabelElement && isTextControl(node.control)) ||
          node.isContentEditable) {
        notify();
        return;
      }
    }
  }, true);
})();
)js";

template <typename T>
const T* Get(const Args& args, const char* name) {
  const auto entry = args.find(Value(name));
  return entry == args.end() ? nullptr : std::get_if<T>(&entry->second);
}

std::wstring Wide(const std::string& value) {
  const auto length = static_cast<int>(value.size());
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                      value.data(), length, nullptr, 0);
  std::wstring result(size, L'\0');
  if (size > 0) {
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), length,
                        result.data(), size);
  }
  return result;
}

bool WebAddress(const wchar_t* uri) {
  return uri && (_wcsnicmp(uri, L"https://", 8) == 0 ||
                 _wcsnicmp(uri, L"http://", 7) == 0);
}

bool AllowedOrigin(const wchar_t* uri, const std::wstring& origin) {
  if (!WebAddress(uri)) return false;
  if (origin.empty()) return true;
  if (_wcsnicmp(uri, origin.c_str(), origin.size()) != 0) return false;
  const wchar_t delimiter = uri[origin.size()];
  return delimiter == L'/' || delimiter == L'?' || delimiter == L'#' ||
         delimiter == L'\0';
}

std::wstring ReadEnvironment(const wchar_t* name) {
  const DWORD size = GetEnvironmentVariableW(name, nullptr, 0);
  std::wstring base(size, L'\0');
  if (size == 0 || GetEnvironmentVariableW(name, base.data(), size) != size - 1) {
    return {};
  }
  base.resize(size - 1);
  return base;
}

std::wstring ProfileDirectory() {
  // Each renderer is in a separate Windows job. Give its browser processes
  // a separate profile so one Nano disconnect cannot close another's page.
  auto profile = ReadEnvironment(L"PIN2DECK_NANO_WEBVIEW_PROFILE");
  if (!profile.empty()) return profile;
  const auto base = ReadEnvironment(L"LOCALAPPDATA");
  if (base.empty()) return {};
  return base + L"\\Pin2Deck\\NanoWebView-" + std::to_wstring(GetCurrentProcessId());
}

struct ViewOptions {
  std::wstring url;
  std::wstring origin;
  bool transparent;
  int32_t zoom;
  int32_t width;
  int32_t height;
};

class View final : public std::enable_shared_from_this<View> {
 public:
  View(HWND window, IDCompositionDevice* device, IDCompositionVisual* root,
       ViewOptions options, std::function<void()> keyboard_notice)
      : window_(window), device_(device), root_(root),
        options_(std::move(options)),
        keyboard_notice_(std::move(keyboard_notice)) {}

  ~View() { Close(); }

  void Open(CallbackReply reply) {
    open_ = std::move(reply);
    const auto profile = ProfileDirectory();
    if (profile.empty()) {
      FailOpen();
      return;
    }
    const auto weak = weak_from_this();
    const HRESULT started = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, profile.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [weak](HRESULT status, ICoreWebView2Environment* environment) {
              if (const auto view = weak.lock()) {
                view->CreateController(status, environment);
              }
              return S_OK;
            }).Get());
    if (FAILED(started)) FailOpen();
  }

  void Resize(int32_t width, int32_t height) {
    options_.width = width;
    options_.height = height;
    if (controller_) {
      controller_->put_Bounds(RECT{0, 0, width, height});
      device_->Commit();
    }
  }

  void Capture(CallbackReply reply) {
    if (failed_) {
      reply->Error("navigation-failed");
      return;
    }
    if (!webview_ || !has_content_ || capture_) {
      reply->Success();
      return;
    }
    ComPtr<IStream> stream;
    stream.Attach(SHCreateMemStream(nullptr, 0));
    if (!stream) {
      reply->Error("capture-failed");
      return;
    }
    capture_ = std::move(reply);
    const auto weak = weak_from_this();
    const auto navigation = navigation_;
    const HRESULT result = webview_->CapturePreview(
        COREWEBVIEW2_CAPTURE_PREVIEW_IMAGE_FORMAT_PNG, stream.Get(),
        Callback<ICoreWebView2CapturePreviewCompletedHandler>(
            [weak, stream, navigation](HRESULT status) {
              if (const auto view = weak.lock()) {
                view->CompleteCapture(navigation, status, stream.Get());
              }
              return S_OK;
            }).Get());
    if (FAILED(result)) CompleteCapture(navigation, result, stream.Get());
  }

  void Tap(double x, double y) {
    if (!composition_ || !has_content_) return;
    tap_deadline_ = Clock::now() + std::chrono::seconds(1);
    const POINT point = Location(x, y);
    composition_->SendMouseInput(COREWEBVIEW2_MOUSE_EVENT_KIND_MOVE,
                                 COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_NONE, 0, point);
    composition_->SendMouseInput(COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_DOWN,
                                 COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_LEFT_BUTTON, 0, point);
    composition_->SendMouseInput(COREWEBVIEW2_MOUSE_EVENT_KIND_LEFT_BUTTON_UP,
                                 COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_NONE, 0, point);
  }

  void Scroll(double x, double y, double dx, double dy) {
    if (!composition_ || !has_content_) return;
    const POINT point = Location(x, y);
    SendWheel(COREWEBVIEW2_MOUSE_EVENT_KIND_WHEEL, dy, point);
    SendWheel(COREWEBVIEW2_MOUSE_EVENT_KIND_HORIZONTAL_WHEEL, -dx, point);
  }

  void Close() {
    if (open_) std::exchange(open_, {})->Error("webview-closed");
    if (capture_) std::exchange(capture_, {})->Error("webview-closed");
    if (composition_) {
      composition_->put_RootVisualTarget(nullptr);
      composition_.Reset();
    }
    if (controller_) {
      controller_->Close();
      controller_.Reset();
    }
    webview_.Reset();
    if (visual_) {
      root_->RemoveVisual(visual_.Get());
      device_->Commit();
      visual_.Reset();
    }
  }

 private:
  void CreateController(HRESULT status, ICoreWebView2Environment* environment) {
    if (!open_) return;
    ComPtr<ICoreWebView2Environment3> env;
    if (FAILED(status) || !environment ||
        FAILED(environment->QueryInterface(IID_PPV_ARGS(&env)))) {
      FailOpen();
      return;
    }
    const auto weak = weak_from_this();
    const HRESULT started = env->CreateCoreWebView2CompositionController(
        window_,
        Callback<ICoreWebView2CreateCoreWebView2CompositionControllerCompletedHandler>(
            [weak](HRESULT result, ICoreWebView2CompositionController* controller) {
              if (const auto view = weak.lock()) view->Initialize(result, controller);
              return S_OK;
            }).Get());
    if (FAILED(started)) FailOpen();
  }

  void Initialize(HRESULT status, ICoreWebView2CompositionController* composition) {
    if (!open_) return;
    if (FAILED(status) || !composition) {
      FailOpen();
      return;
    }
    composition_ = composition;
    if (FAILED(composition_.As(&controller_)) ||
        FAILED(controller_->get_CoreWebView2(&webview_)) ||
        FAILED(device_->CreateVisual(&visual_)) ||
        FAILED(root_->AddVisual(visual_.Get(), TRUE, nullptr)) ||
        FAILED(composition_->put_RootVisualTarget(visual_.Get()))) {
      FailOpen();
      return;
    }

    ComPtr<ICoreWebView2Controller3> sizing;
    if (SUCCEEDED(controller_.As(&sizing))) {
      sizing->put_ShouldDetectMonitorScaleChanges(FALSE);
      sizing->put_RasterizationScale(1.0);
    }
    ComPtr<ICoreWebView2Controller2> background;
    if (SUCCEEDED(controller_.As(&background))) {
      const BYTE alpha = options_.transparent ? 0 : 255;
      background->put_DefaultBackgroundColor(COREWEBVIEW2_COLOR{alpha, 255, 255, 255});
    }
    Resize(options_.width, options_.height);
    controller_->put_ZoomFactor(options_.zoom / 100.0);
    controller_->put_IsVisible(TRUE);

    if (!ObserveDocumentRequests()) {
      FailOpen();
      return;
    }
    ObserveNavigation();
    RestrictHiddenUi();
    ObserveEditableTaps();
    const auto weak = weak_from_this();
    const HRESULT registered = webview_->AddScriptToExecuteOnDocumentCreated(
        kEditableTapObserver,
        Callback<ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler>(
            [weak](HRESULT, LPCWSTR) {
              if (const auto view = weak.lock()) view->Navigate();
              return S_OK;
            }).Get());
    if (FAILED(registered)) Navigate();
  }

  void Navigate() {
    if (!open_) return;
    if (FAILED(webview_->Navigate(options_.url.c_str()))) {
      FailOpen();
      return;
    }
    std::exchange(open_, {})->Success();
  }

  void ObserveEditableTaps() {
    const auto weak = weak_from_this();
    EventRegistrationToken token{};
    webview_->add_WebMessageReceived(
        Callback<ICoreWebView2WebMessageReceivedEventHandler>(
            [weak](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args) {
              if (const auto view = weak.lock()) view->OnEditableTap(args);
              return S_OK;
            }).Get(), &token);
    ComPtr<ICoreWebView2_4> frames;
    if (SUCCEEDED(webview_.As(&frames))) {
      frames->add_FrameCreated(
          Callback<ICoreWebView2FrameCreatedEventHandler>(
              [weak](ICoreWebView2*, ICoreWebView2FrameCreatedEventArgs* args) {
                ComPtr<ICoreWebView2Frame> frame;
                ComPtr<ICoreWebView2Frame2> messages;
                if (SUCCEEDED(args->get_Frame(&frame)) && frame &&
                    SUCCEEDED(frame.As(&messages))) {
                  EventRegistrationToken frame_token{};
                  messages->add_WebMessageReceived(
                      Callback<ICoreWebView2FrameWebMessageReceivedEventHandler>(
                          [weak](ICoreWebView2Frame*,
                                 ICoreWebView2WebMessageReceivedEventArgs* message) {
                            if (const auto view = weak.lock()) {
                              view->OnEditableTap(message);
                            }
                            return S_OK;
                          }).Get(), &frame_token);
                }
                return S_OK;
              }).Get(), &token);
    }
  }

  void OnEditableTap(ICoreWebView2WebMessageReceivedEventArgs* args) {
    if (!controller_ || Clock::now() > tap_deadline_) return;
    LPWSTR message = nullptr;
    const bool editable = SUCCEEDED(args->TryGetWebMessageAsString(&message)) &&
                          message && std::wstring_view(message) == L"nano-editable-tap";
    CoTaskMemFree(message);
    if (editable) {
      tap_deadline_ = {};
      keyboard_notice_();
    }
  }

  bool ObserveDocumentRequests() {
    if (options_.origin.empty()) return true;
    ComPtr<ICoreWebView2_2> webview;
    ComPtr<ICoreWebView2Environment> environment;
    if (FAILED(webview_.As(&webview)) ||
        FAILED(webview->get_Environment(&environment)) ||
        FAILED(webview_->AddWebResourceRequestedFilter(
            L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT))) {
      return false;
    }
    const auto weak = weak_from_this();
    EventRegistrationToken token{};
    return SUCCEEDED(webview_->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [weak, environment](
                ICoreWebView2*,
                ICoreWebView2WebResourceRequestedEventArgs* args) {
              const auto view = weak.lock();
              if (!view) return S_OK;
              ComPtr<ICoreWebView2WebResourceRequest> request;
              LPWSTR uri = nullptr;
              if (SUCCEEDED(args->get_Request(&request)) && request) {
                request->get_Uri(&uri);
              }
              const bool allowed = AllowedOrigin(uri, view->options_.origin);
              CoTaskMemFree(uri);
              if (allowed) return S_OK;
              ComPtr<ICoreWebView2WebResourceResponse> response;
              const HRESULT status = environment->CreateWebResourceResponse(
                  nullptr, 403, L"Forbidden", L"", &response);
              return SUCCEEDED(status) ? args->put_Response(response.Get()) : status;
            }).Get(), &token));
  }

  void ObserveNavigation() {
    const auto weak = weak_from_this();
    EventRegistrationToken token{};
    webview_->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [weak](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) {
              LPWSTR uri = nullptr;
              args->get_Uri(&uri);
              const auto view = weak.lock();
              const bool allowed = view && AllowedOrigin(uri, view->options_.origin);
              CoTaskMemFree(uri);
              if (!allowed) {
                args->put_Cancel(TRUE);
                if (view && !view->has_content_) view->failed_ = true;
              } else {
                args->get_NavigationId(&view->navigation_);
                view->has_content_ = false;
                view->failed_ = false;
              }
              return S_OK;
            }).Get(), &token);
    webview_->add_ContentLoading(
        Callback<ICoreWebView2ContentLoadingEventHandler>(
            [weak](ICoreWebView2*, ICoreWebView2ContentLoadingEventArgs* args) {
              UINT64 id = 0;
              args->get_NavigationId(&id);
              if (const auto view = weak.lock(); view && view->navigation_ == id) {
                view->has_content_ = true;
              }
              return S_OK;
            }).Get(), &token);
    webview_->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [weak](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args) {
              UINT64 id = 0;
              args->get_NavigationId(&id);
              if (const auto view = weak.lock(); view && view->navigation_ == id) {
                BOOL success = FALSE;
                args->get_IsSuccess(&success);
                view->failed_ = !success;
              }
              return S_OK;
            }).Get(), &token);
  }

  void RestrictHiddenUi() {
    EventRegistrationToken token{};
    webview_->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) {
              return args->put_Handled(TRUE);
            }).Get(), &token);
    webview_->add_PermissionRequested(
        Callback<ICoreWebView2PermissionRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args) {
              return args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
            }).Get(), &token);
    ComPtr<ICoreWebView2Settings> settings;
    if (SUCCEEDED(webview_->get_Settings(&settings))) {
      settings->put_AreDefaultContextMenusEnabled(FALSE);
      settings->put_AreDefaultScriptDialogsEnabled(FALSE);
    }
    ComPtr<ICoreWebView2_4> downloads;
    if (SUCCEEDED(webview_.As(&downloads))) {
      downloads->add_DownloadStarting(
          Callback<ICoreWebView2DownloadStartingEventHandler>(
              [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* args) {
                return args->put_Cancel(TRUE);
              }).Get(), &token);
    }
    ComPtr<ICoreWebView2_8> audio;
    if (SUCCEEDED(webview_.As(&audio))) audio->put_IsMuted(TRUE);
  }

  POINT Location(double x, double y) const {
    return POINT{static_cast<LONG>(std::clamp(x, 0.0, options_.width - 1.0)),
                 static_cast<LONG>(std::clamp(y, 0.0, options_.height - 1.0))};
  }

  void SendWheel(COREWEBVIEW2_MOUSE_EVENT_KIND kind, double delta, POINT point) {
    const auto step = static_cast<int32_t>(std::clamp(delta * 4, -1200.0, 1200.0));
    if (step != 0) {
      composition_->SendMouseInput(kind, COREWEBVIEW2_MOUSE_EVENT_VIRTUAL_KEYS_NONE,
                                    static_cast<UINT32>(step), point);
    }
  }

  void CompleteCapture(UINT64 navigation, HRESULT status, IStream* stream) {
    if (!capture_) return;
    auto reply = std::move(capture_);
    if (navigation != navigation_ || FAILED(status)) {
      reply->Success();
      return;
    }
    STATSTG stat{};
    const LARGE_INTEGER start{};
    constexpr ULONGLONG max_bytes = 6 * 1024 * 1024;
    if (FAILED(stream->Stat(&stat, STATFLAG_NONAME)) ||
        stat.cbSize.QuadPart == 0 || stat.cbSize.QuadPart > max_bytes ||
        FAILED(stream->Seek(start, STREAM_SEEK_SET, nullptr))) {
      reply->Error("capture-failed");
      return;
    }
    std::vector<uint8_t> bytes(static_cast<size_t>(stat.cbSize.QuadPart));
    ULONG bytes_read = 0;
    if (FAILED(stream->Read(bytes.data(), static_cast<ULONG>(bytes.size()), &bytes_read)) ||
        bytes_read != bytes.size()) {
      reply->Error("capture-failed");
      return;
    }
    reply->Success(Value(std::move(bytes)));
  }

  void FailOpen() {
    if (open_) std::exchange(open_, {})->Error("webview-unavailable");
    Close();
  }

  const HWND window_;
  const ComPtr<IDCompositionDevice> device_;
  const ComPtr<IDCompositionVisual> root_;
  ViewOptions options_;
  const std::function<void()> keyboard_notice_;
  ComPtr<IDCompositionVisual> visual_;
  ComPtr<ICoreWebView2CompositionController> composition_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2> webview_;
  CallbackReply open_;
  CallbackReply capture_;
  UINT64 navigation_ = 0;
  Clock::time_point tap_deadline_{};
  bool has_content_ = false;
  bool failed_ = false;
};

bool ValidSize(const int32_t* width, const int32_t* height) {
  return width && height && *width > 0 && *width <= 1280 &&
         *height > 0 && *height <= 960;
}

}  // namespace

class NanoWebViews::Bridge {
 public:
  Bridge(HWND window, flutter::BinaryMessenger* messenger)
      : window_(window),
        channel_(messenger, "pin2deck/nano-webview",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler([this](const auto& call, auto result) {
      Handle(call, std::move(result));
    });
  }

  ~Bridge() {
    channel_.SetMethodCallHandler(nullptr);
    views_.clear();
  }

 private:
  bool EnsureSurface() {
    if (root_) return true;
    ComPtr<IDCompositionVisual> root;
    if (FAILED(DCompositionCreateDevice(nullptr, IID_PPV_ARGS(&device_))) ||
        FAILED(device_->CreateTargetForHwnd(window_, TRUE, &target_)) ||
        FAILED(device_->CreateVisual(&root)) ||
        FAILED(target_->SetRoot(root.Get())) ||
        FAILED(device_->Commit())) {
      target_.Reset();
      device_.Reset();
      return false;
    }
    root_ = std::move(root);
    return true;
  }

  void Handle(const flutter::MethodCall<Value>& call, CallbackReply reply) {
    const auto* args = std::get_if<Args>(call.arguments());
    const auto* id = args ? Get<int32_t>(*args, "id") : nullptr;
    if (!id) {
      reply->Error("invalid-webview");
      return;
    }
    const auto& method = call.method_name();
    if (method == "open") {
      const auto* url = Get<std::string>(*args, "url");
      const auto* origin = Get<std::string>(*args, "origin");
      const auto* transparent = Get<bool>(*args, "transparent");
      const auto* zoom = Get<int32_t>(*args, "zoom");
      const auto* width = Get<int32_t>(*args, "width");
      const auto* height = Get<int32_t>(*args, "height");
      const auto address = url && url->size() <= 8192 ? Wide(*url) : std::wstring{};
      const auto allowed = origin ? Wide(*origin) : std::wstring{};
      if ((origin && allowed.empty()) || !AllowedOrigin(address.c_str(), allowed) ||
          !transparent || !zoom || *zoom < 25 ||
          *zoom > 200 || !ValidSize(width, height)) {
        reply->Error("invalid-webview");
        return;
      }
      if (!EnsureSurface()) {
        reply->Error("webview-unavailable");
        return;
      }
      auto view = std::make_shared<View>(
          window_, device_.Get(), root_.Get(),
          ViewOptions{address, allowed, *transparent, *zoom, *width, *height},
          [this]() { channel_.InvokeMethod("keyboardUnavailable", nullptr); });
      views_[*id] = view;
      view->Open(std::move(reply));
      return;
    }
    if (method == "close") {
      views_.erase(*id);
      reply->Success();
      return;
    }
    const auto current = views_.find(*id);
    if (current == views_.end()) {
      reply->Error("webview-closed");
      return;
    }
    auto& view = *current->second;
    if (method == "capture") {
      view.Capture(std::move(reply));
      return;
    }
    if (method == "resize") {
      const auto* width = Get<int32_t>(*args, "width");
      const auto* height = Get<int32_t>(*args, "height");
      if (ValidSize(width, height)) view.Resize(*width, *height);
    } else if (method == "tap" || method == "scroll") {
      const auto* x = Get<double>(*args, "x");
      const auto* y = Get<double>(*args, "y");
      if (x && y && std::isfinite(*x) && std::isfinite(*y)) {
        if (method == "tap") {
          view.Tap(*x, *y);
        } else {
          const auto* dx = Get<double>(*args, "dx");
          const auto* dy = Get<double>(*args, "dy");
          if (dx && dy && std::isfinite(*dx) && std::isfinite(*dy)) {
            view.Scroll(*x, *y, *dx, *dy);
          }
        }
      }
    } else {
      reply->NotImplemented();
      return;
    }
    reply->Success();
  }

  const HWND window_;
  flutter::MethodChannel<Value> channel_;
  ComPtr<IDCompositionDevice> device_;
  ComPtr<IDCompositionTarget> target_;
  ComPtr<IDCompositionVisual> root_;
  std::map<int32_t, std::shared_ptr<View>> views_;
};

NanoWebViews::NanoWebViews(HWND window, flutter::BinaryMessenger* messenger)
    : bridge_(std::make_unique<Bridge>(window, messenger)) {}

NanoWebViews::~NanoWebViews() = default;

