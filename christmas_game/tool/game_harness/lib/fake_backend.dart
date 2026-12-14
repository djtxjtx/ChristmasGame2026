/// 하네스용 가짜 서버: legacy app/server.py · play.py 와 같은 JSON 을 만들고,
/// manifest 규칙(cg_game_kit rules = games_registry.py 사본)으로 결과를 검증한다. 기록·보상은 없다.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';

class _Sess {
  _Sess(this.id, this.key, this.settings, this.startedAt);
  final String id, key;
  final Map<String, dynamic> settings;
  final double startedAt;
  String status = 'active';
  double? pausedAt;
  double pausedTotal = 0;
  Map<String, dynamic>? response;
}

class FakeBackend implements GameBackend {
  FakeBackend({required this.manifest, required this.level, this.mode, this.allowShift = false, this.onLog, this.maxPauseSec = 300});

  final GameManifest manifest;

  /// 학생 단계 (하네스 ?level=)
  final String level;

  /// ?mode=assist|challenge
  final String? mode;
  final bool allowShift;
  final double maxPauseSec;
  final void Function(String line, {Map<String, dynamic>? json})? onLog;

  final Map<String, _Sess> _sessions = {};
  final _rnd = math.Random();
  int submitCalls = 0;

  /// 마지막 제출 결과 + 검증 정보 (하네스 화면·Playwright 확인용).
  Map<String, dynamic>? lastResult;

  double _now() => DateTime.now().microsecondsSinceEpoch / 1e6;

  String _token(int n) {
    const a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    return List.generate(n, (_) => a[_rnd.nextInt(a.length)]).join();
  }

  static const _levelNames = {
    'lv1': '1단계',
    'lv2': '2단계',
    'lv3': '3단계',
    'lv4': '4단계',
    'lv5': '5단계',
    'lv6': '6단계',
  };

  void _log(String s, [Map<String, dynamic>? j]) => onLog?.call(s, json: j);

  @override
  Future<Map<String, dynamic>> info(String gameId, {bool preview = false, String? difficulty, String? mode}) async {
    final shiftOptions = <String, dynamic>{};
    for (final step in [-1, 0, 1]) {
      final s = shiftLevel(level, step);
      final md = step == 0 && (this.mode == 'assist' || this.mode == 'challenge') ? this.mode! : s.mode;
      shiftOptions['$step'] = {
        'level': s.level,
        'mode': md,
        'coin_pct': step < 0 ? 80 : 100,
        'label': '${_levelNames[s.level]} (${s.level})${{'assist': ' · 보조 모드', 'challenge': ' · 도전 모드'}[md] ?? ''}',
        'demo_sec': demoSeconds(s.level, md),
      };
    }
    final rewards = manifest.defaultRewards;
    final table = (rewards['coins_by_stars'] as List?)?.cast<num>() ?? const [0];
    final need = (rewards['min_stars_complete'] as num?)?.toInt() ?? 0;
    final best = table.isEmpty ? 0 : table.reduce(math.max);
    final d = {
      'ok': true,
      'playable': true,
      'block_reason': '',
      'difficulty': level,
      'difficulty_label': _levelNames[level] ?? level,
      'reward_text': need > 0 ? '⭐$need개 이상이면 미션 완료!' : '끝까지 하면 미션 완료!',
      'reward_coins': best > 0 ? '최대 🪙$best' : '',
      'shift_options': shiftOptions,
      'allow_shift': allowShift,
      'game': {
        'id': gameId,
        'module': manifest.module,
        'name': manifest.title,
        'description': manifest.description,
        'howto': manifest.howto,
        'icon_emoji': manifest.iconEmoji,
        'icon_url': null,
        'orientation': manifest.orientation,
        'version': 'dev',
        'asset_base': '/games/${manifest.module}/',
        'howto_cards': manifest.raw['howto_cards'] ?? const [],
        'howto_video': null,
      },
      '_status': 200,
    };
    _log('GET /api/play/$gameId/info');
    return d;
  }

  @override
  Future<Map<String, dynamic>> start(Map<String, dynamic> body) async {
    // 학생 플레이와 같이: 기본 단계 + shift (미리보기 쿼리 mode 는 0단계에 적용)
    final step = (body['shift'] as num?)?.toInt() ?? 0;
    final s = shiftLevel(level, step);
    final md = step == 0 && (mode == 'assist' || mode == 'challenge') ? mode! : s.mode;
    final settings = applyMode(manifest, effectiveSettings(manifest, null, s.level), md);
    final sess = _Sess(_token(24), _token(16), settings, _now());
    _sessions[sess.id] = sess;
    final d = {
      'ok': true,
      'session_id': sess.id,
      'submit_key': sess.key,
      'settings': settings,
      'difficulty': s.level,
      'mode': md,
      'coin_pct': step < 0 ? 80 : 100,
      'preview': true,
      '_status': 200,
    };
    _log('POST /api/session/start ${jsonEncode(body)}', d);
    return d;
  }

