/// 관리자 화면 어디서나 도는 조회 (legacy admin_notice.js poll() 5초, admin.js pendingBadge() 8초).
/// - 🙋 도움 요청: 메뉴 배지 + 새 요청이면 알림음(끌 수 있음, 이 컴퓨터에 기억) + 토스트. 대시보드 패널도 이 데이터를 쓴다.
/// - 승인 대기 교환 건수: [교환 승인] 메뉴 배지.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/toast.dart';
import 'providers.dart';

class HelpData {
  final List<Map<String, Object?>> open;
  final List<Map<String, Object?>> history;
  final int openCount;
  final num? now;
  final bool loaded;
  final bool muted;

  /// 알림음을 낸 횟수 (자동 테스트용 — legacy window.XNoticeBeeps)
  final int beeps;
  final int pendingOrders;

  const HelpData({
    this.open = const [],
    this.history = const [],
    this.openCount = 0,
    this.now,
    this.loaded = false,
    this.muted = false,
    this.beeps = 0,
    this.pendingOrders = 0,
  });

  HelpData copyWith({
    List<Map<String, Object?>>? open,
    List<Map<String, Object?>>? history,
    int? openCount,
    num? now,
    bool? loaded,
    bool? muted,
    int? beeps,
    int? pendingOrders,
  }) => HelpData(
    open: open ?? this.open,
    history: history ?? this.history,
    openCount: openCount ?? this.openCount,
    now: now ?? this.now,
    loaded: loaded ?? this.loaded,
    muted: muted ?? this.muted,
    beeps: beeps ?? this.beeps,
    pendingOrders: pendingOrders ?? this.pendingOrders,
  );
}

List<Map<String, Object?>> _rows(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

final adminBadgesProvider = NotifierProvider<AdminBadgesNotifier, HelpData>(AdminBadgesNotifier.new);

class AdminBadgesNotifier extends Notifier<HelpData> {
  Timer? _help, _orders;
  int? _lastId;
  bool _busy = false;

  @override
  HelpData build() {
    ref.listen<AdminAuthState>(adminAuthProvider, (prev, next) {
      if (next.phase == AdminPhase.loggedIn) {
        _startTimers();
      } else {
        _stopTimers();
      }
    }, fireImmediately: true);
    ref.onDispose(_stopTimers);
    return HelpData(muted: ref.read(prefsProvider).helpMute);
  }

  void _startTimers() {
    if (_help != null) return;
    pollHelp();
    pollOrders();
    _help = Timer.periodic(const Duration(seconds: 5), (_) => pollHelp());
    _orders = Timer.periodic(const Duration(seconds: 8), (_) => pollOrders());
  }

  void _stopTimers() {
    _help?.cancel();
    _orders?.cancel();
    _help = _orders = null;
  }

  Future<void> pollHelp() async {
    if (_busy) return;
    _busy = true;
    try {
      final d = await ref.read(apiClientProvider).get('/api/admin/helpreq');
      if (!ref.mounted || !d.ok) return;
      final open = _rows(d['open']);
      final latest = (d['latest_id'] as num?)?.toInt() ?? 0;
      final newOnes = _lastId == null ? const <Map<String, Object?>>[] : open.where((r) => ((r['id'] as num?) ?? 0) > _lastId!).toList();
      _lastId = [_lastId ?? 0, latest].reduce((a, b) => a > b ? a : b);
      var beeps = state.beeps;
      if (newOnes.isNotEmpty) {
        beeps++;
        if (!state.muted) SystemSound.play(SystemSoundType.alert);
        showToast('🙋 새 도움 요청: ${newOnes.map((r) => '${r['name']}(${r['reason_label']})').join(', ')}');
      }
      state = state.copyWith(
        open: open,
        history: _rows(d['history']),
        openCount: (d['open_count'] as num?)?.toInt() ?? open.length,
        now: d['now'] as num?,
        loaded: true,
        beeps: beeps,
      );
    } finally {
      _busy = false;
    }
  }

  Future<void> pollOrders() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/orders?status=pending');
    if (!ref.mounted || !d.ok) return;
    state = state.copyWith(pendingOrders: (d['orders'] as List? ?? const []).length);
  }

  void setMuted(bool v) {
    ref.read(prefsProvider).helpMute = v;
    state = state.copyWith(muted: v);
  }
}
