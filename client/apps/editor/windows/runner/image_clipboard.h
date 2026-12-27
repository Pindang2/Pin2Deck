#ifndef RUNNER_IMAGE_CLIPBOARD_H_
#define RUNNER_IMAGE_CLIPBOARD_H_

#include <flutter/encodable_value.h>
#include <windows.h>

flutter::EncodableValue ReadImageClipboard(HWND window);

#endif  // RUNNER_IMAGE_CLIPBOARD_H_
