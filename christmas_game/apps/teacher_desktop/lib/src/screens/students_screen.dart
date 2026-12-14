/// 학생 관리 (legacy admin.js students() · showLedger() + admin_roster.js + admin_rank.js bandFilter()).
/// - 이름 검색 + 학년대 필터 + 학생 표(이름·학년·단계·누적·보유·예약·별·미션 완료·최근 접속·비밀번호·상태)
/// - 도움 요청에서 넘어오면 `adminNavProvider.arg['search']` 를 검색칸에 넣는다.
/// - 학년 바꾸기(확인 창) · 비밀번호 확인(이 컴퓨터 = localhost 에서만)·재설정 · 잠금 해제 · 로그인 카드 다시 발급 · 사용 중지/재개
/// - 삭제: 학생 이름을 그대로 입력해야 버튼이 켜짐 → 서버가 삭제 직전 자동 백업 (CLAUDE.md 7)
/// - 내역·지급 창(코인·별 내역) → [이 학생에게 코인·별 지급] = [코인·별 지급] 화면으로 그 학생을 골라 둔 채 이동
/// - 위쪽: 명단 등록 · 로그인 카드 (RosterPanel)
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/roster_panel.dart';
import '../print/print_service.dart';
import '../state/providers.dart';
import '../util/ko_format.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

List<Map<String, Object?>> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

class StudentsScreen extends ConsumerStatefulWidget {
  /// 테스트용: 명단 파일 고르기
  final RosterFilePicker rosterPicker;
  const StudentsScreen({super.key, this.rosterPicker = pickRosterFile});
  @override
  ConsumerState<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends ConsumerState<StudentsScreen> {
  final _q = TextEditingController();
  Map<String, Object?>? _data;
  List<Map<String, Object?>> _groups = [];
  String _band = '';
  final Map<int, String> _pins = {}; // 확인한 비밀번호 (화면을 떠나면 잊음)

  @override
  void initState() {
    super.initState();
    final s = ref.read(adminNavProvider).arg['search'];
    if (s != null) _q.text = '$s';
    _load();
    _loadGroups();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/students');
    if (mounted && d.ok) setState(() => _data = d.data);
  }

  Future<void> _loadGroups() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/rank_groups');
    if (mounted && d.ok) setState(() => _groups = _maps(d['groups']));
  }

  bool _bandMatch(Map<String, Object?> s) {
    if (_band.isEmpty) return true;
    final grade = s['grade'];
    if (_band == '_none') return !_groups.any((g) => (g['grades'] as List? ?? const []).contains(grade));
    final g = _groups.where((x) => x['key'] == _band).firstOrNull;
    return g != null && (g['grades'] as List? ?? const []).contains(grade);
  }

  Future<void> _post(int sid, Map<String, Object?> body, [String? okMsg]) async {
    final r = await ref.read(apiClientProvider).post('/api/admin/students/$sid', body);
    if (!mounted) return;
    await showResult(context, r, okMsg);
    await _load();
  }

  Future<void> _changeGrade(Map<String, Object?> s, String grade) async {
    if (grade == s['grade']) return;
    final ok = await confirmDialog(context, message: '${s['name']} 학생의 학년을 $grade(으)로 바꿀까요? 다음 게임부터 그 학년 단계가 적용되고, 이미 받은 별·코인은 그대로입니다.');
    if (!ok || !mounted) return;
    await _post((s['id'] as num).toInt(), {'grade': grade}, '학년을 바꿨습니다.');
  }

  Future<void> _viewPin(int sid) async {
    final r = await ref.read(apiClientProvider).get('/api/admin/students/$sid/pin');
    if (!mounted) return;
    if (r.ok) {
      setState(() => _pins[sid] = '${r['pin']}');
    } else {
      await showErrorDialog(context, r.errorText);
    }
  }

  Future<void> _resetPin(Map<String, Object?> s) async {
    final p = await _prompt(context, '${s['name']} 학생의 새 비밀번호 (숫자 4~8자리)', digits: true);
    if (p == null || p.isEmpty || !mounted) return;
    final sid = (s['id'] as num).toInt();
    _pins.remove(sid);
    await _post(sid, {'pin': p}, '재설정했습니다. 학생에게 새 비밀번호를 알려 주세요.');
  }

