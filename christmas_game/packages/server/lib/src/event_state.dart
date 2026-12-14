/// 행사 진행 상태 (Python app/event_state.py). 시간 제한 없음 — [행사 종료] 버튼으로만 종료.
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart' as clock;
import 'db.dart' as db;

const Map<String, Object?> defaults = {
  'event_status': 'running',
  'event_ended_at': null,
  'event_progress_start': null,
  'event_grace_sec': 120,
  'shop_closed': false,
};

const endedMsg = '행사가 끝났어요! 선물 상점에서 선물을 교환하세요';
const shopClosedMsg = '교환 신청이 마감되었어요';

double now() => clock.now();

void ensureDefaults() {
  defaults.forEach((k, v) {
    if (!db.hasSetting(k)) db.setSetting(k, v);
  });
  if (!truthy(db.getSetting('event_progress_start'))) db.setSetting('event_progress_start', now());
}

bool isEnded() => db.getSetting('event_status', 'running') == 'ended';

Object? endedAt() => isEnded() ? db.getSetting('event_ended_at') : null;

int graceSec() {
  try {
    final v = pyInt(pyOr(db.getSetting('event_grace_sec', 120), 0));
    return v < 0 ? 0 : (v > 3600 ? 3600 : v);
  } on PyValueError {
    return 120;
  } on PyTypeError {
    return 120;
  }
}

bool canStartGame() => !isEnded();

num _endNum() => (pyOr(endedAt(), 0) as num);

bool rewardAllowed(num sessionStartedAt, [num? at]) {
  if (!isEnded()) return true;
  final end = _endNum();
  at ??= now();
  return sessionStartedAt < end && at <= end + graceSec();
}

bool graceOver([num? at]) {
  if (!isEnded()) return false;
  at ??= now();
  return at > _endNum() + graceSec();
}

bool shopOpen() => !truthy(db.getSetting('shop_closed', false));

bool endEvent() {
  if (isEnded()) return false;
  db.tx((c) {
    db.setSetting('event_status', 'ended', c);
    db.setSetting('event_ended_at', now(), c);
    db.logAdmin('event_end', '행사 종료', c);
  });
  return true;
}

bool resumeEvent() {
  if (!isEnded()) return false;
  db.tx((c) {
    db.setSetting('event_status', 'running', c);
    db.setSetting('event_ended_at', null, c);
    db.logAdmin('event_resume', '행사 다시 진행', c);
  });
  return true;
}

void setShopClosed(bool closed) {
  db.tx((c) {
    db.setSetting('shop_closed', closed, c);
    db.logAdmin(closed ? 'shop_close' : 'shop_reopen', closed ? '교환 신청 마감' : '교환 신청 다시 받기', c);
  });
}

Map<String, Object?> status() {
  final start = db.getSetting('event_progress_start');
  final t = now();
  return {
    'status': isEnded() ? 'ended' : 'running',
    'status_label': isEnded() ? '종료됨' : '진행 중',
    'ended_at': endedAt(),
    'elapsed_sec': truthy(start) ? (t - (start as num)).truncate() : null,
    'grace_sec': graceSec(),
    'grace_over': graceOver(),
    'shop_open': shopOpen(),
  };
}

Map<String, Object?> publicStatus() => {
      'ended': isEnded(),
      'shop_open': shopOpen(),
      'ended_msg': isEnded() ? endedMsg : '',
      'shop_closed_msg': shopOpen() ? '' : shopClosedMsg,
    };
