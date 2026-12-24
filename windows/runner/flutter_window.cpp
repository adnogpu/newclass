#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <utility>
#include <variant>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTray = WM_APP + 2;
constexpr UINT kDrag = WM_APP + 3;
constexpr UINT kRecover = WM_APP + 4;
constexpr UINT kQuit = WM_APP + 5;
constexpr UINT kMiniMenu = WM_APP + 6;
constexpr UINT kOcrDone = WM_APP + 7;
constexpr int kWakeHotkey = 0x4e43;
constexpr UINT_PTR kFullscreenTimer = 0x4e43;
constexpr UINT_PTR kTrayIdleTimer = 0x4e44;
enum Command : UINT {
  kMain = 1, kMini, kPin, kPassThrough, kSync, kElectricity, kUpdate,
  kSettings, kStartup, kExit
};

struct Placement {
  DWORD version;
  POINT main_origin;
  POINT mini_origin;
  SIZE main_size;
  DWORD maximized;
};

template <typename T>
const T* Field(const flutter::EncodableMap& map, const char* name) {
  auto it = map.find(flutter::EncodableValue(name));
  return it == map.end() ? nullptr : std::get_if<T>(&it->second);
}

const bool* Flag(const flutter::EncodableMap& map, const char* name) {
  return Field<bool>(map, name);
}

// Dart supplies a public summary only. Never fall back to raw channel data.
std::wstring TraySummary(const std::string& text) {
  if (text.empty() || text == "NewClass" || text.size() > 256) return {};
  wchar_t buffer[80];
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
                                   static_cast<int>(text.size()), buffer,
                                   ARRAYSIZE(buffer));
  std::wstring summary(buffer, length);
  int digits = 0;
  for (wchar_t ch : summary) {
    digits = ch >= L'0' && ch <= L'9' ? digits + 1 : 0;
    if (digits >= 6 || ch < L' ' || ch == L'@' || ch == L'&' || ch == L'=' ||
        ch == L'/' || ch == L'\\') return {};
  }
  return summary;
}

