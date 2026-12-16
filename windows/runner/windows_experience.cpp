#include "windows_experience.h"
#include "fullscreen_mouse_guard.h"
#include "window_geometry.h"

#include <shobjidl.h>
#include <cstring>
#include <utility>
#include <vector>

namespace {
// Synchronous style and position changes can send nested window messages.
class ScopedFullscreenTransition {
 public:
  // Temporarily gives the active transition exclusive ownership of geometry.
  explicit ScopedFullscreenTransition(bool& transitioning)
      : transitioning_(transitioning) {
    transitioning_ = true;
  }

  // Releases geometry ownership on every exit path.
  ~ScopedFullscreenTransition() { transitioning_ = false; }

 private:
  bool& transitioning_;
};

// Reads a style while accepting zero as a valid result.
bool ReadWindowStyle(HWND window, int index, LONG_PTR& style) {
  ::SetLastError(ERROR_SUCCESS);
  style = ::GetWindowLongPtrW(window, index);
  return style != 0 || ::GetLastError() == ERROR_SUCCESS;
}

// Writes a style while accepting a zero previous value.
bool WriteWindowStyle(HWND window, int index, LONG_PTR style) {
  ::SetLastError(ERROR_SUCCESS);
  return ::SetWindowLongPtrW(window, index, style) != 0 ||
         ::GetLastError() == ERROR_SUCCESS;
}

// Applies monitor bounds without disturbing focus or Z order on passive updates.
bool ApplyFullscreenBounds(HWND window, const RECT& target, bool activate) {
  const UINT flags = SWP_NOOWNERZORDER | SWP_FRAMECHANGED;
  return ::SetWindowPos(window, activate ? HWND_TOP : nullptr,
                        target.left, target.top,
                        RectWidth(target), RectHeight(target),
                        activate ? flags
                                 : flags | SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
}

// Verifies the actual client bounds in physical screen coordinates.
bool HasFullscreenClientBounds(HWND window, const RECT& target) {
  RECT client{};
  if (!::GetClientRect(window, &client)) {
    return false;
  }
  POINT top_left{client.left, client.top};
  POINT bottom_right{client.right, client.bottom};
  if (!::ClientToScreen(window, &top_left) ||
      !::ClientToScreen(window, &bottom_right)) {
    return false;
  }
  return IsFullscreenClientAligned(
      {top_left.x, top_left.y, bottom_right.x, bottom_right.y}, target);
}

// Fits the embedded Flutter view and reports any client query or resize failure.
bool SyncFlutterView(HWND window) {
  RECT client{};
  if (!::GetClientRect(window, &client)) {
    return false;
  }
  const HWND view = ::FindWindowExW(window, nullptr, L"FLUTTERVIEW", nullptr);
  return view != nullptr &&
         ::MoveWindow(view, client.left, client.top, RectWidth(client),
                      RectHeight(client), TRUE) != FALSE;
}

// Removes the frame and verifies both the view and the monitor-sized client area.
bool ApplyBorderlessFullscreen(HWND window, const RECT& target, LONG_PTR style,
                               LONG_PTR ex_style, bool activate) {
  const LONG_PTR fullscreen_style =
      (style & ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX |
                 WS_SYSMENU | WS_MAXIMIZE)) |
      WS_VISIBLE;
  const LONG_PTR fullscreen_ex_style =
      ex_style & ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE |
                   WS_EX_STATICEDGE);
  if (!WriteWindowStyle(window, GWL_STYLE, fullscreen_style) ||
      !WriteWindowStyle(window, GWL_EXSTYLE, fullscreen_ex_style) ||
      !ApplyFullscreenBounds(window, target, activate)) {
    return false;
  }
  // A nested DPI move may have displaced the frame during the first update.
  if (!HasFullscreenClientBounds(window, target) &&
      !ApplyFullscreenBounds(window, target, activate)) {
    return false;
  }
  return SyncFlutterView(window) && HasFullscreenClientBounds(window, target);
}

