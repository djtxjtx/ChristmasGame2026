/// 학생 명단 모듈 (Python app/roster.py) — 부분 이식.
/// 지금 있는 것: Wi-Fi QR 문자열, QR data URI, 회원가입 주소, 인쇄용 협찬 줄, 입장 안내 포스터.
/// 남은 것(후속 작업): 명단 업로드·검증·등록, 로그인 카드 인쇄, 로그인 토큰, /api/admin/roster/* 라우트.
library;

import 'package:cg_core/cg_core.dart';

import 'db.dart' as db;
import 'netinfo.dart' as netinfo;
import 'promo.dart' as promo;
import 'qr_image.dart' as qr_image;

/// Wi-Fi 자동 연결 QR 문자열. SSID 가 없으면 null.
String? wifiQrText() {
  String esc(String v) => v.split('').map((ch) => '\;,:"'.contains(ch) ? '\\$ch' : ch).join();
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  if (ssid.isEmpty) return null;
  final sec = pyStr(pyOr(db.getSetting('wifi_security', 'WPA'), 'WPA'));
  final pw = pyStr(pyOr(db.getSetting('wifi_password', ''), ''));
  var txt = 'WIFI:T:$sec;S:${esc(ssid)};';
  if (sec != 'nopass') txt += 'P:${esc(pw)};';
  if (truthy(db.getSetting('wifi_hidden', false))) txt += 'H:true;';
  return '$txt;';
}

String qrDataUri(String text, {int box = 8, int border = 4}) =>
    qr_image.qrDataUri(text, boxSize: box, border: border);

String joinUrl() {
  final t = db.q1("SELECT * FROM tags WHERE code='JOIN'");
  return t != null ? netinfo.tagUrl(t) : '${netinfo.baseUrl()}/t/JOIN';
}

/// 인쇄용 협찬·홍보 줄 (print_card 슬롯 설정을 따름). QR 안에는 로고를 넣지 않는다.
String promoStripHtml() {
  final e = htmlEscape;
  final slot = promo.resolveSlots(['print_card'], variant: 'p', countStats: true)['print_card'] as Map;
  if (slot['mode'] == 'hidden') return '';
  final parts = <String>[];
  for (final it in (slot['items'] as List? ?? const [])) {
    final m = it as Map;
    var inner = '';
    if (truthy(m['logo'])) inner += '<img src="${e(pyStr(m['logo']))}" alt="${e(pyStr(pyOr(m['alt'], '')))}">';
    if (truthy(m['show_name']) && truthy(m['name'])) inner += '<span class="pn">${e(pyStr(m['name']))}</span>';
    if (truthy(m['text'])) inner += '<span class="pt">${e(pyStr(m['text']))}</span>';
    parts.add('<div class="pi">$inner</div>');
  }
  final label = slot['mode'] == 'sponsors' ? '<span class="pl">협찬</span>' : '';
  return '<div class="promo">$label${parts.join()}</div>';
}

const printCssBase = """body { font-family:'Malgun Gothic','Apple SD Gothic Neo',sans-serif; margin:0; color:#222; }
.bar { padding:10px; background:#eee; font-size:14px; } @media print { .bar { display:none; } }
.promo { display:flex; gap:3mm; justify-content:center; align-items:center; flex-wrap:nowrap; overflow:hidden; }
.pl { font-size:6.5pt; color:#999; border:1px solid #ccc; border-radius:3px; padding:0 1mm; }
.pi { display:flex; align-items:center; gap:1.5mm; max-width:40mm; overflow:hidden; }
.pi img { object-fit:contain; } .pn { font-weight:bold; font-size:8pt; } .pt { font-size:7pt; color:#555; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
.qr { image-rendering:pixelated; background:#fff; display:block; margin:0 auto; }""";

