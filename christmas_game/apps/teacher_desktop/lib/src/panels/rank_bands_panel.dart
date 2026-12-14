/// 🏆 학년대별 랭킹 현황 (legacy admin_rank.js dashboardPanel, 10초) + 최종 순위 CSV·엑셀 저장.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';

class RankBandsPanel extends ConsumerStatefulWidget {
  const RankBandsPanel({super.key});
  @override
  ConsumerState<RankBandsPanel> createState() => _RankBandsPanelState();
}

class _RankBandsPanelState extends ConsumerState<RankBandsPanel> with PollingMixin {
  Map<String, Object?>? _d;

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 10), () async {
      final d = await ref.read(apiClientProvider).get('/api/admin/rank_groups/stats');
      if (mounted && d.ok) setState(() => _d = d.data);
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final d = _d;
    final bands = [for (final b in (d?['bands'] as List? ?? const [])) (b as Map).cast<String, Object?>()];
    return Panel(
      key: const Key('rank-bands-panel'),
      title: '🏆 학년대별 랭킹 현황',
      children: [
        if (d == null) const LinearProgressIndicator(),
        if (d != null) ...[
          Muted('교실 화면(/board) 표시 방식: ${d['board_mode_label']} · 학년대 구성은 [랭킹 학년대] 메뉴에서 바꿉니다.'),
          CgTable(
            columns: const ['학년대', '학년', '참가 인원', '평균 완료 미션', '1위'],
            numeric: const {2, 3},
            rows: [
              for (final b in bands)
                [
                  Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  b['grades'] == null ? '모든 학년' : ((b['grades'] as List).isEmpty ? '연결된 학년 없음' : (b['grades'] as List).join(', ')),
                  b['count'],
                  '${b['avg_done']} / ${b['mission_total']}',
                  b['first'] != null && b['first'] != ''
                      ? '${b['first']}${(b['first_ties'] as num? ?? 0) > 0 ? ' 외 ${b['first_ties']}명(공동)' : ''} · 🪙${b['first_coins']}'
                      : '아직 기록이 없어요',
                ],
            ],
          ),
        ],
        const SizedBox(height: 8),
        RowWrap(
          children: [
            OutlinedButton(
              onPressed: () => saveDownload(api, '/api/admin/rank_groups/export.csv', suggestedName: 'rank_by_band.csv', types: const [csvType]),
              child: const Text('학년대별 최종 순위 CSV'),
            ),
            OutlinedButton(
              onPressed: () => saveDownload(api, '/api/admin/rank_groups/export.xlsx', suggestedName: 'rank_by_band.xlsx', types: const [xlsxType]),
              child: const Text('학년대별 최종 순위 엑셀(.xlsx)'),
            ),
            const Muted('열: 학년대, 순위, 이름, 학년, 랭킹 점수(누적 획득 코인), 별, 완료 미션 수'),
          ],
        ),
      ],
    );
  }
}
