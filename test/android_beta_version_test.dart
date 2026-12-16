import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/core/build_metadata.g.dart';

void main() {
  test(
    'stable release version keeps the separately installed Android debug preview',
    () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final numeric = RegExp(
        r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(numeric, isNotNull);
      expect(numeric!.group(1), '2.0.0');
      final build = int.parse(numeric.group(2)!);
      expect(build, 33);
      expect(build, greaterThan(32), reason: 'next after stable v1.9.0');
      final betaBuild = int.parse(
        RegExp(
          r'^focubili_beta_build_number:\s*([1-9][0-9]*)\s*$',
          multiLine: true,
        ).firstMatch(pubspec)!.group(1)!,
      );
      expect(
        betaBuild,
        greaterThan(2038),
        reason: 'next after v1.9.0 beta counter in the preview package',
      );
      final archived =
          jsonDecode(
                File('docs/beta5/apk-verification.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final archivedPreview = archived['localArm64'] as Map<String, dynamic>;
      expect(betaBuild, greaterThan(archivedPreview['versionCode'] as int));
      expect(betaBuild, lessThanOrEqualTo(65535));
      expect(appFallbackVersion, '${numeric.group(1)}+$build');
      expect(
        RegExp(
          r'^\s+msix_version:\s*(\S+)',
          multiLine: true,
        ).firstMatch(pubspec)!.group(1),
        '${numeric.group(1)}.$build',
      );
      expect(
        RegExp(
          r'^\s+output_name:\s*(\S+)',
          multiLine: true,
        ).firstMatch(pubspec)!.group(1),
        'FocuBili-v${numeric.group(1)}-windows-x64',
      );
      final gradle = File('android/app/build.gradle').readAsStringSync();
      expect(gradle, contains('applicationId "com.focubili.app"'));
      final debug = RegExp(
        r'debug\s*\{([^}]+)\}',
      ).firstMatch(gradle)!.group(1)!;
      expect(debug, contains('applicationIdSuffix ".preview"'));
      expect(debug, contains('versionNameSuffix "-debug"'));
      expect(debug, contains('焦点哔哩 Beta'));
      // Stable keeps the base package and plain version; only an explicit
      // signed Beta override uses the preview split and numbered suffix.
      final previewGuard = RegExp(
        r'release\s*\{\s*if \(betaNumber != null\)\s*\{([^}]+(?:\}[^}]+)?)\}',
      ).allMatches(gradle).last.group(1)!;
      expect(previewGuard, contains('applicationIdSuffix ".preview"'));
      expect(
        previewGuard,
        contains(r'versionNameSuffix "-beta.${betaNumber}"'),
      );
      final debugManifest = File(
        'android/app/src/debug/AndroidManifest.xml',
      ).readAsStringSync();
      expect(debugManifest, contains(r'android:label="${appLabel}"'));
    },
  );
}
