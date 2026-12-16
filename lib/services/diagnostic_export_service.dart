import 'dart:convert';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:share_plus/share_plus.dart';

import '../platform/app_platform.dart';
import 'local_export_service.dart';
import 'network_diagnostics.dart';
import 'problem_diagnostics_service.dart';
import 'subtitle_diagnostic_log.dart';

/// Only include typed, shareable diagnostics. Never enumerate app files or preferences.
class DiagnosticExportService {
  const DiagnosticExportService({
    this.platform,
    this.share,
    this.local = const LocalExportService(),
  });

  final AppPlatform? platform;
  final Future<ShareResult> Function(ShareParams)? share;
  final LocalExportService local;
  bool get mobile => (platform ?? AppPlatformDetector.current).isMobile;

  Future<bool> export(ProblemDiagnosticsService service, Rect origin) async {
    final snapshot = await service.loadSnapshot(strictStorage: true, all: true);
    final archive = Archive()
      ..addFile(
        ArchiveFile.string('diagnostics.txt', service.formatReport(snapshot)),
      )
      ..addFile(
        ArchiveFile.string(
          'events.json',
          jsonEncode([
            for (final event in snapshot.recentErrors) event.toJson(),
          ]),
        ),
      )
      ..addFile(
        ArchiveFile.string('network.json', jsonEncode(NetworkTrace.events)),
      )
      ..addFile(
        ArchiveFile.string(
          'subtitles.json',
          jsonEncode(SubtitleDiagnosticLog.instance.exportEvents),
        ),
      );
    final name =
        'FocuBili-diagnostics-${snapshot.generatedAt.millisecondsSinceEpoch}.zip';
    final bytes = ZipEncoder().encodeBytes(archive);
    if (!mobile) {
      return await local.save(
            fileName: name,
            bytes: bytes,
            dialogTitle: '保存完整诊断日志',
          ) !=
          null;
    }
    final result = await (share ?? SharePlus.instance.share)(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/zip', name: name)],
        fileNameOverrides: [name],
        sharePositionOrigin: origin,
      ),
    );
    // Some platforms cannot report whether the recipient was selected.
    return result.status == ShareResultStatus.success;
  }
}
