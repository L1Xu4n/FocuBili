import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 验证 Windows 安装器保持普通用户可安装、稳定升级身份和完整目录分发约束。
void main() {
  /// 检查安装脚本使用构建参数，而不是把某一个版本号永久写死在安装器配置里。
  test('Windows EXE 安装器使用动态版本和稳定应用身份', () {
    final String installer = File(
      'windows/installer/FocuBili.iss',
    ).readAsStringSync();

    expect(
      installer,
      contains('AppId={{8B7E1A0E-C692-4BA8-A2BA-B0F78ED60A26}'),
    );
    expect(installer, contains('AppVersion={#AppVersion}'));
    expect(installer, contains('VersionInfoVersion={#AppVersion}.{#AppBuild}'));
    expect(installer, contains('PrivilegesRequired=lowest'));
    expect(installer, contains('MinVersion=10.0.17763'));
    expect(installer, contains('Source: "{#SourceDir}\\*"'));
    expect(
      installer,
      contains('Flags: ignoreversion recursesubdirs createallsubdirs'),
    );
  });

  /// 检查构建脚本会复制 VC++ 运行库并在删除旧产物前限制目标目录。
  test('Windows 打包脚本包含运行库与安全清理检查', () {
    final String buildScript = File(
      'windows/installer/build_windows_packages.ps1',
    ).readAsStringSync();

    expect(buildScript, contains('Find-VcRuntimeDirectory'));
    expect(buildScript, contains('Assert-SafeInstallerOutputPath'));
    expect(
      buildScript,
      contains("@('vcruntime140.dll', 'vcruntime140_1.dll', 'msvcp140.dll')"),
    );
    expect(buildScript, contains('Compress-Archive'));
    expect(buildScript, contains('vswhere.exe'));
    expect(
      buildScript,
      contains('Microsoft.VisualStudio.Component.VC.Tools.x86.x64'),
    );
    expect(buildScript, contains("-Filter 'Microsoft.VC*.CRT'"));
    expect(buildScript, isNot(contains(r'Microsoft Visual Studio\2022')));
    expect(
      buildScript,
      contains('Inno Setup did not produce the expected installer'),
    );
  });

  /// 检查启动、最小尺寸和全屏切换均由原生 Runner 管理。
  test('Windows Runner 按工作区限制窗口尺寸并管理原生全屏', () {
    final String geometry = File(
      'windows/runner/window_geometry.h',
    ).readAsStringSync();
    final String mainRunner = File(
      'windows/runner/main.cpp',
    ).readAsStringSync();
    final String windowRunner = File(
      'windows/runner/win32_window.cpp',
    ).readAsStringSync();
    final String flutterRunner = File(
      'windows/runner/flutter_window.cpp',
    ).readAsStringSync();
    final String experience = File(
      'windows/runner/windows_experience.cpp',
    ).readAsStringSync();

    expect(geometry, contains('kPreferredStartupWindowWidth = 1280'));
    expect(geometry, contains('kPreferredStartupWindowHeight = 800'));
    expect(geometry, contains('kMinimumWindowWidth = 900'));
    expect(geometry, contains('kMinimumWindowHeight = 640'));
    expect(geometry, contains('CalculateStartupWindowRect'));
    expect(geometry, contains('CalculateMinimumTrackSize'));
    expect(geometry, contains('ClampWindowRectToWorkArea'));
    expect(geometry, contains('ClampWindowSizePreserveOrigin'));
    expect(geometry, contains('IsFullscreenClientAligned'));
    expect(geometry, contains('int RectWidth(const RECT& rect)'));
    expect(geometry, contains('int RectHeight(const RECT& rect)'));
    expect(mainRunner, contains('CalculatePrimaryStartupRect()'));
    expect(mainRunner, contains('window.CreatePhysical('));
    expect(windowRunner, contains('!::IsIconic(hwnd)'));
    expect(windowRunner, contains('RectWidth(bounds), RectHeight(bounds)'));
    expect(experience, contains('RectWidth(target), RectHeight(target)'));
    expect(
      windowRunner,
      contains(
        RegExp(
          r'case WM_GETMINMAXINFO: \{\s*'
          r'DefWindowProc\(hwnd, message, wparam, lparam\);\s*'
          r'ApplyMinimumTrackSize\(hwnd, lparam\);\s*return 0;',
        ),
      ),
    );
    final RegExp minimumBeforePlugins = RegExp(
      r'if \(message == WM_GETMINMAXINFO\) \{\s*'
      r'DefWindowProc\(hwnd, message, wparam, lparam\);\s*'
      r'ApplyMinimumTrackSize\(hwnd, lparam\);\s*return 0;',
    );
    expect(flutterRunner, contains(minimumBeforePlugins));
    expect(
      minimumBeforePlugins.firstMatch(flutterRunner)!.end,
      lessThan(flutterRunner.indexOf('HandleTopLevelWindowProc(')),
    );
    final RegExp earlyDpiBeforePlugins = RegExp(
      r'if \(message == WM_DPICHANGED && !window_manager_ready_\) \{\s*'
      r'if \(lparam != 0\) \{\s*pending_early_dpi_wparam_ = wparam;\s*'
      r'pending_early_dpi_rect_ = '
      r'\*reinterpret_cast<const RECT\*>\(lparam\);\s*'
      r'has_pending_early_dpi_ = true;\s*\}\s*'
      r'return Win32Window::MessageHandler\(hwnd, message, wparam, lparam\);',
    );
    expect(flutterRunner, contains(earlyDpiBeforePlugins));
    expect(
      earlyDpiBeforePlugins.firstMatch(flutterRunner)!.end,
      lessThan(flutterRunner.indexOf('HandleTopLevelWindowProc(')),
    );
    expect(flutterRunner, contains('[this]() { OnWindowManagerReady(); }'));
    expect(flutterRunner, contains('std::exchange(has_pending_early_dpi_'));
    expect(
      experience,
      contains(
        RegExp(
          r'"markWindowManagerReady"\) \{\s*'
          r'if \(on_window_manager_ready_\) \{\s*'
          r'on_window_manager_ready_\(\);\s*\}\s*'
          r'result->Success\(flutter::EncodableValue\(true\)\);',
        ),
      ),
    );
    expect(
      flutterRunner,
      contains(
        RegExp(
          r'if \(message == WM_ENTERSIZEMOVE\) \{\s*'
          r'OnEnterSizeMove\(\);\s*\} else if \(message == WM_EXITSIZEMOVE\) '
          r'\{\s*OnExitSizeMove\(hwnd\);\s*\}\s*(?://[^\n]*\n\s*)?'
          r'if \(flutter_controller_\) \{\s*std::optional<LRESULT> result =\s*'
          r'flutter_controller_->HandleTopLevelWindowProc\(',
        ),
      ),
    );
    expect(experience, contains('"setWindowFullscreen"'));
    expect(experience, contains('"isWindowFullscreen"'));
    expect(experience, contains('::SetWindowPlacement('));
    expect(
      experience,
      contains('ApplyFullscreenBounds(window_, monitor_info.rcMonitor, false)'),
    );
    expect(
      experience,
      contains(
        RegExp(
          r'activate \? flags\s*'
          r': flags \| SWP_NOZORDER \| SWP_NOACTIVATE',
        ),
      ),
    );
    expect(
      experience,
      contains(
        RegExp(
          r'if \(transitioning_fullscreen_\) \{\s*'
          r'pending_fullscreen_refresh_ = true;\s*'
          r'if \(preferred_rect != nullptr\) \{\s*'
          r'has_pending_refresh_rect_ = true;\s*'
          r'pending_refresh_rect_ = \*preferred_rect;\s*\}\s*'
          r'return true;\s*\}\s*'
          r'if \(!window_fullscreen_ \|\| ::IsIconic\(window_\) \|\|\s*'
          r'!::IsWindowVisible\(window_\)\)',
        ),
      ),
    );
    expect(experience, contains('window_fullscreen_ || saved_state_.valid'));
    expect(experience, contains('view != nullptr &&'));
    expect(
      experience,
      contains(
        RegExp(
          r'const bool refreshed = '
          r'RefreshFullscreenGeometry\(has_rect \? &rect : nullptr\);\s*'
          r'if \(!refreshed\) \{\s*const ScopedFullscreenTransition '
          r'transition\(transitioning_fullscreen_\);\s*'
          r'RollbackFullscreenEntry\(\);\s*return false;',
        ),
      ),
    );
    expect(
      experience,
      contains(
        RegExp(
          r'if \(!saved_state_\.valid\) \{\s*saved_state_ = state;\s*\}\s*'
          r'if \(is_maximized\) \{\s*::ShowWindow\(window_, SW_RESTORE\);\s*'
          r'\}\s*if \(!ApplyBorderlessFullscreen\([^;]+\)\) \{\s*'
          r'RollbackFullscreenEntry\(\);\s*return false;',
        ),
      ),
    );
    expect(
      experience,
      contains(
        RegExp(
          r'const bool rolled_back = RestoreWindowState\(saved_state_, false\);'
          r'\s*if \(rolled_back\) \{\s*saved_state_ = \{\};\s*\}\s*'
          r'window_fullscreen_ = false;',
        ),
      ),
    );
    expect(experience, contains('bool bounds_restored = false;'));
    expect(experience, contains('bounds_restored && view_synced'));
    expect(experience, contains('!window_fullscreen_ && !saved_state_.valid'));
    expect(
      experience,
      contains(
        RegExp(
          r'const bool restored = RestoreWindowState\(saved_state_, true\);\s*'
          r'if \(!restored\) \{\s*(?://[^\n]*\n\s*)?'
          r'window_fullscreen_ = ReapplyFullscreenAfterFailedExit\(\);\s*'
          r'if \(window_fullscreen_\) \{\s*SetFullscreen\(true\);\s*'
          r'\} else \{\s*current_fullscreen_monitor_ = nullptr;\s*\}\s*'
          r'pending_fullscreen_refresh_ = false;\s*'
          r'has_pending_refresh_rect_ = false;\s*return false;',
        ),
      ),
    );
    expect(
      experience,
      contains('SyncFlutterView(window) && HasFullscreenClientBounds('),
    );
    expect(
      experience,
      contains('for (int attempt = 0; attempt < 3; ++attempt)'),
    );
    expect(experience, contains('::MonitorFromRect(&hint,'));
    expect(
      experience,
      contains('pending_fullscreen_refresh_ && has_pending_refresh_rect_'),
    );
    expect(experience, contains('monitor != current_fullscreen_monitor_'));
  });

  /// 检查官方登录 WebView 标题栏子进程不会被主应用的单实例互斥锁提前拦截。
  test('Windows Runner 仅为 WebView 标题栏子进程绕过单实例锁', () {
    final String mainRunner = File(
      'windows/runner/main.cpp',
    ).readAsStringSync();

    expect(mainRunner, contains('IsWebViewTitleBarProcess()'));
    expect(mainRunner, contains('L"web_view_title_bar"'));
    expect(mainRunner, contains('if (!is_webview_title_bar)'));
    expect(mainRunner, contains(r'L"Local\\FocuBili.SingleInstance"'));
  });
}
