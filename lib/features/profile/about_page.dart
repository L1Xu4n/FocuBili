import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/layout/adaptive_page_frame.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/settings_icon_slot.dart';
import '../../core/widgets/v7_surface.dart';
import '../../services/app_update_service.dart';
import '../../core/build_metadata.g.dart';

/// 打开外部链接的可注入函数类型，组件测试用它避免真的离开 App。
typedef ExternalUrlLauncher = Future<bool> Function(Uri uri);

final _numberedBetaVersion = RegExp(
  r'^((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))'
  r'-beta\.([1-9][0-9]*)(?:\+([1-9][0-9]*))?$',
);

/// Formats an official numbered Beta for display while leaving versions intact.
String formatAboutVersionLabel(String rawVersion) {
  final beta = _numberedBetaVersion.firstMatch(rawVersion);
  if (beta == null || beta.end != rawVersion.length) return '版本 $rawVersion';
  final build = beta[3];
  final buildLabel = build == null ? '' : ' · 构建 $build';
  return '版本 v${beta[1]} 测试版（Beta ${beta[2]}$buildLabel）';
}

/// 展示项目来源、QQ 群、负责人、安装版本和 GitHub Release 更新状态。
class AboutPage extends StatefulWidget {
  /// 创建关于页；测试可注入更新控制器和不会真正打开浏览器的函数。
  const AboutPage({super.key, this.controller, this.externalUrlLauncher});

  final AppUpdateController? controller;
  final ExternalUrlLauncher? externalUrlLauncher;

  /// 创建负责监听全局更新状态的页面状态。
  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  AppUpdateController? _controller;

  static final Uri _projectUri = Uri.parse(
    'https://github.com/L1Xu4n/FocuBili',
  );
  static final Uri _ownerUri = Uri.parse('https://github.com/L1Xu4n');
  static final Uri _promoVideoUri = Uri.parse(
    'https://www.bilibili.com/video/BV1dyaG6kEAu',
  );
  static final Uri _qqGroupUri = Uri.parse('https://qm.qq.com/q/szv665wx7W');

