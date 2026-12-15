import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';

import '../../core/layout/adaptive_page_frame.dart';

/// 使用本地脱敏截图说明浏览器操作，不读取剪贴板或登录表单。
class CookieLoginGuidePage extends StatelessWidget {
  const CookieLoginGuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Cookie 登录教程')),
      body: SafeArea(
        child: AdaptivePageFrame(
          maxWidth: 640,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'Cookie 是登录凭证。请只使用自己的账号，切勿将内容或未打码的截图发给他人。',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ),
              ),
              const _Step(1, '在电脑浏览器中打开 www.bilibili.com，登录你的 B 站账号。'),
              const _Step(2, '按 F12 打开开发者工具，点击「网络」。'),
              const _GuideImage('network', '网络选项卡', 735 / 231),
              const _Step(3, '按 F5 刷新 B 站首页，等待请求列表出现。'),
              const _Step(
                4,
                '在左侧选择 www.bilibili.com，在右侧「标头」的「请求标头」中找到 Cookie。',
              ),
              const _GuideImage('cookie', '请求标头中的 Cookie', 999 / 1031),
              const _Step(
                5,
                '完整复制 Cookie 的值（应包含 SESSDATA），返回焦点哔哩，粘贴到「B 站 Cookie」输入框，点击「使用 Cookie 登录」。',
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('返回登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: theme.colorScheme.primary,
            foregroundColor: theme.colorScheme.onPrimary,
            child: Text('$number'),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.bodyLarge)),
        ],
      ),
    );
  }
}

/// 预留原图比例，避免图片解码完成时滚动位置跳动。
class _GuideImage extends StatelessWidget {
  const _GuideImage(this.name, this.description, this.ratio);

  final String name;
  final String description;
  final double ratio;

  @override
  Widget build(BuildContext context) {
    final image = AssetImage('assets/login/$name.webp');
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        button: true,
        label: '放大查看$description',
        child: InkWell(
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: Text(description)),
                body: PhotoView(imageProvider: image),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: ratio,
              child: Image(image: image, excludeFromSemantics: true),
            ),
          ),
        ),
      ),
    );
  }
}
