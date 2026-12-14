/// 운영 설정 (legacy admin.js settings() 의 운영 모드·보상·혼잡도 기준 + admin_roster.js 🔑 학생 로그인·가입 방식
/// + 📶 Wi-Fi 연결 QR + 행사 종료 후 보상 유예 + v4.0 📱 휴대폰 화면 미리보기).
/// 서버 주소·포트·관리자 비밀번호·백업은 [네트워크 설정], 단계는 [학년·단계], 학년대는 [랭킹 학년대], 도움말 번역은 [도움말 번역].
/// 문구는 legacy 와 같다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/phone_preview_panel.dart';
import '../panels/wifi_qr_panel.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/form_fields.dart';
import '../widgets/image_upload.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class OperationSettingsScreen extends ConsumerStatefulWidget {
  const OperationSettingsScreen({super.key});
  @override
  ConsumerState<OperationSettingsScreen> createState() => _OperationSettingsScreenState();
}

class _OperationSettingsScreenState extends ConsumerState<OperationSettingsScreen> {
  Map<String, Object?>? _s;
  String _mode = 'tour';
  bool _qr = true, _tok = false, _signup = true, _rank = true, _duel = true, _loginQr = true;
  final _bonus = TextEditingController();
  final _maxPause = TextEditingController();
  final _rankSize = TextEditingController();
  final _duelBet = TextEditingController();
  final _duelTap = TextEditingController();
  final _crowdFree = TextEditingController();
  final _crowdBusy = TextEditingController();
  final _grace = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_bonus, _maxPause, _rankSize, _duelBet, _duelTap, _crowdFree, _crowdBusy, _grace]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiClientProvider);
    final r = await api.get('/api/admin/settings');
    final f = await api.get('/api/admin/final');
    if (!mounted || !r.ok) return;
    final s = (r['settings'] as Map).cast<String, Object?>();
    setState(() {
      _s = s;
      _mode = const ['tour', 'free', 'ordered'].contains(s['mode']) ? s['mode'] as String : 'tour';
      _qr = s['qr_enabled'] == true;
      _tok = s['tag_token_in_url'] == true;
      _signup = s['allow_signup'] != false;
      _rank = s['show_ranking_to_students'] == true;
      _duel = s['duel_enabled'] != false;
      _loginQr = s['login_qr_enabled'] != false;
      _bonus.text = '${s['all_complete_bonus'] ?? 0}';
      _maxPause.text = '${s['max_pause_sec'] ?? ''}';
      _rankSize.text = '${s['ranking_size'] ?? ''}';
      _duelBet.text = '${(s['duel_max_bet'] as num?) ?? 50}';
      _duelTap.text = '${(s['duel_tap_seconds'] as num?) ?? 10}';
      _crowdFree.text = '${s['crowd_free_max'] ?? 2}';
      _crowdBusy.text = '${(s['crowd_busy_min'] as num?) ?? 6}';
      if (f.ok) _grace.text = '${((f['event'] as Map?)?['grace_sec']) ?? ''}';
    });
  }

  int _int(TextEditingController c, [int fallback = 0]) => int.tryParse(c.text.trim()) ?? fallback;

  Future<void> _saveMode() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {
      'mode': _mode,
      'qr_enabled': _qr,
      'tag_token_in_url': _tok,
      'all_complete_bonus': _int(_bonus),
      'max_pause_sec': _int(_maxPause),
      'allow_signup': _signup,
      'show_ranking_to_students': _rank,
      'ranking_size': _int(_rankSize),
      'duel_enabled': _duel,
      'duel_max_bet': _int(_duelBet, 50) < 1 ? 50 : _int(_duelBet, 50),
      'duel_tap_seconds': _int(_duelTap, 10) == 0 ? 10 : _int(_duelTap, 10).clamp(3, 60),
    });
    if (mounted) await showResult(context, r);
  }

  /// 🔑 스위치는 legacy 처럼 바꾸자마자 저장 (실패하면 되돌림)
  Future<void> _switch(String key, String label, bool v, void Function(bool) set) async {
    setState(() => set(v));
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {key: v});
    if (!mounted) return;
    if (r.ok) {
      showToast('$label ${v ? '켬' : '끔'}');
    } else {
      setState(() => set(!v));
      await showErrorDialog(context, r.errorText);
    }
  }

  Future<void> _saveCrowd() async {
    final a = _int(_crowdFree) < 0 ? 0 : _int(_crowdFree);
    final b = _int(_crowdBusy) < 1 ? 1 : _int(_crowdBusy);
    if (b <= a) {
      showToast('붐빔 기준은 여유 기준보다 커야 합니다.');
      return;
    }
    final r = await ref.read(apiClientProvider).post('/api/admin/settings', {'crowd_free_max': a, 'crowd_busy_min': b});
    if (mounted) await showResult(context, r);
  }

  Future<void> _saveGrace() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/event', {'action': 'grace', 'grace_sec': int.tryParse(_grace.text.trim()) ?? _grace.text});
    if (mounted) await showResult(context, r, '보상 유예 시간을 저장했습니다.');
  }

  Widget _check(Key key, bool value, ValueChanged<bool> onChanged, Widget label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Checkbox(key: key, value: value, onChanged: (v) => onChanged(v ?? false)),
      Flexible(child: label),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (_s == null) return const Center(child: CircularProgressIndicator());
    final api = ref.read(apiClientProvider);
    final dataDir = ref.read(engineInfoProvider).dataDir;
    return ListView(
      key: const Key('operation-settings'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('운영 설정'),
        Panel(
          key: const Key('op-mode-panel'),
          title: '운영 모드·보상',
          children: [
            RowWrap(
              children: [
                const Text('운영 모드'),
                DropdownButton<String>(
                  key: const Key('op-mode'),
                  value: _mode,
                  items: const [
                    DropdownMenuItem(value: 'tour', child: Text('NFC 미션 투어 모드 (기본: 태그를 찾은 미션만 시작 가능)')),
                    DropdownMenuItem(value: 'free', child: Text('자유 게임 모드 (지도에서 바로 시작)')),
                    DropdownMenuItem(value: 'ordered', child: Text('지정 순서 미션 모드 (게임 관리의 순서대로)')),
                  ],
                  onChanged: (v) => setState(() => _mode = v ?? 'tour'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            RowWrap(
              children: [
                NumberField(controller: _bonus, label: '전체 미션 완료 보너스 코인 (0 = 지급 안 함)', width: 300, fieldKey: const Key('op-bonus')),
                NumberField(controller: _maxPause, label: '한 판 최대 일시정지 허용(초)', width: 220, fieldKey: const Key('op-max-pause')),
                NumberField(controller: _rankSize, label: '랭킹 표시 인원', width: 150, fieldKey: const Key('op-ranking-size')),
              ],
            ),
            const SizedBox(height: 4),
            _check(const Key('op-qr'), _qr, (v) => setState(() => _qr = v), const Text('QR코드 대체 접속 제공 (NFC 미지원 폰용, 같은 URL·같은 보상 정책)')),
            _check(const Key('op-token'), _tok, (v) => setState(() => _tok = v), const Text('태그 URL 에 관리용 토큰 포함 (추측 방지용, 물리적 NFC 인증 아님 · 켜고 끄면 태그 재기록 필요)')),
            _check(const Key('op-signup'), _signup, (v) => setState(() => _signup = v), const Text('현장 회원가입 허용 (끄면 회원가입 카드에 "선생님께 로그인 카드를 받으세요")')),
            _check(const Key('op-ranking'), _rank, (v) => setState(() => _rank = v), const Text('학생 화면에 랭킹 공개')),
            RowWrap(
              children: [
                _check(const Key('op-duel'), _duel, (v) => setState(() => _duel = v), const Text('두 학생 코인 대결 사용')),
                const Text('· 1회 최대 베팅'),
                NumberField(controller: _duelBet, width: 80, fieldKey: const Key('op-duel-bet')),
                const Text('코인 · 폰 연타 대결 시간'),
                NumberField(controller: _duelTap, width: 70, fieldKey: const Key('op-duel-tap')),
                const Text('초'),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(key: const Key('op-mode-save'), onPressed: _saveMode, child: const Text('저장')),
          ],
        ),
        Panel(
          key: const Key('op-login-panel'),
          title: '🔑 학생 로그인 · 가입 방식',
          children: [
            _check(
              const Key('roster-sw-login_qr_enabled'),
              _loginQr,
              (v) => _switch('login_qr_enabled', '로그인 QR 사용', v, (x) => _loginQr = x),
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '로그인 QR 사용', style: TextStyle(fontWeight: FontWeight.bold)),
                    TextSpan(text: ' — 끄면 로그인 카드의 QR 을 찍어도 로그인되지 않고 이름·비밀번호로 로그인하라고 안내합니다.'),
                  ],
                ),
              ),
            ),
            _check(
              const Key('roster-sw-allow_signup'),
              _signup,
              (v) => _switch('allow_signup', '현장 회원가입 허용', v, (x) => _signup = x),
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '현장 회원가입 허용', style: TextStyle(fontWeight: FontWeight.bold)),
                    TextSpan(text: ' — 끄면 회원가입 카드(JOIN)·회원가입 화면에 "선생님께 로그인 카드를 받으세요"가 나옵니다.'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            RowWrap(
              children: [
                AdminImage(key: const Key('join-qr'), api: api, path: '/api/admin/join_qr.png', width: 110, height: 110),
                const Muted('현장 가입 QR (회원가입 카드 JOIN 과 같은 주소)'),
                OutlinedButton(
                  onPressed: () => openPrintPage(api, '/admin/print/wifi', dataDir: dataDir, name: 'entrance'),
                  child: const Text('입장 안내 포스터(A4) 인쇄'),
                ),
                const Muted(' ① Wi-Fi QR ② 게임 시작 QR(현장 가입 끄면 로그인 카드 안내) ③ "인터넷 없음" 알림이 나와도 연결 유지'),
              ],
            ),
          ],
        ),
        const WifiQrPanel(),
        Panel(
          key: const Key('op-crowd-panel'),
          title: '👥 미션 혼잡도 기준 (붐비지 않는 미션 안내)',
          children: [
            const Muted(
              '미션별 인원 = 지금 플레이 중인 학생 + 최근 3분 안에 그 미션 NFC 태그를 찍은 학생(한 학생은 한 미션에만 셈). '
              '동시 접속 제한이 있는 미션은 "인원 ÷ 제한 × 붐빔 기준"으로 바꿔 같은 기준을 씁니다(제한에 꽉 차면 붐빔). '
              '학생 화면에는 색과 글자만 보이고 인원 수·이름은 보이지 않습니다.',
            ),
            RowWrap(
              children: [
                const Text('🟢 여유:'),
                NumberField(controller: _crowdFree, width: 70, fieldKey: const Key('op-crowd-free')),
                const Text('명 이하 · 🔴 붐빔:'),
                NumberField(controller: _crowdBusy, width: 70, fieldKey: const Key('op-crowd-busy')),
                const Text('명 이상 · 🟡 보통: 그 사이'),
                FilledButton(key: const Key('op-crowd-save'), onPressed: _saveCrowd, child: const Text('저장')),
              ],
            ),
          ],
        ),
        Panel(
          key: const Key('op-grace-panel'),
          title: '⏱ 행사 종료 후 보상 유예',
          children: [
            RowWrap(
              children: [
                const Text('종료 후 보상 유예: [행사 종료] 전에 시작한 게임은 종료 후'),
                NumberField(controller: _grace, width: 90, fieldKey: const Key('op-grace')),
                const Text('초 안에 제출하면 보상을 인정합니다.'),
                OutlinedButton(onPressed: _saveGrace, child: const Text('저장')),
              ],
            ),
            const Muted('행사 종료·시상·인증서는 [행사 종료·시상·결과] 메뉴에 있습니다.'),
          ],
        ),
        PhonePreviewPanel(
          extra: [
            OutlinedButton(onPressed: () => openPhonePreview(ref, context, path: '/map'), child: const Text('미션 지도 화면')),
            OutlinedButton(onPressed: () => openPhonePreview(ref, context, path: '/join'), child: const Text('회원가입 화면')),
          ],
        ),
        Panel(
          key: const Key('op-remote-panel'),
          title: '📱 원격 관리 (선생님 휴대폰·다른 컴퓨터)',
          children: [
            const Text('다른 기기는 관리자 비밀번호로 로그인해 선생님 휴대폰 화면(/teacher)·선물 수령 화면(/admin/pickup)·브라우저 관리자 화면(/admin)을 쓸 수 있습니다.'),
            const Muted('학생 비밀번호 확인·로그인 카드 인쇄·최초 관리자 비밀번호 설정은 서버 컴퓨터(이 프로그램)에서만 됩니다. 주소·QR·비밀번호 변경은 [네트워크 설정] 메뉴에 있습니다.'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => ref.read(adminNavProvider.notifier).go('network'), child: const Text('네트워크 설정으로 가기')),
            ),
          ],
        ),
      ],
    );
  }
}