LSTATUS SetStartup(bool enabled, bool mini) {
  constexpr wchar_t key[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
  if (!enabled) {
    LSTATUS status = RegDeleteKeyValueW(HKEY_CURRENT_USER, key, L"NewClass");
    return status == ERROR_FILE_NOT_FOUND ? ERROR_SUCCESS : status;
  }
  wchar_t path[32768];
  DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  if (!length) return GetLastError();
  if (length >= ARRAYSIZE(path)) return ERROR_INSUFFICIENT_BUFFER;
  std::wstring command = L"\"" + std::wstring(path, length) + L"\"";
  if (mini) command += L" --mini";
  return RegSetKeyValueW(HKEY_CURRENT_USER, key, L"NewClass", REG_SZ,
                         command.c_str(), static_cast<DWORD>(
                             (command.size() + 1) * sizeof(wchar_t)));
}

UINT MonitorDpi(HMONITOR monitor) {
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return dpi ? dpi : 96;
}

void SnapToWorkArea(RECT* rect, const RECT& work, UINT dpi) {
  const LONG distance = MulDiv(12, dpi, 96);
  auto offset = [distance](LONG near_edge, LONG far_edge) -> LONG {
    if (std::abs(near_edge) <= distance) return near_edge;
    if (std::abs(far_edge) <= distance) return far_edge;
    return 0;
  };
  OffsetRect(rect, offset(work.left - rect->left, work.right - rect->right),
             offset(work.top - rect->top, work.bottom - rect->bottom));
}

bool FullscreenOnMonitor(HWND hwnd) {
  HWND front = GetForegroundWindow();
  if (!front || front == hwnd || front == GetShellWindow() ||
      !IsWindowVisible(front) || IsIconic(front)) return false;
  DWORD process = 0;
  GetWindowThreadProcessId(front, &process);
  if (process == GetCurrentProcessId()) return false;
  wchar_t name[64]{};
  GetClassNameW(front, name, ARRAYSIZE(name));
  if (wcscmp(name, L"Progman") == 0 || wcscmp(name, L"WorkerW") == 0 ||
      wcscmp(name, L"Shell_TrayWnd") == 0) return false;

  // Compare the client area so a maximized window with borders is excluded.
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  RECT client{};
  POINT origin{};
  HMONITOR monitor = MonitorFromWindow(front, MONITOR_DEFAULTTONEAREST);
  if (!GetMonitorInfoW(monitor, &info) || !GetClientRect(front, &client) ||
      !ClientToScreen(front, &origin)) {
    return false;
  }
  OffsetRect(&client, origin.x, origin.y);
  const RECT& screen = info.rcMonitor;
  return client.left <= screen.left && client.top <= screen.top &&
         client.right >= screen.right && client.bottom >= screen.bottom;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool launch_mini)
    : project_(project), launch_mini_(launch_mini) {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  ReadPlacement();
  // Prepare the correct frame before the first Flutter surface is created.
  SetMode(launch_mini_, options_);
  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  auto* engine = flutter_controller_->engine();
  RegisterPlugins(engine);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  hotkey_registered_ = RegisterHotKey(GetHandle(), kWakeHotkey,
                                     MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                                     'N') != FALSE;
  channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      engine->messenger(), "newclass/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<Value>& call,
             std::unique_ptr<flutter::MethodResult<Value>> result) {
        HandleCall(call, std::move(result));
      });
  native_channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      engine->messenger(), "newclass/native",
      &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<Value>& call,
             std::unique_ptr<flutter::MethodResult<Value>> result) {
        HandleNativeCall(call, std::move(result));
      });
  captcha_ocr_ = std::make_unique<CaptchaOcr>();
  engine->SetNextFrameCallback([this]() {
    if (!IsWindowVisible(GetHandle()) && !auto_hidden_) {
      ShowWindow(GetHandle(), mini_ ? SW_SHOWNOACTIVATE
                                    : (maximized_ ? SW_SHOWMAXIMIZED : SW_SHOW));
      CheckFullscreen();
    }
  });
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  KillTimer(GetHandle(), kTrayIdleTimer);
  if (fullscreen_timer_) KillTimer(GetHandle(), fullscreen_timer_);
  if (hotkey_registered_) UnregisterHotKey(GetHandle(), kWakeHotkey);
  UpdateTray(false);
  if (native_channel_) native_channel_->SetMethodCallHandler(nullptr);
  native_channel_.reset();
  for (auto& thread : ocr_threads_) {
    if (thread.joinable()) thread.join();
  }
  ocr_threads_.clear();
  {
    std::lock_guard<std::mutex> lock(ocr_mutex_);
    ocr_pending_.clear();
  }
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  channel_.reset();
  captcha_ocr_.reset();
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

void FlutterWindow::HandleNativeCall(
    const flutter::MethodCall<Value>& call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  if (call.method_name() != "ocrCaptcha") {
    result->NotImplemented();
    return;
  }
  const auto* args = call.arguments()
                         ? std::get_if<flutter::EncodableMap>(call.arguments())
                         : nullptr;
  const auto* bytes = args ? Field<std::vector<uint8_t>>(*args, "bytes")
                           : nullptr;
  if (!bytes || bytes->empty() || bytes->size() > 4 * 1024 * 1024) {
    result->Error("invalid_args", "Expected captcha image bytes");
    return;
  }
  if (!captcha_ocr_) {
    result->Error("ocr_failed", "Captcha reader unavailable");
    return;
  }
  auto job = std::make_shared<OcrJob>();
  const int id = next_ocr_id_++;
  {
    std::lock_guard<std::mutex> lock(ocr_mutex_);
    ocr_pending_.emplace(id, PendingOcr{job, std::move(result)});
  }
  const HWND hwnd = GetHandle();
  CaptchaOcr* reader = captcha_ocr_.get();
  std::vector<uint8_t> image(*bytes);
  ocr_running_.fetch_add(1);
  ocr_threads_.emplace_back(
      [this, job, id, hwnd, reader, image = std::move(image)]() {
        job->ok = reader->Recognize(image, &job->text, &job->error);
        ocr_running_.fetch_sub(1);
        PostMessageW(hwnd, kOcrDone, static_cast<WPARAM>(id), 0);
      });
}

