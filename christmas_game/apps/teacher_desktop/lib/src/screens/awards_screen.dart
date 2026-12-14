/// 코인·별 직접 지급 (현실 게임·활동) (legacy admin.js awardsTab()).
/// - ① 무엇을 줄까요? 활동 선택(기본 코인·별 채움) 또는 활동 이름 직접 입력 + 코인·별(음수 = 회수) + 메모
/// - ② 누구에게 줄까요? (여러 명 = 팀 지급) 이름 검색·학년 필터·보이는 학생 모두 선택·선택 해제 → 확인 창 → 지급
///   (중복 방지 request_key). 학생 [내역·지급]에서 넘어오면 그 학생을 골라 둔다(adminNavProvider.arg['preselect']).
/// - 현실 활동 목록 관리(이름·기본 코인·기본 별·준비(초)·게임(초)) + 목록 저장
/// - 최근 지급 기록 + 취소(확인 창)
/// - 최근 코인 대결: 대결 시작·판정은 선생님 휴대폰(/teacher) 전용. 여기서는 목록과 진행 중 대결 정리(취소)만 (legacy teacher.js renderLog).
library;

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

List<Map<String, Object?>> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

String _signed(Object? v) {
  final n = (v as num?) ?? 0;
  return '${n > 0 ? '+' : ''}$n';
}

