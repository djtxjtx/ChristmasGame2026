/// v3.6 🎄 행사 진행 상태 · [행사 종료] · 최종 순위 · 시상 · 결과 내보내기 (legacy admin_event.js panel()).
/// 시간 제한 없음(CLAUDE.md 13): 선생님이 [행사 종료]를 누를 때만 종료된다. 남은 시간·종료 예고를 보이지 않는다.
/// 대시보드와 [행사 종료·시상·결과] 화면이 함께 쓴다. [d] 는 /api/admin/dashboard 또는 /api/admin/final 응답.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../print/print_service.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class EventPanel extends ConsumerWidget {
  final Map<String, Object?> d;
  final Future<void> Function() reload;
  const EventPanel({super.key, required this.d, required this.reload});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.read(apiClientProvider);
    final ev = (d['event'] as Map?)?.cast<String, Object?>() ?? const {};
    final ended = ev['status'] == 'ended';
    final shopOpen = ev['shop_open'] == true;
    final fin = (d['final'] as Map?)?.cast<String, Object?>();
    final port = ref.watch(serverControllerProvider.select((s) => s.port));
    final dataDir = ref.read(engineInfoProvider).dataDir;

    Future<void> act(Map<String, Object?> body, String okMsg) async {
      final r = await api.post('/api/admin/event', body);
      if (context.mounted) await showResult(context, r, okMsg);
      await reload();
    }

    Future<void> ask(String msg, Map<String, Object?> body, String okMsg, {bool danger = false, String label = '확인'}) async {
      if (await confirmDialog(context, message: msg, danger: danger, confirmLabel: label)) await act(body, okMsg);
    }

    return Panel(
      key: const Key('event-panel'),
      title: '🎄 행사 진행 상태',
      color: ended ? const Color(0xFFF5F5F5) : null,
      children: [
        RowWrap(
          children: [
            StatusTag(ended ? '종료됨' : '진행 중', kind: ended ? StatusTagKind.off : StatusTagKind.on),
            Text('진행 시간(참고용) ${fmtElapsed(ev['elapsed_sec'] as num?)}'),
            if (ended) Text('종료 ${hhmm(ev['ended_at'] as num?)} · ${ev['grace_over'] == true ? '보상 유예 끝' : '보상 유예 중'}'),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: '교환 신청 '),
                  TextSpan(
                    text: shopOpen ? '받는 중' : '마감됨',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Muted('진행 시간이 길어져도 아무것도 자동으로 멈추지 않습니다. 선생님이 [행사 종료]를 누를 때만 종료됩니다.'),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            if (!ended)
              FilledButton(
                key: const Key('event-end'),
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                onPressed: () => ask('행사를 종료할까요? 게임 보상이 멈추고 최종 순위가 확정됩니다', {'action': 'end'}, '행사를 종료했습니다.', danger: true, label: '행사 종료'),
                child: const Text('행사 종료'),
              )
            else
              OutlinedButton(
                key: const Key('event-resume'),
                onPressed: () => ask('행사를 다시 진행할까요? 새 게임 시작과 게임 보상이 다시 켜집니다. (확정 순위는 [최종 순위 다시 계산]을 누를 때만 바뀝니다)', {'action': 'resume'}, '행사를 다시 진행합니다.'),
                child: const Text('행사 다시 진행'),
              ),
            if (shopOpen)
              OutlinedButton(
                onPressed: () => ask('선물 교환 신청을 마감할까요? 승인·수령 처리는 계속할 수 있습니다.', {'action': 'close_shop'}, '교환 신청을 마감했습니다.'),
                child: const Text('교환 신청 마감'),
              )
            else
              OutlinedButton(onPressed: () => act({'action': 'open_shop'}, '교환 신청을 다시 받습니다.'), child: const Text('교환 신청 다시 받기')),
          ],
        ),
        if (d['unpicked_orders'] != null && ended) ...[
          const SizedBox(height: 8),
          Note.text('🎁 아직 받아 가지 않은 선물: ${d['unpicked_orders']}건', red: (d['unpicked_orders'] as num) > 0),
        ],
        const Divider(height: 20),
        if (fin != null && fin['at'] != null)
          Text(
            '🏆 최종 순위 확정됨 (${hhmm(fin['at'] as num?)}${fin['reason'] == 'recalc' ? ', 다시 계산' : ''}) — 이후 코인을 조정해도 확정 순위는 바뀌지 않습니다.',
            key: const Key('final-confirmed'),
          )
        else if (ended)
          const Muted('보상 유예 시간이 끝나면 최종 순위가 자동으로 확정됩니다.'),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            OutlinedButton(
              key: const Key('final-recalc'),
              onPressed: () async {
                if (!await confirmDialog(context, message: '지금 기록으로 최종 순위를 다시 계산할까요? 변경 이력에 기록됩니다.')) return;
                final r = await api.post('/api/admin/final/recalc', {});
                if (context.mounted) await showResult(context, r, '최종 순위를 다시 계산했습니다.');
                await reload();
              },
              child: const Text('최종 순위 다시 계산'),
            ),
            OutlinedButton(onPressed: () => openInBrowser('http://localhost:$port/board?mode=awards'), child: const Text('시상 화면 열기')),
            OutlinedButton(
              key: const Key('awards-next'),
              onPressed: () async {
                final r = await api.post('/api/admin/awards/next', {});
                if (r.ok) {
                  showToast((r['text'] as String?) ?? '다음 순위를 공개했습니다.');
                } else if (context.mounted) {
                  await showResult(context, r);
                }
                await reload();
              },
              child: const Text('시상: 다음 공개 ▶'),
            ),
            OutlinedButton(
              onPressed: () async {
                if (!await confirmDialog(context, message: '시상 공개를 처음부터 다시 할까요?')) return;
                final r = await api.post('/api/admin/awards/reset', {});
                if (context.mounted) await showResult(context, r, '시상 공개를 처음으로 되돌렸습니다.');
                await reload();
              },
              child: const Text('시상 처음부터'),
            ),
            OutlinedButton(
              key: const Key('print-awards'),
              onPressed: () => printPdf(context, ref, (ps) => ps.awardsList()),
              child: const Text('시상 명단 인쇄'),
            ),
            TextButton(
              onPressed: () => openPrintPage(api, '/admin/print/awards', dataDir: dataDir, name: 'awards'),
              child: const Text('시상 명단 브라우저로 열기'),
            ),
            FilledButton.tonal(
              key: const Key('export-xlsx'),
              onPressed: () => saveDownload(api, '/api/admin/final/export.xlsx', suggestedName: '최종결과.xlsx', types: const [xlsxType]),
              child: const Text('최종 결과 Excel 저장…'),
            ),
            FilledButton.tonal(
              key: const Key('export-zip'),
              onPressed: () => saveDownload(api, '/api/admin/final/backup.zip', suggestedName: '행사결과_백업.zip', types: const [zipType]),
              child: const Text('행사 결과 백업 zip 저장…'),
            ),
          ],
        ),
      ],
    );
  }
}
