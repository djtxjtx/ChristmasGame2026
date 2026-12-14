/// 주기적 새로 고침 (legacy every(sec, fn)). 화면이 사라지면(dispose) 자동으로 멈춘다.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

mixin PollingMixin<T extends StatefulWidget> on State<T> {
  final List<Timer> _timers = [];
  bool _inFlight = false;

  /// [fn] 을 바로 한 번, 그 뒤 [every] 마다 부른다. 앞의 호출이 끝나지 않았으면 건너뛴다.
  void startPolling(Duration every, Future<void> Function() fn, {bool immediately = true}) {
    Future<void> run() async {
      if (_inFlight || !mounted) return;
      _inFlight = true;
      try {
        await fn();
      } finally {
        _inFlight = false;
      }
    }

    if (immediately) run();
    _timers.add(Timer.periodic(every, (_) => run()));
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }
}
