/// 랭킹 학년대 (v3.4, legacy admin_rank.js settingsPanel): 학년대 이름·개수·학년 연결 편집 + 교실 화면(/board) 표시 방식 +
/// 학년대별 최종 순위 내보내기 + 학년대별 랭킹 현황(stats). 학년대 이름·학년 목록·표시 방식은 모두 서버 응답에서 온다(CLAUDE.md 14).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/data_table.dart';
import '../widgets/file_pickers.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class _Band {
  String key;
  final TextEditingController name;
  final Set<String> grades;
  _Band(this.key, String nm, Iterable<String> gs) : name = TextEditingController(text: nm), grades = {...gs};
}

class RankGroupsScreen extends ConsumerStatefulWidget {
  const RankGroupsScreen({super.key});
  @override
  ConsumerState<RankGroupsScreen> createState() => _RankGroupsScreenState();
}

class _RankGroupsScreenState extends ConsumerState<RankGroupsScreen> {
  List<String> _grades = const [];
  List<Map<String, Object?>> _modes = const [];
  String _mode = '';
  final List<_Band> _bands = [];
  List<Map<String, Object?>> _stats = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final b in _bands) {
      b.name.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final api = ref.read(apiClientProvider);
    final d = await api.get('/api/admin/rank_groups');
    if (!mounted || !d.ok) return;
    for (final b in _bands) {
      b.name.dispose();
    }
    setState(() {
      _grades = [for (final g in (d['grades'] as List? ?? const [])) '$g'];
      _modes = [for (final m in (d['board_modes'] as List? ?? const [])) (m as Map).cast<String, Object?>()];
      _mode = '${d['board_mode'] ?? ''}';
      _bands
        ..clear()
        ..addAll([
          for (final g in (d['groups'] as List? ?? const []))
            _Band('${(g as Map)['key'] ?? ''}', '${g['name'] ?? ''}', [for (final x in (g['grades'] as List? ?? const [])) '$x']),
        ]);
      _loaded = true;
    });
    await _loadStats();
  }

  Future<void> _loadStats() async {
    final s = await ref.read(apiClientProvider).get('/api/admin/rank_groups/stats');
    if (!mounted || !s.ok) return;
    setState(() => _stats = [for (final b in (s['bands'] as List? ?? const [])) (b as Map).cast<String, Object?>()]);
  }

  /// 한 학년은 한 학년대에만: 여기서 고르면 다른 학년대에서는 빠진다
  void _toggle(_Band band, String grade, bool on) {
    setState(() {
      if (on) {
        for (final o in _bands) {
          if (o != band) o.grades.remove(grade);
        }
        band.grades.add(grade);
      } else {
        band.grades.remove(grade);
      }
    });
  }

  String get _report {
    final used = {for (final b in _bands) ...b.grades};
    final left = [for (final g in _grades) if (!used.contains(g)) g];
    return left.isNotEmpty ? '어느 학년대에도 없는 학년(전체 순위에만 표시): ${left.join(', ')}' : '모든 학년이 학년대에 연결되어 있습니다.';
  }

  Future<void> _save() async {
    final body = {
      'board_mode': _mode,
      'groups': [
        for (final b in _bands)
          {
            'key': b.key,
            'name': b.name.text,
            'grades': [for (final g in _grades) if (b.grades.contains(g)) g],
          },
      ],
    };
    final r = await ref.read(apiClientProvider).post('/api/admin/rank_groups', body);
    if (!mounted) return;
    if (!await showResult(context, r)) return;
    final saved = (r['groups'] as List? ?? const []);
    setState(() {
      for (var i = 0; i < _bands.length && i < saved.length; i++) {
        _bands[i].key = '${(saved[i] as Map)['key'] ?? ''}';
      }
    });
    await _loadStats();
  }

  Future<void> _export(String fmt) async {
    final api = ref.read(apiClientProvider);
    await saveDownloadWith(ref.read(filePickersProvider), api, '/api/admin/rank_groups/export.$fmt',
        suggestedName: 'rank_by_band.$fmt', types: [fmt == 'csv' ? csvType : xlsxType]);
  }

  Widget _exportRow() => RowWrap(
    children: [
      OutlinedButton(key: const Key('rank-export-csv'), onPressed: () => _export('csv'), child: const Text('학년대별 최종 순위 CSV')),
      OutlinedButton(key: const Key('rank-export-xlsx'), onPressed: () => _export('xlsx'), child: const Text('학년대별 최종 순위 엑셀(.xlsx)')),
      const Muted('열: 학년대, 순위, 이름, 학년, 랭킹 점수(누적 획득 코인), 별, 완료 미션 수'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return ListView(
      key: const Key('rank-groups-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('랭킹 학년대'),
        Panel(
          key: const Key('rank-groups-panel'),
          title: '🏆 랭킹 학년대',
          children: [
            const Muted(
              '학생 랭킹 화면의 탭과 교실 화면이 이 학년대로 나뉩니다. 난이도 단계(lv1~lv6)와는 별개입니다. 한 학년은 한 학년대에만 넣을 수 있고, '
              '학년대에 없는 학년은 [전체] 순위에만 나옵니다. 학생의 학년대는 현재 학년으로 바로 계산됩니다.',
            ),
            const SizedBox(height: 6),
            CgTable(
              columns: const ['학년대 이름', '연결 학년', ''],
              rowKeys: [for (var i = 0; i < _bands.length; i++) Key('rank-row-$i')],
              rows: [
                for (var i = 0; i < _bands.length; i++)
                  [
                    SizedBox(
                      width: 150,
                      child: TextField(
                        key: Key('rank-name-$i'),
                        controller: _bands[i].name,
                        maxLength: 20,
                        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), hintText: '학년대 이름', counterText: ''),
                      ),
                    ),
                    Wrap(
                      spacing: 4,
                      children: [
                        for (final g in _grades)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                key: Key('rank-$i-$g'),
                                value: _bands[i].grades.contains(g),
                                onChanged: (v) => _toggle(_bands[i], g, v ?? false),
                              ),
                              Text(g),
                            ],
                          ),
                      ],
                    ),
                    OutlinedButton(
                      key: Key('rank-del-$i'),
                      onPressed: () => setState(() => _bands.removeAt(i).name.dispose()),
                      child: const Text('삭제'),
                    ),
                  ],
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_report, key: const Key('rank-unassigned')),
            ),
            RowWrap(
              children: [
                OutlinedButton(
                  key: const Key('rank-add'),
                  onPressed: () => setState(() => _bands.add(_Band('', '', const []))),
                  child: const Text('+ 학년대 추가'),
                ),
                const Text('교실 화면(/board) 표시 방식'),
                DropdownButton<String>(
                  key: const Key('rank-board-mode'),
                  value: _modes.any((m) => m['key'] == _mode) ? _mode : null,
                  items: [for (final m in _modes) DropdownMenuItem(value: '${m['key']}', child: Text('${m['name']}'))],
                  onChanged: (v) => setState(() => _mode = v ?? _mode),
                ),
                FilledButton(key: const Key('rank-groups-save'), onPressed: _save, child: const Text('학년대 저장')),
              ],
            ),
            const SizedBox(height: 8),
            _exportRow(),
          ],
        ),
        Panel(
          key: const Key('rank-stats-panel'),
          title: '🏆 학년대별 랭킹 현황',
          trailing: IconButton(tooltip: '새로 고침', onPressed: _loadStats, icon: const Icon(Icons.refresh)),
          children: [
            CgTable(
              columns: const ['학년대', '학년', '참가 인원', '평균 완료 미션', '1위'],
              numeric: const {2},
              rows: [
                for (final b in _stats)
                  [
                    Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    b['grades'] is List ? ((b['grades'] as List).isEmpty ? '연결된 학년 없음' : (b['grades'] as List).join(', ')) : '모든 학년',
                    '${b['count']}',
                    '${b['avg_done']} / ${b['mission_total']}',
                    b['first'] != null && '${b['first']}'.isNotEmpty
                        ? '${b['first']}${(b['first_ties'] as num? ?? 0) > 0 ? ' 외 ${b['first_ties']}명(공동)' : ''} · 🪙${b['first_coins']}'
                        : '아직 기록이 없어요',
                  ],
              ],
            ),
          ],
        ),
      ],
    );
  }
}