/// Reads bounded dimensions without accepting arbitrary integer narrowing.
int ReadDimension(const flutter::EncodableMap& args, const char* key) {
  const auto item = args.find(flutter::EncodableValue(key));
  if (item == args.end()) return 0;
  if (const auto* value = std::get_if<int32_t>(&item->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&item->second)) {
    return *value > 0 && *value <= 32768 ? static_cast<int>(*value) : 0;
  }
  return 0;
}

/// Allocates movable clipboard memory without transferring ownership yet.
HGLOBAL CopyMemoryBlock(const void* data, size_t bytes) {
  HGLOBAL block = GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (block == nullptr) return nullptr;
  void* memory = GlobalLock(block);
  if (memory == nullptr) { GlobalFree(block); return nullptr; }
  std::memcpy(memory, data, bytes);
  GlobalUnlock(block);
  return block;
}

/// Publishes both standard DIB pixels and lossless PNG bytes, never a file path.
bool CopyImage(HWND window, const flutter::EncodableMap& args) {
  const int width = ReadDimension(args, "width");
  const int height = ReadDimension(args, "height");
  const auto rgba_item = args.find(flutter::EncodableValue("rgba"));
  const auto png_item = args.find(flutter::EncodableValue("png"));
  if (width <= 0 || height <= 0 || width > 8192 || height > 32768 ||
      rgba_item == args.end() || png_item == args.end()) return false;
  const auto* rgba = std::get_if<std::vector<uint8_t>>(&rgba_item->second);
  const auto* png = std::get_if<std::vector<uint8_t>>(&png_item->second);
  const size_t pixel_bytes = static_cast<size_t>(width) * height * 4;
  if (pixel_bytes > 128 * 1024 * 1024 || rgba == nullptr ||
      rgba->size() != pixel_bytes || png == nullptr || png->empty() ||
      png->size() > 128 * 1024 * 1024) return false;

  std::vector<uint8_t> dib(sizeof(BITMAPINFOHEADER) + pixel_bytes, 0);
  BITMAPINFOHEADER header{};
  header.biSize = sizeof(header);
  header.biWidth = width;
  header.biHeight = height;
  header.biPlanes = 1;
  header.biBitCount = 32;
  header.biCompression = BI_RGB;
  header.biSizeImage = static_cast<DWORD>(pixel_bytes);
  std::memcpy(dib.data(), &header, sizeof(header));
  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) {
      const size_t source = (static_cast<size_t>(y) * width + x) * 4;
      const size_t target = sizeof(header) +
          (static_cast<size_t>(height - 1 - y) * width + x) * 4;
      const int alpha = (*rgba)[source + 3];
      for (int c = 0; c < 3; ++c) {
        dib[target + c] = static_cast<uint8_t>(
            ((*rgba)[source + 2 - c] * alpha + 255 * (255 - alpha) + 127) / 255);
      }
      dib[target + 3] = 255;
    }
  }
  HGLOBAL dib_block = CopyMemoryBlock(dib.data(), dib.size());
  HGLOBAL png_block = CopyMemoryBlock(png->data(), png->size());
  if (dib_block == nullptr || png_block == nullptr || !OpenClipboard(window)) {
    if (dib_block != nullptr) GlobalFree(dib_block);
    if (png_block != nullptr) GlobalFree(png_block);
    return false;
  }
  bool success = false;
  if (EmptyClipboard() && SetClipboardData(CF_DIB, dib_block) != nullptr) {
    dib_block = nullptr;  // Ownership is now held by Windows.
    success = true;
    const UINT png_format = RegisterClipboardFormatW(L"PNG");
    if (png_format != 0 && SetClipboardData(png_format, png_block) != nullptr) png_block = nullptr;
  }
  CloseClipboard();
  if (dib_block != nullptr) GlobalFree(dib_block);
  if (png_block != nullptr) GlobalFree(png_block);
  return success;
}
}  // namespace

WindowsExperience* WindowsExperience::active_mouse_guard_ = nullptr;

