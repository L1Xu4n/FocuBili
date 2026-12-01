import 'package:flutter/material.dart';

/// Describes Linux desktop services without presenting Android permission toggles.
class LinuxSystemCapabilitiesPage extends StatelessWidget {
  const LinuxSystemCapabilitiesPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Linux 系统能力')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: const [
        ListTile(
          leading: Icon(Icons.play_circle_outline),
          title: Text('媒体与桌面操作'),
          subtitle: Text('支持在线与离线播放、弹幕字幕及倍速；最小化时继续播放，关闭应用后停止。'),
        ),
        ListTile(
          leading: Icon(Icons.lock_outline),
          title: Text('登录与密钥环'),
          subtitle: Text('支持网页、扫码与 Cookie 登录，会话保存在系统密钥环中。'),
        ),
        ListTile(
          leading: Icon(Icons.notifications_outlined),
          title: Text('专注提醒'),
          subtitle: Text('依赖桌面通知服务，应用运行或最小化时触发，关闭后无法自动唤醒。'),
        ),
        ListTile(
          leading: Icon(Icons.folder_open),
          title: Text('文件与图片'),
          subtitle: Text('依赖系统桌面门户支持文件导出，分享图片可复制到剪贴板。'),
        ),
        ListTile(
          leading: Icon(Icons.do_not_disturb_on_outlined),
          title: Text('系统勿扰'),
          subtitle: Text('请在桌面通知设置中手动开启勿扰。'),
        ),
      ],
    ),
  );
}
