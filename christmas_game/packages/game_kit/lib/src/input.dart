/// 터치 입력 도우미: 한 손가락만 추적 + 스와이프 판정 (legacy ctx.onSwipe 와 같은 규칙).
library;


import 'package:flutter/widgets.dart';

enum SwipeDir { left, right, up, down }

/// 한 번에 한 손가락(포인터)만 받는다. 두 번째 손가락은 무시 → 아이들이 화면을 여러 손가락으로 짚어도 오작동하지 않는다.
class SinglePointerTracker {
  int? _id;
  Offset? start;
  Offset? last;
  double _startT = 0;

  int? get activeId => _id;
  bool get active => _id != null;

  /// 새 손가락. 이미 추적 중이면 false (무시).
  bool down(int id, Offset pos, [double t = 0]) {
    if (_id != null) return false;
    _id = id;
    start = pos;
    last = pos;
    _startT = t;
    return true;
  }

  /// 추적 중인 손가락의 이동이면 이전 위치와의 차이, 아니면 null.
  Offset? move(int id, Offset pos) {
    if (id != _id) return null;
    final d = pos - (last ?? pos);
    last = pos;
    return d;
  }

  /// 추적 중인 손가락을 뗐으면 (시작→끝 이동량, 걸린 시간) 반환, 아니면 null.
  ({Offset delta, double duration})? up(int id, Offset pos, [double t = 0]) {
    if (id != _id) return null;
    final s = start ?? pos;
    _id = null;
    last = pos;
    return (delta: pos - s, duration: t - _startT);
  }

  void cancel(int id) {
    if (id == _id) _id = null;
  }

  void reset() => _id = null;
}

/// 시작→끝 이동량으로 스와이프 방향 판정. [minDist] 보다 짧으면 null (탭으로 본다).
SwipeDir? swipeDirection(Offset delta, {double minDist = 24}) {
  final dx = delta.dx, dy = delta.dy;
  if ((dx.abs() > dy.abs() ? dx.abs() : dy.abs()) < minDist) return null;
  return dx.abs() > dy.abs() ? (dx > 0 ? SwipeDir.right : SwipeDir.left) : (dy > 0 ? SwipeDir.down : SwipeDir.up);
}

/// 게임 영역 터치 위젯. Pointer Events(Listener) 를 직접 받아 한 손가락만 전달한다.
///
///  * [onDown]/[onMove]/[onUp]: 게임 영역 안 좌표(논리 픽셀).
///  * [onSwipe]: 손을 뗄 때 이동량이 [minSwipe] 이상이면 방향을 알려 준다.
///  * [enabled] 가 false(일시정지·종료 중)면 아무것도 전달하지 않는다.
class GameTouchArea extends StatefulWidget {
  const GameTouchArea({
    super.key,
    required this.child,
    this.onDown,
    this.onMove,
    this.onUp,
    this.onSwipe,
    this.minSwipe = 24,
    this.enabled,
    this.allowMultiTouch = false,
  });

  final Widget child;
  final void Function(Offset pos)? onDown;
  final void Function(Offset pos, Offset delta)? onMove;
  final void Function(Offset pos)? onUp;
  final void Function(SwipeDir dir)? onSwipe;
  final double minSwipe;

  /// 매 이벤트마다 확인 (보통 `() => ctx.isPlaying`).
  final bool Function()? enabled;

  /// true 면 두 번째 손가락의 누름도 [onDown] 으로 전달한다 (여러 개를 동시에 누르는 탭 게임).
  /// 이동·뗌·스와이프는 언제나 첫 손가락만.
  final bool allowMultiTouch;

  @override
  State<GameTouchArea> createState() => _GameTouchAreaState();
}

class _GameTouchAreaState extends State<GameTouchArea> {
  final _t = SinglePointerTracker();

  bool get _on => widget.enabled?.call() ?? true;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        if (!_on) return;
        if (_t.down(e.pointer, e.localPosition) || widget.allowMultiTouch) widget.onDown?.call(e.localPosition);
      },
      onPointerMove: (e) {
        final d = _t.move(e.pointer, e.localPosition);
        if (d != null && _on) widget.onMove?.call(e.localPosition, d);
      },
      onPointerUp: (e) {
        final r = _t.up(e.pointer, e.localPosition);
        if (r == null || !_on) return;
        widget.onUp?.call(e.localPosition);
        final dir = swipeDirection(r.delta, minDist: widget.minSwipe);
        if (dir != null) widget.onSwipe?.call(dir);
      },
      onPointerCancel: (e) => _t.cancel(e.pointer),
      child: widget.child,
    );
  }
}
