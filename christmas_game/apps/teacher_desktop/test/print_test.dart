// PDF 인쇄 (lib/src/print/) — 고정 데이터로 인쇄물마다 PDF 를 만들어 용지·쪽수·글자(두부 없음)를 확인하고,
// build/print_test/ 에 PDF 와 "들어 있어야 할 QR 글" 목록을 남긴다.
// QR 실제 인식·그림 확인은 이어서: python3 tool/verify_print_pdfs.py (pdftoppm 으로 그림 → OpenCV 로 QR 읽기, screenshots/print_*.png).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/print/pdf_assets.dart';
import 'package:cg_teacher_desktop/src/print/pdf_layouts.dart';
import 'package:cg_teacher_desktop/src/print/print_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';

const _logoUrl = '/media/promo/abc123_p.webp?v=abc123';
const _hostLogo = '/media/promo/host99_p.webp?v=host99';
const _base = 'http://192.168.0.10:8080';

ByteData _font(String n) => ByteData.sublistView(File('assets/fonts/print/$n').readAsBytesSync());

Map<String, Object?> _promo() => {
      'mode': 'sponsors',
      'label': '협찬',
      'items': [
        {'logo': _logoUrl, 'alt': '예시 협찬', 'name': '예시 협찬(테스트)', 'text': '겨울 방학 특강 안내'},
        {'logo': null, 'alt': '', 'name': '', 'text': '똠방 문구점 — 학용품 10%'},
      ],
    };

Map<String, Object?> _event({bool academy = false}) => {
      'event_name': '2026 크리스마스 마법 대모험',
      'hosts': [
        {'logo': _hostLogo, 'text': '주최 테스트학원'},
        if (academy) {'logo': null, 'text': '테스트 수학교실'},
      ],
    };

const _wifiQr = r'WIFI:T:WPA;S:학원 WiFi;P:pw\;1234;;';