  @override
  Future<Map<String, dynamic>> pause(String sessionId) async {
    final s = _sessions[sessionId];
    if (s != null && s.status == 'active') {
      s.status = 'paused';
      s.pausedAt = _now();
    }
    _log('POST /api/session/pause');
    return {'ok': true, '_status': 200};
  }

  @override
  Future<Map<String, dynamic>> resume(String sessionId) async {
    _log('POST /api/session/resume');
    final s = _sessions[sessionId];
    if (s == null) return {'ok': false, 'error': '세션을 찾을 수 없어요.', '_status': 200};
    if (s.status == 'active') return {'ok': true, '_status': 200};
    if (s.status != 'paused') return {'ok': false, 'expired': true, 'error': '이 게임은 이미 끝났어요. 다시 도전해 주세요!', '_status': 200};
    final total = s.pausedTotal + (_now() - (s.pausedAt ?? _now()));
    if (total > maxPauseSec) {
      s.status = 'expired';
      return {'ok': false, 'expired': true, 'error': '너무 오래 멈춰 있어서 이번 게임은 종료되었어요. 다시 도전해 주세요!', '_status': 200};
    }
    s
      ..status = 'active'
      ..pausedAt = null
      ..pausedTotal = total;
    return {'ok': true, '_status': 200};
  }

  @override
  Future<Map<String, dynamic>> abandon(String sessionId) async {
    _sessions[sessionId]?.status = 'abandoned';
    _log('POST /api/session/abandon');
    return {'ok': true, '_status': 200};
  }

  @override
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item) async {
    submitCalls++;
    final s = _sessions[item['session_id']];
    if (s == null) return {'ok': false, 'error': '게임 기록을 찾을 수 없어요.', '_status': 404};
    if (s.key != item['submit_key']) return {'ok': false, 'error': '잘못된 제출입니다.', '_status': 403};
    if (s.status == 'completed') return {...s.response!, 'duplicate': true, '_status': 200};
    if (s.status != 'active' && s.status != 'paused') {
      return {'ok': false, 'error': '이 게임은 종료되었어요. 다시 도전해 주세요!', '_status': 409};
    }
    final now = _now();
    final end = s.status == 'paused' && s.pausedAt != null ? s.pausedAt! : now;
    final active = math.max(0.0, end - s.startedAt - s.pausedTotal);
    final v = validateResult(manifest, s.settings, item['result'], active);
    final info = {
      'active_sec': (active * 100).round() / 100,
      'client_elapsed': item['client_elapsed'],
      'result': item['result'],
      'settings': s.settings,
      'valid': v.ok,
      'reason': v.reason,
      'key_problems': item['result'] is Map
          ? checkResultKeys(manifest.resultSchema, (item['result'] as Map).cast<String, Object?>())
          : ['결과 형식 오류'],
    };
    if (!v.ok) {
      s.status = 'rejected';
      lastResult = {...info, 'response': null};
      final d = {'ok': false, 'error': '결과를 확인할 수 없어 인정되지 않았어요. (${v.reason})', '_status': 422};
      _log('POST /api/session/submit → 422 ${v.reason}', lastResult);
      return d;
    }
    final score = v.clean!['score']!;
    final stars = starsFor(score, s.settings);
    final table = (manifest.defaultRewards['coins_by_stars'] as List?)?.cast<num>() ?? const [0];
    final coins = stars > 0 && table.isNotEmpty ? table[math.min(stars, table.length - 1)].toInt() : 0;
    final need = (manifest.defaultRewards['min_stars_complete'] as num?)?.toInt() ?? 0;
    final resp = <String, dynamic>{
      'ok': true,
      'preview': true,
      'result': {
        'score': score,
        'score_text': '$score${manifest.scoreUnit}',
        'stars': stars,
        'coins': coins,
        'coin_note': '',
        'completed': stars >= math.max(0, need),
      },
      'preview_note': '관리자 테스트 플레이 결과는 기록·보상에 반영되지 않습니다.',
    };
    s
      ..status = 'completed'
      ..response = resp;
    lastResult = {...info, 'clean': v.clean, 'response': resp};
    _log('POST /api/session/submit → 200', lastResult);
    return {...resp, '_status': 200};
  }
}
