#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "captcha_ocr.h"
#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  static constexpr UINT kWake = WM_APP + 1;
  FlutterWindow(const flutter::DartProject& project, bool launch_mini);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  using Value = flutter::EncodableValue;
  struct MiniOptions {
    std::string layout = "card";
    bool expanded = false;
    bool topmost = false;
    double opacity = 1.0;
    bool pass_through = false;
    bool locked = false;
    bool snap = false;
    bool auto_hide = false;
    int radius = 0;
    bool blur = false;
    bool embed = false;
  };

  void HandleCall(const flutter::MethodCall<Value>& call,
                  std::unique_ptr<flutter::MethodResult<Value>> result);
  void HandleNativeCall(const flutter::MethodCall<Value>& call,
                        std::unique_ptr<flutter::MethodResult<Value>> result);
  void CompleteOcr(int id);
  void Notify(const char* method);
  void UpdateTray(bool add);
  void TrayMenu();
  void SetMode(bool mini, const MiniOptions& options);
  void ApplyTransparency();
  void UpdateCorners(UINT dpi);
  void CheckFullscreen();
  void WakeMain();
  void ReadPlacement();
  void CaptureBounds();
  void SavePlacement();
  void RestoreBounds(const RECT* suggested = nullptr, UINT dpi = 0);
  void Reveal();

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  std::unique_ptr<flutter::MethodChannel<Value>> native_channel_;
  std::unique_ptr<CaptchaOcr> captcha_ocr_;
  struct OcrJob {
    std::string text;
    std::string error;
    bool ok = false;
  };
  struct PendingOcr {
    std::shared_ptr<OcrJob> job;
    std::unique_ptr<flutter::MethodResult<Value>> result;
  };
  std::mutex ocr_mutex_;
  std::map<int, PendingOcr> ocr_pending_;
  std::vector<std::thread> ocr_threads_;
  std::atomic<int> ocr_running_{0};
  int next_ocr_id_ = 1;
  const bool launch_mini_;
  bool ready_ = false;
  bool wake_pending_ = false;
  bool close_to_tray_ = false;
  bool tray_added_ = false;
  bool hotkey_registered_ = false;
  bool tray_topmost_ = false;
  bool tray_pass_through_ = false;
  bool tray_startup_ = false;
  std::wstring tray_summary_;
  bool mini_ = false;
  MiniOptions options_;
  bool auto_hidden_ = false;
  bool rounded_ = false;
  UINT_PTR fullscreen_timer_ = 0;
  bool maximized_ = false;
  bool positioning_ = false;
  UINT taskbar_created_ = 0;
  // Screen coordinates can be negative. Sizes are stored in logical pixels.
  POINT main_origin_{80, 60};
  POINT mini_origin_{120, 100};
  SIZE main_size_{1280, 800};
  std::wstring placement_path_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
