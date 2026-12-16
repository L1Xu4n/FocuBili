import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/layout/adaptive_page_frame.dart';
import '../../services/diagnostic_export_service.dart';
import '../../services/network_diagnostics.dart';
import '../../services/problem_diagnostics_service.dart';

enum _ExportChoice { summary, archive }

/// 展示可脱敏复制的基础环境、最近错误和清空入口的问题诊断 MVP 页面。
class ProblemDiagnosticsPage extends StatefulWidget {
  /// 创建问题诊断页面；测试可注入内存服务和固定环境信息。
  const ProblemDiagnosticsPage({
    super.key,
    this.diagnosticsService,
    this.exportService = const DiagnosticExportService(),
    this.networkCheck,
  });
  final DiagnosticExportService exportService;
  final NetworkSelfCheck? networkCheck;

  final ProblemDiagnosticsService? diagnosticsService;

  /// 创建负责加载、复制和清空诊断记录的页面状态。
  @override
  State<ProblemDiagnosticsPage> createState() => _ProblemDiagnosticsPageState();
}

/// 管理诊断快照的异步读取，并把用户操作反馈为简短提示。
class _ProblemDiagnosticsPageState extends State<ProblemDiagnosticsPage> {
  late final ProblemDiagnosticsService _diagnosticsService;
  ProblemDiagnosticsSnapshot? _snapshot;
  bool _loading = true;
  bool _exporting = false;
  bool _checking = false;
  List<NetworkCheckResult> _results = const [];
  bool get _busy => _loading || _exporting || _clearing || _checking;
  bool _clearing = false;

  /// 初始化诊断服务并读取一次当前环境与最近错误。
  @override
  void initState() {
    super.initState();
    _diagnosticsService =
        widget.diagnosticsService ?? ProblemDiagnosticsService();
    unawaited(_loadSnapshot());
  }

