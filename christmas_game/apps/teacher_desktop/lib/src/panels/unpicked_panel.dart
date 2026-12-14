/// 미수령 선물 목록 (legacy admin_orders.js unpickedView + pickup.html "미수령 선물이 n건 남았습니다") —
/// [교환 승인 > 미수령 목록] 과 [선물 수령] 화면이 함께 쓴다. 승인됐지만 아직 받지 않은 선물, 학생 이름순.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../print/print_service.dart';
import '../state/providers.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';

class UnpickedPanel extends ConsumerStatefulWidget {
  /// 새로 고침 주기 (null = 처음 한 번만)
  final Duration? every;
  final void Function(int n)? onCount;

  /// 바깥에서 값을 바꾸면 다시 불러온다(수령 처리 뒤 등)
  final int reloadToken;
  const UnpickedPanel({super.key, this.every, this.onCount, this.reloadToken = 0});

  @override
  ConsumerState<UnpickedPanel> createState() => _UnpickedPanelState();
}

class _UnpickedPanelState extends ConsumerState<UnpickedPanel> with PollingMixin {
  List<Map<String, Object?>>? _rows;

  @override
  void initState() {
    super.initState();
    final e = widget.every;
    if (e != null) {
      startPolling(e, load);
    } else {
      load();
    }
  }

  @override
  void didUpdateWidget(UnpickedPanel old) {
    super.didUpdateWidget(old);
    if (old.reloadToken != widget.reloadToken) load();
  }

  Future<void> load() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/pickup/unpicked');
    if (!mounted || !d.ok) return;
    final rows = [for (final x in (d['rows'] as List? ?? const [])) (x as Map).cast<String, Object?>()];
    setState(() => _rows = rows);
    widget.onCount?.call(rows.length);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Panel(
      key: const Key('unpicked-panel'),
      title: rows == null ? '미수령 선물' : '미수령 선물 ${rows.length}건',
      children: [
        RowWrap(
          children: [
            OutlinedButton(key: const Key('ord-print'), onPressed: () => printPdf(context, ref, (ps) => ps.unpickedList()), child: const Text('🖨️ 인쇄용 페이지(A4)')),
            const Muted('승인됐지만 아직 받지 않은 선물입니다. 학생 이름순. 수령 처리 때 추가 차감은 없습니다.'),
          ],
        ),
        const SizedBox(height: 6),
        if (rows == null)
          const LinearProgressIndicator()
        else
          CgTable(
            key: const Key('ord-unpicked'),
            columns: const ['학생', '학년', '선물', '수량', '수령 번호'],
            numeric: const {3},
            emptyText: '미수령 선물이 없습니다.',
            rows: [
              for (final r in rows) [r['student'], r['grade'], r['product'], r['qty'], r['code'] ?? '-'],
            ],
          ),
      ],
    );
  }
}