/// 입장 안내 포스터(A4): ① Wi-Fi QR ② 게임 시작 QR 또는 NFC ③ '인터넷 없음' 알림이 나와도 연결 유지.
String entrancePosterHtml() {
  final e = htmlEscape;
  final ssid = pyStr(pyOr(db.getSetting('wifi_ssid', ''), ''));
  final pw = pyStr(pyOr(db.getSetting('wifi_password', ''), ''));
  final sec = db.getSetting('wifi_security', 'WPA');
  final ev = promo.eventInfo('p');
  final wtxt = wifiQrText();
  final signupOn = truthy(db.getSetting('allow_signup', true));
  final wifiUri = wtxt != null ? qrDataUri(wtxt) : null;
  final promoHtml = promoStripHtml();
  final String step2;
  if (signupOn) {
    step2 = '<img class="qr" src="${qrDataUri(joinUrl())}" alt="게임 시작 QR">'
        '<div class="big">게임 시작 QR 찍기</div><div class="sm">또는 회원가입 NFC 카드에 휴대폰 뒷면 대기 📱〰️</div>';
  } else {
    step2 = '<div class="pict">🪪📱</div><div class="big">로그인 카드의 ② 로그인 QR 찍기</div>'
        '<div class="sm">로그인 카드는 선생님께 받아요</div>';
  }
  final wifiBlock = wifiUri != null
      ? '<img class="qr" src="$wifiUri" alt="Wi-Fi QR"><div class="big">카메라로 Wi-Fi QR 찍기</div>'
          '<div class="sm">"네트워크 연결" 알림을 누르면 자동 연결</div>'
      : '<div class="pict">📶</div><div class="big">학원 Wi-Fi 연결</div>';
  const css = '$printCssBase\n'
      '@page { size: A4; margin: 10mm; }\n'
      '.poster { border:4px solid #c62828; border-radius:16px; padding:7mm 8mm; text-align:center; box-sizing:border-box; }\n'
      'h1 { font-size:26pt; margin:1mm 0 3mm; } .ev { color:#c62828; font-weight:bold; font-size:14pt; }\n'
      '.warn { background:#fff3cc; border-radius:10px; padding:3mm; font-size:12.5pt; font-weight:bold; }\n'
      '.steps { display:grid; grid-template-columns: 1fr 1fr 1fr; gap:5mm; margin:5mm 0; align-items:stretch; }\n'
      '.step { border:2px solid #ddd; border-radius:12px; padding:4mm 3mm; display:flex; flex-direction:column; align-items:center; gap:2mm; }\n'
      '.num { width:13mm; height:13mm; border-radius:50%; background:#c62828; color:#fff; font-size:20pt; font-weight:bold; line-height:13mm; }\n'
      '.step .qr { width:46mm; height:46mm; } .big { font-size:14pt; font-weight:bold; } .sm { font-size:10.5pt; color:#444; }\n'
      '.pict { font-size:40pt; line-height:46mm; height:46mm; }\n'
      '.phone { width:44mm; border:3px solid #333; border-radius:6mm; padding:3mm 2mm; background:#f7f7f7; text-align:left; font-size:9pt; }\n'
      '.noti { background:#fff; border-radius:2mm; padding:2mm; box-shadow:0 0 0 1px #ccc; } .noti .t { font-weight:bold; }\n'
      '.keepbtn { display:inline-block; margin-top:2mm; background:#1a7f37; color:#fff; border-radius:2mm; padding:1mm 3mm; font-weight:bold; }\n'
      '.ssid { font-size:16pt; font-weight:bold; margin:3mm 0; }\n'
      '.tips { text-align:left; font-size:10.5pt; line-height:1.55; margin:3mm auto 0; max-width:175mm; }\n'
      '.promo { margin-top:4mm; height:16mm; } .pi img { max-height:12mm; max-width:40mm; }';
  final pwLine = (sec != 'nopass' && pw.isNotEmpty) ? '<br>비밀번호: ${e(pw)}' : '';
  return '''<!doctype html><html lang="ko"><head><meta charset="utf-8"><title>입장 안내 포스터</title><style>$css</style></head><body>
<div class="bar"><button onclick="print()">인쇄하기</button> · 입장 안내 포스터(A4) — 입구·회원가입 카드 옆·교실에 붙여 주세요.</div>
<div class="poster"><div class="ev">${e(pyStr(pyOr(ev['event_name'], '')))}</div>
<h1>🎄 이렇게 시작해요!</h1>
<div class="warn">모바일 데이터(LTE·5G)로는 미션 게임이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해 주세요.</div>
<div class="steps">
 <div class="step s1"><div class="num">1</div>$wifiBlock</div>
 <div class="step s2"><div class="num">2</div>$step2</div>
 <div class="step s3"><div class="num">3</div>
  <div class="phone"><div class="noti"><div class="t">⚠️ 인터넷에 연결되어 있지 않음</div><div>이 Wi-Fi 를 계속 사용할까요?</div>
  <span class="keepbtn">✔ 연결 유지</span></div></div>
  <div class="big">"인터넷 없음" 알림이 나와도 연결 유지</div><div class="sm">학원 Wi-Fi 는 인터넷 없이 게임만 돼요. 정상이에요!</div></div>
</div>
<div class="ssid">📶 Wi-Fi 이름: ${e(ssid)}$pwLine</div>
<div class="tips"><b>📱 연결이 자꾸 끊기거나 게임이 안 열리면</b><br>
· <b>삼성</b>: 설정 → 연결 → Wi-Fi → (⋮) 인텔리전트 Wi-Fi → <b>"모바일 데이터로 전환" 끄기</b> (또는 잠시 모바일 데이터 끄기)<br>
· <b>아이폰</b>: 설정 → 셀룰러 → 맨 아래 <b>"Wi-Fi 지원" 끄기</b> (또는 잠시 셀룰러 데이터 끄기)<br>
· 그래도 안 되면 선생님께 말씀해 주세요!</div>
$promoHtml</div></body></html>''';
}
