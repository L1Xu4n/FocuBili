import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 导航栏使用的图标字形。
///
/// 官方桌面客户端的导航图标是「实心 + 圆角」的双色造型，Material 的线性图标
/// 放在 76px 窄栏里显得又细又小。这里用 [CustomPainter] 画一套同风格的几何图形：
/// 形状实心、边角圆滑、内部细节用 [Path.combine] 真正镂空（不是用背景色覆盖），
/// 所以浅色/深色、选中/未选中都能直接用同一份路径。
enum AppNavGlyph {
  /// 首页：圆角屋顶的小房子，中间镂空一扇门。
  home,

  /// 搜索：圆环 + 斜手柄。
  search,

  /// 订阅：左下圆点 + 两道同心弧（RSS 语义，沿用本项目的实心/圆角风格）。
  subscription,

  /// 学习清单：摊开的书，中间是书脊。
  library,

  /// 我的：小电视外框 + 两根天线 + 屏幕下方一道横线。
  profile,

  /// 专注统计：三根高低不同的立柱。
  statistics,

  /// 深色模式：月牙。
  moon,

  /// 浅色模式：太阳。
  sun,

  /// 设置：八齿齿轮，中间镂空一个孔。
  settings,
}

/// 按官方风格绘制一个导航图标。
class AppNavIcon extends StatelessWidget {
  const AppNavIcon({
    super.key,
    required this.glyph,
    required this.color,
    this.size = 26,
  });

  final AppNavGlyph glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _AppNavIconPainter(glyph: glyph, color: color),
        isComplex: false,
      ),
    );
  }
}

/// 在 24×24 的坐标系里画字形，实际尺寸由 [SizedBox] 缩放。
class _AppNavIconPainter extends CustomPainter {
  const _AppNavIconPainter({required this.glyph, required this.color});

