import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/main.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/platform/platform_services.dart';

/// Verifies that the Windows Runner controls the startup window.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Startup binds the HWND before notifying the Runner, which shows the window.
  test('Windows startup binds the HWND and notifies the Runner', () async {
    const windowChannel = MethodChannel('window_manager');
    const experienceChannel = MethodChannel(
      'com.focubili.app/windows_experience',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <(String, String)>[];
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      calls.add((windowChannel.name, call.method));
      return null;
    });
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      calls.add((experienceChannel.name, call.method));
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });

    await prepareDesktopStartupForTesting(
      platformServices: PlatformServices.forPlatform(AppPlatform.windows),
    );

    expect(calls, [
      (windowChannel.name, 'ensureInitialized'),
      (experienceChannel.name, 'markWindowManagerReady'),
    ]);
  });

  // Startup completes without notifying the Runner if the HWND binding fails.
  test('Windows startup skips notification if binding fails', () async {
    const windowChannel = MethodChannel('window_manager');
    const experienceChannel = MethodChannel(
      'com.focubili.app/windows_experience',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <(String, String)>[];
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      calls.add((windowChannel.name, call.method));
      throw PlatformException(code: 'initialization_failed');
    });
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      calls.add((experienceChannel.name, call.method));
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });

    await prepareDesktopStartupForTesting(
      platformServices: PlatformServices.forPlatform(AppPlatform.windows),
    );

    expect(calls, [(windowChannel.name, 'ensureInitialized')]);
  });
}
