#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "window_geometry.h"

namespace {

// 使用主显示器的物理工作区和 DPI，让启动窗口完整居中。
RECT CalculatePrimaryStartupRect() {
  const POINT primary_point = {0, 0};
  HMONITOR monitor =
      ::MonitorFromPoint(primary_point, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (!::GetMonitorInfoW(monitor, &monitor_info)) {
    RECT work_area{};
    if (::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0)) {
      return CalculateStartupWindowRect(work_area, 1.0);
    }
    return CalculateStartupWindowRect({0, 0, 1280, 720}, 1.0);
  }

  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  return CalculateStartupWindowRect(monitor_info.rcWork, dpi / 96.0);
}

// 判断当前进程是否由桌面 WebView 插件创建，仅此子进程可绕过主应用单实例锁。
bool IsWebViewTitleBarProcess() {
  int argument_count = 0;
  LPWSTR* arguments =
      ::CommandLineToArgvW(::GetCommandLineW(), &argument_count);
  if (arguments == nullptr) {
    return false;
  }
  const bool is_title_bar =
      argument_count > 1 &&
      std::wstring(arguments[1]) == L"web_view_title_bar";
  ::LocalFree(arguments);
  return is_title_bar;
}

}  // namespace

// 激活已经运行的焦点哔哩窗口，避免用户重复启动多个播放器和计时器实例。
void FocusExistingWindow() {
  HWND existing_window =
      ::FindWindow(L"FLUTTER_RUNNER_WIN32_WINDOW", L"焦点哔哩");
  if (existing_window == nullptr) {
    return;
  }
  if (::IsIconic(existing_window)) {
    ::ShowWindow(existing_window, SW_RESTORE);
  }
  ::SetForegroundWindow(existing_window);
}

// 创建进程级唯一互斥锁并启动 Flutter Windows 主消息循环。
int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  const bool is_webview_title_bar = IsWebViewTitleBarProcess();
  HANDLE single_instance_mutex = nullptr;
  if (!is_webview_title_bar) {
    single_instance_mutex =
        ::CreateMutex(nullptr, TRUE, L"Local\\FocuBili.SingleInstance");
    if (single_instance_mutex == nullptr) {
      return EXIT_FAILURE;
    }
    if (::GetLastError() == ERROR_ALREADY_EXISTS) {
      FocusExistingWindow();
      ::CloseHandle(single_instance_mutex);
      return EXIT_SUCCESS;
    }
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  const RECT startup_rect = CalculatePrimaryStartupRect();
  if (!window.CreatePhysical(L"焦点哔哩", startup_rect)) {
    if (single_instance_mutex != nullptr) {
      ::CloseHandle(single_instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance_mutex != nullptr) {
    ::ReleaseMutex(single_instance_mutex);
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
