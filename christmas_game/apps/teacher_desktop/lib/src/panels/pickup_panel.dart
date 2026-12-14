/// 🎁 선물 수령 처리 (legacy static/admin/pickup.js XPickup.mount) — [선물 수령] 화면과 [교환 승인 > 수령 처리]가 함께 쓴다.
/// - 큰 입력 칸은 항상 포커스. 5자리 수령 번호(또는 `#주문번호`) 입력 후 Enter → 학생 이름·학년·선물·수량 표시(선생님이 얼굴 확인)
/// - [✅ 수령 완료] 한 번으로 처리. 조회된 상태에서 Enter(빈 칸) 또는 같은 번호를 한 번 더 찍어도 완료.
/// - USB 바코드·QR 스캐너: 키보드처럼 글자 + Enter 를 보내므로 그대로 이 입력 칸에서 동작(키보드 웨지).
/// - '빠른 연속 스캔'을 켜면 번호가 들어오는 즉시 수령 완료. 입력은 순서대로 줄을 세워 처리(빠른 연속 입력에도 빠짐 없음).
/// - 웹캠 QR 읽기: 데스크톱 앱에는 넣지 않았다(Windows·macOS 공통으로 오프라인 동작하는 카메라+QR 플러그인이 없음).
///   대신 서버 컴퓨터 브라우저의 http://localhost:포트/admin/pickup 을 열면 legacy 웹캠 읽기(jsQR, 오프라인)를 쓸 수 있다.
/// 수령 처리는 코인·재고를 추가로 차감하지 않는다.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/panel.dart';

/// '빠른 연속 스캔' 기억 (legacy localStorage xmas_pk_fast)
const _fastPrefKey = 'pickup_fast';

class PickupPanel extends ConsumerStatefulWidget {
  /// 수령 완료 뒤 남은 미수령 건수(서버 응답 `unpicked`)를 알려 준다.
  final void Function(int unpicked)? onChange;

  /// 패널 아래 안내(다른 기기용 /admin/pickup)
  final bool showRemoteHint;
  const PickupPanel({super.key, this.onChange, this.showRemoteHint = true});

  @override
  ConsumerState<PickupPanel> createState() => _PickupPanelState();
}

enum _MsgKind { info, ok, err }

class _LogLine {
  final String text;
  final bool ok;
  _LogLine(this.text, this.ok);
}

