/// 상품 교환 승인 · 수령 (legacy admin.js orders() → admin_orders.js v3.6 render()).
/// 하위 메뉴: [교환 승인] (필터·일괄 선택·선택 승인/거절·건별 승인/거절/수령 완료) · [수령 처리] (PickupPanel) · [미수령 목록] (인쇄)
/// - 신청 = 예약만. 승인할 때만 코인·재고 차감. 거절·수령은 추가 차감 없음. **자동 승인 없음** (CLAUDE.md 8).
/// - [선택 승인]은 바로 처리하지 않고 확인 창(승인 건수·차감 코인 합계·상품별 차감 수량·남는 재고, 먼저 신청한 순서로 계산)을 먼저 띄운다.
/// - 처리 결과(승인 n건 / 실패 n건 + 건별 사유)는 결과 상자에 남긴다. 처리 후 adminBadgesProvider.pollOrders() 로 메뉴 배지 갱신.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/pickup_panel.dart';
import '../panels/unpicked_panel.dart';
import '../state/providers.dart';
import '../util/ko_format.dart';
import '../widgets/data_table.dart';
import '../widgets/form_fields.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';
import '../widgets/toast.dart';

const _labels = {'pending': '승인 대기', 'approved': '승인됨(미수령)', 'delivered': '수령 완료', 'rejected': '거절', 'cancelled': '학생 취소'};
const _statusOptions = [
  ('pending', '승인 대기'),
  ('approved', '승인됨(미수령)'),
  ('delivered', '수령 완료'),
  ('rejected', '거절'),
  ('cancelled', '학생 취소'),
  ('', '전체'),
];

/// 화면을 옮겨 다녀도 유지 (legacy 모듈 변수 state + sessionStorage xmas_ord_sub)
class _OrdState {
  String sub = 'approve';
  String status = 'pending';
  String product = '';
  String band = '';
  String q = '';
  final Set<int> selected = {};
  Map<String, Object?>? last;
}

final _st = _OrdState();

