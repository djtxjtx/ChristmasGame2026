/// v4.0 PDF 인쇄용 데이터 (교사용 데스크톱 앱 `lib/src/print/`).
///
/// `GET /api/admin/print_data/<종류>` — 서버 HTML 인쇄 페이지(`/admin/print/*`)와 **같은 함수·같은 규칙**으로 고른 데이터를 JSON 으로 준다.
/// 앱은 이 데이터로 PDF 를 그린다(QR 은 앱이 벡터로 그림 → 여기서는 QR 에 담을 글만 준다).
/// - 모두 관리자 전용(`adminRequired`). Wi-Fi QR 글·비밀번호는 관리자 인쇄물에만 쓰인다.
/// - 로그인 카드(비밀번호·로그인 QR)는 HTML 판과 같이 **서버 컴퓨터(localhost)에서만** (앱은 127.0.0.1 로 접속).
/// - 협찬·홍보는 인쇄 시점의 `print_card` 슬롯 설정(`promo.resolveSlots`)과 행사 정보(`promo.eventInfo('p')`)에서만 온다(하드코딩 없음).
///   HTML 판처럼 인쇄 1회 = 노출 통계 1회.
/// 서버 HTML 인쇄 페이지는 그대로 둔다(원격 관리·예비 경로).
library;

import 'package:cg_core/cg_core.dart';

import 'awards.dart' as awards;
import 'clock.dart';
import 'db.dart' as db;
import 'final_results.dart' as final_results;
import 'helpers.dart';
import 'netinfo.dart' as netinfo;
import 'pickup.dart' as pickup;
import 'promo.dart' as promo;
import 'roster.dart' as roster;
import 'security.dart' as security;
import 'tag_setup.dart' as tag_setup;
import 'treasure.dart' as treasure;
import 'web.dart';

/// print_card 슬롯 → {mode, label, items:[{logo, alt, name, text}]} (name 은 show_name 일 때만).
Map<String, Object?> promoStrip() {
  final slot = promo.resolveSlots(['print_card'], variant: 'p')['print_card'] as Map;
  if (slot['mode'] == 'hidden') return {'mode': 'hidden', 'label': '', 'items': const []};
  return {
    'mode': slot['mode'],
    'label': slot['mode'] == 'sponsors' ? '협찬' : '',
    'items': [
      for (final it in (slot['items'] as List? ?? const []).cast<Map>())
        {
          'logo': truthy(it['logo']) ? it['logo'] : null,
          'alt': pyStr(pyOr(it['alt'], '')),
          'name': (truthy(it['show_name']) && truthy(it['name'])) ? pyStr(it['name']) : '',
          'text': truthy(it['text']) ? pyStr(it['text']) : '',
        }
    ],
  };
}

/// 행사 이름 + 주최·주관(+ 학원) 표시. [academy] 는 시상 명단·인증서(final_results._hostsHtml 과 같음).
Map<String, Object?> eventBlock({bool academy = false}) {
  final ev = promo.eventInfo('p');
  final keys = [('host_logo', 'host_text'), ('organizer_logo', 'organizer_text'), if (academy) ('academy_logo', 'academy_name')];
  return {
    'event_name': pyStr(pyOr(ev['event_name'], '')),
    'hosts': [
      for (final (lk, tk) in keys)
        if (truthy(ev[lk]) || truthy(ev[tk])) {'logo': truthy(ev[lk]) ? ev[lk] : null, 'text': pyStr(pyOr(ev[tk], ''))}
    ],
  };
}

String _ssid() => pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));

const _localOnlyMsg = '비밀번호·로그인 QR 이 들어간 카드는 보안을 위해 서버 컴퓨터(localhost)에서만 인쇄할 수 있습니다. '
    '(학원 Wi-Fi 의 HTTP 통신은 암호화되지 않습니다)';

