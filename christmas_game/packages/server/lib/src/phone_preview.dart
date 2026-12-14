/// v4.0 휴대폰 화면 미리보기 (교사용 데스크톱 앱 [운영 설정]·[협찬·홍보 관리]에서 연다).
///
/// 실제 학생 화면(학생 웹 또는 예전 HTML 화면)을 320 / 375 / 430 px 폭 iframe 세 개로 나란히 보여 주는 관리자 전용 페이지.
/// 데스크톱(Windows·macOS·Linux) 모두에서 쓸 수 있는 앱 안 WebView 가 없어 **기본 브라우저**로 연다.
///
///  * `POST /api/admin/phone_preview/ticket` (관리자) → `{url}`: 30분 동안 쓸 수 있는 미리보기 주소(무작위 표, 서버 메모리에만).
///    브라우저에는 앱의 관리자 세션 쿠키가 없으므로 표로 확인한다. 표는 이 페이지만 열 수 있고 관리자 권한을 주지 않는다.
///  * `GET /admin/phone_preview?ticket=…&path=/…` — 표가 맞거나 브라우저가 관리자 로그인 상태일 때만. 아니면 /admin 으로.
///    iframe 은 같은 서버 주소(같은 출처)라 학생 웹 CSP `frame-ancestors 'self'` 를 그대로 통과한다.
///  * 외부 파일 없음(글꼴·그림·스크립트 모두 페이지 안). 인라인 스크립트는 응답마다 새 nonce 로만 허용.
///  * `path` 는 이 서버 안의 학생 화면 경로만(`/` 로 시작, `//`·`/api`·`/admin` 금지).
library;

import 'package:cg_core/cg_core.dart';

import 'clock.dart';
import 'helpers.dart';
import 'security.dart' as security;
import 'web.dart';

const int ticketTtlSec = 30 * 60;
const List<int> previewWidths = [320, 375, 430];

final Map<String, double> _tickets = {};

String newTicket() {
  final t = now();
  _tickets.removeWhere((_, exp) => exp < t);
  final k = security.tokenHex(16);
  _tickets[k] = t + ticketTtlSec;
  return k;
}

bool ticketValid(String? k) {
  if (k == null || k.isEmpty) return false;
  final exp = _tickets[k];
  return exp != null && exp >= now();
}

final RegExp _pathRe = RegExp(r"^/[A-Za-z0-9_\-./?=&#%~]*$");

/// 미리보기로 열 수 있는 경로인가 (이 서버의 학생 화면만)
bool allowedPath(String path) {
  if (!_pathRe.hasMatch(path) || path.startsWith('//')) return false;
  final low = path.toLowerCase();
  return !(low.startsWith('/api') || low.startsWith('/admin') || low.contains('..'));
}

/// 페이지 위 빠른 이동 버튼 (학생 화면 주소. 게임 이름·협찬 내용 없음)
const List<(String, String)> quickPages = [
  ('첫 화면', '/'),
  ('로그인', '/login'),
  ('회원가입', '/join'),
  ('미션 지도', '/map'),
  ('선물 상점', '/shop'),
  ('랭킹', '/ranking'),
  ('내 정보', '/me'),
  ('연결 테스트', '/net-test'),
  ('홍보 슬롯 미리보기', '/static/admin/promo_preview.html'),
];

