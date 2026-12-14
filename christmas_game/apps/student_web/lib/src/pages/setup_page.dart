// v3.8 NFC 태그 등록 도우미 (/setup, legacy setup.html / setup.js).
// - 관리자 컴퓨터의 등록 도우미 QR(/setup/<토큰>, 서버가 도우미 쿠키를 심음)로 연 휴대폰 1대만 쓴다.
// - '확인됨'은 이 휴대폰으로 태그를 찍어 /t/<코드> 접속이 들어왔을 때만 서버가 기록한다. 이 화면은 결과만 보여 준다.
// - Web NFC 를 쓰지 않는다. 글은 모두 일반 텍스트.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import '../api.dart';
import '../env.dart';
import '../text/cg_text.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _hdr = {'X-CG': '1'};

Future<Json> _api(String method, String url, [Object? body]) async {
  try {
    final r = await Api.call(method, url, body: body, headers: _hdr);
    if (r.status >= 400 && !r.containsKey('error')) r['error'] = '응답 오류 (${r.status})';
    return r;
  } catch (_) {
    return {'ok': false, 'error': '서버에 연결할 수 없어요. 학원 Wi-Fi 에 연결되어 있는지 확인하세요.', 'net': true};
  }
}

class SetupPage extends StatefulWidget {
  const SetupPage({super.key, this.scan});
  final String? scan;
  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  Json? data;
  String view = 'loading';
  String? open;
  bool filter = Env.ls('xmas_setup_filter') == '1';
  bool cont = Env.ls('xmas_setup_cont') == '1';
  bool first = true, ended = false;
  String sig = '', noneMsg = '';
  Timer? timer;
  final locCtl = TextEditingController();
  bool saving = false;
  final copied = <String>{};
  final copyFailed = <String>{};
  bool pulse = false;

