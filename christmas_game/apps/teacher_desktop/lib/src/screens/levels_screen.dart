/// 학년 · 단계 (legacy admin.js levelsPanel()).
/// - lv1~lv6 이름(20자)·연결 학년 표. 단계 키·학년 목록은 서버 응답(`levels`, `grade_groups`)에서 온다(CLAUDE.md 12).
///   한 학년은 한 단계에만 — 다른 단계에서 고르면 그쪽으로 옮겨진다. 최종 확인은 서버(validateLevels).
/// - 한 단계 쉽게/어렵게 선택 허용 + 코인 % (`/api/admin/settings`)
/// - 6단계 데이터 옮기기 결과(migration) 표시
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../widgets/form_fields.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class LevelsScreen extends ConsumerStatefulWidget {
  const LevelsScreen({super.key});
  @override
  ConsumerState<LevelsScreen> createState() => _LevelsScreenState();
}

class _LevelsScreenState extends ConsumerState<LevelsScreen> {
  bool _loaded = false;
  String? _error;
  List<String> _keys = [];
  final Map<String, TextEditingController> _names = {};
  final Map<String, String> _gradeLevel = {}; // 학년 → 단계 키
  List<String> _allGrades = [];
  Map<String, Object?>? _migration;
  final _down = TextEditingController();
  final _up = TextEditingController();
  bool _allow = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in _names.values) {
      c.dispose();
    }
    _down.dispose();
    _up.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final api = ref.read(apiClientProvider);
    final lv = await api.get('/api/admin/levels');
    final st = await api.get('/api/admin/settings');
    if (!mounted) return;
    if (!lv.ok || !st.ok) {
      setState(() => _error = (!lv.ok ? lv : st).errorText);
      return;
    }
    final levels = [for (final x in (lv['levels'] as List? ?? const [])) (x as Map).cast<String, Object?>()];
    final groups = [for (final x in (lv['grade_groups'] as List? ?? const [])) (x as Map).cast<String, Object?>()];
    final s = (st['settings'] as Map?)?.cast<String, Object?>() ?? const {};
    setState(() {
      _error = null;
      _keys = [for (final x in levels) '${x['key']}'];
      for (final c in _names.values) {
        c.dispose();
      }
      _names
        ..clear()
        ..addAll({for (final x in levels) '${x['key']}': TextEditingController(text: '${x['name'] ?? ''}')});
      _allGrades = [
        for (final g in groups)
          for (final gr in (g['grades'] as List? ?? const [])) '$gr',
      ];
      _gradeLevel.clear();
      for (final x in levels) {
        for (final g in (x['grades'] as List? ?? const [])) {
          _gradeLevel['$g'] = '${x['key']}';
        }
      }
      _migration = (lv['migration'] as Map?)?.cast<String, Object?>();
      _down.text = '${s['level_down_coin_pct'] ?? 80}';
      _up.text = '${s['level_up_coin_pct'] ?? 100}';
      _allow = s['allow_level_shift'] != false;
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final api = ref.read(apiClientProvider);
    setState(() => _busy = true);
    final body = [
      for (final k in _keys)
        {
          'key': k,
          'name': _names[k]!.text,
          'grades': [
            for (final g in _allGrades)
              if (_gradeLevel[g] == k) g,
          ],
        },
    ];
    final x = await api.post('/api/admin/levels', {'levels': body});
    if (!mounted) return;
    if (!await showResult(context, x)) {
      setState(() => _busy = false);
      return;
    }
    final y = await api.post('/api/admin/settings', {
      'level_down_coin_pct': int.tryParse(_down.text.trim()) ?? 0,
      'level_up_coin_pct': int.tryParse(_up.text.trim()) ?? 0,
      'allow_level_shift': _allow,
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (await showResult(context, y, '단계 구성을 저장했습니다.')) await load();
  }

  @override
  Widget build(BuildContext context) {
    final mig = _migration;
    return ListView(
      key: const Key('levels-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('학년 · 단계'),
        if (_error != null) Note.text(_error!, red: true),
        if (!_loaded && _error == null) const LinearProgressIndicator(),
        if (_loaded)
          Panel(
            title: '학년 · 단계 구성 (초1 ~ 고3, 6단계)',
            children: [
              const Muted('학생은 가입한 학년의 단계로 게임을 합니다. 단계 이름과 학년 연결을 바꿀 수 있습니다(각 학년은 한 단계에만). 게임별 단계 값은 [미니게임 관리] > 수정에서 바꿉니다.'),
              const SizedBox(height: 8),
              Table(
                key: const Key('levels-table'),
                columnWidths: const {0: IntrinsicColumnWidth(), 1: FixedColumnWidth(190), 2: FlexColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                border: TableBorder(horizontalInside: BorderSide(color: Theme.of(context).dividerColor)),
                children: [
                  const TableRow(
                    children: [
                      Padding(
                        padding: EdgeInsets.all(6),
                        child: Text('단계', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      Padding(
                        padding: EdgeInsets.all(6),
                        child: Text('이름', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      Padding(
                        padding: EdgeInsets.all(6),
                        child: Text('연결 학년', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  for (final k in _keys)
                    TableRow(
                      key: ValueKey('level-row-$k'),
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(k.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: TextField(
                            key: Key('level-name-$k'),
                            controller: _names[k],
                            maxLength: 20,
                            decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), counterText: ''),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final g in _allGrades)
                                FilterChip(
                                  key: Key('grade-$k-$g'),
                                  label: Text(g),
                                  selected: _gradeLevel[g] == k,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (on) => setState(() {
                                    if (on) {
                                      _gradeLevel[g] = k; // 다른 단계에서 빠진다(한 학년 = 한 단계)
                                    } else {
                                      _gradeLevel.remove(g);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              if (_allGrades.any((g) => !_gradeLevel.containsKey(g)))
                Note.text('어느 단계에도 연결되지 않은 학년: ${_allGrades.where((g) => !_gradeLevel.containsKey(g)).join(', ')}', red: true),
              const SizedBox(height: 10),
              RowWrap(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(key: const Key('level-allow-shift'), value: _allow, onChanged: (v) => setState(() => _allow = v == true)),
                      const Text('학생이 게임마다 "한 단계 쉽게 / 한 단계 어렵게"를 고를 수 있음'),
                    ],
                  ),
                  const Text('· 쉽게(lv1 은 보조 모드) 코인'),
                  NumberField(controller: _down, width: 80, fieldKey: const Key('level-down-pct')),
                  const Text('% · 어렵게(lv6 은 도전 모드) 코인'),
                  NumberField(controller: _up, width: 80, fieldKey: const Key('level-up-pct')),
                  const Text('%'),
                ],
              ),
              const Muted('lv1 보조 모드: 제한 시간 +30%, 손가락 시범 다시 표시, 힌트·반짝임 켬. lv6 도전 모드: 제한 시간 −20%, 속도 +15%.'),
              if (mig != null)
                Muted(
                  '6단계 데이터 옮기기 완료: 게임 설정 ${mig['games']}개, 학년 확인 필요 학생 ${mig['flagged_students']}명'
                  '${mig['backup'] != null ? ' (백업: ${'${mig['backup']}'.split(RegExp(r'[\\/]')).last})' : ''}',
                ),
              const SizedBox(height: 8),
              FilledButton(key: const Key('levels-save'), onPressed: _busy ? null : _save, child: const Text('단계 구성 저장')),
            ],
          ),
      ],
    );
  }
}