/// NFC 태그 안내 카드 (admin_api._printTags 와 같은 고르기·문구).
Map<String, Object?> tagsData(Req req) {
  final codes = [for (final c in (req.arg('codes') ?? '').split(',')) if (c.isNotEmpty) c];
  var rows = codes.isEmpty
      ? db.q('SELECT * FROM tags WHERE active=1 ORDER BY code')
      : db.q('SELECT * FROM tags WHERE code IN (${List.filled(codes.length, '?').join(',')}) ORDER BY code', codes);
  final kindArg = req.arg('kind');
  if (kindArg == 'treasure' || kindArg == 'normal') {
    rows = [for (final t in rows) if ((t['kind'] == 'TREASURE') == (kindArg == 'treasure')) t];
  }
  final games = {for (final g in db.q('SELECT * FROM games')) g['id']: g};
  final qrOn = truthy(db.getSetting('qr_enabled', true));
  final base = netinfo.baseUrl();
  final cards = <Map<String, Object?>>[];
  for (final t in [...rows.where((t) => t['kind'] != 'TREASURE'), ...rows.where((t) => t['kind'] == 'TREASURE')]) {
    final g = games[t['game_id']];
    var title = (t['kind'] == 'GAME' && g != null) ? pyStr(g['name']) : pyStr(t['name']);
    if (t['kind'] == 'REAL') {
      final a = truthy(t['game_id']) ? awards.activityById(t['game_id']) : null;
      title = '현실 게임: ${a != null ? a['name'] : t['name']}';
    }
    var sub = const {
          'JOIN': '여기에 스마트폰을 대고 회원가입하세요', 'SHOP': '여기에 스마트폰을 대면 선물 상점이 열려요',
          'REAL': '선생님 휴대폰으로 찍으면 게임이 시작돼요', 'NEW': '(미지정 카드 — 관리자 화면에서 게임을 지정하세요)',
        }[t['kind']] ??
        '여기에 스마트폰을 대면 미션이 시작돼요';
    final url = netinfo.tagUrl(t, base);
    var qr = qrOn;
    var urlOn = true;
    var badge = '';
    if (t['kind'] == 'TREASURE') {
      final (tt, ts, tqr, tb) = treasure.printParts(t, qrOn);
      title = tt;
      sub = ts;
      badge = tb;
      if (!tqr) {
        qr = false;
        urlOn = false;
      }
    }
    cards.add({
      'code': t['code'], 'kind': t['kind'], 'title': title, 'sub': sub, 'badge': badge,
      'qr': qr ? url : null, 'qr_note': qr ? 'NFC가 안 되면 QR코드를 카메라로 찍어 주세요' : '',
      'url': urlOn ? url : null, 'location': pyStr(pyOr(t['location'], '')),
    });
  }
  final ssid = _ssid();
  return {
    'cards': cards, 'qr_enabled': qrOn, 'wifi_ssid': ssid,
    // JOIN 카드에만 쓰는 Wi-Fi QR (관리자 인쇄물 전용). Wi-Fi 이름이 있을 때만.
    'wifi_qr': ssid.isNotEmpty ? roster.wifiQrText() : null,
    'event': eventBlock(), 'promo': promoStrip(),
  };
}

/// 로그인 카드 (roster `/admin/print/login_cards` 와 같은 대상·토큰 발급·기록).
Map<String, Object?> loginCardsData(Req req) {
  final raw = req.arg('ids') ?? '';
  List<int> ids;
  if (raw == 'all' || req.arg('all') == '1') {
    ids = [for (final r in db.q('SELECT id FROM students WHERE disabled=0 ORDER BY grade, name')) r.i('id')];
  } else {
    ids = [for (final x in raw.split(',')) if (pyIsDigit(x.trim())) int.parse(x.trim())].take(2000).toList();
  }
  db.tx((c) {
    for (final i in ids) {
      roster.ensureToken(i, c);
    }
  });
  var students = <db.Row>[];
  if (ids.isNotEmpty) {
    final got = {for (final r in db.q('SELECT * FROM students WHERE id IN (${List.filled(ids.length, '?').join(',')})', ids)) r['id']: r};
    students = [for (final i in ids) if (got.containsKey(i)) got[i]!];
  }
  db.logAdmin('print_login_cards', '${students.length} (PDF)');
  return {
    'students': [
      for (final s in students)
        {
          'id': s['id'], 'name': pyStr(s['name']), 'grade': pyStr(s['grade']),
          'pin': pyStr(pyOr(security.decPin(s['pin_enc'] as String?), '(선생님께 문의)')),
          'login_url': roster.loginUrl(s['login_token'] as String),
        }
    ],
    'per_page': roster.cardsPerPage, 'wifi_qr': roster.wifiQrText(), 'wifi_ssid': _ssid(),
    'login_qr_off': !truthy(db.getSetting('login_qr_enabled', true)),
    'event': eventBlock(), 'promo': promoStrip(),
  };
}

/// 입장 안내 포스터 (roster.entrancePosterHtml 과 같은 값).
Map<String, Object?> posterData() {
  final sec = db.getSetting('wifi_security', 'WPA');
  final pw = pyStr(pyOr(db.getSetting('wifi_password', ''), ''));
  return {
    'wifi_ssid': _ssid(), 'wifi_qr': roster.wifiQrText(),
    'wifi_password': (sec != 'nopass' && pw.isNotEmpty) ? pw : '',
    'signup_on': truthy(db.getSetting('allow_signup', true)), 'join_url': roster.joinUrl(),
    'event': eventBlock(), 'promo': promoStrip(),
  };
}