/// Registers strictly typed native operations and converts failures into Dart errors.
WindowsExperience::WindowsExperience(
    HWND window, flutter::BinaryMessenger* messenger,
    std::function<void()> on_window_manager_ready)
    : window_(window),
      on_window_manager_ready_(std::move(on_window_manager_ready)) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.focubili.app/windows_experience", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    try {
      const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
      if (call.method_name() == "copyImage") {
        if (args != nullptr && CopyImage(window_, *args)) {
          result->Success();
        } else {
          result->Error("clipboard_image_failed", "Cannot copy image to clipboard.");
        }
      } else if (call.method_name() == "setFullscreenProtection") {
        bool enabled = false;
        if (args != nullptr) {
          const auto found = args->find(flutter::EncodableValue("enabled"));
          if (found != args->end()) {
            if (const auto* value = std::get_if<bool>(&found->second)) enabled = *value;
          }
        }
        result->Success(flutter::EncodableValue(SetFullscreen(enabled)));
      } else if (call.method_name() == "markWindowManagerReady") {
        if (on_window_manager_ready_) {
          on_window_manager_ready_();
        }
        result->Success(flutter::EncodableValue(true));
      } else if (call.method_name() == "isWindowFullscreen") {
        // Report unrestored fullscreen snapshots so Dart can schedule recovery.
        result->Success(
            flutter::EncodableValue(window_fullscreen_ || saved_state_.valid));
      } else if (call.method_name() == "setWindowFullscreen") {
        const bool* enabled = nullptr;
        if (args != nullptr) {
          const auto found = args->find(flutter::EncodableValue("enabled"));
          if (found != args->end()) {
            enabled = std::get_if<bool>(&found->second);
          }
        }
        if (enabled == nullptr) {
          result->Error("invalid_fullscreen_args", "Expected a boolean enabled.");
          return;
        }
        result->Success(flutter::EncodableValue(SetWindowFullscreen(*enabled)));
      } else {
        result->NotImplemented();
      }
    } catch (...) {
      result->Error("windows_experience_failed", "Windows operation failed.");
    }
  });
}

/// Restores shell state even when a player route is destroyed unexpectedly.
WindowsExperience::~WindowsExperience() {
  ClearFullscreenState();
  channel_->SetMethodCallHandler(nullptr);
}

// Attempts all saved frame and placement updates and reports their success.
bool WindowsExperience::RestoreWindowState(const SavedWindowState& state,
                                           bool fit_work_area) {
  const bool style_restored =
      WriteWindowStyle(window_, GWL_STYLE, state.style & ~WS_MAXIMIZE);
  const bool ex_style_restored =
      WriteWindowStyle(window_, GWL_EXSTYLE, state.ex_style);
  WINDOWPLACEMENT restore_placement = state.placement;
  restore_placement.length = sizeof(WINDOWPLACEMENT);
  restore_placement.showCmd =
      state.was_maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  const bool placement_restored =
      ::SetWindowPlacement(window_, &restore_placement) != FALSE;
  const bool frame_restored =
      ::SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                         SWP_FRAMECHANGED) != FALSE;

  bool bounds_restored = false;
  if (fit_work_area && !state.was_maximized) {
    RECT bounds{};
    if (::GetWindowRect(window_, &bounds)) {
      const HMONITOR monitor = ::MonitorFromRect(&bounds, MONITOR_DEFAULTTONEAREST);
      MONITORINFO monitor_info{sizeof(MONITORINFO)};
      if (monitor != nullptr && ::GetMonitorInfoW(monitor, &monitor_info)) {
        const RECT fitted = ClampWindowRectToWorkArea(bounds, monitor_info.rcWork);
        bounds_restored =
            ::EqualRect(&bounds, &fitted) ||
            ::SetWindowPos(window_, nullptr, fitted.left, fitted.top,
                           RectWidth(fitted), RectHeight(fitted),
                           SWP_NOZORDER | SWP_NOACTIVATE) != FALSE;
      }
    }
  } else {
    bounds_restored = true;
  }
  const bool view_synced = SyncFlutterView(window_);
  return style_restored && ex_style_restored && placement_restored &&
         frame_restored && bounds_restored && view_synced;
}

