#include <windows.h>
#include <shobjidl.h>

#include <algorithm>
#include <memory>

#include "flutter_window.h"
#include "utils.h"

namespace {
void WakeExistingWindow() {
  // A concurrent launch can see the mutex before the HWND exists.
  for (int i = 0; i < 100; ++i) {
    HWND window = FindWindowW(kWindowClassName, nullptr);
    if (window) {
      DWORD process_id = 0;
      GetWindowThreadProcessId(window, &process_id);
      AllowSetForegroundWindow(process_id);
      if (PostMessageW(window, FlutterWindow::kWake, 0, 0)) {
        return;
      }
    }
    Sleep(50);
  }
}

int Run() {
  auto arguments = GetCommandLineArguments();
  const bool launch_mini =
      std::find(arguments.begin(), arguments.end(), "--mini") != arguments.end();
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project, launch_mini);
  if (!window.Create(L"NewClass", {10, 10}, {1120, 760})) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  MSG msg{};
  BOOL status;
  while ((status = GetMessageW(&msg, nullptr, 0, 0)) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  return status == -1 ? EXIT_FAILURE : EXIT_SUCCESS;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  HANDLE handle = CreateMutexW(nullptr, FALSE, L"Local\\com.adnogpu.newclass");
  if (!handle) {
    return EXIT_FAILURE;
  }
  const bool existing = GetLastError() == ERROR_ALREADY_EXISTS;
  std::unique_ptr<void, decltype(&CloseHandle)> mutex(handle, CloseHandle);
  if (existing) {
    WakeExistingWindow();
    return EXIT_SUCCESS;
  }
  if (!AttachConsole(ATTACH_PARENT_PROCESS) && IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
    return EXIT_FAILURE;
  }
  SetCurrentProcessExplicitAppUserModelID(kWindowClassName);
  const int result = Run();
  CoUninitialize();
  return result;
}
