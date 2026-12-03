#ifndef RUNNER_WINDOW_GEOMETRY_H_
#define RUNNER_WINDOW_GEOMETRY_H_

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>

inline constexpr int kPreferredStartupWindowWidth = 1280;
inline constexpr int kPreferredStartupWindowHeight = 800;
inline constexpr int kMinimumWindowWidth = 900;
inline constexpr int kMinimumWindowHeight = 640;

// Saturates coordinates before converting them back to a Win32 LONG.
inline LONG ToWindowLong(int64_t value) {
  return static_cast<LONG>(std::clamp<int64_t>(
      value, (std::numeric_limits<LONG>::min)(),
      (std::numeric_limits<LONG>::max)()));
}

// Returns a nonnegative width that fits in a Win32 size argument.
inline int RectWidth(const RECT& rect) {
  return static_cast<int>(std::clamp<int64_t>(
      int64_t{rect.right} - rect.left, 0, (std::numeric_limits<int>::max)()));
}

// Returns a nonnegative height that fits in a Win32 size argument.
inline int RectHeight(const RECT& rect) {
  return static_cast<int>(std::clamp<int64_t>(
      int64_t{rect.bottom} - rect.top, 0, (std::numeric_limits<int>::max)()));
}

// Scales a logical dimension and bounds it before converting from double.
inline int64_t ScaleWindowDimension(int logical_size, double scale_factor,
                                    int64_t work_size) {
  if (logical_size <= 0) {
    return 1;
  }
  if (!(scale_factor > 0.0)) {
    scale_factor = 1.0;
  }
  return static_cast<int64_t>(std::clamp(
      std::round(logical_size * scale_factor), 1.0,
      static_cast<double>(work_size)));
}

// Centers a DPI-scaled startup window within the monitor's physical work area.
inline RECT CalculateStartupWindowRect(
    const RECT& work_area, double scale_factor,
    int preferred_logical_width = kPreferredStartupWindowWidth,
    int preferred_logical_height = kPreferredStartupWindowHeight) {
  const int64_t work_width =
      (std::max<int64_t>)(1, int64_t{work_area.right} - work_area.left);
  const int64_t work_height =
      (std::max<int64_t>)(1, int64_t{work_area.bottom} - work_area.top);
  const int64_t width =
      ScaleWindowDimension(preferred_logical_width, scale_factor, work_width);
  const int64_t height =
      ScaleWindowDimension(preferred_logical_height, scale_factor, work_height);
  const int64_t left = work_area.left + (work_width - width) / 2;
  const int64_t top = work_area.top + (work_height - height) / 2;
  return {ToWindowLong(left), ToWindowLong(top), ToWindowLong(left + width),
          ToWindowLong(top + height)};
}

// Caps the DPI-scaled resize minimum at the available physical work area.
inline POINT CalculateMinimumTrackSize(
    const RECT& work_area, double scale_factor,
    int preferred_min_logical_width = kMinimumWindowWidth,
    int preferred_min_logical_height = kMinimumWindowHeight) {
  const int64_t work_width =
      (std::max<int64_t>)(1, int64_t{work_area.right} - work_area.left);
  const int64_t work_height =
      (std::max<int64_t>)(1, int64_t{work_area.bottom} - work_area.top);
  return {
      ToWindowLong(ScaleWindowDimension(preferred_min_logical_width,
                                        scale_factor, work_width)),
      ToWindowLong(ScaleWindowDimension(preferred_min_logical_height,
                                        scale_factor, work_height)),
  };
}

// Limits dimensions to the work area and keeps the suggested drag origin.
inline RECT ClampWindowSizePreserveOrigin(const RECT& rect,
                                          const RECT& work_area) {
  const int64_t width = (std::max<int64_t>)(
      0, (std::min)(int64_t{rect.right} - rect.left,
                    int64_t{work_area.right} - work_area.left));
  const int64_t height = (std::max<int64_t>)(
      0, (std::min)(int64_t{rect.bottom} - rect.top,
                    int64_t{work_area.bottom} - work_area.top));
  return {rect.left, rect.top, ToWindowLong(rect.left + width),
          ToWindowLong(rect.top + height)};
}

// Fits the window into the work area, moving it only when an edge is outside.
inline RECT ClampWindowRectToWorkArea(const RECT& rect, const RECT& work_area) {
  const RECT sized = ClampWindowSizePreserveOrigin(rect, work_area);
  const int64_t width = int64_t{sized.right} - sized.left;
  const int64_t height = int64_t{sized.bottom} - sized.top;
  const int64_t left = std::clamp<int64_t>(
      sized.left, work_area.left,
      (std::max<int64_t>)(work_area.left, work_area.right - width));
  const int64_t top = std::clamp<int64_t>(
      sized.top, work_area.top,
      (std::max<int64_t>)(work_area.top, work_area.bottom - height));
  return {ToWindowLong(left), ToWindowLong(top), ToWindowLong(left + width),
          ToWindowLong(top + height)};
}

// Checks that the fullscreen client area covers the entire physical monitor.
inline bool IsFullscreenClientAligned(const RECT& client_screen_rect,
                                      const RECT& monitor_rect) {
  return client_screen_rect.left == monitor_rect.left &&
         client_screen_rect.top == monitor_rect.top &&
         client_screen_rect.right == monitor_rect.right &&
         client_screen_rect.bottom == monitor_rect.bottom;
}

#endif  // RUNNER_WINDOW_GEOMETRY_H_