// Clears a failed fullscreen entry, retaining the snapshot if restoration failed.
void WindowsExperience::RollbackFullscreenEntry() {
  SetFullscreen(false);
  const bool rolled_back = RestoreWindowState(saved_state_, false);
  if (rolled_back) {
    saved_state_ = {};
  }
  window_fullscreen_ = false;
  pending_fullscreen_refresh_ = false;
  has_pending_refresh_rect_ = false;
  current_fullscreen_monitor_ = nullptr;
}

// Reinstates borderless geometry only if the frame and view both fit the monitor.
bool WindowsExperience::ReapplyFullscreenAfterFailedExit() {
  const HMONITOR monitor = ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor_info{sizeof(MONITORINFO)};
  LONG_PTR style = 0;
  LONG_PTR ex_style = 0;
  if (!::GetMonitorInfoW(monitor, &monitor_info) ||
      !ReadWindowStyle(window_, GWL_STYLE, style) ||
      !ReadWindowStyle(window_, GWL_EXSTYLE, ex_style)) {
    return false;
  }
  if (::IsZoomed(window_)) {
    ::ShowWindow(window_, SW_RESTORE);
  }
  if (!ApplyBorderlessFullscreen(window_, monitor_info.rcMonitor, style,
                                 ex_style, false)) {
    return false;
  }
  current_fullscreen_monitor_ = monitor;
  return true;
}

// Commits fullscreen state only after the client area matches the monitor.
bool WindowsExperience::SetWindowFullscreen(bool enabled) {
  if (transitioning_fullscreen_) {
    return false;
  }
  if (enabled && window_fullscreen_) {
    return RefreshFullscreenGeometry();
  }
  if (!enabled) {
    if (!window_fullscreen_ && !saved_state_.valid) {
      SetFullscreen(false);
      return true;
    }
    if (!::IsWindow(window_)) {
      ClearFullscreenState();
      return true;
    }
    const ScopedFullscreenTransition transition(transitioning_fullscreen_);
    SetFullscreen(false);
    if (saved_state_.valid) {
      const bool restored = RestoreWindowState(saved_state_, true);
      if (!restored) {
        // Preserve the original snapshot so a later exit can retry restoration.
        window_fullscreen_ = ReapplyFullscreenAfterFailedExit();
        if (window_fullscreen_) {
          SetFullscreen(true);
        } else {
          current_fullscreen_monitor_ = nullptr;
        }
        pending_fullscreen_refresh_ = false;
        has_pending_refresh_rect_ = false;
        return false;
      }
    }
    window_fullscreen_ = false;
    saved_state_ = {};
    pending_fullscreen_refresh_ = false;
    has_pending_refresh_rect_ = false;
    current_fullscreen_monitor_ = nullptr;
    return true;
  }

  const HMONITOR monitor = ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor_info{sizeof(MONITORINFO)};
  if (!::GetMonitorInfoW(monitor, &monitor_info)) {
    return false;
  }
  SavedWindowState state;
  if (!ReadWindowStyle(window_, GWL_STYLE, state.style) ||
      !ReadWindowStyle(window_, GWL_EXSTYLE, state.ex_style)) {
    return false;
  }
  const bool is_maximized = ::IsZoomed(window_) != FALSE;
  if (!saved_state_.valid) {
    state.placement.length = sizeof(WINDOWPLACEMENT);
    if (!::GetWindowPlacement(window_, &state.placement)) {
      return false;
    }
    state.was_maximized =
        is_maximized || state.placement.showCmd == SW_SHOWMAXIMIZED;
    state.valid = true;
  }

  {
    const ScopedFullscreenTransition transition(transitioning_fullscreen_);
    if (!saved_state_.valid) {
      saved_state_ = state;
    }
    if (is_maximized) {
      ::ShowWindow(window_, SW_RESTORE);
    }
    if (!ApplyBorderlessFullscreen(window_, monitor_info.rcMonitor, state.style,
                                   state.ex_style, true)) {
      RollbackFullscreenEntry();
      return false;
    }

    window_fullscreen_ = true;
    current_fullscreen_monitor_ = monitor;
    SetFullscreen(true);
  }

  if (window_fullscreen_ && pending_fullscreen_refresh_) {
    const bool has_rect = has_pending_refresh_rect_;
    const RECT rect = pending_refresh_rect_;
    pending_fullscreen_refresh_ = false;
    const bool refreshed = RefreshFullscreenGeometry(has_rect ? &rect : nullptr);
    if (!refreshed) {
      const ScopedFullscreenTransition transition(transitioning_fullscreen_);
      RollbackFullscreenEntry();
      return false;
    }
  }
  return true;
}

