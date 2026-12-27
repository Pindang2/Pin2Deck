#include "image_clipboard.h"

#include <shellapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

#include "utils.h"

namespace {

using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
constexpr size_t kMaxClipboardBytes = 16 * 1024 * 1024;

class ClipboardScope {
 public:
  explicit ClipboardScope(HWND window) : open_(OpenClipboard(window) != FALSE) {}
  ~ClipboardScope() {
    if (open_) CloseClipboard();
  }
  bool is_open() const { return open_; }

 private:
  bool open_;
};

std::vector<uint8_t> CopyGlobalBytes(HGLOBAL data) {
  const size_t size = GlobalSize(data);
  if (size == 0 || size > kMaxClipboardBytes) return {};
  const auto* start = static_cast<const uint8_t*>(GlobalLock(data));
  if (!start) return {};
  std::vector<uint8_t> bytes(start, start + size);
  GlobalUnlock(data);
  return bytes;
}

std::vector<uint8_t> EncodeClipboardBitmap() {
  const auto handle = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  if (!handle) return {};
  BITMAP bitmap{};
  if (!GetObjectW(handle, sizeof(bitmap), &bitmap) || bitmap.bmWidth <= 0 ||
      bitmap.bmHeight <= 0 ||
      static_cast<uint64_t>(bitmap.bmWidth) * bitmap.bmHeight > 32000000) {
    return {};
  }
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmap> source;
  ComPtr<IStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateBitmapFromHBITMAP(handle, nullptr,
                                            WICBitmapIgnoreAlpha, &source)) ||
      FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->WriteSource(source.Get(), nullptr)) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return {};
  }
  STATSTG info{};
  if (FAILED(stream->Stat(&info, STATFLAG_NONAME)) ||
      info.cbSize.QuadPart == 0 || info.cbSize.QuadPart > kMaxClipboardBytes ||
      FAILED(stream->Seek(LARGE_INTEGER{}, STREAM_SEEK_SET, nullptr))) {
    return {};
  }
  const auto size = static_cast<ULONG>(info.cbSize.QuadPart);
  std::vector<uint8_t> bytes(size);
  ULONG read = 0;
  if (FAILED(stream->Read(bytes.data(), size, &read)) || read != size) return {};
  return bytes;
}

}  // namespace

flutter::EncodableValue ReadImageClipboard(HWND window) {
  ClipboardScope clipboard(window);
  if (!clipboard.is_open()) return Value();
  for (const auto& [name, is_svg] : {
           std::pair{L"image/svg+xml", true}, std::pair{L"SVG", true},
           std::pair{L"PNG", false}, std::pair{L"image/png", false}}) {
    const UINT format = RegisterClipboardFormatW(name);
    auto bytes = CopyGlobalBytes(GetClipboardData(format));
    if (is_svg) {
      while (!bytes.empty() && bytes.back() == 0) bytes.pop_back();
    }
    if (!bytes.empty()) {
      return Value(flutter::EncodableMap{
          {Value("bytes"), Value(std::move(bytes))},
          {Value("svg"), Value(is_svg)},
      });
    }
  }

  if (const auto files = static_cast<HDROP>(GetClipboardData(CF_HDROP))) {
    flutter::EncodableList paths;
    for (auto& path : PathsFromFileDrop(files)) paths.emplace_back(std::move(path));
    if (!paths.empty()) {
      return Value(flutter::EncodableMap{{Value("paths"), Value(std::move(paths))}});
    }
  }

  auto png = EncodeClipboardBitmap();
  return png.empty()
      ? Value()
      : Value(flutter::EncodableMap{{Value("bytes"), Value(std::move(png))}});
}
