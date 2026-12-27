#ifndef RUNNER_NANO_WEBVIEW_H_
#define RUNNER_NANO_WEBVIEW_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>

class NanoWebViews {
 public:
  NanoWebViews(HWND window, flutter::BinaryMessenger* messenger);
  ~NanoWebViews();

 private:
  class Bridge;
  std::unique_ptr<Bridge> bridge_;
};

#endif  // RUNNER_NANO_WEBVIEW_H_