// Fits the fullscreen window to its monitor without activating or raising it.
bool WindowsExperience::RefreshFullscreenGeometry(const RECT* preferred_rect) {
  if (transitioning_fullscreen_) {
    pending_fullscreen_refresh_ = true;
    if (preferred_rect != nullptr) {
      has_pending_refresh_rect_ = true;
      pending_refresh_rect_ = *preferred_rect;
    }
    return true;
  }
  if (!window_fullscreen_ || ::IsIconic(window_) ||
      !::IsWindowVisible(window_)) {
    return false;
  }
  const ScopedFullscreenTransition transition(transitioning_fullscreen_);
  bool has_hint = preferred_rect != nullptr;
  RECT hint = has_hint ? *preferred_rect : RECT{};
  bool aligned = false;
  for (int attempt = 0; attempt < 3; ++attempt) {
    pending_fullscreen_refresh_ = false;
    has_pending_refresh_rect_ = false;
    const HMONITOR monitor =
        has_hint ? ::MonitorFromRect(&hint, MONITOR_DEFAULTTONEAREST)
                 : ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor_info{sizeof(MONITORINFO)};
    aligned = ::GetMonitorInfoW(monitor, &monitor_info) &&
              ApplyFullscreenBounds(window_, monitor_info.rcMonitor, false) &&
              SyncFlutterView(window_) &&
              HasFullscreenClientBounds(window_, monitor_info.rcMonitor);
    if (aligned) {
      current_fullscreen_monitor_ = monitor;
      if (!pending_fullscreen_refresh_) {
        break;
      }
    }
    has_hint = pending_fullscreen_refresh_ && has_pending_refresh_rect_;
    if (has_hint) {
      hint = pending_refresh_rect_;
    }
  }
  if (pending_fullscreen_refresh_) {
    aligned = false;
  }
  pending_fullscreen_refresh_ = false;
  has_pending_refresh_rect_ = false;
  if (::GetForegroundWindow() == window_) {
    SetFullscreen(true);
  } else {
    ReleaseMouseGuard();
  }
  return aligned;
}

// Clears state during teardown without touching the window's placement.
void WindowsExperience::ClearFullscreenState() {
  SetFullscreen(false);
  window_fullscreen_ = false;
  saved_state_ = {};
  pending_fullscreen_refresh_ = false;
  has_pending_refresh_rect_ = false;
  current_fullscreen_monitor_ = nullptr;
}

/// Marks the window in the shell and guards only its bottom taskbar trigger pixels.
bool WindowsExperience::SetFullscreen(bool enabled) {
  fullscreen_ = enabled;
  ITaskbarList2* taskbar = nullptr;
  bool marked = false;
  if (SUCCEEDED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar)))) {
    if (SUCCEEDED(taskbar->HrInit())) {
      marked = SUCCEEDED(taskbar->MarkFullscreenWindow(window_, enabled ? TRUE : FALSE));
    }
    taskbar->Release();
  }
  const bool guarded = RefreshMouseGuard();
  return marked && guarded;
}