void FlutterWindow::CompleteOcr(int id) {
  PendingOcr pending;
  {
    std::lock_guard<std::mutex> lock(ocr_mutex_);
    auto it = ocr_pending_.find(id);
    if (it == ocr_pending_.end()) return;
    pending = std::move(it->second);
    ocr_pending_.erase(it);
  }
  if (pending.job->ok) {
    flutter::EncodableList texts;
    texts.emplace_back(pending.job->text);
    pending.result->Success(Value(texts));
  } else {
    pending.result->Error(
        "ocr_failed",
        pending.job->error.empty() ? "Captcha OCR failed" : pending.job->error);
  }
  if (ocr_running_.load() == 0) {
    for (auto& thread : ocr_threads_) {
      if (thread.joinable()) thread.join();
    }
    ocr_threads_.clear();
  }
}

void FlutterWindow::HandleCall(
    const flutter::MethodCall<Value>& call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const auto& method = call.method_name();
  if (method == "version") {
    result->Success(Value(FLUTTER_VERSION));
    return;
  }
  if (method == "ready") {
    ready_ = true;
    if (!tray_added_) UpdateTray(true);
    result->Success(Value(launch_mini_ && !wake_pending_));
    if (wake_pending_) {
      wake_pending_ = false;
      PostMessageW(GetHandle(), kWake, 0, 0);
    }
    return;
  }
  if (method == "miniMenu") {
    if (mini_) PostMessageW(GetHandle(), kMiniMenu, 0, 0);
    result->Success();
    return;
  }
  if (method == "drag") {
    // Start the modal Windows move loop after replying to the Dart call.
    if (!mini_ || !options_.locked) PostMessageW(GetHandle(), kDrag, 0, 0);
    result->Success();
    return;
  }
  if (method == "quit") {
    // Destroying the engine inside its own method handler is unsafe.
    if (PostMessageW(GetHandle(), kQuit, 0, 0)) {
      result->Success();
    } else {
      result->Error("quit", "Could not queue shutdown");
    }
    return;
  }
  if (method != "configure" && method != "mode" && method != "status") {
    result->NotImplemented();
    return;
  }
  auto* args = call.arguments()
                   ? std::get_if<flutter::EncodableMap>(call.arguments())
                   : nullptr;
  if (!args) {
    result->Error("invalid_args", "Expected a map of desktop settings");
    return;
  }
  if (method == "status") {
    if (auto text = Field<std::string>(*args, "summary")) {
      tray_summary_ = TraySummary(*text);
    }
    if (auto flag = Flag(*args, "topmost")) tray_topmost_ = *flag;
    if (auto flag = Flag(*args, "passThrough")) tray_pass_through_ = *flag;
    if (auto flag = Flag(*args, "startup")) tray_startup_ = *flag;
    if (ready_) UpdateTray(true);
  } else if (method == "configure") {
    if (auto close = Flag(*args, "closeToTray")) close_to_tray_ = *close;
    // Only an explicit startup change may touch the current user's Run key.
    if (auto startup = Flag(*args, "startup")) {
      auto mini = Flag(*args, "startupMini");
      if (*startup && !mini) {
        result->Error("invalid_args", "Expected startupMini");
        return;
      }
      LSTATUS status = SetStartup(*startup, mini && *mini);
      if (status != ERROR_SUCCESS) {
        result->Error("startup", "Windows error " + std::to_string(status));
        return;
      }
      tray_startup_ = *startup;
    }
  } else {
    auto mini = Flag(*args, "mini");
    auto expanded = Flag(*args, "expanded");
    auto topmost = Flag(*args, "topmost");
    if (!mini || !expanded || !topmost) {
      result->Error("invalid_args", "Expected mini, expanded and topmost");
      return;
    }
    MiniOptions next = options_;
    if (*mini) {
      next.expanded = *expanded;
      next.topmost = *topmost;
      if (auto layout = Field<std::string>(*args, "layout")) {
        next.layout = *layout == "bar" || *layout == "week" ? *layout : "card";
      }
      if (auto opacity = Field<double>(*args, "opacity")) {
        if (std::isfinite(*opacity)) next.opacity = std::clamp(*opacity, 0.4, 1.0);
      }
      if (auto radius = Field<int32_t>(*args, "radius")) {
        next.radius = std::clamp(*radius, 0, 24);
      } else if (auto large = Field<int64_t>(*args, "radius")) {
        next.radius = static_cast<int>(std::clamp<int64_t>(*large, 0, 24));
      }
      if (auto flag = Flag(*args, "passThrough")) next.pass_through = *flag;
      if (auto flag = Flag(*args, "locked")) next.locked = *flag;
      if (auto flag = Flag(*args, "snap")) next.snap = *flag;
      if (auto flag = Flag(*args, "autoHide")) next.auto_hide = *flag;
      if (auto flag = Flag(*args, "blur")) next.blur = *flag;
      if (auto flag = Flag(*args, "embed")) next.embed = *flag;
      tray_topmost_ = next.topmost;
      tray_pass_through_ = next.pass_through;
    }
    SetMode(*mini, next);
  }
  result->Success();
}

