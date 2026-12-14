// 가벼운 색종이 효과(대형 화면 최종 순위·시상·보물 발견). 저사양 모드·동작 줄이기 설정이면 그리지 않는다.
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../env.dart';

class _P {
  _P(this.x, this.y, this.vx, this.vy, this.s, this.r, this.c, this.life);
  double x, y, vx, vy, s, r;
  final Color c;
  int life;
}

class ConfettiController extends ChangeNotifier {
  final List<_P> _parts = [];
  final _rnd = math.Random();
  Size size = Size.zero;
  int bursts = 0;

  void burst(int n, {int life = 200}) {
    if (Env.lowFx) return;
    bursts++;
    const colors = [Color(0xFFFFD54F), Color(0xFFEF5350), Color(0xFF66BB6A), Color(0xFF42A5F5), Color(0xFFFFFFFF)];
    final w = size.width == 0 ? 400.0 : size.width, h = size.height == 0 ? 800.0 : size.height;
    for (var i = 0; i < n; i++) {
      _parts.add(_P(_rnd.nextDouble() * w, -20 - _rnd.nextDouble() * h * .35, (_rnd.nextDouble() - .5) * 3, 2 + _rnd.nextDouble() * 4,
          6 + _rnd.nextDouble() * 8, _rnd.nextDouble() * 6, colors[i % colors.length], life));
    }
    notifyListeners();
  }

  bool step() {
    _parts.removeWhere((p) => p.life-- <= 0 || p.y > size.height + 20);
    for (final p in _parts) {
      p.x += p.vx;
      p.y += p.vy;
      p.r += .1;
    }
    return _parts.isNotEmpty;
  }
}

class ConfettiLayer extends StatefulWidget {
  const ConfettiLayer({super.key, required this.controller});
  final ConfettiController controller;
  @override
  State<ConfettiLayer> createState() => _ConfettiLayerState();
}

class _ConfettiLayerState extends State<ConfettiLayer> with SingleTickerProviderStateMixin {
  late final Ticker ticker = createTicker((_) {
    final alive = widget.controller.step();
    setState(() {});
    if (!alive) ticker.stop();
  });

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_start);
  }

  void _start() {
    if (!ticker.isActive) ticker.start();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_start);
    ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: LayoutBuilder(builder: (c, cons) {
          widget.controller.size = cons.biggest;
          return CustomPaint(size: cons.biggest, painter: _ConfettiPainter(widget.controller._parts));
        }),
      );
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.parts);
  final List<_P> parts;
  @override
  void paint(Canvas canvas, Size size) {
    for (final p in parts) {
      canvas.save();
      canvas.translate(p.x, p.y);
      canvas.rotate(p.r);
      canvas.drawRect(Rect.fromLTWH(-p.s / 2, -p.s / 4, p.s, p.s / 2), Paint()..color = p.c);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
