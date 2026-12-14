import 'dart:async';

import 'package:flutter/widgets.dart';

import '../env.dart';

/// 화면이 보일 때만 주기적으로 불러오기 + 다시 보이면 즉시 불러오기 (배터리·트래픽 절약)
mixin Polling<T extends StatefulWidget> on State<T> {
  Timer? _pollTimer;
  void Function()? _visOff;

  void startPolling(Duration every, Future<void> Function() load, {bool now = true}) {
    _pollTimer?.cancel();
    _visOff?.call();
    if (now) load();
    _pollTimer = Timer.periodic(every, (_) {
      if (!Env.hidden && mounted) load();
    });
    _visOff = Env.onVisible((v) {
      if (v && mounted) load();
    });
  }

  void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _visOff?.call();
    _visOff = null;
  }

  @override
  void dispose() {
    stopPolling();
    super.dispose();
  }
}