Map<String, Object?> awardsData() {
  final (snap, fixed) = final_results.currentOrLive();
  final bands = <Map<String, Object?>>[];
  for (final b in (snap['bands'] as List).cast<Map>()) {
    final winners = [
      for (final r in (b['rows'] as List).cast<Map>())
        if ((r['rank'] as num) <= final_results.awardTop && (r['coins'] as num) > 0)
          {'rank': r['rank'], 'name': pyStr(r['name']), 'grade': pyStr(r['grade']), 'coins': r['coins'], 'stars': r['stars'], 'done': r['done']}
    ];
    bands.add({'name': pyStr(b['name']), 'winners': winners, 'ties': winners.length > {for (final r in winners) r['rank']}.length});
  }
  return {
    'live': !fixed, 'at': strftime('%Y-%m-%d %H:%M', (pyOr(snap['at'], null) as num?)?.toDouble() ?? now()),
    'bands': bands, 'event': eventBlock(academy: true), 'promo': promoStrip(),
  };
}

Map<String, Object?> certificatesData(Req req) {
  final_results.currentOrLive();
  final live = final_results.compute(); // 인증서는 지금 기록(완료 미션·별) 기준
  var rows = (live['all'] as List).cast<Map<String, Object?>>();
  final digits = RegExp(r'^[0-9]+$');
  final ids = [for (final x in (req.arg('ids') ?? '').split(',')) if (digits.hasMatch(x.trim())) int.parse(x.trim())];
  final band = req.arg('band') ?? '';
  if (ids.isNotEmpty) {
    final want = ids.toSet();
    rows = [for (final r in rows) if (want.contains(r['id'])) r];
  } else if (truthy(req.arg('names'))) {
    final want = {for (final x in req.arg('names')!.split(',')) if (x.trim().isNotEmpty) x.trim()};
    rows = [for (final r in rows) if (want.contains(r['name'])) r];
  } else if (band.isNotEmpty && band != 'all') {
    final b = (live['bands'] as List).cast<Map>().where((b) => b['key'] == band).firstOrNull;
    rows = b != null ? (b['rows'] as List).cast<Map<String, Object?>>() : [];
  }
  if (req.arg('done_only') == '1') rows = [for (final r in rows) if ((r['done'] as num) > 0) r];
  rows = List.of(rows)
    ..sort((a, b) {
      final c = pyStr(a['grade']).compareTo(pyStr(b['grade']));
      return c != 0 ? c : pyStr(a['name']).compareTo(pyStr(b['name']));
    });
  final st = db.allSettings();
  return {
    'rows': [for (final r in rows) {'name': pyStr(r['name']), 'grade': pyStr(r['grade']), 'done': r['done'], 'stars': r['stars']}],
    'total_missions': truthy(live['mission_total']) ? live['mission_total'] : null,
    'title': pyStr(pyOr(st['certificate_title'], final_results.certDefaults['certificate_title'])),
    'text': pyStr(pyOr(st['certificate_text'], '')),
    'date': pyStr(pyOr(st['certificate_date'], strftime('%Y년 %m월 %d일').replaceAll(' 0', ' '))),
    'event': eventBlock(academy: true), 'promo': promoStrip(),
  };
}

/// 태그 기록 순서표·번호 스티커 (tag_setup.orderSheetHtml 과 같은 순서·문구).
Map<String, Object?> tagOrderData() {
  final base = netinfo.baseUrl();
  final games = {for (final g in db.q('SELECT * FROM games')) g['id']: g};
  final rows = tag_setup.orderedTags();
  return {
    'base_url': base,
    'rows': [
      for (var i = 0; i < rows.length; i++)
        () {
          final t = rows[i];
          final st = tag_setup.statusOf(t);
          return {
            'n': i + 1, 'code': t['code'], 'desc': tag_setup.describe(t, games),
            'state': st == 'verified' ? '(이미 확인됨)' : (st == 'rewrite' ? '(재기록 필요)' : ''),
            'url': netinfo.tagUrl(t, base), 'location': pyStr(pyOr(t['location'], '')),
          };
        }(),
    ],
  };
}

Map<String, Object?> unpickedData() => {
      'rows': [
        for (final r in pickup.unpicked())
          {'student': pyStr(r['student']), 'grade': pyStr(r['grade']), 'product': pyStr(r['product']), 'qty': r['qty'], 'code': pyStr(pyOr(r['code'], '-'))}
      ],
      'printed_at': strftime('%Y-%m-%d %H:%M', wallNow()),
    };

void register(App app) {
  app.get('/api/admin/print_data/<kind>', adminRequired((req) {
    switch (req.params['kind']) {
      case 'tags':
        return ok(tagsData(req));
      case 'login_cards':
        if (!remoteIsLocal(req)) return err(_localOnlyMsg, 403);
        return ok(loginCardsData(req));
      case 'poster':
        if (_ssid().isEmpty) return err('관리자 > 네트워크 설정에서 학원 Wi-Fi 이름·비밀번호를 먼저 입력한 뒤 다시 인쇄해 주세요.');
        return ok(posterData());
      case 'awards':
        return ok(awardsData());
      case 'certificates':
        return ok(certificatesData(req));
      case 'tag_order':
        return ok(tagOrderData());
      case 'unpicked':
        return ok(unpickedData());
    }
    return err('알 수 없는 인쇄물입니다.', 404);
  }));
}