void FlutterWindow::Notify(const char* method) {
  if (channel_ && ready_) channel_->InvokeMethod(method, nullptr);
}

void FlutterWindow::UpdateTray(bool add) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = GetHandle();
  icon.uID = 1;
  if (!add) {
    if (tray_added_) Shell_NotifyIconW(NIM_DELETE, &icon);
    tray_added_ = false;
    return;
  }
  icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  icon.uCallbackMessage = kTray;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  std::wstring tip = L"NewClass";
  if (!tray_summary_.empty()) tip += L"\n" + tray_summary_;
  wcscpy_s(icon.szTip, tip.c_str());
  const bool present = tray_added_;
  tray_added_ = Shell_NotifyIconW(present ? NIM_MODIFY : NIM_ADD, &icon) != FALSE;
  if (!tray_added_) {
    tray_added_ = Shell_NotifyIconW(present ? NIM_ADD : NIM_MODIFY, &icon) != FALSE;
  }
  if (mini_ && options_.pass_through && !hotkey_registered_) ApplyTransparency();
  if (present && !tray_added_ && !IsWindowVisible(icon.hWnd) && !auto_hidden_) {
    Reveal();
  }
}

void FlutterWindow::TrayMenu() {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  const auto check = [](bool enabled) {
    return MF_STRING | (enabled ? MF_CHECKED : MF_UNCHECKED);
  };
  AppendMenuW(menu, MF_STRING | MF_GRAYED, 0,
              tray_summary_.empty() ? L"NewClass" : tray_summary_.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMain, hotkey_registered_
      ? L"\u663e\u793a\u4e3b\u7a97\u53e3\tCtrl+Alt+N"
      : L"\u663e\u793a\u4e3b\u7a97\u53e3");
  AppendMenuW(menu, MF_STRING, kMini, L"\u663e\u793a\u5c0f\u7a97");
  AppendMenuW(menu, check(tray_topmost_), kPin, L"\u5c0f\u7a97\u7f6e\u9876");
  AppendMenuW(menu, check(tray_pass_through_) | (mini_ ? MF_ENABLED : MF_GRAYED),
              kPassThrough, L"\u70b9\u51fb\u7a7f\u900f");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kSync, L"\u540c\u6b65");
  AppendMenuW(menu, MF_STRING, kElectricity, L"\u7535\u91cf");
  AppendMenuW(menu, MF_STRING, kUpdate, L"\u68c0\u67e5\u66f4\u65b0");
  AppendMenuW(menu, MF_STRING, kSettings, L"\u8bbe\u7f6e");
  AppendMenuW(menu, check(tray_startup_), kStartup, L"\u5f00\u673a\u81ea\u542f");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kExit, L"\u9000\u51fa");
  SetMenuDefaultItem(menu, kMain, FALSE);
  POINT point{};
  GetCursorPos(&point);
  HWND hwnd = GetHandle();
  SetForegroundWindow(hwnd);
  int command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                               point.x, point.y, 0, hwnd, nullptr);
  DestroyMenu(menu);
  PostMessageW(hwnd, WM_NULL, 0, 0);
  switch (command) {
    case kMain:
      WakeMain();
      break;
    case kMini:
      Notify("mini");
      Reveal();
      break;
    case kPin:
      if (!IsWindowVisible(hwnd)) Reveal();
      Notify("pin");
      break;
    case kPassThrough:
      Notify("passThrough");
      break;
    case kSync:
      Reveal();
      Notify("sync");
      break;
    case kElectricity:
      Reveal();
      Notify("electricity");
      break;
    case kUpdate:
      Reveal();
      Notify("update");
      break;
    case kSettings:
      Reveal();
      Notify("settings");
      break;
    case kStartup:
      Notify("startup");
      break;
    case kExit:
      PostMessageW(hwnd, kQuit, 0, 0);
      break;
  }
}

