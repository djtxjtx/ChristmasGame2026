/// v3.7 🙋 도움 요청 패널 (legacy admin_notice.js helpPanel/drawPanel). 데이터는 adminBadgesProvider(5초 조회).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/ko_format.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class HelpRequestsPanel extends ConsumerWidget {
  const HelpRequestsPanel({super.key});

  String _where(Map<String, Object?> r) {
    final code = r['tag_code'];
    if (code == null || code == '') return '최근 태그 기록 없음';
    final place = [r['tag_location'], r['tag_name'], code].firstWhere((x) => x != null && x != '');
    return '📍 $place (${hhmm(r['tag_at'] as num?)} 태그)';
  }

  Future<void> _act(BuildContext context, WidgetRef ref, Map<String, Object?> r, String action) async {
    final res = await ref.read(apiClientProvider).post('/api/admin/helpreq/${r['id']}', {'action': action});
    if (context.mounted) await showResult(context, res);
    await ref.read(adminBadgesProvider.notifier).pollHelp();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(adminBadgesProvider);
    final hasOpen = d.openCount > 0;
    return Panel(
      key: const Key('help-panel'),
      color: hasOpen ? const Color(0xFFFFF4F4) : null,
      borderColor: hasOpen ? const Color(0xFFE57373) : null,
      title: null,
      children: [
        Row(
          children: [
            Text('🙋 도움 요청 ', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            StatusTag(!d.loaded ? '…' : (hasOpen ? '${d.openCount}건' : '없음'), kind: hasOpen ? StatusTagKind.danger : StatusTagKind.off),
            const Spacer(),
            OutlinedButton(
              key: const Key('help-mute'),
              onPressed: () => ref.read(adminBadgesProvider.notifier).setMuted(!d.muted),
              child: Text(d.muted ? '🔇 알림음 꺼짐' : '🔔 알림음 켜짐'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (d.open.isEmpty) const Muted('지금 도움을 기다리는 학생이 없습니다.'),
        for (final r in d.open)
          Container(
            key: Key('help-row-${r['id']}'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: r['status'] == 'going' ? const Color(0xFFF1F8E9) : Colors.white,
              border: Border.all(color: Theme.of(context).dividerColor),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RowWrap(
                  children: [
                    Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('${r['grade'] ?? ''}', style: TextStyle(color: Theme.of(context).hintColor)),
                    StatusTag('${r['reason_label'] ?? ''}', kind: StatusTagKind.warn),
                    r['status'] == 'going' ? const StatusTag('🏃 가는 중') : const StatusTag('기다리는 중', kind: StatusTagKind.warn),
                  ],
                ),
                Muted(
                  '${_where(r)} · 화면: ${r['screen_label'] ?? '-'} · 요청 ${hhmm(r['created_at'] as num?)} '
                  '(${r['created_at'] is num ? ago(r['created_at'] as num, d.now) : '-'})',
                ),
                RowWrap(
                  children: [
                    OutlinedButton(onPressed: r['status'] == 'going' ? null : () => _act(context, ref, r, 'going'), child: const Text('가는 중')),
                    FilledButton(onPressed: () => _act(context, ref, r, 'resolve'), child: const Text('해결')),
                    OutlinedButton(
                      onPressed: () => ref.read(adminNavProvider.notifier).go('students', {'search': r['name']}),
                      child: const Text('학생 관리 (비밀번호 재설정 등)'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('해결된 요청 기록 (${d.history.length}건)', style: const TextStyle(fontSize: 14)),
          children: [
            if (d.history.isEmpty)
              const Muted('아직 해결된 요청이 없습니다.')
            else
              CgTable(
                columns: const ['요청', '학생', '이유', '마지막 태그 위치', '화면', '해결'],
                rows: [
                  for (final r in d.history)
                    [
                      hhmm(r['created_at'] as num?),
                      '${r['name']} ${r['grade'] ?? ''}',
                      r['reason_label'],
                      _where(r),
                      r['screen_label'],
                      hhmm(r['resolved_at'] as num?),
                    ],
                ],
              ),
          ],
        ),
      ],
    );
  }
}