  /// 进入或刷新页面时自动读取完整诊断，包括 Android WebView 信息。
  Future<void> _loadSnapshot() async {
    if (mounted) {
      setState(() => _loading = true);
    }
    try {
      final ProblemDiagnosticsSnapshot snapshot = await _diagnosticsService
          .loadSnapshot(refreshWebViewInfo: true);
      if (mounted) {
        setState(() {
          _snapshot = snapshot;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
        _showMessage('暂时无法读取诊断信息，请稍后重试。');
      }
    }
  }

  /// 展示自动读取的内核状态、包名、版本和默认渲染方式。
  Widget _buildWebViewCard(ProblemDiagnosticsSnapshot snapshot) {
    final info = snapshot.webViewInfo;
    return Card(
      key: const Key('webview-diagnostics-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('WebView 信息', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (info == null)
              const Text('当前设备未提供 WebView 信息。')
            else ...<Widget>[
              _buildInfoRow('内核状态', info.statusLabel),
              _buildInfoRow(
                '内核包名',
                info.packageName.isEmpty ? '未知' : info.packageName,
              ),
              _buildInfoRow('内核版本', info.version.isEmpty ? '未知' : info.version),
              _buildInfoRow('默认渲染', info.compositionLabel),
              if (info.message.isNotEmpty) Text(info.message),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _exportDiagnostics() async {
    if (_busy) return;
    final mobile = widget.exportService.mobile;
    try {
      final choice = await showDialog<_ExportChoice>(
        context: context,
        builder: (dialog) => SimpleDialog(
          title: const Text('导出诊断信息'),
          children: [
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('复制简短诊断'),
              subtitle: const Text('版本、系统和最近 5 条记录'),
              onTap: () => Navigator.pop(dialog, _ExportChoice.summary),
            ),
            ListTile(
              leading: Icon(
                mobile ? Icons.share_outlined : Icons.folder_zip_outlined,
              ),
              title: Text(mobile ? '分享完整日志 ZIP' : '另存完整日志 ZIP'),
              subtitle: Text(
                '包含设备环境和本机保留的全部脱敏诊断、提醒、网络及字幕日志。'
                '${mobile ? '选择接收应用后分享。' : '选择保存位置。'}',
              ),
              onTap: () => Navigator.pop(dialog, _ExportChoice.archive),
            ),
          ],
        ),
      );
      if (!mounted || choice == null || _busy) return;
      setState(() => _exporting = true);
      if (choice == _ExportChoice.summary) {
        final snapshot = await _diagnosticsService.loadSnapshot(
          strictStorage: true,
        );
        if (!mounted) return;
        await Clipboard.setData(
          ClipboardData(text: _diagnosticsService.formatSummary(snapshot)),
        );
        if (mounted) _showMessage('简短诊断已复制。');
      } else {
        final box = context.findRenderObject()! as RenderBox;
        final origin = box.localToGlobal(Offset.zero) & box.size;
        final done = await widget.exportService.export(
          _diagnosticsService,
          origin,
        );
        if (mounted && done) _showMessage(mobile ? '已交给系统分享。' : '诊断日志已保存。');
      }
    } catch (_) {
      if (mounted) _showMessage('导出失败，请检查诊断记录、存储权限或分享服务后重试。');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _checkNetwork() async {
    if (_busy) return;
    setState(() {
      _checking = true;
      _results = const [];
    });
    try {
      final results = await (widget.networkCheck ?? NetworkSelfCheck()).run();
      for (final result in results) {
        await _diagnosticsService.recordCheck(result);
      }
      if (!mounted) return;
      setState(() => _results = results);
      await _loadSnapshot();
    } catch (_) {
      if (mounted) _showMessage('网络自检未完成，请稍后重试。');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Widget _buildNetworkCheck(bool windows) => Card(
    child: Column(
      children: [
        ListTile(
          leading: const Icon(Icons.network_check),
          title: Text(
            _checking
                ? '正在检查网络…'
                : windows
                ? '网络自检与修复'
                : '网络自检',
          ),
          subtitle: Text(
            '匿名连接 B 站视频和扫码接口，检查 DNS、TCP、TLS 和 HTTP。'
            '${windows ? '证书验证失败时尝试通过 Windows 复检。' : ''}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _busy ? null : _checkNetwork,
        ),
        if (_checking) const LinearProgressIndicator(),
        for (final result in _results)
          ListTile(
            dense: true,
            leading: Icon(
              result.ok ? Icons.check_circle_outline : Icons.error_outline,
            ),
            title: Text('${result.endpoint.label} · ${result.message}'),
            subtitle: Text(
              result.stages.entries
                  .map((item) => '${item.key.toUpperCase()} ${item.value}')
                  .join('  ·  '),
            ),
          ),
      ],
    ),
  );

  /// 清空本机最近错误后重新读取页面，应用版本、设备信息和其他用户数据不会受影响。
  Future<void> _clearDiagnostics() async {
    if (_busy) {
      return;
    }
    setState(() => _clearing = true);
    try {
      await _diagnosticsService.clearRecentErrors();
      if (!mounted) return;
      setState(() => _results = const []);
      await _loadSnapshot();
      if (mounted) {
        _showMessage('诊断记录已清空。');
      }
    } catch (_) {
      if (mounted) {
        _showMessage('清空失败，请稍后重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      }
    }
  }

  /// 显示统一的短提示，避免重复的 SnackBar 叠在页面底部。
  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 创建一行“标签 + 内容”的基础环境信息，内容过长时仍能安全换行。
  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 82,
            child: Text(
              '$label：',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// 创建包含应用版本、系统版本、设备型号和生成时间的基础环境信息卡片。
  Widget _buildEnvironmentCard(ProblemDiagnosticsSnapshot snapshot) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  snapshot.deviceInfo.isWindows
                      ? Icons.desktop_windows_outlined
                      : Icons.phone_android_rounded,
                ),
                const SizedBox(width: 8),
                Text(
                  '基础环境信息',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _buildInfoRow('应用版本', snapshot.appVersion),
            _buildInfoRow('BuildTime', snapshot.buildTime),
            _buildInfoRow('系统版本', snapshot.deviceInfo.systemLabel),
            _buildInfoRow('设备类型', snapshot.deviceInfo.model),
            _buildInfoRow(
              '生成时间',
              formatDiagnosticDateTime(snapshot.generatedAt),
            ),
          ],
        ),
      ),
    );
  }

  /// 创建平台提醒状态卡片；Windows 展示 Toast，Android 展示精确闹钟和后台限制。
  Widget _buildReminderDiagnosticsCard(
    ReminderDiagnosticsSnapshot diagnostics,
    DiagnosticDeviceInfo deviceInfo,
  ) {
    final List<ReminderDiagnosticEvent> visibleEvents = diagnostics.events
        .take(6)
        .toList(growable: false);
    return Card(
      key: const Key('reminder-diagnostics-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.alarm_on_outlined),
                const SizedBox(width: 8),
                Text(
                  '提醒诊断',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _buildInfoRow('待触发', '${diagnostics.pendingCount} 条'),
            if (deviceInfo.isWindows) ...<Widget>[
              _buildInfoRow('提醒方式', 'Windows Toast'),
              _buildInfoRow(
                'Toast 状态',
                diagnostics.notificationsEnabled ? '可用' : '不可用',
              ),
            ] else ...<Widget>[
              _buildInfoRow(
                '精确闹钟',
                diagnostics.exactAlarmAllowed ? '已允许' : '未允许',
              ),
              _buildInfoRow(
                '通知状态',
                diagnostics.notificationsEnabled ? '已开启' : '未开启',
              ),
              _buildInfoRow(
                '后台限制',
                diagnostics.backgroundRestricted ? '系统正在限制' : '未检测到限制',
              ),
            ],
            _buildInfoRow(
              '最近安排',
              diagnostics.lastScheduledAt == null
                  ? '从未'
                  : formatDiagnosticDateTime(diagnostics.lastScheduledAt!),
            ),
            _buildInfoRow(
              '最近触发',
              diagnostics.lastTriggeredAt == null
                  ? '从未'
                  : formatDiagnosticDateTime(diagnostics.lastTriggeredAt!),
            ),
            const SizedBox(height: 8),
            Text(
              '最近系统事件',
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            if (visibleEvents.isEmpty)
              const Text('暂无提醒安排或触发记录。')
            else
              ...visibleEvents.map(
                (ReminderDiagnosticEvent event) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${formatDiagnosticDateTime(event.occurredAt)}  '
                    '${event.typeLabel}：${event.resultLabel}'
                    '${event.mode.isEmpty ? '' : '（${event.mode}）'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 创建一条最近错误卡片，显示人类可读说明和有限的脱敏附加状态。
  Widget _buildErrorCard(ProblemDiagnosticEntry entry) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  entry.category == 'playbackRequest'
                      ? Icons.info_outline_rounded
                      : Icons.error_outline_rounded,
                  color: entry.category == 'playbackRequest'
                      ? colors.primary
                      : colors.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    formatDiagnosticDateTime(entry.occurredAt),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _buildInfoRow('分类', entry.categoryLabel),
            _buildInfoRow('操作', entry.operationLabel),
            if (entry.errorCode != null)
              _buildInfoRow('错误代码', entry.errorCode.toString()),
            _buildInfoRow('说明', entry.description),
            if (entry.additionalInfo.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '附加信息',
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              ...entry.additionalInfo.entries.map(
                (MapEntry<String, String> item) => Text(
                  '- ${item.key}: ${item.value}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 创建最近错误区域；没有记录时明确说明当前设备尚未捕获到可诊断错误。
  Widget _buildRecentErrors(ProblemDiagnosticsSnapshot snapshot) {
    final List<ProblemDiagnosticEntry> errors = snapshot.recentErrors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text(
            '最近诊断记录',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        if (errors.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.check_circle_outline_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '暂无诊断记录。遇到播放或网络问题时，可在这里查看最近的脱敏信息。',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ...errors.map(_buildErrorCard),
      ],
    );
  }

  /// 页面顶部提供简短复制和完整日志两种导出方式。
  Widget _buildCopyButton() => FilledButton.icon(
    key: const Key('copy-problem-diagnostics'),
    onPressed: _busy ? null : _exportDiagnostics,
    icon: _exporting
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.ios_share_rounded),
    label: Text(_exporting ? '正在处理…' : '导出诊断信息'),
  );

  /// 创建底部清空和隐私说明区域，保留已有记录管理入口。
  Widget _buildActions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 14),
        OutlinedButton.icon(
          key: const Key('clear-problem-diagnostics'),
          // 清空按钮函数只删除本机诊断记录，不会影响账号、笔记、观看记录或学习清单。
          onPressed: _busy ? null : _clearDiagnostics,
          icon: _clearing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_sweep_outlined),
          label: Text(_clearing ? '正在清空…' : '清空诊断记录'),
        ),
        const SizedBox(height: 18),
        Text(
          '隐私说明：本诊断信息不包含登录凭据、Cookie、搜索内容、笔记正文、专注目标或完整请求地址。',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// 构建诊断页面，复制入口放在正文最上方，环境和错误记录在其后。
  @override
  Widget build(BuildContext context) {
    final ProblemDiagnosticsSnapshot? snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('问题诊断'),
        actions: <Widget>[
          IconButton(
            key: const Key('reload-problem-diagnostics'),
            // 刷新按钮函数重新读取环境和最近错误，不发送任何网络请求。
            onPressed: _busy ? null : () => unawaited(_loadSnapshot()),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新诊断信息',
          ),
        ],
      ),
      body: AdaptivePageFrame(
        maxWidth: 900,
        child: snapshot == null && _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                // 下拉刷新函数重新读取本机诊断快照，适合用户遇到新问题后马上查看。
                onRefresh: () async {
                  if (!_busy) await _loadSnapshot();
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: <Widget>[
                    _buildCopyButton(),
                    const SizedBox(height: 12),
                    if (snapshot != null) ...<Widget>[
                      _buildNetworkCheck(snapshot.deviceInfo.isWindows),
                      _buildEnvironmentCard(snapshot),
                      if (snapshot.deviceInfo.platformName.toLowerCase() ==
                          'android')
                        _buildWebViewCard(snapshot),
                      const SizedBox(height: 8),
                      _buildReminderDiagnosticsCard(
                        snapshot.reminderDiagnostics,
                        snapshot.deviceInfo,
                      ),
                      Card(
                        child: ExpansionTile(
                          key: const Key('runtime-environment-diagnostics'),
                          title: const Text('详细运行环境'),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            12,
                          ),
                          children: [
                            for (final entry in {
                              ...snapshot.environment,
                              ...snapshot.deviceInfo.publicInfo,
                            }.entries)
                              _buildInfoRow(entry.key, entry.value),
                          ],
                        ),
                      ),
                      _buildRecentErrors(snapshot),
                    ],
                    _buildActions(),
                  ],
                ),
              ),
      ),
    );
  }
}