  final AppNavGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final Paint paint = Paint()
      ..color = color
      ..isAntiAlias = true
      ..style = PaintingStyle.fill;
    switch (glyph) {
      case AppNavGlyph.home:
        _paintHome(canvas, paint);
      case AppNavGlyph.search:
        _paintSearch(canvas, paint);
      case AppNavGlyph.subscription:
        _paintSubscription(canvas, paint);
      case AppNavGlyph.library:
        _paintLibrary(canvas, paint);
      case AppNavGlyph.profile:
        _paintProfile(canvas, paint);
      case AppNavGlyph.statistics:
        _paintStatistics(canvas, paint);
      case AppNavGlyph.moon:
        _paintMoon(canvas, paint);
      case AppNavGlyph.sun:
        _paintSun(canvas, paint);
      case AppNavGlyph.settings:
        _paintSettings(canvas, paint);
    }
    canvas.restore();
  }

  /// 房子：屋顶三角 + 主体圆角矩形，再挖掉门洞。
  void _paintHome(Canvas canvas, Paint paint) {
    final Path body = Path()
      ..addRRect(
        RRect.fromLTRBR(4.6, 9.6, 19.4, 20.4, const Radius.circular(2.6)),
      );
    final Path roof = Path()
      ..moveTo(12, 2.6)
      ..lineTo(22.2, 10.6)
      ..lineTo(1.8, 10.6)
      ..close();
    final Path door = Path()
      ..addRRect(
        RRect.fromLTRBR(9.9, 14.0, 14.1, 20.4, const Radius.circular(1.4)),
      );
    final Path shape = Path.combine(PathOperation.union, body, roof);
    canvas.drawPath(Path.combine(PathOperation.difference, shape, door), paint);
  }

  /// 放大镜：外环 + 手柄。
  void _paintSearch(Canvas canvas, Paint paint) {
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addOval(
          Rect.fromCircle(center: const Offset(10.6, 10.6), radius: 6.6),
        ),
        Path()..addOval(
          Rect.fromCircle(center: const Offset(10.6, 10.6), radius: 4.2),
        ),
      ),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(15.6, 15.6)
        ..lineTo(20.6, 20.6)
        ..lineTo(18.9, 22.0)
        ..lineTo(14.1, 17.1)
        ..close(),
      paint,
    );
  }

  /// 订阅：左下圆点 + 两道同心圆弧。
  ///
  /// 用描边而不是实心，和放大镜同一套「线 + 圆点」的语言；
  /// 弧线从正上方转到正右方，读起来是 RSS 而不是 WiFi。
  void _paintSubscription(Canvas canvas, Paint paint) {
    const Offset origin = Offset(5.8, 18.6);
    canvas.drawCircle(origin, 2.4, paint);
    final Paint stroke = Paint()
      ..color = paint.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    canvas.drawArc(
      Rect.fromCircle(center: origin, radius: 7.0),
      -math.pi / 2,
      math.pi / 2,
      false,
      stroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: origin, radius: 12.2),
      -math.pi / 2,
      math.pi / 2,
      false,
      stroke,
    );
  }

  /// 摊开的书：左右两页 + 中间书脊。
  void _paintLibrary(Canvas canvas, Paint paint) {
    final Path left = Path()
      ..moveTo(2.6, 5.0)
      ..quadraticBezierTo(6.4, 4.2, 11.0, 6.4)
      ..lineTo(11.0, 19.6)
      ..quadraticBezierTo(6.4, 17.6, 2.6, 18.4)
      ..close();
    final Path right = Path()
      ..moveTo(21.4, 5.0)
      ..quadraticBezierTo(17.6, 4.2, 13.0, 6.4)
      ..lineTo(13.0, 19.6)
      ..quadraticBezierTo(17.6, 17.6, 21.4, 18.4)
      ..close();
    canvas.drawPath(Path.combine(PathOperation.union, left, right), paint);
  }

  /// 小电视：外框 + 天线 + 屏幕横线。
  void _paintProfile(Canvas canvas, Paint paint) {
    final Path frame = Path()
      ..addRRect(
        RRect.fromLTRBR(2.6, 7.4, 21.4, 20.6, const Radius.circular(4.0)),
      );
    final Path screen = Path()
      ..addRRect(
        RRect.fromLTRBR(5.8, 10.4, 18.2, 15.0, const Radius.circular(1.6)),
      );
    final Path antennas = Path()
      ..moveTo(8.0, 3.0)
      ..lineTo(11.0, 6.4)
      ..lineTo(9.4, 7.5)
      ..lineTo(6.4, 4.1)
      ..close()
      ..moveTo(16.0, 3.0)
      ..lineTo(13.0, 6.4)
      ..lineTo(14.6, 7.5)
      ..lineTo(17.6, 4.1)
      ..close();
    final Path outer = Path.combine(
      PathOperation.union,
      Path.combine(PathOperation.difference, frame, screen),
      antennas,
    );
    canvas.drawPath(outer, paint);
  }

  /// 三根立柱，高低错落。
  void _paintStatistics(Canvas canvas, Paint paint) {
    final Path bars = Path()
      ..addRRect(
        RRect.fromLTRBR(3.2, 12.6, 7.2, 20.8, const Radius.circular(1.6)),
      )
      ..addRRect(
        RRect.fromLTRBR(9.8, 3.4, 13.8, 20.8, const Radius.circular(1.6)),
      )
      ..addRRect(
        RRect.fromLTRBR(16.4, 8.6, 20.4, 20.8, const Radius.circular(1.6)),
      );
    canvas.drawPath(bars, paint);
  }

  /// 月牙：大圆减掉右上角的小圆。
  void _paintMoon(Canvas canvas, Paint paint) {
    final Path full = Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.4));
    final Path bite = Path()
      ..addOval(Rect.fromCircle(center: const Offset(17.4, 7.4), radius: 8.2));
    canvas.drawPath(Path.combine(PathOperation.difference, full, bite), paint);
  }

  /// 太阳：实心圆 + 八道光芒。
  void _paintSun(Canvas canvas, Paint paint) {
    canvas.drawCircle(const Offset(12, 12), 5.0, paint);
    final Paint stroke = Paint()
      ..color = color
      ..isAntiAlias = true
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (int i = 0; i < 8; i++) {
      final double angle = i * math.pi / 4;
      final Offset start =
          Offset(12, 12) + Offset(math.cos(angle), math.sin(angle)) * 7.4;
      final Offset end =
          Offset(12, 12) + Offset(math.cos(angle), math.sin(angle)) * 9.8;
      canvas.drawLine(start, end, stroke);
    }
  }

  /// 齿轮：八个梯形齿 + 中心镂空。
  void _paintSettings(Canvas canvas, Paint paint) {
    final Path gear = Path();
    const int teeth = 8;
    for (int i = 0; i < teeth; i++) {
      final double outer = 11.0;
      final double inner = 8.2;
      final double start = i * 2 * math.pi / teeth;
      final double toothWidth = math.pi / teeth * 0.52;
      final Offset center = const Offset(12, 12);
      // 每个齿用四段：内圈弧 → 外圈 → 外圈弧 → 内圈
      final Offset a1 =
          center +
          Offset(math.cos(start - toothWidth), math.sin(start - toothWidth)) *
              inner;
      final Offset b1 =
          center +
          Offset(
                math.cos(start - toothWidth * 0.72),
                math.sin(start - toothWidth * 0.72),
              ) *
              outer;
      final Offset b2 =
          center +
          Offset(
                math.cos(start + toothWidth * 0.72),
                math.sin(start + toothWidth * 0.72),
              ) *
              outer;
      final Offset a2 =
          center +
          Offset(math.cos(start + toothWidth), math.sin(start + toothWidth)) *
              inner;
      if (i == 0) {
        gear.moveTo(a1.dx, a1.dy);
      } else {
        gear.lineTo(a1.dx, a1.dy);
      }
      gear.lineTo(b1.dx, b1.dy);
      gear.lineTo(b2.dx, b2.dy);
      gear.lineTo(a2.dx, a2.dy);
    }
    gear.close();
    final Path hole = Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.4));
    canvas.drawPath(Path.combine(PathOperation.difference, gear, hole), paint);
  }

  @override
  bool shouldRepaint(covariant _AppNavIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