/// 인쇄물별 고정 데이터 (서버 /api/admin/print_data/<종류> 응답과 같은 모양)
final fixtures = <String, Map<String, Object?>>{
  'tags': {
    'cards': [
      {'code': 'JOIN', 'kind': 'JOIN', 'title': '회원가입', 'sub': '여기에 스마트폰을 대고 회원가입하세요', 'badge': '',
        'qr': '$_base/t/JOIN', 'qr_note': 'NFC가 안 되면 QR코드를 카메라로 찍어 주세요', 'url': '$_base/t/JOIN', 'location': '입구'},
      {'code': 'GAME01', 'kind': 'GAME', 'title': '눈꽃 미로 탈출', 'sub': '여기에 스마트폰을 대면 미션이 시작돼요', 'badge': '',
        'qr': '$_base/t/GAME01', 'qr_note': 'NFC가 안 되면 QR코드를 카메라로 찍어 주세요', 'url': '$_base/t/GAME01', 'location': '2층 복도\u0007'},
      {'code': 'SHOP', 'kind': 'SHOP', 'title': '선물 상점', 'sub': '여기에 스마트폰을 대면 선물 상점이 열려요', 'badge': '',
        'qr': '$_base/t/SHOP', 'qr_note': 'NFC가 안 되면 QR코드를 카메라로 찍어 주세요', 'url': '$_base/t/SHOP', 'location': ''},
      {'code': 'TR01', 'kind': 'TREASURE', 'title': '🎁 황금 종 뷁', 'sub': '숨은 보물! 여기에 스마트폰을 대 보세요', 'badge': '🎁 보물 태그',
        'qr': null, 'qr_note': '', 'url': null, 'location': '비밀'},
    ],
    'qr_enabled': true, 'wifi_ssid': '학원 WiFi', 'wifi_qr': _wifiQr, 'event': _event(), 'promo': _promo(),
  },
  'login_cards': {
    'students': [
      for (var i = 0; i < 10; i++)
        {
          'id': i + 1, 'name': ['김산타', '이루돌', '박똠방', '최햏님', '정눈사람', '강트리', '조선물', '윤별빛', '장뷁뷁', '임종소리'][i],
          'grade': ['초3', '중1', '고2', '초1', '초6', '중3', '고1', '초4', '중2', '고3'][i],
          'pin': '${5800 + i * 7}', 'login_url': '$_base/l/tok${i}AbCdEfGhIjKlMnOpQr',
        }
    ],
    'per_page': 8, 'wifi_qr': _wifiQr, 'wifi_ssid': '학원 WiFi', 'login_qr_off': false, 'event': _event(), 'promo': _promo(),
  },
  'poster': {
    'wifi_ssid': '학원 WiFi', 'wifi_qr': _wifiQr, 'wifi_password': 'pw;1234', 'signup_on': true, 'join_url': '$_base/t/JOIN',
    'event': _event(), 'promo': _promo(),
  },
  'awards': {
    'live': true, 'at': '2026-12-24 17:30',
    'bands': [
      {'name': '초등 저학년', 'ties': true, 'winners': [
        {'rank': 1, 'name': '김산타', 'grade': '초3', 'coins': 420, 'stars': 31, 'done': 10},
        {'rank': 2, 'name': '박똠방', 'grade': '초2', 'coins': 390, 'stars': 28, 'done': 9},
        {'rank': 2, 'name': '최햏님', 'grade': '초1', 'coins': 390, 'stars': 27, 'done': 9},
      ]},
      {'name': '초등 고학년', 'ties': false, 'winners': [
        {'rank': 1, 'name': '정눈사람', 'grade': '초6', 'coins': 510, 'stars': 35, 'done': 10},
      ]},
      {'name': '중·고등', 'ties': false, 'winners': []},
    ],
    'event': _event(academy: true), 'promo': _promo(),
  },
  'certificates': {
    'rows': [
      {'name': '김산타', 'grade': '초3', 'done': 10, 'stars': 31},
      {'name': '장뷁뷁', 'grade': '중2', 'done': 7, 'stars': 18},
    ],
    'total_missions': 10, 'title': '미션 완주 인증서',
    'text': '위 학생은 크리스마스 마법 대모험의 미션에 끝까지 도전하여 멋진 모험가가 되었기에 이 인증서를 드립니다.\u202e',
    'date': '2026년 12월 24일', 'event': _event(academy: true), 'promo': _promo(),
  },
  'tag_order': {
    'base_url': _base,
    'rows': [
      for (var i = 0; i < 12; i++)
        {
          'n': i + 1, 'code': i == 0 ? 'JOIN' : 'GAME${(i).toString().padLeft(2, '0')}', 'desc': i == 0 ? '회원가입 · 학생 회원가입' : '미션 태그 $i · 눈꽃 미로',
          'state': i == 1 ? '(이미 확인됨)' : (i == 2 ? '(재기록 필요)' : ''),
          'url': i == 0 ? '$_base/t/JOIN' : '$_base/t/GAME${(i).toString().padLeft(2, '0')}', 'location': i == 3 ? '3층 과학실' : '',
        }
    ],
  },
  'unpicked': {
    'rows': [
      {'student': '김산타', 'grade': '초3', 'product': '눈사람 키링', 'qty': 1, 'code': '48213'},
      {'student': '박똠방', 'grade': '초2', 'product': '산타 양말 세트', 'qty': 2, 'code': '90317'},
    ],
    'printed_at': '2026-12-24 18:05',
  },
};

/// PDF 하나에 들어 있어야 할 QR 글 (중복 없이)
Map<String, Set<String>> expectedQr = {
  'tag_cards': {'$_base/t/JOIN', '$_base/t/GAME01', '$_base/t/SHOP', _wifiQr},
  'join_card': {'$_base/t/JOIN', _wifiQr},
  'login_cards': {for (var i = 0; i < 10; i++) '$_base/l/tok${i}AbCdEfGhIjKlMnOpQr', _wifiQr},
  'entrance_poster': {'$_base/t/JOIN', _wifiQr},
  'awards_list': {},
  'certificates': {},
  'tag_order_sheet': {for (final r in (fixtures['tag_order']!['rows'] as List).cast<Map>()) r['url'] as String},
  'number_stickers': {},
  'unpicked_list': {},
  'treasure_list': {},
};

