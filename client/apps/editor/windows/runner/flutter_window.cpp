#include "flutter_window.h"

#include <ole2.h>
#include <shellapi.h>
#include <wincrypt.h>

#include <functional>
#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "image_clipboard.h"
#include "utils.h"

namespace {

void UnprotectAuthKey(const flutter::EncodableValue* argument,
                      flutter::MethodResult<flutter::EncodableValue>& result) {
  const auto* bytes = argument ? std::get_if<std::vector<uint8_t>>(argument) : nullptr;
  if (!bytes || bytes->empty() || bytes->size() > 8192) {
    result.Error("invalid-identity-key");
    return;
  }
  DATA_BLOB input{static_cast<DWORD>(bytes->size()),
                  const_cast<BYTE*>(bytes->data())};
  DATA_BLOB output{};
  if (!CryptUnprotectData(&input, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &output)) {
    result.Error("identity-key-unavailable");
    return;
  }
  std::string key;
  if (output.cbData == 43) {
    key.assign(reinterpret_cast<const char*>(output.pbData), output.cbData);
  }
  SecureZeroMemory(output.pbData, output.cbData);
  LocalFree(output.pbData);
  if (key.empty()) {
    result.Error("invalid-identity-key");
  } else {
    result.Success(flutter::EncodableValue(key));
    SecureZeroMemory(key.data(), key.size());
  }
}

COLORREF ToColorRef(int32_t color) {
  return RGB((color >> 16) & 0xff, (color >> 8) & 0xff, color & 0xff);
}

class FileDropTarget final : public IDropTarget {
 public:
  using OnDrop = std::function<void(POINT, flutter::EncodableList)>;

  FileDropTarget(HWND view, OnDrop on_drop)
      : view_(view), on_drop_(std::move(on_drop)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** object) override {
    if (!object) return E_POINTER;
    if (id == IID_IUnknown || id == IID_IDropTarget) {
      *object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG remaining = --references_;
    if (remaining == 0) delete this;
    return remaining;
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL,
                                      DWORD* effect) override {
    accepts_files_ = data && data->QueryGetData(&format_) == S_OK;
    *effect = accepts_files_ ? *effect & DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    *effect = accepts_files_ ? *effect & DROPEFFECT_COPY : DROPEFFECT_NONE;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    accepts_files_ = false;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL screen,
                                 DWORD* effect) override {
    const bool can_copy = (*effect & DROPEFFECT_COPY) != 0;
    accepts_files_ = false;
    *effect = DROPEFFECT_NONE;
    POINT point{screen.x, screen.y};
    if (!can_copy || !data || !ScreenToClient(view_, &point)) return S_OK;

    STGMEDIUM storage{};
    if (FAILED(data->GetData(&format_, &storage))) return S_OK;
    const auto drop = reinterpret_cast<HDROP>(storage.hGlobal);
    flutter::EncodableList files;
    for (auto& path : PathsFromFileDrop(drop)) files.emplace_back(std::move(path));
    ReleaseStgMedium(&storage);
    if (!files.empty()) {
      *effect = DROPEFFECT_COPY;
      on_drop_(point, std::move(files));
    }
    return S_OK;
  }

 private:
  HWND view_;
  OnDrop on_drop_;
  FORMATETC format_{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  ULONG references_ = 1;
  bool accepts_files_ = false;
};

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool nano_renderer)
    : project_(project), nano_renderer_(nano_renderer) {}

FlutterWindow::~FlutterWindow() {}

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
  const HWND view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(view);
  if (nano_renderer_) {
    nano_webviews_ = std::make_unique<NanoWebViews>(
        view, flutter_controller_->engine()->messenger());
    flutter_controller_->ForceRedraw();
    return true;
  }
  RegisterPlugins(flutter_controller_->engine());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "pin2deck/editor-window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "appVersion") {
      result->Success(flutter::EncodableValue(std::string(FLUTTER_VERSION)));
      return;
    }
    if (call.method_name() == "unprotectAuthKey") {
      UnprotectAuthKey(call.arguments(), *result);
      return;
    }
    if (call.method_name() == "clipboardSequence") {
      result->Success(flutter::EncodableValue(
          static_cast<int64_t>(GetClipboardSequenceNumber())));
      return;
    }
    if (call.method_name() == "readImageClipboard") {
      result->Success(ReadImageClipboard(GetHandle()));
      return;
    }
    if (call.method_name() != "setTitleBarTheme") {
      result->NotImplemented();
      return;
    }
    const auto* arguments = call.arguments();
    if (!arguments || arguments->IsNull()) {
      SetTitleBarTheme(std::nullopt);
      result->Success();
      return;
    }
    if (const auto* values = std::get_if<flutter::EncodableList>(arguments);
        values && values->size() == 3) {
      const auto* dark = std::get_if<bool>(&(*values)[0]);
      const auto* background = std::get_if<int32_t>(&(*values)[1]);
      const auto* foreground = std::get_if<int32_t>(&(*values)[2]);
      if (dark && background && foreground) {
        SetTitleBarTheme(TitleBarTheme{*dark, ToColorRef(*background),
                                       ToColorRef(*foreground)});
        result->Success();
        return;
      }
    }
    result->Error("invalid-theme");
  });

  auto* drop_target = new FileDropTarget(view, [this](POINT point, auto files) {
    if (!window_channel_) return;
    using Value = flutter::EncodableValue;
    window_channel_->InvokeMethod(
        "dropFiles", std::make_unique<Value>(flutter::EncodableMap{
                         {Value("x"), Value(static_cast<int32_t>(point.x))},
                         {Value("y"), Value(static_cast<int32_t>(point.y))},
                         {Value("paths"), Value(std::move(files))},
                     }));
  });
  if (SUCCEEDED(RegisterDragDrop(view, drop_target))) {
    file_drop_window_ = view;
  }
  drop_target->Release();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  nano_webviews_.reset();
  if (file_drop_window_) {
    RevokeDragDrop(file_drop_window_);
    file_drop_window_ = nullptr;
  }
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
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
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