  Future<void> _reissue(Map<String, Object?> s) async {
    final sid = (s['id'] as num).toInt();
    if (!await confirmDialog(context, message: '[${s['name']}] 학생의 로그인 카드를 다시 발급할까요?\n예전 카드의 로그인 QR 은 더 이상 쓸 수 없고, 이 학생은 모든 기기에서 로그아웃됩니다.')) {
      return;
    }
    final d = await ref.read(apiClientProvider).post('/api/admin/students/$sid/login_card/reissue');
    if (!mounted) return;
    if (!d.ok) {
      await showErrorDialog(context, d.errorText);
      return;
    }
    showToast(d.message ?? '');
    if (await confirmDialog(context, message: '새 로그인 카드를 지금 인쇄할까요?') && mounted) {
      await printPdf(context, ref, (ps) => ps.loginCards(ids: [sid]));
    }
  }

  Future<void> _delete(Map<String, Object?> s) async {
    final name = '${s['name']}';
    final ok = await confirmDialog(
      context,
      title: '학생 계정 삭제',
      message: '⚠️ [$name] 학생 계정을 삭제합니다.\n이 학생의 게임 기록·별·코인·교환 신청이 모두 삭제되고 랭킹에서도 빠집니다.\n(삭제 직전 자동 백업됩니다)',
      confirmLabel: '삭제',
      danger: true,
      typeToConfirm: name,
    );
    if (!ok || !mounted) return;
    final r = await ref.read(apiClientProvider).post('/api/admin/students/${s['id']}/delete', {'confirm_name': name});
    if (!mounted) return;
    await showResult(context, r);
    await _load();
  }