class FakeApi extends ApiClient {
  final List<String> paths = [];
  @override
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) async {
    paths.add(path);
    if (path.startsWith('/media/promo/')) {
      final f = path.startsWith('/media/promo/abc') ? 'sponsor_logo.webp' : 'host_logo.png';
      return RawResponse(200, File('test/fixtures/print/$f').readAsBytesSync());
    }
    final uri = Uri.parse(path);
    final kind = uri.pathSegments.last;
    var d = Map<String, Object?>.of(fixtures[kind]!);
    final q = uri.queryParameters;
    if (kind == 'tags') {
      var cards = (d['cards'] as List).cast<Map>();
      if (q['codes'] != null) cards = [for (final c in cards) if (q['codes']!.split(',').contains(c['code'])) c];
      if (q['kind'] == 'treasure') cards = [for (final c in cards) if (c['kind'] == 'TREASURE') c];
      d = {...d, 'cards': cards};
    }
    return RawResponse(200, utf8.encode(jsonEncode({'ok': true, ...d})));
  }
}

void main() {
  late PdfAssets assets;
  final out = Directory('build/print_test');

  setUpAll(() {
    assets = PdfAssets.fromBytes(
      regular: _font('CGKorean-Regular.ttf'),
      bold: _font('CGKorean-Bold.ttf'),
      extRegular: _font('CGKoreanExt-Regular.ttf'),
      extBold: _font('CGKoreanExt-Bold.ttf'),
    );
    if (out.existsSync()) out.deleteSync(recursive: true);
    out.createSync(recursive: true);
  });

  void save(String name, PrintJob job) {
    File('${out.path}/$name.pdf').writeAsBytesSync(job.bytes);
    File('${out.path}/$name.json').writeAsStringSync(jsonEncode({
      'qr': (expectedQr[name] ?? const <String>{}).toList(),
      'format': job.format == PdfPageFormat.a5 ? 'A5' : 'A4',
      'pages': job.pages,
    }));
  }

  test('글 정리: 제어 문자·방향 문자 제거, 이모지 제거, 확장 음절 유지, 없는 글자는 □', () {
    expect(assets.clean('가\u0000나\u202e다\u200b'), '가나다');
    expect(assets.clean('🎁 황금 종'), '황금 종');
    expect(assets.clean('뷁 똠 햏'), '뷁 똠 햏'); // CGKoreanExt 로 대체
    expect(assets.clean('漢字'), '□□');
    expect(assets.clean('줄\n바꿈\t탭'), '줄 바꿈 탭');
    expect(assets.clean('★ ✓ → · ※ ①'), '★ ✓ → · ※ ①');
    expect(assets.clean('⋮'), '□');
    expect(assets.has('가'.runes.first), true);
    expect(assets.has('뷁'.runes.first), true);
  });

  test('모든 고정 데이터 글자가 글꼴에 있다 (두부 없음)', () {
    void walk(Object? v) {
      if (v is String) {
        for (final r in assets.clean(v).runes) {
          expect(assets.has(r), true, reason: 'U+${r.toRadixString(16)} in "$v"');
        }
      } else if (v is Map) {
        v.values.forEach(walk);
      } else if (v is List) {
        v.forEach(walk);
      }
    }

    walk(fixtures);
  });

  group('PrintService → PDF', () {
    late FakeApi api;
    late PrintService ps;
    setUp(() {
      api = FakeApi();
      ps = PrintService(api, assets: assets);
    });

    Future<PrintJob> run(String name, Future<PrintJob> Function() f, {required PdfPageFormat format, int? pages}) async {
      final job = await f();
      expect(job.bytes.sublist(0, 5), utf8.encode('%PDF-'));
      expect(job.format, format);
      if (pages != null) expect(job.pages, pages, reason: name);
      expect(job.fileName, endsWith('.pdf'));
      save(name, job);
      return job;
    }

    test('태그 카드 (협찬 로고 WebP·주최 로고 PNG 받아 넣음)', () async {
      final j = await run('tag_cards', () => ps.tagCards(), format: PdfPageFormat.a4);
      expect(j.count, 4);
      expect(api.paths, contains('/api/admin/print_data/tags'));
      expect(api.paths, containsAll([_logoUrl, _hostLogo]));
    });
    test('회원가입 카드', () async {
      final j = await run('join_card', () => ps.joinCard(), format: PdfPageFormat.a4, pages: 1);
      expect(j.count, 1);
      expect(api.paths.first, '/api/admin/print_data/tags?codes=JOIN');
    });
    test('숨은 보물 목록 (QR 없음)', () async {
      final j = await run('treasure_list', () => ps.treasureList(), format: PdfPageFormat.a4, pages: 1);
      expect(j.count, 1);
      expect(api.paths.first, '/api/admin/print_data/tags?kind=treasure');
    });
    test('로그인 카드 10명 = A4 2장', () async {
      final j = await run('login_cards', () => ps.loginCards(ids: [1, 2, 3]), format: PdfPageFormat.a4, pages: 2);
      expect(j.count, 10);
      expect(api.paths.first, '/api/admin/print_data/login_cards?ids=1%2C2%2C3');
      await ps.loginCards(all: true);
      expect(api.paths, contains('/api/admin/print_data/login_cards?ids=all'));
    });
    test('입장 안내 포스터 1장', () => run('entrance_poster', () => ps.entrancePoster(), format: PdfPageFormat.a4, pages: 1));
    test('시상 명단', () => run('awards_list', () => ps.awardsList(), format: PdfPageFormat.a4, pages: 1));
    test('인증서 A5 1명 1장', () async {
      await run('certificates', () => ps.certificates(band: 'b1', doneOnly: true), format: PdfPageFormat.a5, pages: 2);
      expect(api.paths.first, '/api/admin/print_data/certificates?band=b1&done_only=1');
    });
    test('태그 기록 순서표 + 번호 스티커', () => run('tag_order_sheet', () => ps.tagOrderSheet(), format: PdfPageFormat.a4));
    test('번호 스티커만', () => run('number_stickers', () => ps.numberStickers(), format: PdfPageFormat.a4, pages: 1));
    test('미수령 선물 목록', () => run('unpicked_list', () => ps.unpickedList(), format: PdfPageFormat.a4, pages: 1));

    test('서버 오류는 PrintException (문구 그대로)', () async {
      final bad = _ErrApi();
      await expectLater(PrintService(bad, assets: assets).loginCards(all: true),
          throwsA(isA<PrintException>().having((e) => e.message, 'message', contains('localhost'))));
    });
  });

  test('빈 데이터도 PDF 가 만들어진다', () async {
    for (final b in <PdfBuilder>[buildLoginCards, buildCertificates, buildUnpickedList, buildNumberStickers, buildAwardsList]) {
      final j = await b(PdfInput(data: const {}, assets: assets));
      expect(j.pages, 1);
    }
    final j = await buildTagCards(PdfInput(data: const {}, assets: assets));
    expect(j.pages, 1);
    final t = await buildTagOrderSheet(PdfInput(data: const {}, assets: assets));
    expect(t.pages, 1);
  });

  test('협찬 슬롯이 꺼져 있으면(hidden) 협찬 글·로고가 없다', () async {
    final d = {...fixtures['poster']!, 'promo': {'mode': 'hidden', 'label': '', 'items': []}};
    expect(collectImageUrls(d), [_hostLogo]);
    final j = await buildEntrancePoster(PdfInput(data: d, assets: assets));
    expect(j.pages, 1);
  });
}

class _ErrApi extends ApiClient {
  @override
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) async => RawResponse(
      403, utf8.encode(jsonEncode({'ok': false, 'error': '비밀번호·로그인 QR 이 들어간 카드는 보안을 위해 서버 컴퓨터(localhost)에서만 인쇄할 수 있습니다.'})));
}