int _num(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

/// 활동 목록 편집 한 줄
class _ActRow {
  final String? id;
  final TextEditingController name, coins, stars, ready, play;
  _ActRow(Map<String, Object?> a)
    : id = a['id'] as String?,
      name = TextEditingController(text: '${a['name'] ?? ''}'),
      coins = TextEditingController(text: '${a['coins'] ?? 0}'),
      stars = TextEditingController(text: '${a['stars'] ?? 0}'),
      ready = TextEditingController(text: '${a['ready_sec'] ?? 0}'),
      play = TextEditingController(text: '${a['play_sec'] ?? 0}');
  Map<String, Object?> get value => {'id': id, 'name': name.text, 'coins': _num(coins), 'stars': _num(stars), 'ready_sec': _num(ready), 'play_sec': _num(play)};
  void dispose() {
    for (final c in [name, coins, stars, ready, play]) {
      c.dispose();
    }
  }
}

class AwardsScreen extends ConsumerStatefulWidget {
  const AwardsScreen({super.key});
  @override
  ConsumerState<AwardsScreen> createState() => _AwardsScreenState();
}

class _AwardsScreenState extends ConsumerState<AwardsScreen> {
  List<Map<String, Object?>> _students = [];
  List<Map<String, Object?>> _acts = [];
  List<Map<String, Object?>>? _history;
  List<Map<String, Object?>> _duels = [];
  bool _loaded = false;
  bool _giving = false;
  final Set<int> _selected = {};
  String? _actIdx; // 선택한 활동 번호
  String _grade = '';
  final _actName = TextEditingController();
  final _coins = TextEditingController(text: '10');
  final _stars = TextEditingController(text: '0');
  final _memo = TextEditingController();
  final _q = TextEditingController();
  List<_ActRow> _rows = [];

  @override
  void initState() {
    super.initState();
    final pre = ref.read(adminNavProvider).arg['preselect'];
    if (pre is List) _selected.addAll(pre.whereType<num>().map((e) => e.toInt()));
    for (final c in [_coins, _stars]) {
      c.addListener(() => setState(() {}));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in [_actName, _coins, _stars, _memo, _q]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiClientProvider);
    final r = await Future.wait([api.get('/api/admin/students'), api.get('/api/admin/activities'), api.get('/api/admin/awards'), api.get('/api/admin/duels')]);
    if (!mounted) return;
    setState(() {
      if (r[0].ok) _students = [for (final s in _maps(r[0]['students'])) if (s['disabled'] != true) s];
      if (r[1].ok) {
        _acts = _maps(r[1]['activities']);
        for (final x in _rows) {
          x.dispose();
        }
        _rows = [for (final a in _acts) _ActRow(a)];
      }
      if (r[2].ok) _history = _maps(r[2]['history']);
      if (r[3].ok) _duels = _maps(r[3]['duels']);
      _loaded = true;
    });
  }

  List<Map<String, Object?>> get _visible => [
    for (final s in _students)
      if ((_q.text.isEmpty || '${s['name']}'.contains(_q.text)) && (_grade.isEmpty || s['grade'] == _grade)) s,
  ];

  Future<void> _give() async {
    final ids = [for (final s in _students) if (_selected.contains((s['id'] as num).toInt())) (s['id'] as num).toInt()];
    final names = [for (final s in _students) if (_selected.contains((s['id'] as num).toInt())) '${s['name']}'];
    final c = _num(_coins), st = _num(_stars);
    if (_actName.text.trim().isEmpty) {
      await showErrorDialog(context, '활동 이름을 입력하거나 목록에서 선택해 주세요.');
      return;
    }
    final verb = c < 0 || st < 0 ? '회수/지급' : '지급';
    if (!await confirmDialog(context, message: '[${_actName.text}]\n${names.join(', ')}\n\n위 ${ids.length}명에게 코인 $c, 별 $st을(를) $verb할까요?')) return;
    if (!mounted) return;
    setState(() => _giving = true);
    final key = 'k${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 32).toRadixString(36)}'; // 더블클릭·재전송 중복 방지
    final r = await ref.read(apiClientProvider).post('/api/admin/awards', {
      'student_ids': ids,
      'coins': c,
      'stars': st,
      'activity': _actName.text,
      'memo': _memo.text,
      'request_key': key,
    });
    if (!mounted) return;
    setState(() => _giving = false);
    if (r.ok) {
      showToast(r.message ?? '');
      if ((r['errors'] as List? ?? const []).isNotEmpty) await showErrorDialog(context, r.message ?? '');
      _selected.clear();
      await _load();
    } else {
      await showErrorDialog(context, r.errorText);
    }
  }

  Future<void> _cancelAward(Map<String, Object?> x) async {
    if (!await confirmDialog(context, message: '${x['name']} 학생의 [${x['activity']}] 지급(코인 ${x['coins']}, 별 ${x['stars']})을 취소할까요?')) return;
    final r = await ref.read(apiClientProvider).post('/api/admin/awards/${x['id']}/cancel');
    if (!mounted) return;
    if (await showResult(context, r)) await _load();
  }

  Future<void> _saveActs() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/activities', {
      'activities': [for (final x in _rows) x.value],
    });
    if (!mounted) return;
    if (await showResult(context, r)) await _load();
  }

  Future<void> _cancelDuel(Map<String, Object?> x) async {
    final r = await ref.read(apiClientProvider).post('/api/admin/duels/${x['id']}/cancel');
    if (!mounted) return;
    showToast(r.ok ? (r.message ?? '') : r.errorText, error: !r.ok);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('awards-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('코인·별 직접 지급 (현실 게임·활동)'),
        Note.text(
          '교실·운동장에서 한 현실 게임 결과를 선생님이 직접 코인·별로 줍니다. 코인은 누적 획득 코인에 더해져 랭킹에도 반영됩니다. 잘못 준 경우 아래 기록에서 "취소"하거나, 음수(예: -10)로 회수하세요. 학생 화면에는 "선생님이 코인을 줬어요" 알림이 뜹니다.',
        ),
        if (!_loaded) const LinearProgressIndicator() else ...[_form(), _actsPanel(), _historyPanel(), _duelsPanel()],
      ],
    );
  }

  Widget _numField(Key key, TextEditingController c, double w, {String? label}) => SizedBox(
    width: w,
    child: TextField(
      key: key,
      controller: c,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^-?[0-9]*'))],
      decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder()),
    ),
  );

  Widget _form() {
    final n = _selected.length;
    final c = _num(_coins), st = _num(_stars);
    final grades = <String>{for (final s in _students) '${s['grade']}'}.toList();
    final visible = _visible;
    return Panel(
      key: const Key('award-form'),
      title: '① 무엇을 줄까요?',
      children: [
        RowWrap(
          children: [
            const Text('활동 '),
            DropdownButton<String?>(
              key: const Key('award-act'),
              value: _actIdx,
              hint: const Text('— 활동 선택 —'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('— 활동 선택 —')),
                for (var i = 0; i < _acts.length; i++)
                  DropdownMenuItem<String?>(value: '$i', child: Text('${_acts[i]['name']} (코인 ${_acts[i]['coins']}, 별 ${_acts[i]['stars']})')),
              ],
              onChanged: (v) => setState(() {
                _actIdx = v;
                if (v == null) return;
                final a = _acts[int.parse(v)];
                _actName.text = '${a['name']}';
                _coins.text = '${a['coins']}';
                _stars.text = '${a['stars']}';
              }),
            ),
            const Text(' 또는 '),
            SizedBox(
              width: 220,
              child: TextField(
                key: const Key('award-act-name'),
                controller: _actName,
                inputFormatters: [LengthLimitingTextInputFormatter(30)],
                decoration: const InputDecoration(hintText: '활동 이름 (예: 눈싸움 1등팀)', isDense: true, border: OutlineInputBorder()),
              ),
            ),
            const Text(' 코인 '),
            _numField(const Key('award-coins'), _coins, 90),
            const Text(' 별 '),
            _numField(const Key('award-stars'), _stars, 70),
            SizedBox(
              width: 220,
              child: TextField(
                key: const Key('award-memo'),
                controller: _memo,
                inputFormatters: [LengthLimitingTextInputFormatter(100)],
                decoration: const InputDecoration(hintText: '메모(선택, 학생에게 보임)', isDense: true, border: OutlineInputBorder()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text('② 누구에게 줄까요? (여러 명 = 팀 지급)', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        RowWrap(
          children: [
            SizedBox(
              width: 150,
              child: TextField(
                key: const Key('award-q'),
                controller: _q,
                decoration: const InputDecoration(hintText: '이름 검색', isDense: true, border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            DropdownButton<String>(
              value: _grade,
              items: [
                const DropdownMenuItem(value: '', child: Text('전체 학년')),
                for (final g in grades) DropdownMenuItem(value: g, child: Text(g)),
              ],
              onChanged: (v) => setState(() => _grade = v ?? ''),
            ),
            OutlinedButton(
              key: const Key('award-select-visible'),
              onPressed: () => setState(() {
                for (final s in visible) {
                  _selected.add((s['id'] as num).toInt());
                }
              }),
              child: const Text('보이는 학생 모두 선택'),
            ),
            OutlinedButton(onPressed: () => setState(_selected.clear), child: const Text('선택 해제')),
            Text('$n명 선택', key: const Key('award-count'), style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 10),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: SingleChildScrollView(
            child: _students.isEmpty
                ? const Muted('가입한 학생이 없습니다.')
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final s in visible)
                        Builder(
                          builder: (_) {
                            final id = (s['id'] as num).toInt();
                            final on = _selected.contains(id);
                            return InkWell(
                              key: Key('award-st-$id'),
                              onTap: () => setState(() => on ? _selected.remove(id) : _selected.add(id)),
                              child: Container(
                                width: 170,
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: on ? const Color(0xFFE3F5EA) : Colors.white,
                                  border: Border.all(color: const Color(0xFFE3E7EE)),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    Checkbox(value: on, onChanged: (v) => setState(() => v == true ? _selected.add(id) : _selected.remove(id))),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
                                          Text('${s['grade']} · 🪙${s['coins_balance']} · ⭐${s['stars']}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('award-give'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16)),
          onPressed: _giving || n == 0 || (c == 0 && st == 0) ? null : _give,
          child: Text(
            _giving
                ? '처리 중…'
                : n > 0
                ? '선택한 $n명에게 ${c < 0 || st < 0 ? '회수/지급' : '지급'} (코인 $c, 별 $st)'
                : '학생을 선택하세요',
            style: const TextStyle(fontSize: 16),
          ),
        ),
      ],
    );
  }

  Widget _actsPanel() {
    Widget f(TextEditingController c, double w, {bool text = false}) => SizedBox(
      width: w,
      child: TextField(
        controller: c,
        inputFormatters: text ? [LengthLimitingTextInputFormatter(30)] : [FilteringTextInputFormatter.allow(RegExp(r'^-?[0-9]*'))],
        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
      ),
    );
    return Panel(
      key: const Key('award-acts'),
      children: [
        ExpansionTile(
          initiallyExpanded: _acts.isEmpty,
          tilePadding: EdgeInsets.zero,
          title: Text('현실 활동 목록 관리 (${_acts.length}개) — 자주 쓰는 활동과 기본 코인·별을 미리 등록'),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Muted('게임 시간(초)을 넣으면 현실 게임 타이머가 생깁니다. NFC 태그 관리에서 "현실 게임" 태그를 이 활동에 연결하고, 선생님 휴대폰으로 태그를 찍으면 시작됩니다.'),
            CgTable(
              columns: const ['활동 이름', '기본 코인', '기본 별', '준비(초)', '게임(초)', ''],
              rows: [
                for (final r in _rows)
                  [
                    f(r.name, 200, text: true),
                    f(r.coins, 90),
                    f(r.stars, 70),
                    f(r.ready, 70),
                    f(r.play, 80),
                    TextButton(
                      onPressed: () async {
                        if (r.id != null && !await confirmDialog(context, message: '이 활동에 연결된 NFC 태그가 있으면 태그가 동작하지 않게 됩니다. 삭제할까요?')) return;
                        setState(() => _rows.remove(r));
                      },
                      child: const Text('삭제'),
                    ),
                  ],
              ],
            ),
            const SizedBox(height: 8),
            RowWrap(
              children: [
                OutlinedButton(
                  onPressed: () => setState(() => _rows.add(_ActRow({'name': '', 'coins': 10, 'stars': 1, 'ready_sec': 5, 'play_sec': 60}))),
                  child: const Text('+ 활동 추가'),
                ),
                FilledButton(key: const Key('award-acts-save'), onPressed: _saveActs, child: const Text('목록 저장')),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _historyPanel() {
    final h = _history ?? const [];
    return Panel(
      key: const Key('award-history'),
      title: '최근 지급 기록',
      children: [
        CgTable(
          columns: const ['시각', '학생', '활동', '코인', '별', '메모', ''],
          numeric: const {3, 4},
          emptyText: '아직 지급 기록이 없습니다.',
          rows: [
            for (final x in h)
              [
                fmtT(x['at'] as num?),
                x['name'],
                x['activity'],
                _signed(x['coins']),
                _signed(x['stars']),
                x['memo'],
                x['is_cancel'] == true
                    ? const StatusTag('취소 기록', kind: StatusTagKind.off)
                    : x['cancelled'] == true
                    ? const StatusTag('취소됨', kind: StatusTagKind.off)
                    : TextButton(key: Key('award-cancel-${x['id']}'), onPressed: () => _cancelAward(x), child: const Text('취소')),
              ],
          ],
        ),
      ],
    );
  }

  Widget _duelsPanel() {
    const st = {'open': '진행 중', 'settled': '완료', 'cancelled': '취소'};
    final port = ref.watch(serverControllerProvider.select((s) => s.port));
    return Panel(
      key: const Key('award-duels'),
      title: '최근 코인 대결',
      trailing: TextButton(onPressed: () => openInBrowser('http://localhost:$port/teacher'), child: const Text('/teacher 열기')),
      children: [
        const Muted('두 학생 코인 대결은 선생님 휴대폰 화면(/teacher)에서 시작·판정합니다. 여기서는 기록을 보고, 끝나지 않은 대결을 정리(취소)할 수 있습니다(건 코인은 돌려줍니다).'),
        CgTable(
          columns: const ['시각', '대결', '코인', '결과', ''],
          numeric: const {2},
          emptyText: '아직 대결이 없어요.',
          rows: [
            for (final x in _duels)
              [
                fmtT(x['created_at'] as num?),
                '${x['a_name']} vs ${x['b_name']}',
                '🪙${x['bet']}',
                '${st[x['status']] ?? x['status']}${x['status'] == 'settled' ? (x['winner_name'] != null ? ' · 승자 ${x['winner_name']}' : ' · 무승부') : ''}',
                x['status'] == 'open'
                    ? TextButton(
                        onPressed: () async {
                          if (await confirmDialog(context, message: '대결을 취소할까요? 건 코인은 돌려줘요.')) await _cancelDuel(x);
                        },
                        child: const Text('정리(취소)'),
                      )
                    : '',
              ],
          ],
        ),
      ],
    );
  }
}