String previewHtml({required String path, required String ticket, required String nonce}) {
  String e(Object? v) => htmlEscape(pyStr(v));
  final q = ticket.isEmpty ? '' : 'ticket=${Uri.encodeQueryComponent(ticket)}&';
  final buttons = [
    for (final (label, pth) in quickPages)
      '<a class="qb${pth == path ? ' on' : ''}" href="/admin/phone_preview?${e(q)}path=${e(Uri.encodeQueryComponent(pth))}">${e(label)}</a>'
  ].join();
  final frames = [
    for (final w in previewWidths)
      '<figure><figcaption>$w px</figcaption><div class="phone" style="width:${w}px"><iframe src="${e(path)}" width="$w" height="740" title="$w px 미리보기"></iframe></div></figure>'
  ].join();
  return '''<!doctype html>
<html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>휴대폰 화면 미리보기</title>
<style>
body{margin:0;font:14px/1.5 system-ui,-apple-system,"Segoe UI","Malgun Gothic","Apple SD Gothic Neo",sans-serif;background:#eef1f5;color:#222}
header{position:sticky;top:0;background:#fff;border-bottom:1px solid #d9dee6;padding:10px 16px;z-index:2}
h1{font-size:18px;margin:0 0 6px}
.row{display:flex;flex-wrap:wrap;gap:6px;align-items:center}
.qb,button{display:inline-block;padding:5px 10px;border:1px solid #b9c2cf;border-radius:6px;background:#f7f9fb;color:#222;text-decoration:none;font:inherit;cursor:pointer}
.qb.on{background:#1b6b33;color:#fff;border-color:#1b6b33}
input{font:inherit;padding:4px 8px;border:1px solid #b9c2cf;border-radius:6px;width:260px}
.muted{color:#666;font-size:12.5px;margin:6px 0 0}
main{display:flex;flex-wrap:wrap;gap:22px;padding:18px 16px;align-items:flex-start}
figure{margin:0}
figcaption{font-weight:bold;margin-bottom:4px}
.phone{border:10px solid #222;border-radius:26px;overflow:hidden;background:#fff;box-shadow:0 4px 14px rgba(0,0,0,.18)}
iframe{display:block;border:0;background:#fff}
</style></head><body>
<header><h1>📱 휴대폰 화면 미리보기 (320 · 375 · 430 px)</h1>
<div class="row">$buttons</div>
<form class="row" method="get" action="/admin/phone_preview" style="margin-top:6px">
${ticket.isEmpty ? '' : '<input type="hidden" name="ticket" value="${e(ticket)}">'}
<label>주소 <input name="path" value="${e(path)}" aria-label="미리볼 주소"></label><button type="submit">열기</button>
<button type="button" id="reload">세 화면 새로고침</button></form>
<p class="muted">실제 학생 화면을 그대로 보여 줍니다. 세 화면은 이 브라우저의 같은 학생 로그인을 함께 씁니다(로그인·게임·선물 신청은 실제 기록에 남으니 연습용 학생 계정으로 확인하세요). 이 페이지는 30분 뒤 닫히며, 관리자 프로그램에서 다시 열 수 있습니다.</p>
</header>
<main>$frames</main>
<script nonce="$nonce">
document.getElementById('reload').addEventListener('click',function(){document.querySelectorAll('iframe').forEach(function(f){try{f.contentWindow.location.reload();}catch(e){f.src=f.src;}});});
</script>
</body></html>''';
}

void register(App app) {
  app.post('/api/admin/phone_preview/ticket', adminRequired((req) {
    final b = req.body();
    final path = pyStr(pyOr(b['path'], '/'));
    if (!allowedPath(path)) return err('미리볼 수 없는 주소입니다.');
    final k = newTicket();
    return ok({
      'ticket': k,
      'url': '/admin/phone_preview?ticket=$k&path=${Uri.encodeQueryComponent(path)}',
      'expires_in': ticketTtlSec,
      'widths': previewWidths,
    });
  }));

  app.get('/admin/phone_preview', (req) {
    final ticket = req.arg('ticket') ?? '';
    final viaTicket = ticketValid(ticket);
    if (!viaTicket && !isAdmin(req)) return redirect('/admin');
    var path = req.arg('path') ?? '/';
    if (!allowedPath(path)) path = '/';
    final nonce = security.tokenUrlsafe(16);
    return htmlResponse(previewHtml(path: path, ticket: viaTicket ? ticket : '', nonce: nonce), headers: {
      'cache-control': 'no-store',
      'referrer-policy': 'no-referrer',
      'content-security-policy': "default-src 'self'; script-src 'nonce-$nonce'; style-src 'self' 'unsafe-inline'; "
          "img-src 'self' data:; frame-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
      'x-frame-options': 'DENY',
    });
  });
}
