/// 행사 종료 · 시상 · 결과 내보내기 (legacy admin_event.js panel + staticPanel, 대시보드에 있던 것을 한 화면에 모음).
/// - 행사 상태·[행사 종료]·교환 신청 마감 (EventPanel)
/// - 최종 순위 다시 계산 · 시상 순차 공개(다음 공개/처음부터, 공개 진행 표) · 시상 명단 인쇄
/// - 결과 내보내기: 최종 결과 Excel(6개 시트), 행사 결과 백업 zip, 학년대별 순위 CSV·엑셀 — 저장 창
/// - 보상 유예 시간 · 미션 완주 인증서 설정·인쇄 (EventSettingsPanel)
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/event_panel.dart';
import '../panels/event_settings_panel.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';

class EventResultsScreen extends ConsumerStatefulWidget {
  const EventResultsScreen({super.key});
  @override
  ConsumerState<EventResultsScreen> createState() => _EventResultsScreenState();
}

class _EventResultsScreenState extends ConsumerState<EventResultsScreen> with PollingMixin {
  Map<String, Object?>? _d;

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 5), load);
  }

  Future<void> load() async {
    final api = ref.read(apiClientProvider);
    final f = await api.get('/api/admin/final');
    final dash = await api.get('/api/admin/dashboard'); // 미수령 선물 수
    if (!mounted || !f.ok) return;
    setState(() => _d = {...f.data, if (dash.ok) 'unpicked_orders': dash['unpicked_orders']});
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final d = _d;
    final aw = (d?['awards'] as Map?)?.cast<String, Object?>();
    return ListView(
      key: const Key('event-results'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('행사 종료 · 시상 · 결과 내보내기'),
        if (d == null) const LinearProgressIndicator() else EventPanel(d: d, reload: load),
        if (aw != null)
          Panel(
            key: const Key('awards-state'),
            title: '🏅 시상 순차 공개 진행',
            children: [
              if (aw['ready'] != true)
                Muted('${aw['message'] ?? '최종 순위가 아직 확정되지 않았어요'}')
              else ...[
                Text(
                  '공개 ${aw['shown']} / ${aw['total']}'
                  '${aw['next'] != null ? ' · 다음: ${(aw['next'] as Map)['band']} ${(aw['next'] as Map)['rank']}위' : ' · 모두 공개함'}',
                ),
                const SizedBox(height: 6),
                CgTable(
                  columns: const ['학년대', '순위', '학생 (이름 · 학년 · 코인)'],
                  emptyText: '아직 공개한 순위가 없습니다. [시상: 다음 공개 ▶]를 누르세요.',
                  rows: [
                    for (final s in (aw['steps'] as List? ?? const []).cast<Map>())
                      [
                        s['band'],
                        '${s['rank']}위',
                        [for (final n in (s['names'] as List? ?? const []).cast<Map>()) '${n['name']} · ${n['grade']} · 🪙${n['coins']}'].join(', '),
                      ],
                  ],
                ),
              ],
            ],
          ),
        Panel(
          title: '📤 결과 내보내기',
          children: [
            const Muted('파일은 관리자 로그인 상태로 받아 저장 창에서 고른 곳에 저장합니다. 학생 내보내기에는 이름·학년만 들어갑니다(비밀번호·토큰 없음).'),
            RowWrap(
              children: [
                FilledButton.tonal(
                  onPressed: () => saveDownload(api, '/api/admin/final/export.xlsx', suggestedName: '최종결과.xlsx', types: const [xlsxType]),
                  child: const Text('최종 결과 Excel 저장…'),
                ),
                FilledButton.tonal(
                  onPressed: () => saveDownload(api, '/api/admin/final/backup.zip', suggestedName: '행사결과_백업.zip', types: const [zipType]),
                  child: const Text('행사 결과 백업 zip 저장…'),
                ),
                OutlinedButton(
                  onPressed: () => saveDownload(api, '/api/admin/rank_groups/export.csv', suggestedName: 'rank_by_band.csv', types: const [csvType]),
                  child: const Text('학년대별 최종 순위 CSV'),
                ),
                OutlinedButton(
                  onPressed: () => saveDownload(api, '/api/admin/rank_groups/export.xlsx', suggestedName: 'rank_by_band.xlsx', types: const [xlsxType]),
                  child: const Text('학년대별 최종 순위 엑셀(.xlsx)'),
                ),
              ],
            ),
          ],
        ),
        const EventSettingsPanel(),
      ],
    );
  }
}