  @override
  void initState() {
    super.initState();
    _refresh(true);
    Env.onVisible((v) {
      if (v && view != 'scan' && data != null && mounted) _refresh(false);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    locCtl.dispose();
    super.dispose();
  }

  void _poll(int ms) {
    timer?.cancel();
    timer = Timer.periodic(Duration(milliseconds: ms), (_) {
      if (!Env.hidden && mounted) _refresh(false);
    });
  }

  void _stopPoll() {
    timer?.cancel();
    timer = null;
  }

  Future<Json?> _load() async {
    final d = await _api('GET', '/api/setup/state');
    if (!d.ok) {
      if (d.b('helper_expired') || d['net'] == null) {
        data = null;
        _none(d.s('error'));
      } else {
        Toast.show(d.s('error'));
      }
      return null;
    }
    data = d;
    return d;
  }

  String _sigOf(Json d) {
    final sc = d.mo('scan');
    return jsonEncode([d['progress'], sc == null ? null : [sc['code'], sc['verified'], sc['at']], d['expected'],
      for (final t in d.l('tags')) '${t['code']}${t['status']}${t['location']}']);
  }

  Future<void> _refresh(bool force) async {
    final d = await _load();
    if (d == null || !mounted) return;
    final s = _sigOf(d);
    if (!force && s == sig) return;
    sig = s;
    _route();
  }

  void _route() {
    final d = data!;
    if (d['scan'] != null) {
      final sc = d.m('scan');
      locCtl.text = sc.s('location');
      setState(() => view = 'scan');
      if (sc.b('verified')) {
        _stopPoll(); // 입력 중에는 다시 그리지 않는다
      } else {
        _poll(5000);
      }
      return;
    }
    if (d['expected'] != null && d.s('expected').isNotEmpty) {
      setState(() => view = 'wait');
      _poll(2500);
      return;
    }
    _list();
  }

  void _list({bool autoCopy = false}) {
    if (first) {
      open = _pickFirst();
      first = false;
    }
    setState(() => view = 'list');
    _poll(6000);
    if (autoCopy && open != null) {
      final t = _tag(open!);
      if (t != null) _copy(t, silent: true);
    }
  }

  void _none(String msg) {
    _stopPoll();
    setState(() {
      view = 'none';
      noneMsg = msg;
    });
  }

  Json? _tag(String code) {
    for (final t in data?.l('tags') ?? const <Json>[]) {
      if (t['code'] == code) return t;
    }
    return null;
  }

  String? _pickFirst() {
    final tags = data!.l('tags');
    for (final t in tags) {
      if (t['status'] == 'unverified') return t.s('code');
    }
    for (final t in tags) {
      if (t['status'] == 'rewrite') return t.s('code');
    }
    return null;
  }

  String? _nextAfter(String code) {
    final tags = data!.l('tags');
    var idx = -1;
    for (var i = 0; i < tags.length; i++) {
      if (tags[i]['code'] == code) idx = i;
    }
    for (var i = 1; i <= tags.length; i++) {
      final t = tags[(idx + i + tags.length) % tags.length];
      if (t['code'] != code && t['status'] != 'verified') return t.s('code');
    }
    return null;
  }

  Future<void> _copy(Json t, {bool silent = false}) async {
    final ok = await copyText(t.s('url'));
    if (!mounted) return;
    setState(() {
      if (ok) {
        copied.add(t.s('code'));
        copyFailed.remove(t.s('code'));
        pulse = false;
      } else {
        pulse = true;
        if (!silent) copyFailed.add(t.s('code'));
      }
    });
    if (ok) Toast.show('주소를 복사했어요');
  }

  void _clearScanParam() {
    try {
      if (Env.hash.contains('scan=')) Env.replaceUrl('/#/setup');
    } catch (_) {}
  }

  String _progress() {
    final p = data?.mo('progress');
    if (p == null) return '';
    final total = p.i('total'), ver = p.i('verified');
    final pct = total > 0 ? (100 * ver / total).round() : 0;
    return total > 0 && ver == total ? '🎉 $total개 모두 확인됨 (100%)' : '$total개 중 $ver개 확인됨 ($pct%)';
  }

  @override
  Widget build(BuildContext context) {
    final body = switch (view) {
      'none' => _noneView(),
      'list' => _listView(),
      'wait' => _waitView(),
      'scan' => _scanView(),
      _ => [const Padding(padding: EdgeInsets.all(24), child: Center(child: CGText('불러오는 중…', style: TextStyle(color: Colors.white))))],
    };
    return Container(
      color: const Color(0xFFF2F5F9),
      child: SafeArea(
        child: Column(children: [
          Container(
            color: C.bg,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              const Expanded(child: CGText('📱 NFC 태그 등록 도우미', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16))),
              if (view != 'none') Semantics(label: 'su-prog', child: CGText(_progress(), style: const TextStyle(color: C.gold, fontWeight: FontWeight.w700, fontSize: 13))),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _card(List<Widget> c, {Color color = Colors.white, Border? border}) => CardBox(
      color: color, border: border, margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c));

  List<Widget> _bullets(List<String> l, {bool numbered = false}) => [
        for (final (i, t) in l.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 22, child: CGText(numbered ? '${i + 1}.' : '•')),
              Expanded(child: CGText(t, style: const TextStyle(fontSize: 14.5))),
            ]),
          ),
      ];

  List<Widget> _noneView() => [
        _card([
          Semantics(label: 'su-none', child: H1(ended ? '등록 도우미를 끝냈어요' : '등록 도우미 연결이 없어요', size: 20)),
          NoticeBox(ended
              ? '이 휴대폰은 이제 학생 휴대폰과 똑같이 동작해요.'
              : '도우미 연결이 만료되었거나(30분 동안 사용 없음) 관리자 컴퓨터에서 QR 을 새로 만들었어요. 이 휴대폰은 지금 학생 휴대폰과 똑같이 동작해요.'),
          ..._bullets(['관리자 컴퓨터 > NFC 태그 관리 > [📱 휴대폰으로 태그 등록하기]를 누르세요.', '화면의 큰 QR 을 이 휴대폰 카메라로 찍으세요.'], numbered: true),
          if (noneMsg.isNotEmpty && !ended) Muted(noneMsg, size: 13.5, domFallback: true),
        ]),
      ];

  Widget _toggle(String label, bool on, VoidCallback f) => Expanded(
        child: Semantics(
          container: true,
          button: true,
          toggled: on,
          label: label,
          excludeSemantics: true,
          onTap: f,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: f,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: on ? C.green : Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: on ? C.green : C.line, width: 2)),
              child: CGText(label, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: on ? Colors.white : C.ink)),
            ),
          ),
        ),
      );

  List<Widget> _listView() {
    final tags = data!.l('tags');
    final shown = tags.where((t) => !filter || t['status'] == 'rewrite').toList();
    return [
      _card([
        const H2('🧰 준비 (처음 한 번)'),
        ..._bullets([
          '휴대폰에 "NFC Tools" 앱 설치 — Android: Play 스토어 · iPhone: App Store 에서 검색',
          'Android: 설정 → 연결 → NFC 켜기 (iPhone 은 설정 필요 없음)',
          '이 휴대폰은 학원 Wi-Fi 에 연결해 두세요 (모바일 데이터 X)',
        ]),
      ]),
      Row(children: [
        for (final (i, p) in const [('①', '📋', '[복사] 누르기'), ('②', '📲', '앱에서 쓰기 → URL → 붙여넣기 → 쓰기'), ('③', '🏷️📱', '태그를 다시 찍어 확인')].indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                CGText(p.$1, style: const TextStyle(fontWeight: FontWeight.w900, color: C.green)),
                CGText(p.$2, style: const TextStyle(fontSize: 22)),
                CGText(p.$3, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
              ]),
            ),
          ),
        ],
      ]),
      const SizedBox(height: 12),
      Row(children: [
        _toggle(cont ? '🔁 연속 모드 켜짐' : '🔁 연속 모드', cont, () {
          setState(() => cont = !cont);
          Env.lsSet('xmas_setup_cont', cont ? '1' : '0');
        }),
        const SizedBox(width: 8),
        _toggle(filter ? '⚠️ 재기록 필요만 보는 중' : '⚠️ 재기록 필요만 보기', filter, () {
          setState(() => filter = !filter);
          Env.lsSet('xmas_setup_filter', filter ? '1' : '0');
        }),
      ]),
      if (cont) const Padding(padding: EdgeInsets.only(top: 6), child: Muted('연속 모드: 장소를 저장하면 다음 미확인 태그가 열리고 주소가 미리 복사돼요(브라우저가 막으면 [URL 복사]가 깜빡여요).', size: 13)),
      const SizedBox(height: 12),
      if (shown.isEmpty) _card([Muted(filter ? '재기록이 필요한 태그가 없어요.' : '등록할 활성 태그가 없어요. 관리자 컴퓨터에서 태그를 먼저 추가하세요.')]),
      for (final t in shown) _tagCard(t),
      _card([
        const Muted('이 휴대폰은 등록 도우미로 연결되어 있어서 태그를 찍으면 학생 게임 대신 "기록 확인" 화면이 나와요. 다 끝나면 아래 버튼을 누르세요. (30분 동안 쓰지 않으면 자동으로 끝나요)', size: 13.5),
        const SizedBox(height: 8),
        Btn('등록 끝내기', kind: BtnKind.ghost, block: true, onTap: () async {
          if (!await confirmBox(context, '등록 도우미를 끝낼까요? 이 휴대폰은 다시 학생 휴대폰처럼 동작해요.')) return;
          await _api('POST', '/api/setup/end', const {});
          ended = true;
          _none('');
        }),
      ]),
    ];
  }

  Widget _chip(Json t) {
    final st = t.s('status');
    final (txt, bg, fg) = switch (st) {
      'verified' => ('✅ 확인됨', const Color(0xFFE9F8EF), C.green),
      'rewrite' => ('⚠️ 주소 변경으로 재기록 필요', const Color(0xFFFFF3C4), const Color(0xFF6B4300)),
      _ => ('미확인', C.ghost, C.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: CGText(txt, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12.5)),
    );
  }

  Widget _tagCard(Json t) {
    final code = t.s('code');
    final isOpen = open == code;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: isOpen ? C.green : C.line, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          container: true,
          button: true,
          expanded: isOpen,
          label: 'su-tag $code',
          excludeSemantics: true,
          onTap: () => setState(() => open = isOpen ? null : code),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => open = isOpen ? null : code),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  CGText(code, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                  _chip(t),
                ]),
                CGText('${t.s('name')} · ${t.s('kind_label')}', domFallback: true, style: const TextStyle(fontSize: 14)),
                CGText('연결: ${t.s('linked').isEmpty ? '-' : t.s('linked')}${t.s('location').isNotEmpty ? ' · 📍 ${t.s('location')}' : ''}',
                    domFallback: true, style: const TextStyle(fontSize: 13, color: C.muted)),
              ]),
            ),
          ),
        ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (t['status'] == 'rewrite')
                NoticeBox('이 태그에는 예전 주소(${t.s('verified_host')})가 써 있어요. 아래 새 주소로 다시 기록하세요.', kind: NoticeKind.warn),
              const Muted('태그에 쓸 주소 (길게 누르면 선택돼요)', size: 13),
              const SizedBox(height: 4),
              _UrlBox(url: t.s('url'), code: code),
              const SizedBox(height: 8),
              _PulseBtn(
                pulse: pulse && !copied.contains(code),
                child: Btn(copied.contains(code) ? '✅ 복사됨 — 다시 복사' : '📋 URL 복사', kind: BtnKind.green, block: true, onTap: () => _copy(t)),
              ),
              if (copyFailed.contains(code)) const Padding(padding: EdgeInsets.only(top: 6), child: NoticeBox('주소를 길게 눌러 복사하세요')),
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Muted('복사 → NFC Tools 에서 쓰기 → 레코드 추가 → URL → 붙여넣기 → 쓰기 → 태그에 대기', size: 13)),
              Btn('✍️ 기록했어요, 확인하기', block: true, onTap: () async {
                final r = await _api('POST', '/api/setup/expect', {'code': code});
                if (!r.ok) {
                  Toast.show(r.s('error'));
                  return;
                }
                _refresh(true);
              }),
            ]),
          ),
      ]),
    );
  }

  List<Widget> _waitView() {
    final code = data!.s('expected');
    final t = _tag(code);
    return [
      _card([
        const Center(child: CGText('📱🏷️', style: TextStyle(fontSize: 48))),
        Semantics(label: 'su-wait', child: const H1('이제 방금 기록한 태그에 휴대폰을 대 주세요', center: true, size: 20)),
        CGText(code, textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: C.green)),
        if (t != null) Muted('${t.s('name')} · ${t.s('linked')}', center: true, domFallback: true),
        const SizedBox(height: 8),
        ..._bullets(['Android: 휴대폰 뒷면 가운데를 태그에 대요.', 'iPhone: 윗부분을 대고, 위에 뜨는 알림 배너를 눌러요.', '새 창이 열리면서 "기록 확인" 화면이 나오면 성공이에요.']),
        const SizedBox(height: 8),
        Btn('← 목록으로 (취소)', kind: BtnKind.ghost, block: true, onTap: () async {
          await _api('POST', '/api/setup/expect', {'code': ''});
          open = code;
          _refresh(true);
        }),
      ]),
    ];
  }

  List<Widget> _scanView() {
    final sc = data!.m('scan');
    final code = sc.s('code');
    if (!sc.b('verified')) {
      return [
        _card([
          Semantics(label: 'su-scan mismatch', child: H1('지금 찍은 태그는 $code 입니다. 이 태그로 확인할까요?', size: 20)),
          Muted(sc.s('desc') + (sc.s('expected').isNotEmpty ? ' — 기다리던 태그: ${sc.s('expected')}' : ''), domFallback: true),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Btn('$code 확인', kind: BtnKind.green, onTap: () async {
                final r = await _api('POST', '/api/setup/confirm_scan', {'code': code});
                if (!r.ok) {
                  Toast.show(r.s('error'));
                  return;
                }
                _refresh(true);
              }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Btn('취소', kind: BtnKind.ghost, onTap: () async {
                await _api('POST', '/api/setup/cancel_scan', const {});
                _clearScanParam();
                _refresh(true);
              }),
            ),
          ]),
        ], border: Border.all(color: C.gold, width: 3)),
      ];
    }
    final locs = (data!['locations'] as List? ?? const []).map((e) => '$e').toList();
    return [
      _card([
        Semantics(label: 'su-scan ok', child: H1('✅ $code 태그 기록 확인! (${sc.s('desc')})', size: 20, color: C.green)),
        if (sc.b('address_changed'))
          NoticeBox('⚠️ 이 태그에는 예전 주소(${sc.s('host')})가 써 있어요 — 주소 변경으로 재기록 필요. 목록에서 새 주소를 복사해 다시 기록하세요.'),
        const SizedBox(height: 6),
        const H2('📍 설치 장소'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final l in locs)
            Semantics(
              container: true,
              button: true,
              label: l,
              excludeSemantics: true,
              onTap: () => setState(() => locCtl.text = l),
              child: GestureDetector(
                onTap: () => setState(() => locCtl.text = l),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: locCtl.text == l ? C.green : C.ghost, borderRadius: BorderRadius.circular(999)),
                  child: CGText(l, domFallback: true, style: TextStyle(color: locCtl.text == l ? Colors.white : C.ink, fontWeight: FontWeight.w700, fontSize: 14)),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 8),
        Semantics(
          label: '설치 장소',
          child: TextField(controller: locCtl, maxLength: 60, decoration: const InputDecoration(hintText: '예: 2층 라운지 창문 옆', counterText: ''), onChanged: (_) => setState(() {})),
        ),
        const SizedBox(height: 10),
        Btn('💾 저장하고 다음 태그', kind: BtnKind.green, block: true, onTap: saving
            ? null
            : () async {
                setState(() => saving = true);
                final r = await _api('POST', '/api/setup/save', {'code': code, 'location': locCtl.text});
                setState(() => saving = false);
                if (!r.ok) {
                  Toast.show(r.s('error'));
                  return;
                }
                Toast.show('$code 저장했어요');
                _clearScanParam();
                final d = await _load();
                if (d == null || !mounted) return;
                sig = _sigOf(d);
                first = false;
                open = _nextAfter(code);
                _list(autoCopy: cont); // 연속 모드: 다음 미확인 카드 열고 주소 미리 복사
              }),
        const SizedBox(height: 8),
        Btn('장소 입력 없이 목록으로', kind: BtnKind.ghost, block: true, minHeight: 48, fontSize: 15, onTap: () async {
          await _api('POST', '/api/setup/cancel_scan', const {});
          _clearScanParam();
          open = _nextAfter(code);
          first = false;
          _refresh(true);
        }),
      ]),
    ];
  }
}

