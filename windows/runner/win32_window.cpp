#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <utility>

#include "resource.h"
#include "window_geometry.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

// Converts the legacy logical bounds to the physical creation path.
bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale_factor = dpi > 0 ? dpi / 96.0 : 1.0;
  const int64_t max_dim = (std::numeric_limits<int>::max)();
  const LONG left =
      origin.x == 0
          ? 0
          : ToWindowLong(ScaleWindowDimension(static_cast<int>(origin.x),
                                              scale_factor, max_dim));
  const LONG top =
      origin.y == 0
          ? 0
          : ToWindowLong(ScaleWindowDimension(static_cast<int>(origin.y),
                                              scale_factor, max_dim));
  const int64_t width = ScaleWindowDimension(static_cast<int>(size.width),
                                             scale_factor, max_dim);
  const int64_t height = ScaleWindowDimension(static_cast<int>(size.height),
                                              scale_factor, max_dim);
  return CreatePhysical(
      title, {left, top, ToWindowLong(static_cast<int64_t>(left) + width),
              ToWindowLong(static_cast<int64_t>(top) + height)});
}

// Creates the native frame without rescaling screen coordinates.
bool Win32Window::CreatePhysical(const std::wstring& title, const RECT& bounds) {
  Destroy();
  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW, bounds.left, bounds.top,
      RectWidth(bounds), RectHeight(bounds), nullptr, nullptr,
      GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

// Applies a DPI-aware minimum that fits on the current display.
void Win32Window::ApplyMinimumTrackSize(HWND hwnd, LPARAM lparam) const {
  const HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor_info{sizeof(MONITORINFO)};
  if (!::GetMonitorInfoW(monitor, &monitor_info)) {
    return;
  }
  UINT dpi = ::GetDpiForWindow(hwnd);
  if (dpi == 0) {
    dpi = FlutterDesktopGetDpiForMonitor(monitor);
  }
  const POINT minimum = CalculateMinimumTrackSize(monitor_info.rcWork, dpi / 96.0);
  auto* min_max_info = reinterpret_cast<MINMAXINFO*>(lparam);
  min_max_info->ptMinTrackSize.x = minimum.x;
  min_max_info->ptMinTrackSize.y = minimum.y;
}

// Records that Windows has started an interactive move or resize.
void Win32Window::OnEnterSizeMove() {
  in_size_move_ = true;
}

// Consumes the deferred adjustment once, even if both handlers see the exit.
void Win32Window::OnExitSizeMove(HWND hwnd) {
  in_size_move_ = false;
  const bool needs_clamp = std::exchange(pending_work_area_clamp_, false);
  if (needs_clamp && !IsFullscreenWindow() && !::IsZoomed(hwnd) &&
      !::IsIconic(hwnd)) {
    ClampToCurrentWorkArea(hwnd);
  }
}

// Moves or resizes the normal window only when its bounds exceed the work area.
void Win32Window::ClampToCurrentWorkArea(HWND hwnd) {
  RECT bounds{};
  const HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor_info{sizeof(MONITORINFO)};
  if (!::IsIconic(hwnd) && ::GetWindowRect(hwnd, &bounds) &&
      ::GetMonitorInfoW(monitor, &monitor_info)) {
    const RECT fitted = ClampWindowRectToWorkArea(bounds, monitor_info.rcWork);
    if (!::EqualRect(&bounds, &fitted)) {
      ::SetWindowPos(hwnd, nullptr, fitted.left, fitted.top,
                     RectWidth(fitted), RectHeight(fitted),
                     SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }
}

// Routes geometry changes to the fullscreen owner or the normal window frame.
LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_GETMINMAXINFO: {
      DefWindowProc(hwnd, message, wparam, lparam);
      ApplyMinimumTrackSize(hwnd, lparam);
      return 0;
    }

    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_ENTERSIZEMOVE:
      OnEnterSizeMove();
      break;
    case WM_EXITSIZEMOVE:
      OnExitSizeMove(hwnd);
      break;
    case WM_DPICHANGED: {
      if (::IsIconic(hwnd)) {
        return 0;
      }
      const auto* suggested = reinterpret_cast<const RECT*>(lparam);
      if (IsFullscreenWindow()) {
        OnFullscreenGeometryRefresh(suggested);
      } else if (!::IsZoomed(hwnd) && suggested != nullptr) {
        RECT bounds = *suggested;
        const HMONITOR monitor =
            ::MonitorFromRect(&bounds, MONITOR_DEFAULTTONEAREST);
        MONITORINFO monitor_info{sizeof(MONITORINFO)};
        if (::GetMonitorInfoW(monitor, &monitor_info)) {
          bounds = in_size_move_
                       ? ClampWindowSizePreserveOrigin(bounds, monitor_info.rcWork)
                       : ClampWindowRectToWorkArea(bounds, monitor_info.rcWork);
        }
        ::SetWindowPos(hwnd, nullptr, bounds.left, bounds.top,
                       RectWidth(bounds), RectHeight(bounds),
                       SWP_NOZORDER | SWP_NOACTIVATE);
      }
      return 0;
    }
    case WM_DISPLAYCHANGE: {
      if (::IsIconic(hwnd)) {
        break;
      }
      if (IsFullscreenWindow()) {
        OnFullscreenGeometryRefresh(nullptr);
      } else if (!::IsZoomed(hwnd)) {
        if (in_size_move_) {
          pending_work_area_clamp_ = true;
        } else {
          ClampToCurrentWorkArea(hwnd);
        }
      }
      break;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, RectWidth(rect),
                   RectHeight(rect), TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

// Releases the window and drops any deferred resize adjustment.
void Win32Window::Destroy() {
  in_size_move_ = false;
  pending_work_area_clamp_ = false;
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

// Embeds and fits the child to the current client area.
void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, RectWidth(frame),
             RectHeight(frame), TRUE);

  SetFocus(child_content_);
}

// Returns an empty client rectangle if Windows cannot query the bounds.
RECT Win32Window::GetClientArea() {
  RECT frame{};
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