void FlutterWindow::ReadPlacement() {
  wchar_t folder[MAX_PATH];
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr,
                              SHGFP_TYPE_CURRENT, folder))) return;
  placement_path_ = std::wstring(folder) + L"\\NewClass";
  CreateDirectoryW(placement_path_.c_str(), nullptr);
  placement_path_ += L"\\window.bin";
  HANDLE file = CreateFileW(placement_path_.c_str(), GENERIC_READ, FILE_SHARE_READ,
                            nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  Placement data{};
  DWORD bytes = 0;
  BOOL ok = ReadFile(file, &data, sizeof(data), &bytes, nullptr);
  CloseHandle(file);
  if (!ok || bytes != sizeof(data) || data.version != 1 ||
      data.main_size.cx < 1 || data.main_size.cx > 65535 ||
      data.main_size.cy < 1 || data.main_size.cy > 65535) return;
  main_origin_ = data.main_origin;
  mini_origin_ = data.mini_origin;
  main_size_ = data.main_size;
  maximized_ = data.maximized != 0;
}

void FlutterWindow::CaptureBounds() {
  HWND hwnd = GetHandle();
  if (!hwnd || positioning_ || IsIconic(hwnd) || !IsWindowVisible(hwnd)) return;
  if (!mini_) maximized_ = IsZoomed(hwnd) != FALSE;
  if (IsZoomed(hwnd)) return;
  RECT rect{};
  if (!GetWindowRect(hwnd, &rect)) return;
  if (mini_) {
    mini_origin_ = {rect.left, rect.top};
  } else {
    main_origin_ = {rect.left, rect.top};
    UINT dpi = MonitorDpi(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
    main_size_ = {MulDiv(rect.right - rect.left, 96, dpi),
                  MulDiv(rect.bottom - rect.top, 96, dpi)};
  }
}

void FlutterWindow::SavePlacement() {
  if (positioning_ || placement_path_.empty()) return;
  CaptureBounds();
  Placement data{1, main_origin_, mini_origin_, main_size_, maximized_ ? 1u : 0u};
  HANDLE file = CreateFileW(placement_path_.c_str(), GENERIC_WRITE, 0, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  DWORD bytes = 0;
  WriteFile(file, &data, sizeof(data), &bytes, nullptr);
  CloseHandle(file);
}

void FlutterWindow::RestoreBounds(const RECT* suggested, UINT dpi) {
  HWND hwnd = GetHandle();
  if (positioning_ || IsIconic(hwnd) || IsZoomed(hwnd)) return;
  POINT& origin = mini_ ? mini_origin_ : main_origin_;
  HMONITOR monitor = suggested
      ? MonitorFromRect(suggested, MONITOR_DEFAULTTONEAREST)
      : MonitorFromPoint(origin, MONITOR_DEFAULTTONEAREST);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!GetMonitorInfoW(monitor, &info)) return;
  if (!dpi) dpi = MonitorDpi(monitor);
  const RECT& work = info.rcWork;
  SIZE size = main_size_;
  if (mini_) {
    if (options_.layout == "bar") {
      size = {420, 60};
    } else if (options_.layout == "week") {
      size = {800, 560};
    } else {
      size = {320, options_.expanded ? 340 : 150};
    }
  }
  LONG width = MulDiv(size.cx, dpi, 96);
  LONG height = MulDiv(size.cy, dpi, 96);
  width = std::min(width, work.right - work.left);
  height = std::min(height, work.bottom - work.top);
  origin.x = std::clamp(suggested ? suggested->left : origin.x,
                        work.left, work.right - width);
  origin.y = std::clamp(suggested ? suggested->top : origin.y,
                        work.top, work.bottom - height);
  if (mini_ && options_.snap) {
    RECT rect{origin.x, origin.y, origin.x + width, origin.y + height};
    SnapToWorkArea(&rect, work, dpi);
    origin = {rect.left, rect.top};
  }
  positioning_ = true;
  SetWindowPos(hwnd, nullptr, origin.x, origin.y, width, height,
               SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  UpdateCorners(dpi);
  positioning_ = false;
}

void FlutterWindow::SetMode(bool mini, const MiniOptions& options) {
  HWND hwnd = GetHandle();
  const bool switching = mini != mini_;
  const bool resize = !flutter_controller_ || switching ||
      (mini && (options.layout != options_.layout ||
                options.expanded != options_.expanded ||
                options.radius != options_.radius || options.snap != options_.snap));
  const bool change_blur = (mini_ && options_.blur) != (mini && options.blur);
  const bool visible = IsWindowVisible(hwnd) != FALSE;
  if (resize && flutter_controller_) SavePlacement();
  positioning_ = true;
  if (switching && (IsZoomed(hwnd) || IsIconic(hwnd))) {
    ShowWindow(hwnd, SW_RESTORE);
    if (!visible) ShowWindow(hwnd, SW_HIDE);
  }
  mini_ = mini;
  if (mini) options_ = options;
  if (switching) {
    LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    style &= ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW | WS_POPUP);
    style |= mini ? WS_POPUP : WS_OVERLAPPEDWINDOW;
    SetWindowLongPtrW(hwnd, GWL_STYLE, style);
  }
  ApplyTransparency();
  if (change_blur) {
    // DWMWA_SYSTEMBACKDROP_TYPE and DWMSBT_TRANSIENTWINDOW (Windows 11 22H2).
    // Older DWM versions ignore this. Opaque Flutter surfaces can mask it.
    const int backdrop = mini && options_.blur ? 3 : 0;
    DwmSetWindowAttribute(hwnd, 38, &backdrop, sizeof(backdrop));
  }
  positioning_ = false;
  if (resize) RestoreBounds();
  if (switching && visible && !mini && maximized_) ShowWindow(hwnd, SW_SHOWMAXIMIZED);

  // Keep our own top-level HWND. Parenting Flutter into Explorer's private
  // WorkerW tree would tie rendering and input to the shell's lifetime.
  HWND order = HWND_NOTOPMOST;
  if (mini && options_.embed) order = HWND_BOTTOM;
  else if (mini && options_.topmost) order = HWND_TOPMOST;
  SetWindowPos(hwnd, order, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);

  if (mini && options_.auto_hide) {
    if (!fullscreen_timer_) {
      fullscreen_timer_ = SetTimer(hwnd, kFullscreenTimer, 500, nullptr);
    }
  } else if (fullscreen_timer_) {
    KillTimer(hwnd, fullscreen_timer_);
    fullscreen_timer_ = 0;
  }
  CheckFullscreen();
}

void FlutterWindow::ApplyTransparency() {
  HWND hwnd = GetHandle();
  // WS_EX_TRANSPARENT on a layered window passes input across processes.
  // Leave input enabled if neither independent recovery path is available.
  const bool pass = mini_ && options_.pass_through &&
                    (tray_added_ || hotkey_registered_);
  const bool layered = pass || (mini_ && options_.opacity < 1.0);
  const LONG_PTR previous = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  LONG_PTR style = previous &
      ~static_cast<LONG_PTR>(WS_EX_LAYERED | WS_EX_TRANSPARENT);
  if (layered) style |= WS_EX_LAYERED;
  if (pass) style |= WS_EX_TRANSPARENT;
  if (style != previous) SetWindowLongPtrW(hwnd, GWL_EXSTYLE, style);
  if (layered) {
    const BYTE alpha = static_cast<BYTE>(std::lround(options_.opacity * 255));
    SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
  } else if (previous & WS_EX_LAYERED) {
    RedrawWindow(hwnd, nullptr, nullptr, RDW_INVALIDATE | RDW_FRAME | RDW_ALLCHILDREN);
  }
}

void FlutterWindow::UpdateCorners(UINT dpi) {
  HWND hwnd = GetHandle();
  if (!mini_ || !options_.radius) {
    if (rounded_ && SetWindowRgn(hwnd, nullptr, TRUE)) rounded_ = false;
    return;
  }
  RECT rect{};
  if (!GetWindowRect(hwnd, &rect)) return;
  const int diameter = MulDiv(2 * options_.radius, dpi, 96);
  HRGN region = CreateRoundRectRgn(0, 0, rect.right - rect.left + 1,
                                   rect.bottom - rect.top + 1, diameter, diameter);
  if (!region) return;
  // Windows takes ownership only on success.
  if (SetWindowRgn(hwnd, region, TRUE)) {
    rounded_ = true;
  } else {
    DeleteObject(region);
  }
}

void FlutterWindow::CheckFullscreen() {
  HWND hwnd = GetHandle();
  if (fullscreen_timer_ && !IsIconic(hwnd) &&
      (auto_hidden_ || IsWindowVisible(hwnd)) && FullscreenOnMonitor(hwnd)) {
    if (!auto_hidden_) {
      CaptureBounds();
      auto_hidden_ = true;
      ShowWindow(hwnd, SW_HIDE);
    }
  } else if (auto_hidden_) {
    // A manual close to the tray must never be undone by this timer.
    auto_hidden_ = false;
    ShowWindow(hwnd, !mini_ && maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNOACTIVATE);
  }
}

void FlutterWindow::WakeMain() {
  // Restore input locally even if Dart is busy or unable to switch views yet.
  if (mini_) SetMode(false, options_);
  Notify("main");
  Reveal();
}

void FlutterWindow::Reveal() {
  HWND hwnd = GetHandle();
  KillTimer(hwnd, kTrayIdleTimer);
  auto_hidden_ = false;
  if (mini_ && options_.auto_hide && !fullscreen_timer_) {
    fullscreen_timer_ = SetTimer(hwnd, kFullscreenTimer, 500, nullptr);
  }
  if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
  if (!IsWindowVisible(hwnd)) {
    ShowWindow(hwnd, !mini_ && maximized_ ? SW_SHOWMAXIMIZED : SW_SHOW);
  }
  CaptureBounds();
  RestoreBounds();
  Notify("trayShown");
  SetForegroundWindow(hwnd);
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  if (taskbar_created_ && message == taskbar_created_ && ready_) {
    UpdateTray(true);
    return 0;
  }
  switch (message) {
    case kQuit:
      SavePlacement();
      DestroyWindow(hwnd);
      return 0;
    case WM_HOTKEY:
      if (wparam != kWakeHotkey) break;
      [[fallthrough]];
    case kWake:
      if (!ready_) {
        wake_pending_ = true;
      } else {
        WakeMain();
      }
      return 0;
    case WM_TIMER:
      if (wparam == kTrayIdleTimer) {
        KillTimer(hwnd, kTrayIdleTimer);
        if (!IsWindowVisible(hwnd) && !auto_hidden_) {
          // A single working-set trim after an explicit close lets Windows
          // reclaim cold pages without destroying editors or the engine.
          SetProcessWorkingSetSize(GetCurrentProcess(), SIZE_T(-1), SIZE_T(-1));
        }
        return 0;
      }
      if (fullscreen_timer_ && wparam == fullscreen_timer_) {
        CheckFullscreen();
        return 0;
      }
      break;
    case kTray:
      if (lparam == WM_LBUTTONUP) {
        PostMessageW(hwnd, kWake, 0, 0);
      } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
        TrayMenu();
      }
      return 0;
    case kMiniMenu: {
      // The 60px strip cannot contain an in-window Flutter popup.
      if (!mini_) return 0;
      HMENU menu = CreatePopupMenu();
      if (!menu) return 0;
      const auto item = [&](int id, const char* layout, const wchar_t* text) {
        AppendMenuW(menu, MF_STRING | (options_.layout == layout ? MF_CHECKED : 0), id, text);
      };
      item(1, "bar", L"\u6781\u7b80\u6761\u5f62");
      item(2, "card", L"\u8bfe\u7a0b\u5361\u7247");
      item(3, "week", L"\u6574\u5468\u8bfe\u8868");
      AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      AppendMenuW(menu, MF_STRING, 4, L"\u9f20\u6807\u7a7f\u900f\uff08\u6258\u76d8\u6062\u590d\uff09");
      AppendMenuW(menu, MF_STRING, 5, L"\u5c0f\u7a97\u8bbe\u7f6e");
      POINT point{};
      GetCursorPos(&point);
      SetForegroundWindow(hwnd);
      int command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                   point.x, point.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      const char* actions[] = {"bar", "card", "week", "passThrough", "settings"};
      if (mini_ && command >= 1 && command <= 5) Notify(actions[command - 1]);
      return 0;
    }
    case kOcrDone:
      CompleteOcr(static_cast<int>(wparam));
      return 0;
    case kDrag:
      if ((!mini_ || !options_.locked) && (GetKeyState(VK_LBUTTON) & 0x8000)) {
        ReleaseCapture();
        SendMessageW(hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, GetMessagePos());
      }
      return 0;
    case WM_SYSCOMMAND:
      if (mini_ && options_.locked && (wparam & 0xfff0) == SC_MOVE) return 0;
      break;
    case WM_MOVING:
      if (mini_ && !positioning_) {
        auto* rect = reinterpret_cast<RECT*>(lparam);
        if (options_.locked) return GetWindowRect(hwnd, rect);
        if (options_.snap) {
          HMONITOR monitor = MonitorFromRect(rect, MONITOR_DEFAULTTONEAREST);
          MONITORINFO info{};
          info.cbSize = sizeof(info);
          if (GetMonitorInfoW(monitor, &info)) {
            SnapToWorkArea(rect, info.rcWork, MonitorDpi(monitor));
            return TRUE;
          }
        }
      }
      break;
    case WM_WINDOWPOSCHANGING:
      if (mini_ && options_.embed) {
        auto* pos = reinterpret_cast<WINDOWPOS*>(lparam);
        if (!(pos->flags & SWP_NOZORDER)) pos->hwndInsertAfter = HWND_BOTTOM;
      }
      break;
    case WM_GETMINMAXINFO:
      if (!mini_) {
        auto* bounds = reinterpret_cast<MINMAXINFO*>(lparam);
        UINT dpi = MonitorDpi(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
        bounds->ptMinTrackSize = {MulDiv(500, dpi, 96), MulDiv(400, dpi, 96)};
        return 0;
      }
      break;
    case WM_CLOSE:
      SavePlacement();
      if (close_to_tray_ && ready_) {
        if (!tray_added_) UpdateTray(true);
        if (tray_added_) {
          auto_hidden_ = false;
          ShowWindow(hwnd, SW_HIDE);
          if (fullscreen_timer_) {
            KillTimer(hwnd, fullscreen_timer_);
            fullscreen_timer_ = 0;
          }
          Notify("trayHidden");
          SetTimer(hwnd, kTrayIdleTimer, 5000, nullptr);
          return 0;
        }
      }
      break;
    case WM_ENDSESSION:
      if (wparam) SavePlacement();
      break;
    case WM_EXITSIZEMOVE:
      SavePlacement();
      break;
    case WM_SIZE:
      if (!positioning_ && !mini_ && IsWindowVisible(hwnd) &&
          wparam != SIZE_MINIMIZED) {
        maximized_ = wparam == SIZE_MAXIMIZED;
      }
      break;
    case WM_DPICHANGED:
      if (positioning_) return 0;
      if (!IsZoomed(hwnd) && !IsIconic(hwnd)) {
        RestoreBounds(reinterpret_cast<const RECT*>(lparam), LOWORD(wparam));
        return 0;
      }
      break;
    case WM_DISPLAYCHANGE:
    case WM_SETTINGCHANGE:
      if (message == WM_DISPLAYCHANGE || wparam == SPI_SETWORKAREA) {
        PostMessageW(hwnd, kRecover, 0, 0);
      }
      break;
    case kRecover:
      RestoreBounds();
      return 0;
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }
  if (flutter_controller_) {
    auto result = flutter_controller_->HandleTopLevelWindowProc(
        hwnd, message, wparam, lparam);
    if (result && message != WM_DESTROY) return *result;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
