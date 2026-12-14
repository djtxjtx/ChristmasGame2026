// 휴대폰 화면 미리보기(v4.0) 단위 테스트: 경로 제한, 표, 페이지(320·375·430 iframe, 이스케이프, 외부 주소 없음).
// 실제 HTTP 흐름(표로 열기, 표 없으면 /admin)은 apps/teacher_desktop/integration_test/settings_screens_test.dart.
import 'package:cg_server/src/phone_preview.dart';
import 'package:test/test.dart';

void main() {
  test('학생 화면 경로만 허용', () {
    for (final ok in ['/', '/map', '/login?next=/map', '/static/admin/promo_preview.html', '/play/abc?preview=1']) {
      expect(allowedPath(ok), isTrue, reason: ok);
    }
    for (final bad in ['', 'map', '//evil.example', 'http://x', '/api/admin/promo', '/admin', '/ADMIN/print/tags', '/a/../admin', '/a b', '/x"y', "/x'y", '/x<y']) {
      expect(allowedPath(bad), isFalse, reason: bad);
    }
  });

  test('표: 새로 만든 것만 유효', () {
    final k = newTicket();
    expect(k, hasLength(32));
    expect(ticketValid(k), isTrue);
    expect(ticketValid('${k}x'), isFalse);
    expect(ticketValid(''), isFalse);
    expect(ticketValid(null), isFalse);
    expect(newTicket(), isNot(k));
  });

  test('페이지: 세 폭 iframe · nonce 스크립트 · 외부 주소 없음 · 값 이스케이프', () {
    final html = previewHtml(path: '/map?a=1&b=2', ticket: 'abc', nonce: 'N0NCE');
    for (final w in previewWidths) {
      expect(html, contains('<iframe src="/map?a=1&amp;b=2" width="$w"'));
    }
    expect(previewWidths, [320, 375, 430]);
    expect(html, contains('<script nonce="N0NCE">'));
    expect(html, contains('name="ticket" value="abc"'));
    expect(html, isNot(contains('http://')));
    expect(html, isNot(contains('https://')));
    final noTicket = previewHtml(path: '/', ticket: '', nonce: 'n');
    expect(noTicket, isNot(contains('name="ticket"')));
  });
}