/// 진짜 DOM <input readonly> — 복사가 막힌 브라우저에서 길게 눌러 선택·복사할 수 있게.
class _UrlBox extends StatelessWidget {
  const _UrlBox({required this.url, required this.code});
  final String url, code;
  @override
  Widget build(BuildContext context) => Semantics(
        label: '$code 태그 주소 $url',
        child: SizedBox(
          height: 48,
          child: HtmlElementView.fromTagName(
            key: ValueKey(url),
            tagName: 'input',
            onElementCreated: (Object el) {
              final e = el as web.HTMLInputElement;
              e.type = 'text';
              e.readOnly = true;
              e.value = url;
              e.id = 'su-url-$code';
              e.setAttribute('aria-label', '$code 태그 주소');
              e.setAttribute('style',
                  'width:100%;height:48px;box-sizing:border-box;border:2px solid #e3e7ee;border-radius:10px;padding:0 10px;font:15px ui-monospace,Menlo,Consolas,monospace;color:#1d2433;background:#f7f9fc');
            },
          ),
        ),
      );
}

class _PulseBtn extends StatelessWidget {
  const _PulseBtn({required this.pulse, required this.child});
  final bool pulse;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!pulse) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      builder: (c, t, ch) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: C.gold.withValues(alpha: 1 - t), spreadRadius: 6 * t)]),
        child: ch,
      ),
      child: child,
    );
  }
}