class _PickupPanelState extends ConsumerState<PickupPanel> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _fast = false;
  String _msg = '번호를 기다리는 중…';
  _MsgKind _kind = _MsgKind.info;
  Map<String, Object?>? _pending; // 조회됨, 아직 수령 완료 전 {code, order_id, student, ...}
  final List<_LogLine> _log = [];
  Future<void> _chain = Future.value();

  @override
  void initState() {
    super.initState();
    _fast = ref.read(prefsProvider)[_fastPrefKey] == true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _show(String text, _MsgKind kind) => setState(() {
    _msg = text;
    _kind = kind;
  });

  void _addLog(String text, bool ok) {
    setState(() {
      _log.insert(0, _LogLine('${hhmmss(DateTime.now().millisecondsSinceEpoch / 1000)}  $text', ok));
      if (_log.length > 15) _log.removeLast();
    });
  }

  void _beep(bool ok) => SystemSound.play(ok ? SystemSoundType.click : SystemSoundType.alert);

  Future<void> _lookup(String code) async {
    final d = await ref.read(apiClientProvider).get('/api/admin/pickup/lookup?code=${Uri.encodeQueryComponent(code)}');
    if (!mounted) return;
    if (d.ok) {
      final info = (d['info'] as Map).cast<String, Object?>();
      setState(() => _pending = info);
      _show('확인 후 [수령 완료]를 누르세요.', _MsgKind.info);
      _beep(true);
    } else {
      final e = d.error ?? '조회 실패';
      setState(() => _pending = null);
      _show(e, _MsgKind.err);
      _addLog('$code — $e', false);
      _beep(false);
    }
  }

  Future<void> _complete(String code, [Object? orderId]) async {
    final d = await ref.read(apiClientProvider).post('/api/admin/pickup/complete', {'code': code, 'order_id': orderId});
    if (!mounted) return;
    setState(() => _pending = null);
    if (d.ok) {
      _show('✅ ${d.message}', _MsgKind.ok);
      _addLog('${d.message}', true);
      _beep(true);
      final left = (d['unpicked'] as num?)?.toInt();
      if (left != null) widget.onChange?.call(left);
    } else {
      final e = d.error ?? '처리 실패';
      _show(e, _MsgKind.err);
      _addLog('$code — $e', false);
      _beep(false);
    }
  }

  Future<void> _handle(String raw) async {
    final v = raw.trim();
    final p = _pending;
    if (v.isEmpty) {
      if (p != null) await _complete('${p['code']}', p['order_id']);
      return;
    }
    if (_fast && !v.startsWith('#')) return _complete(v);
    if (p != null && v.replaceAll(RegExp(r'\D'), '') == '${p['code']}') return _complete('${p['code']}', p['order_id']);
    return _lookup(v);
  }

  /// 입력을 순서대로 처리 (스캐너 연속 입력에도 빠짐 없음)
  void submit(String v) {
    _chain = _chain.then((_) => _handle(v)).catchError((_) {});
  }

  void _onEnter(String v) {
    _input.clear();
    submit(v);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final p = _pending;
    final port = ref.watch(serverControllerProvider.select((s) => s.port));
    final (bg, fg) = switch (_kind) {
      _MsgKind.info => (const Color(0xFFEEF3FB), const Color(0xFF223344)),
      _MsgKind.ok => (const Color(0xFFE3F5E8), const Color(0xFF1B6B33)),
      _MsgKind.err => (const Color(0xFFFDECEC), const Color(0xFFB71C1C)),
    };
    return Panel(
      key: const Key('pickup-panel'),
      title: '🎁 선물 수령 처리',
      children: [
        const Muted('학생의 [내 선물] 화면에 있는 5자리 수령 번호를 입력하고 Enter 를 누르세요. USB 바코드·QR 스캐너도 그대로 쓸 수 있습니다. 수령 처리는 코인·재고를 더 차감하지 않습니다.'),
        const SizedBox(height: 6),
        SizedBox(
          width: 420,
          child: TextField(
            key: const Key('pk-input'),
            controller: _input,
            focusNode: _focus,
            autofocus: true,
            maxLength: 12,
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold, letterSpacing: 4),
            textAlign: TextAlign.center,
            decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '수령 번호 5자리', counterText: '', labelText: '수령 번호'),
            onSubmitted: _onEnter,
          ),
        ),
        RowWrap(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  key: const Key('pk-fast'),
                  value: _fast,
                  onChanged: (v) {
                    setState(() => _fast = v == true);
                    ref.read(prefsProvider).set(_fastPrefKey, _fast);
                    _focus.requestFocus();
                  },
                ),
                const Text('빠른 연속 스캔: 번호가 들어오면 바로 수령 완료'),
              ],
            ),
            OutlinedButton(
              key: const Key('pk-cam-browser'),
              onPressed: () => openInBrowser('http://localhost:$port/admin/pickup'),
              child: const Text('📷 웹캠으로 QR 읽기 (브라우저)'),
            ),
          ],
        ),
        Container(
          key: const Key('pk-msg'),
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
          child: Text(
            _msg,
            style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        if (p != null)
          Container(
            key: const Key('pk-card'),
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF4CAF50), width: 2),
              borderRadius: BorderRadius.circular(10),
              color: const Color(0xFFF3FBF5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p['student']} (${p['grade']})', key: const Key('pk-who'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                Text('${p['product']} × ${p['qty']}  ·  번호 ${p['code'] ?? ''}', key: const Key('pk-what'), style: const TextStyle(fontSize: 18)),
                const SizedBox(height: 8),
                FilledButton(
                  key: const Key('pk-done'),
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16)),
                  onPressed: () {
                    submit('');
                    _focus.requestFocus();
                  },
                  child: const Text('✅ 수령 완료', style: TextStyle(fontSize: 18)),
                ),
                const Muted('Enter 를 한 번 더 누르거나 같은 번호를 다시 찍어도 수령 완료됩니다.'),
              ],
            ),
          ),
        const Text('최근 처리', style: TextStyle(fontWeight: FontWeight.bold)),
        Column(
          key: const Key('pk-log'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final l in _log)
              Text(
                l.text,
                style: TextStyle(color: l.ok ? const Color(0xFF1B6B33) : const Color(0xFFB71C1C)),
              ),
          ],
        ),
        if (widget.showRemoteHint)
          const Muted(
            '선생님 휴대폰·다른 컴퓨터에서는 /admin/pickup 단독 화면을 쓸 수 있습니다. 웹캠 QR 읽기는 서버 컴퓨터의 http://localhost 주소(또는 HTTPS)에서만 동작합니다 '
            '— [📷 웹캠으로 QR 읽기 (브라우저)]가 이 컴퓨터의 브라우저로 그 화면을 엽니다(브라우저에서 관리자 로그인 필요).',
          ),
      ],
    );
  }
}