  Future<void> _ledger(Map<String, Object?> s) async {
    final d = await ref.read(apiClientProvider).get('/api/admin/students/${s['id']}/ledger');
    if (!mounted) return;
    if (!d.ok) {
      await showErrorDialog(context, d.errorText);
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('ledger-dialog'),
        title: Text('${s['name']} 학생의 코인·별 내역'),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Muted('게임 별은 게임별 최고 기록으로 계산되어 여기에는 선생님 지급 별만 표시됩니다.'),
                CgTable(
                  columns: const ['시각', '내용', '코인', '별'],
                  numeric: const {2, 3},
                  emptyText: '기록이 없습니다.',
                  rows: [
                    for (final x in _maps(d['ledger']))
                      [
                        fmtT(x['at'] as num?),
                        '${x['what']}${x['cancelled'] == true ? ' (취소됨)' : ''}',
                        _signed(x['coins']),
                        ((x['stars'] as num?) ?? 0) != 0 ? _signed(x['stars']) : '',
                      ],
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(key: const Key('ledger-give'), onPressed: () => Navigator.pop(c, true), child: const Text('이 학생에게 코인·별 지급')),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('닫기')),
        ],
      ),
    );
    if (go == true && mounted) {
      ref.read(adminNavProvider.notifier).go('awards', {
        'preselect': [(s['id'] as num).toInt()],
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final all = d == null ? const <Map<String, Object?>>[] : _maps(d['students']);
    final q = _q.text;
    final visible = [for (final s in all) if ((q.isEmpty || '${s['name']}'.contains(q)) && _bandMatch(s)) s];
    final canPin = d?['can_view_pin'] == true;
    final grades = [for (final g in (d?['grades'] as List? ?? const [])) '$g'];
    final bandItems = [
      ('', '모든 학년대'),
      for (final g in _groups) ('${g['key']}', '${g['name']} (${(g['grades'] as List? ?? const []).join('·')})'),
      if (_groups.isNotEmpty) ('_none', '학년대 없음(전체에만)'),
    ];
    return ListView(
      key: const Key('students-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('학생 관리'),
        Panel(
          children: [
            RowWrap(
              children: [
                SizedBox(
                  width: 200,
                  child: TextField(
                    key: const Key('st-search'),
                    controller: _q,
                    decoration: const InputDecoration(hintText: '이름 검색', prefixIcon: Icon(Icons.search), isDense: true, border: OutlineInputBorder()),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                DropdownButton<String>(
                  key: const Key('band-filter'),
                  value: bandItems.any((x) => x.$1 == _band) ? _band : '',
                  items: [for (final x in bandItems) DropdownMenuItem(value: x.$1, child: Text(x.$2))],
                  onChanged: (v) => setState(() => _band = v ?? ''),
                ),
                const Muted('잠시 막으려면 "사용 중지", 완전히 지우려면 "삭제"(이름 확인 + 자동 백업)를 쓰세요. 스마트폰을 바꿔도 같은 이름·비밀번호로 로그인하면 기록이 유지됩니다.'),
              ],
            ),
          ],
        ),
        RosterPanel(students: all, onRegistered: _load, picker: widget.rosterPicker),
        if (d == null)
          const LinearProgressIndicator()
        else ...[
          if (!canPin)
            Note.text('학생 비밀번호 "확인"은 보안을 위해 서버 컴퓨터(localhost)에서 접속했을 때만 가능합니다. 재설정은 어디서나 가능합니다. (학원 Wi-Fi의 HTTP 통신은 암호화되지 않습니다)'),
          Panel(
            children: [
              Muted('총 ${all.length}명 · "완료"는 현재 활성 미션 기준'),
              CgTable(
                key: const Key('st-table'),
                columns: const ['이름(아이디)', '학년 · 단계', '누적 획득', '보유', '예약', '별', '미션 완료', '최근 접속', '비밀번호', '상태'],
                numeric: const {2, 3, 4, 5, 6},
                rowKeys: [for (final s in visible) Key('st-row-${s['id']}')],
                rows: [for (final s in visible) _row(s, grades, canPin)],
              ),
            ],
          ),
        ],
      ],
    );
  }

  List<Object?> _row(Map<String, Object?> s, List<String> grades, bool canPin) {
    final sid = (s['id'] as num).toInt();
    final grade = '${s['grade']}';
    final gradeItems = [if (!grades.contains(grade)) (grade, '$grade (확인 필요)'), for (final g in grades) (g, g)];
    final pin = _pins[sid];
    return [
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
          if (s['disabled'] == true) const StatusTag('사용 중지', kind: StatusTagKind.off),
          if (s['locked'] == true) const StatusTag('잠김', kind: StatusTagKind.warn),
        ],
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButton<String>(
            key: Key('st-grade-$sid'),
            value: grade,
            isDense: true,
            items: [for (final x in gradeItems) DropdownMenuItem(value: x.$1, child: Text(x.$2))],
            onChanged: (v) {
              if (v != null) _changeGrade(s, v);
            },
          ),
          if (s['grade_check'] == true) const StatusTag('학년 확인 필요', kind: StatusTagKind.warn),
          Muted('${'${s['level'] ?? ''}'.toUpperCase()} ${s['level_name'] ?? ''}'),
        ],
      ),
      s['coins_earned'],
      s['coins_balance'],
      s['coins_reserved'],
      s['stars'],
      '${s['done']} / ${s['total']}',
      fmtT(s['last_seen'] as num?),
      Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          pin == null
              ? Text('••••', key: Key('st-pin-$sid'), style: const TextStyle(color: Colors.black45))
              : SelectableText(pin, key: Key('st-pin-$sid'), style: const TextStyle(fontWeight: FontWeight.bold)),
          if (canPin) TextButton(key: Key('st-pin-view-$sid'), onPressed: () => _viewPin(sid), child: const Text('확인')),
          TextButton(onPressed: () => _resetPin(s), child: const Text('재설정')),
          if (s['locked'] == true) TextButton(onPressed: () => _post(sid, {'unlock': true}), child: const Text('잠금 해제')),
          TextButton(key: Key('st-reissue-$sid'), onPressed: () => _reissue(s), child: const Text('로그인 카드 다시 발급')),
        ],
      ),
      Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          OutlinedButton(
            key: Key('st-disable-$sid'),
            onPressed: () => _post(sid, {'disabled': s['disabled'] != true}),
            child: Text(s['disabled'] == true ? '사용 재개' : '사용 중지'),
          ),
          OutlinedButton(key: Key('st-ledger-$sid'), onPressed: () => _ledger(s), child: const Text('내역·지급')),
          OutlinedButton(
            key: Key('st-delete-$sid'),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700),
            onPressed: () => _delete(s),
            child: const Text('삭제'),
          ),
        ],
      ),
    ];
  }
}

String _signed(Object? v) {
  final n = (v as num?) ?? 0;
  return '${n > 0 ? '+' : ''}$n';
}

/// 글자 한 줄 묻기 (legacy prompt()). 취소 → null.
Future<String?> _prompt(BuildContext context, String message, {bool digits = false}) {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          const SizedBox(height: 8),
          TextField(
            key: const Key('prompt-field'),
            controller: ctl,
            autofocus: true,
            inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)] : null,
            decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
            onSubmitted: (v) => Navigator.pop(c, v),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('취소')),
        FilledButton(key: const Key('prompt-ok'), onPressed: () => Navigator.pop(c, ctl.text), child: const Text('확인')),
      ],
    ),
  );
}