List<Map<String, Object?>> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});
  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> with PollingMixin {
  Map<String, Object?>? _d;
  int _unpicked = 0;
  bool _dialogOpen = false;
  bool _busy = false;
  final _name = TextEditingController(text: _st.q);
  Timer? _qTimer;

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 5), () async {
      if (_st.sub == 'approve' && !_dialogOpen) await load();
    });
  }

  @override
  void dispose() {
    _qTimer?.cancel();
    _name.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final qs =
        '?status=${Uri.encodeQueryComponent(_st.status)}&product_id=${Uri.encodeQueryComponent(_st.product)}'
        '&band=${Uri.encodeQueryComponent(_st.band)}&q=${Uri.encodeQueryComponent(_st.q)}';
    final d = await ref.read(apiClientProvider).get('/api/admin/order_batch/list$qs');
    if (!mounted || !d.ok) return;
    final rows = _maps(d['orders']);
    final pendingIds = {for (final o in rows) if (o['status'] == 'pending') (o['id'] as num).toInt()};
    setState(() {
      _d = d.data;
      _unpicked = (d['unpicked'] as num?)?.toInt() ?? 0;
      _st.selected.removeWhere((id) => !pendingIds.contains(id)); // 처리된 건 선택 해제
    });
  }

  void _badge() => ref.read(adminBadgesProvider.notifier).pollOrders();

  void _setSub(String k) => setState(() {
    _st.sub = k;
    if (k == 'approve') load();
  });

  // ------------------------------------------------------------ 건별
  Future<void> _approveOne(int id) async {
    setState(() => _busy = true);
    final r = await ref.read(apiClientProvider).post('/api/admin/orders/$id/approve');
    if (!mounted) return;
    setState(() => _busy = false);
    await showResult(context, r);
    await load();
    _badge();
  }

  Future<void> _deliverOne(int id) async {
    final r = await ref.read(apiClientProvider).post('/api/admin/orders/$id/deliver');
    if (!mounted) return;
    await showResult(context, r);
    await load();
  }

  // ------------------------------------------------------------ 일괄
  Future<void> _confirmApprove() async {
    final ids = _st.selected.toList();
    if (ids.isEmpty) return;
    final api = ref.read(apiClientProvider);
    setState(() => _busy = true);
    final pv = await api.post('/api/admin/order_batch/preview', {'ids': ids});
    if (!mounted) return;
    setState(() => _busy = false);
    if (!pv.ok) {
      await showResult(context, pv);
      return;
    }
    _dialogOpen = true;
    final go = await showDialog<bool>(context: context, builder: (c) => _ApprovePreviewDialog(pv: pv.data));
    _dialogOpen = false;
    if (go != true || !mounted) return;
    final r = await api.post('/api/admin/order_batch/approve', {'ids': ids});
    if (!mounted) return;
    if (!r.ok) {
      await showResult(context, r);
      return;
    }
    showToast(r.message ?? '');
    setState(() {
      _st.last = r.data;
      _st.selected.clear();
    });
    await load();
    _badge();
  }

  Future<void> _confirmReject() async {
    final ids = _st.selected.toList();
    if (ids.isEmpty) return;
    final d = _d ?? const {};
    _dialogOpen = true;
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => _RejectDialog(count: ids.length, presets: [for (final p in (d['presets'] as List? ?? const [])) '$p'], max: (d['reason_max'] as num?)?.toInt() ?? 60),
    );
    _dialogOpen = false;
    if (reason == null || !mounted) return;
    final r = await ref.read(apiClientProvider).post('/api/admin/order_batch/reject', {'ids': ids, 'reason': reason});
    if (!mounted) return;
    if (!r.ok) {
      await showResult(context, r);
      return;
    }
    showToast(r.message ?? '');
    setState(() {
      _st.last = r.data;
      _st.selected.clear();
    });
    await load();
    _badge();
  }

  // ------------------------------------------------------------ 화면
  @override
  Widget build(BuildContext context) {
    final subs = [('approve', '교환 승인'), ('pickup', '수령 처리'), ('unpicked', '미수령 목록')];
    return ListView(
      key: const Key('orders-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('상품 교환 승인 · 수령'),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SegmentedButton<String>(
            key: const Key('ord-sub'),
            showSelectedIcon: false,
            segments: [
              for (final s in subs)
                ButtonSegment(
                  value: s.$1,
                  label: s.$1 == 'unpicked' && _unpicked > 0
                      ? Badge(key: const Key('ord-unpicked-badge'), label: Text('$_unpicked'), offset: const Offset(14, -6), child: Text(s.$2))
                      : Text(s.$2, key: Key('ord-sub-${s.$1}')),
                ),
            ],
            selected: {_st.sub},
            onSelectionChanged: (v) => _setSub(v.first),
          ),
        ),
        ...switch (_st.sub) {
          'pickup' => [
            PickupPanel(onChange: (n) => setState(() => _unpicked = n)),
          ],
          'unpicked' => [UnpickedPanel(onCount: (n) => setState(() => _unpicked = n))],
          _ => _approveView(context),
        },
      ],
    );
  }

  List<Widget> _approveView(BuildContext context) {
    final d = _d;
    final rows = d == null ? const <Map<String, Object?>>[] : _maps(d['orders']);
    final products = d == null ? const <Map<String, Object?>>[] : _maps(d['products']);
    final bands = d == null ? const <Map<String, Object?>>[] : _maps(d['bands']);
    final n = _st.selected.length;
    final anyPending = rows.any((o) => o['status'] == 'pending');
    // 선택지에 없는 값이면 '' (legacy fill())
    final prodItems = [('', '모든 상품'), for (final p in products) ('${p['id']}', '${p['name']} (재고 ${p['stock']})')];
    final bandItems = [
      ('', '모든 학년대'),
      for (final b in bands) ('${b['key']}', '${b['name']} (${(b['grades'] as List? ?? const []).join('·')})'),
      ('_none', '학년대 없음'),
    ];
    if (d != null && !prodItems.any((x) => x.$1 == _st.product)) _st.product = '';
    if (d != null && !bandItems.any((x) => x.$1 == _st.band)) _st.band = '';

    DropdownButton<String> dd(Key key, String value, List<(String, String)> items, void Function(String) on) => DropdownButton<String>(
      key: key,
      value: items.any((x) => x.$1 == value) ? value : items.first.$1,
      items: [for (final x in items) DropdownMenuItem(value: x.$1, child: Text(x.$2))],
      onChanged: (v) => on(v ?? ''),
    );

    return [
      Note.text('학생이 신청하면 코인과 재고는 "예약"만 됩니다. 승인할 때만 실제 코인·재고가 차감되고, 거절하면 차감되지 않습니다. 수령 처리 때도 추가 차감은 없습니다. 랭킹(누적 획득 코인)은 교환으로 줄지 않습니다. 자동 승인은 없습니다.'),
      if (d != null && d['shop_open'] != true)
        Note.text('교환 신청이 마감되었습니다. 새 신청은 받지 않지만 승인·거절·수령 처리는 계속할 수 있습니다.', key: const Key('ord-closed'), red: true),
      Panel(
        children: [
          RowWrap(
            children: [
              const Text('보기: '),
              dd(const Key('ord-f-status'), _st.status, _statusOptions, (v) {
                setState(() {
                  _st.status = v;
                  _st.selected.clear();
                });
                load();
              }),
              dd(const Key('ord-f-product'), _st.product, prodItems, (v) {
                setState(() => _st.product = v);
                load();
              }),
              dd(const Key('ord-f-band'), _st.band, bandItems, (v) {
                setState(() => _st.band = v);
                load();
              }),
              SizedBox(
                width: 180,
                child: TextField(
                  key: const Key('ord-f-name'),
                  controller: _name,
                  maxLength: 20,
                  decoration: const InputDecoration(hintText: '학생 이름 검색', isDense: true, counterText: '', border: OutlineInputBorder()),
                  onChanged: (v) {
                    _qTimer?.cancel();
                    _qTimer = Timer(const Duration(milliseconds: 250), () {
                      _st.q = v.trim();
                      load();
                    });
                  },
                ),
              ),
            ],
          ),
        ],
      ),
      Panel(
        children: [
          Row(
            children: [
              OutlinedButton(
                key: const Key('ord-select-all'),
                onPressed: anyPending
                    ? () => setState(() {
                        for (final o in rows) {
                          if (o['status'] == 'pending') _st.selected.add((o['id'] as num).toInt());
                        }
                      })
                    : null,
                child: const Text('대기 중 전체 선택'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(onPressed: () => setState(_st.selected.clear), child: const Text('선택 해제')),
              const SizedBox(width: 12),
              Text('선택 $n건', key: const Key('ord-sel-n'), style: const TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              FilledButton(key: const Key('ord-approve-sel'), onPressed: n == 0 || _busy ? null : _confirmApprove, child: const Text('선택 승인')),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('ord-reject-sel'),
                style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
                onPressed: n == 0 || _busy ? null : _confirmReject,
                child: const Text('선택 거절'),
              ),
            ],
          ),
        ],
      ),
      if (_st.last != null) _resultBox(_st.last!),
      Panel(
        children: [
          if (d == null)
            const LinearProgressIndicator()
          else
            CgTable(
              key: const Key('ord-table'),
              columns: const ['', '번호', '신청 시각', '학생', '상품', '코인', '상태', '처리'],
              numeric: const {5},
              emptyText: '해당하는 신청이 없습니다.',
              rowKeys: [for (final o in rows) Key('ord-row-${o['id']}')],
              rows: [for (final o in rows) _row(o)],
            ),
        ],
      ),
    ];
  }

  List<Object?> _row(Map<String, Object?> o) {
    final id = (o['id'] as num).toInt();
    final status = '${o['status']}';
    final pending = status == 'pending';
    final kind = pending
        ? StatusTagKind.warn
        : (status == 'approved' || status == 'delivered')
        ? StatusTagKind.on
        : StatusTagKind.off;
    final qty = (o['qty'] as num?) ?? 0, price = (o['price_each'] as num?) ?? 0;
    final balance = ((o['coins_earned'] as num?) ?? 0) - ((o['coins_spent'] as num?) ?? 0);
    return [
      pending
          ? Checkbox(
              key: Key('ord-chk-$id'),
              value: _st.selected.contains(id),
              onChanged: (v) => setState(() => v == true ? _st.selected.add(id) : _st.selected.remove(id)),
            )
          : '',
      '#$id',
      fmtT(o['created_at'] as num?),
      '${o['student']} (${o['grade']})',
      '${o['product']} × $qty',
      '${qty * price}',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusTag(_labels[status] ?? status, kind: kind),
          if (pending) Muted('보유 $balance · 재고 ${o['stock']}'),
          if (pending && '${o['fail_label'] ?? ''}'.isNotEmpty)
            Text('지난 승인 실패: ${o['fail_label']}', style: const TextStyle(color: Color(0xFFB71C1C), fontSize: 12.5, fontWeight: FontWeight.bold)),
          if (status == 'approved' && o['pickup_code'] != null)
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: '수령 번호 '),
                  TextSpan(text: '${o['pickup_code']}', style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 2)),
                ],
              ),
              style: const TextStyle(fontSize: 12.5),
            ),
          if (status == 'rejected' && '${o['reject_reason'] ?? ''}'.isNotEmpty) Muted('사유: ${o['reject_reason']}'),
        ],
      ),
      if (pending)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(key: Key('ord-approve-$id'), onPressed: _busy ? null : () => _approveOne(id), child: const Text('승인')),
            const SizedBox(width: 6),
            OutlinedButton(
              key: Key('ord-reject-$id'),
              onPressed: () {
                setState(() {
                  _st.selected
                    ..clear()
                    ..add(id);
                });
                _confirmReject();
              },
              child: const Text('거절'),
            ),
          ],
        )
      else if (status == 'approved')
        OutlinedButton(key: Key('ord-deliver-$id'), onPressed: () => _deliverOne(id), child: const Text('수령 완료'))
      else
        '',
    ];
  }

  Widget _resultBox(Map<String, Object?> r) {
    final fails = _maps(r['fails']);
    return Panel(
      key: const Key('ord-result'),
      color: const Color(0xFFF3FBF5),
      children: [
        Text('${r['message'] ?? ''}', key: const Key('ord-result-text'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        for (final f in fails)
          Text(
            '#${f['id']} — ${f['label']}${'${f['message'] ?? ''}'.isNotEmpty ? ' (${f['message']})' : ''}${f['kind'] == 'done' ? '' : ' · 승인 대기로 남겨 두었습니다'}',
            style: const TextStyle(fontSize: 13),
          ),
        const SizedBox(height: 6),
        OutlinedButton(onPressed: () => setState(() => _st.last = null), child: const Text('닫기')),
      ],
    );
  }
}

/// 선택 승인 확인 창 (legacy #ord-preview): 승인 건수·차감 코인 합계·상품별 차감 수량·남는 재고 + 승인되지 않을 신청.
class _ApprovePreviewDialog extends StatefulWidget {
  final Map<String, Object?> pv;
  const _ApprovePreviewDialog({required this.pv});
  @override
  State<_ApprovePreviewDialog> createState() => _ApprovePreviewDialogState();
}

class _ApprovePreviewDialogState extends State<_ApprovePreviewDialog> {
  bool _going = false;

  @override
  Widget build(BuildContext context) {
    final pv = widget.pv;
    final count = (pv['count'] as num?)?.toInt() ?? 0;
    final fails = _maps(pv['fails']);
    return AlertDialog(
      key: const Key('ord-preview'),
      title: const Text('선택 승인 확인'),
      content: SizedBox(
        width: 620, // CgTable(LayoutBuilder) 은 AlertDialog 의 IntrinsicWidth 계산을 못 하므로 폭을 고정
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  style: const TextStyle(fontSize: 18),
                  children: [
                    const TextSpan(text: '승인할 신청 '),
                    TextSpan(text: '$count', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const TextSpan(text: '건 · 차감될 코인 합계 '),
                    TextSpan(text: '${pv['coins']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ],
                ),
                key: const Key('pv-summary'),
              ),
              const SizedBox(height: 10),
              CgTable(
                columns: const ['상품', '차감 수량', '현재 재고', '승인 후 남는 재고'],
                numeric: const {1, 2, 3},
                rows: [
                  for (final p in _maps(pv['products'])) [p['name'], p['deduct'], p['stock_before'], p['stock_after']],
                ],
              ),
              const SizedBox(height: 10),
              if (fails.isNotEmpty)
                Note(
                  red: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('승인되지 않을 신청 ${fails.length}건 (먼저 신청한 순서로 재고·코인을 계산)', style: const TextStyle(fontWeight: FontWeight.bold)),
                      for (final f in fails) Text('#${f['id']} ${f['student']} · ${f['product']} — ${f['label']}', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              const Muted('신청마다 따로 처리합니다. 처리 중 재고·코인이 바뀌면 일부가 실패할 수 있고, 실패한 신청은 승인 대기로 남습니다.'),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          key: const Key('ord-confirm-approve'),
          onPressed: count == 0 || _going
              ? null
              : () {
                  setState(() => _going = true);
                  Navigator.pop(context, true);
                },
          child: Text('$count건 승인하기'),
        ),
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('취소')),
      ],
    );
  }
}

/// 선택 거절 창: 자주 쓰는 사유 버튼 + 사유 입력(서버 reason_max 자). 거절하기 → 사유(빈 칸 가능), 취소 → null.
class _RejectDialog extends StatefulWidget {
  final int count;
  final List<String> presets;
  final int max;
  const _RejectDialog({required this.count, required this.presets, required this.max});
  @override
  State<_RejectDialog> createState() => _RejectDialogState();
}

class _RejectDialogState extends State<_RejectDialog> {
  final _ctl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('ord-reject-dialog'),
      title: Text('선택 거절 (${widget.count}건)'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('거절하면 코인·재고는 차감되지 않고 예약만 풀립니다. 사유는 학생 알림과 [내 선물]에 보입니다.'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in widget.presets)
                  ChoiceChip(
                    label: Text(p),
                    selected: _ctl.text == p,
                    onSelected: (_) => setState(() => _ctl.text = p),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LimitedTextField(
              key: const Key('ord-reject-reason'),
              label: '거절 사유',
              hint: '학생에게 보일 거절 사유(선택, ${widget.max}자 이하)',
              controller: _ctl,
              maxLength: widget.max,
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const Key('ord-confirm-reject'),
          style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
          onPressed: () => Navigator.pop(context, _ctl.text),
          child: Text('${widget.count}건 거절하기'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
      ],
    );
  }
}