  /// 连接应用级更新控制器，并在首次进入时补读本机版本信息。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppUpdateController controller =
        widget.controller ?? AppUpdateScope.of(context);
    if (!identical(controller, _controller)) {
      _controller?.removeListener(_handleUpdateChanged);
      _controller = controller..addListener(_handleUpdateChanged);
      if (!controller.loaded) {
        unawaited(controller.initialize(checkOnStart: false));
      }
    }
  }

  /// 更新状态变化时刷新版本、红点和按钮文案。
  void _handleUpdateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Hides the update badge after the controller saves the ignored version.
  Future<void> _ignoreUpdate() async {
    try {
      await _controller!.ignoreCurrentUpdate();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法保存忽略状态，请重试。')));
      }
    }
  }

  /// Requests an immediate update check and displays preference write errors.
  Future<void> _checkUpdate() async {
    try {
      await _controller!.checkNow();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法保存更新偏好，请重试。')));
      }
    }
  }

  /// 交给系统打开外部链接，失败时展示对应提示。
  Future<void> _open(Uri uri, {String failureMessage = '无法打开外部链接。'}) async {
    final ExternalUrlLauncher launcher =
        widget.externalUrlLauncher ?? _launchExternally;
    final bool opened = await launcher(uri);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(failureMessage)));
    }
  }

  /// 要求 url_launcher 离开当前 App，让 QQ 或系统默认浏览器处理链接。
  Future<bool> _launchExternally(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// 把内部更新状态转换成面向普通用户的中文说明。
  String _statusText(AppUpdateResult result) {
    if (result.status == AppUpdateStatus.available &&
        result.hasNewStableRelease &&
        result.latestVersion == result.availableStableVersion) {
      return '发现新的正式版 ${result.availableStableVersion}';
    }
    return switch (result.status) {
      AppUpdateStatus.idle => '尚未检查更新',
      AppUpdateStatus.disabled => '已关闭启动时检查更新',
      AppUpdateStatus.checking => '正在检查更新…',
      AppUpdateStatus.upToDate => '当前已是最新版本',
      AppUpdateStatus.available => '发现新版本 ${result.latestVersion}',
      AppUpdateStatus.failed => result.message ?? '暂时无法检查更新',
    };
  }

  /// 把 Release 摘要全部绘制为紧凑列表，未按约定提供摘要时不显示空区域。
  Widget _buildUpdateHighlights(AppUpdateResult result) {
    return Column(
      key: const Key('about-update-highlights'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '本次更新',
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        ...result.releaseHighlights.map(
          (String highlight) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('•  '),
                Expanded(child: Text(highlight)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 绘制应用信息、项目链接和更新检查卡片。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final AppUpdateController controller = _controller!;
    final AppUpdateResult result = controller.result;
    final AppUpdateResult? update = controller.availableUpdate;
    return Scaffold(
      backgroundColor: tokens.bg,
      appBar: AppBar(
        backgroundColor: tokens.bg,
        foregroundColor: tokens.text,
        title: const Text('关于'),
      ),
      body: AdaptivePageFrame(
        maxWidth: 900,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: <Widget>[
            V7CeramicCard(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset(
                        'assets/icon/focubili_icon.png',
                        width: 88,
                        height: 88,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '焦点哔哩 FocuBili',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      result.currentVersion.isEmpty
                          ? '版本信息读取中…'
                          : formatAboutVersionLabel(result.currentVersion),
                      key: const Key('about-version'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 8),
                    const SelectableText(
                      'BuildTime：$appBuildTime',
                      key: Key('about-build-time'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '用于个人学习、技术研究和专注观看公开视频的第三方客户端。',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _buildProjectLinksCard(
              tokens,
              child: Column(
                children: <Widget>[
                  ListTile(
                    leading: const SettingsIconSlot(icon: Icons.code_rounded),
                    title: const Text('项目地址'),
                    subtitle: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('github.com/L1Xu4n/FocuBili'),
                        Text('给焦点哔哩点个star叭~'),
                      ],
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () => _open(_projectUri),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: const SettingsIconSlot(
                      icon: Icons.person_outline_rounded,
                    ),
                    title: const Text('项目负责人'),
                    subtitle: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [Text('@L1Xu4n'), Text('follow看看ta还有什么项目？')],
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () => _open(_ownerUri),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    key: const Key('open-project-qq-group'),
                    leading: const SettingsIconSlot(icon: Icons.groups_rounded),
                    title: const Text('项目QQ群'),
                    subtitle: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('焦点哔哩交流群 · 1055054828'),
                        Text('进来反馈问题，提供建议，相互交流，或是请开发者喝杯奶茶？'),
                      ],
                    ),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    // QQ 群入口函数把官方邀请链接交给系统，优先由已安装的 QQ 处理。
                    onTap: () => _open(
                      _qqGroupUri,
                      failureMessage: '无法唤起 QQ，请确认已安装 QQ 后重试。',
                    ),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    key: const Key('open-support-focubili'),
                    leading: const SettingsIconSlot(
                      icon: Icons.monetization_on_outlined,
                    ),
                    title: const Text('支持焦点哔哩'),
                    subtitle: const Text('给焦点哔哩的宣传视频投个币吧~'),
                    trailing: const Icon(Icons.open_in_new_rounded),
                    onTap: () => _open(_promoVideoUri),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            V7CeramicCard(
              child: ListTile(
                key: const Key('open-problem-diagnostics'),
                leading: const SettingsIconSlot(
                  icon: Icons.bug_report_outlined,
                ),
                title: const Text('问题诊断'),
                subtitle: const Text('网络自检、复制简报或导出完整日志'),
                trailing: const Icon(Icons.chevron_right_rounded),
                // 问题诊断入口函数只打开本机页面；诊断内容仅在用户点击复制后才进入剪贴板。
                onTap: () => Navigator.of(
                  context,
                ).pushNamed(AppRoutes.problemDiagnostics),
              ),
            ),
            const SizedBox(height: 12),
            V7CeramicCard(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        SettingsIconSlot(
                          icon: update != null
                              ? Icons.system_update_alt_rounded
                              : Icons.update_rounded,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '检查更新',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (update != null)
                          const _UpdateDot(key: Key('about-update-dot')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _statusText(result),
                      key: const Key('about-update-status'),
                    ),
                    if (controller.isPreviewBuild &&
                        update != null &&
                        update.hasNewStableRelease) ...<Widget>[
                      const SizedBox(height: 12),
                      _buildNewStableBanner(context, tokens, update),
                    ],
                    if (update != null &&
                        update.releaseHighlights.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      _buildUpdateHighlights(update),
                    ],
                    if (controller.updateIgnored) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        '已忽略 ${update!.latestVersion} 的更新提示，主动检查更新将重新提醒。',
                        key: const Key('about-update-ignored'),
                      ),
                    ] else if (update != null &&
                        result.status != AppUpdateStatus.available) ...<Widget>[
                      const SizedBox(height: 8),
                      Text('已检测到的更新：${update.latestVersion}'),
                    ],
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.end,
                      children: <Widget>[
                        TextButton.icon(
                          key: const Key('ignore-current-update'),
                          onPressed: controller.canIgnoreUpdate
                              ? _ignoreUpdate
                              : null,
                          icon: const Icon(Icons.notifications_off_outlined),
                          label: Text(
                            controller.updateIgnored ? '已忽略此版本' : '忽略本次更新',
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('check-update-now'),
                          onPressed: controller.checking ? null : _checkUpdate,
                          icon: controller.checking
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded),
                          label: const Text('重新检查'),
                        ),
                        if (update != null)
                          FilledButton.icon(
                            key: const Key('open-release-page'),
                            onPressed: () => _open(
                              update.downloadUrl ??
                                  update.releaseUrl ??
                                  AppUpdateService.releasesUri,
                              failureMessage: update.downloadUrl == null
                                  ? '无法打开 Release 页面。'
                                  : '无法打开安装包下载地址，请前往 Release 页面重试。',
                            ),
                            icon: Icon(
                              update.downloadUrl == null
                                  ? Icons.open_in_new_rounded
                                  : Icons.download_rounded,
                            ),
                            label: Text(update.downloadActionLabel),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 预览版检测到不低于自身主版本号的新正式版时，展示引导切换到正式版的提示卡片。
  Widget _buildNewStableBanner(
    BuildContext context,
    V7ThemeTokens tokens,
    AppUpdateResult update,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final String stableVersion = update.availableStableVersion!;
    final bool hasSeparateStableAction = update.latestVersion != stableVersion;
    return Container(
      key: const Key('about-new-stable-banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.verified_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '已有新的正式版 v$stableVersion',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '建议前往 Release 页面下载正式版。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
          if (hasSeparateStableAction) ...<Widget>[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('open-stable-release-page'),
                onPressed: () => _open(
                  update.availableStableReleaseUrl ??
                      AppUpdateService.releasesUri,
                  failureMessage: '无法打开正式版 Release 页面。',
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('查看正式版 Release'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Gives the shared project Card the same ceramic outline and shadow.
  Widget _buildProjectLinksCard(V7ThemeTokens tokens, {required Widget child}) {
    final radius = BorderRadius.circular(16);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: tokens.cardShadows,
      ),
      child: Card(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tokens.border),
        ),
        child: child,
      ),
    );
  }

  /// 页面销毁时解除监听，避免已关闭页面继续接收更新通知。
  @override
  void dispose() {
    _controller?.removeListener(_handleUpdateChanged);
    super.dispose();
  }
}

/// 用统一尺寸绘制更新提示红点，设置入口复用相同视觉语义。
class _UpdateDot extends StatelessWidget {
  /// 创建用于提示新版本的九像素红点。
  const _UpdateDot({super.key});

  /// 使用当前主题的错误色绘制圆形红点。
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: V7ThemeTokens.of(context).danger,
        shape: BoxShape.circle,
      ),
    );
  }
}