/// Installs a lightweight input hook for the active fullscreen window only.
bool WindowsExperience::RefreshMouseGuard() {
  if (!fullscreen_ || GetForegroundWindow() != window_) {
    ReleaseMouseGuard();
    return true;
  }
  MONITORINFO monitor{sizeof(MONITORINFO)};
  fullscreen_monitor_ = MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  if (!GetMonitorInfoW(fullscreen_monitor_, &monitor)) return false;
  fullscreen_screen_ = monitor.rcMonitor;
  if (mouse_hook_ == nullptr) {
    if (active_mouse_guard_ != nullptr && active_mouse_guard_ != this) return false;
    active_mouse_guard_ = this;
    mouse_hook_ = SetWindowsHookExW(WH_MOUSE_LL, LowLevelMouseProc,
                                  GetModuleHandleW(nullptr), 0);
    if (mouse_hook_ == nullptr) {
      active_mouse_guard_ = nullptr;
      return false;
    }
  }
  POINT point{};
  if (GetCursorPos(&point)) GuardBottomEdge(point);
  return true;
}

/// Removes the process-owned hook without changing the system taskbar or cursor clipping.
void WindowsExperience::ReleaseMouseGuard() {
  fullscreen_monitor_ = nullptr;
  if (active_mouse_guard_ == this) active_mouse_guard_ = nullptr;
  if (mouse_hook_ != nullptr) {
    UnhookWindowsHookEx(mouse_hook_);
    mouse_hook_ = nullptr;
  }
}

/// Skips the shell hotspot while permitting side exits and passage to a display below.
bool WindowsExperience::GuardBottomEdge(const POINT& point) {
  if (!fullscreen_ || GetForegroundWindow() != window_) return false;
  POINT target{};
  if (!PlanFullscreenBottomEdge(fullscreen_screen_, point, nullptr, &target)) {
    return false;
  }
  const POINT across{point.x, fullscreen_screen_.bottom};
  const HMONITOR below = MonitorFromPoint(across, MONITOR_DEFAULTTONULL);
  MONITORINFO neighbor{sizeof(MONITORINFO)};
  if (below != nullptr && below != fullscreen_monitor_ &&
      GetMonitorInfoW(below, &neighbor)) {
    PlanFullscreenBottomEdge(fullscreen_screen_, point, &neighbor.rcMonitor, &target);
  }
  return SetCursorPos(target.x, target.y) != FALSE;
}

/// Consumes only redirected mouse movement; clicks, wheel events and other apps pass through.
LRESULT CALLBACK WindowsExperience::LowLevelMouseProc(int code, WPARAM message,
                                                     LPARAM data) {
  if (code == HC_ACTION && message == WM_MOUSEMOVE && active_mouse_guard_ != nullptr) {
    const auto* mouse = reinterpret_cast<const MSLLHOOKSTRUCT*>(data);
    if (active_mouse_guard_->GuardBottomEdge(mouse->pt)) return 1;
  }
  return CallNextHookEx(nullptr, code, message, data);
}

/// Tracks fullscreen monitor moves and keeps shell protection tied to focus.
void WindowsExperience::OnWindowMessage(UINT message, WPARAM wparam) {
  if (message == WM_DESTROY) {
    ClearFullscreenState();
  } else if ((message == WM_ACTIVATEAPP && wparam == FALSE) ||
             (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE)) {
    ReleaseMouseGuard();
  } else if (fullscreen_ && (message == WM_ACTIVATEAPP || message == WM_ACTIVATE)) {
    SetFullscreen(true);
  } else if (message == WM_WINDOWPOSCHANGED) {
    if (window_fullscreen_ && !transitioning_fullscreen_ &&
        !::IsIconic(window_) && ::IsWindowVisible(window_)) {
      const HMONITOR monitor =
          ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
      if (monitor != nullptr && current_fullscreen_monitor_ != nullptr &&
          monitor != current_fullscreen_monitor_) {
        RefreshFullscreenGeometry(nullptr);
        return;
      }
    }
    if (fullscreen_) {
      RefreshMouseGuard();
    }
  }
}
