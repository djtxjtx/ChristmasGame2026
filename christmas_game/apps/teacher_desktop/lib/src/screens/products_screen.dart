/// 선물 상품 관리 (legacy admin.js products()).
/// - 상품 표(사진·상품명·교환 가격·실제 재고·예약 재고·신청 가능·승인 누계·1인 제한·협찬) + 수정·활성화/비활성화
/// - 등록·수정 창: 상품명(30)·설명(200)·가격·재고·학생별 제한·표시 순서·사진(PNG/JPG/WebP 5MB, 삭제)·협찬사 연결
///   → multipart 한 번(`POST /api/admin/products[/<pid>]`, 사진은 `file`)
/// 재고는 교사 승인 때만 줄어든다(CLAUDE.md 8) — 이 화면은 숫자만 보여 준다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../state/providers.dart';
import '../widgets/data_table.dart';
import '../widgets/form_fields.dart';
import '../widgets/file_pickers.dart';
import '../widgets/image_pick.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class ProductsScreen extends ConsumerStatefulWidget {
  const ProductsScreen({super.key});
  @override
  ConsumerState<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends ConsumerState<ProductsScreen> {
  Map<String, Object?>? _d;
  String? _error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await ref.read(apiClientProvider).get('/api/admin/products');
    if (!mounted) return;
    setState(() {
      if (r.ok) {
        _d = r.data;
        _error = null;
      } else {
        _error = r.errorText;
      }
    });
  }

  List<Map<String, Object?>> _list(String k) => [for (final x in (_d?[k] as List? ?? const [])) (x as Map).cast<String, Object?>()];

  Future<void> _edit(Map<String, Object?>? p) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => ProductEditDialog(product: p, sponsors: _list('sponsors'), api: ref.read(apiClientProvider), pickers: ref.read(filePickersProvider)),
    );
    if (saved == true) await load();
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final products = _list('products');
    return ListView(
      key: const Key('products-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('선물 상품 관리'),
        if (_error != null) Note.text(_error!, red: true),
        Panel(
          children: [
            RowWrap(
              children: [FilledButton(key: const Key('product-new'), onPressed: _d == null ? null : () => _edit(null), child: const Text('+ 상품 등록'))],
            ),
          ],
        ),
        if (_d == null && _error == null) const LinearProgressIndicator(),
        if (_d != null)
          Panel(
            children: [
              CgTable(
                key: const Key('products-table'),
                columns: const ['사진', '상품명', '교환 가격', '실제 재고', '예약 재고', '신청 가능', '승인 누계', '1인 제한', '협찬', ''],
                numeric: const {2, 3, 4, 5, 6, 7},
                emptyText: '등록된 상품이 없습니다. [+ 상품 등록]을 누르세요.',
                rows: [
                  for (final p in products)
                    [
                      ProductThumb(api: api, url: p['image'] as String?),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${p['name']}',
                            key: Key('product-row-${p['id']}'),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          if (p['active'] != true) const StatusTag('비활성', kind: StatusTagKind.off),
                        ],
                      ),
                      '${p['price']}',
                      '${p['stock']}',
                      '${p['reserved']}',
                      '${((p['stock'] as num?) ?? 0) - ((p['reserved'] as num?) ?? 0)}',
                      '${p['approved']}',
                      ((p['per_student_limit'] as num?) ?? 0) > 0 ? '${p['per_student_limit']}' : '무제한',
                      p['sponsor_name'] == null
                          ? const Text('-')
                          : Wrap(
                              spacing: 4,
                              children: [
                                Text('${p['sponsor_name']}'),
                                p['show_sponsor'] == true ? const StatusTag('표시') : const StatusTag('숨김', kind: StatusTagKind.off),
                                if (p['sponsor_visible'] != true) const StatusTag('협찬사 비활성', kind: StatusTagKind.warn),
                              ],
                            ),
                      Wrap(
                        spacing: 6,
                        children: [
                          OutlinedButton(key: Key('product-edit-${p['id']}'), onPressed: () => _edit(p), child: const Text('수정')),
                          OutlinedButton(
                            key: Key('product-active-${p['id']}'),
                            onPressed: () async {
                              final r = await api.post('/api/admin/products/${p['id']}', {'active': p['active'] != true});
                              if (!context.mounted) return;
                              await showResult(context, r);
                              await load();
                            },
                            child: Text(p['active'] == true ? '비활성화' : '활성화'),
                          ),
                        ],
                      ),
                    ],
                ],
              ),
            ],
          ),
      ],
    );
  }
}

/// 서버 /media/… 그림 작은 미리보기 (공개 주소라 세션 없이 받는다). 없으면 🎁.
class ProductThumb extends StatelessWidget {
  final ApiClient api;
  final String? url;
  final double size;
  const ProductThumb({super.key, required this.api, required this.url, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final u = url;
    if (u == null || u.isEmpty) {
      return SizedBox(
        width: size,
        child: const Text('🎁', style: TextStyle(fontSize: 24)),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: Image.network(
        u.startsWith('/') ? '${api.baseUrl}$u' : u,
        fit: BoxFit.contain,
        errorBuilder: (c, e, s) => const Text('🎁', style: TextStyle(fontSize: 24)),
      ),
    );
  }
}

/// 상품 등록·수정 창 (legacy editProduct). 저장하면 true.
class ProductEditDialog extends StatefulWidget {
  final Map<String, Object?>? product;
  final List<Map<String, Object?>> sponsors;
  final ApiClient api;
  final FilePickers pickers;
  const ProductEditDialog({super.key, required this.product, required this.sponsors, required this.api, this.pickers = const FilePickers()});

  @override
  State<ProductEditDialog> createState() => _ProductEditDialogState();
}

class _ProductEditDialogState extends State<ProductEditDialog> {
  late final Map<String, Object?> p;
  late final TextEditingController _name, _desc, _price, _stock, _limit, _order;
  Object? _sponsor;
  bool _show = false;
  bool _removeImage = false;
  UploadFile? _file;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    p =
        widget.product ??
        {
          'name': '',
          'description': '',
          'price': 50,
          'stock': 10,
          'per_student_limit': 1,
          'active': true,
          'sponsor_id': null,
          'show_sponsor': false,
          'sort_order': 0,
        };
    _name = TextEditingController(text: '${p['name'] ?? ''}');
    _desc = TextEditingController(text: '${p['description'] ?? ''}');
    _price = TextEditingController(text: '${p['price'] ?? 0}');
    _stock = TextEditingController(text: '${p['stock'] ?? 0}');
    _limit = TextEditingController(text: '${p['per_student_limit'] ?? 0}');
    _order = TextEditingController(text: '${p['sort_order'] ?? 0}');
    _sponsor = p['sponsor_id'];
    _show = p['show_sponsor'] == true;
  }

  @override
  void dispose() {
    for (final c in [_name, _desc, _price, _stock, _limit, _order]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await pickCheckedImage(widget.pickers);
    if (f == null || !mounted) return;
    setState(() {
      _file = f;
      _removeImage = false;
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final fields = {
      'name': _name.text,
      'description': _desc.text,
      'price': _price.text,
      'stock': _stock.text,
      'per_student_limit': _limit.text,
      'sort_order': _order.text,
      'sponsor_id': _sponsor == null ? '' : '$_sponsor',
      'show_sponsor': _show ? '1' : '0',
      if (_removeImage && _file == null) 'remove_image': '1',
    };
    final id = p['id'];
    final r = await widget.api.upload(id != null ? '/api/admin/products/$id' : '/api/admin/products', file: _file, fields: fields);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await showResult(context, r) && mounted) Navigator.pop(context, true);
  }

  Widget _num(String label, TextEditingController c, String key) => SizedBox(
    width: 200,
    child: TextField(
      key: Key(key),
      controller: c,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final sponsors = [
      for (final s in widget.sponsors)
        if (s['archived'] != true || s['id'] == p['sponsor_id']) s,
    ];
    final hasImage = p['image'] != null && !_removeImage;
    return AlertDialog(
      key: const Key('product-dialog'),
      title: Text(p['id'] != null ? '상품 수정' : '상품 등록'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LimitedTextField(key: const Key('product-name'), label: '상품명', controller: _name, maxLength: 30),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _num('교환 가격(코인)', _price, 'product-price'),
                  _num('재고', _stock, 'product-stock'),
                  _num('학생별 교환 수량 제한 (0=무제한)', _limit, 'product-limit'),
                  _num('표시 순서', _order, 'product-order'),
                ],
              ),
              const SizedBox(height: 12),
              const Text('상품 사진 (PNG·JPG·WebP, 5MB 이하)', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              RowWrap(
                children: [
                  if (_file != null)
                    Image.memory(_file!.bytes, width: 56, height: 56, fit: BoxFit.contain, errorBuilder: (c, e, s) => const Icon(Icons.image))
                  else if (hasImage)
                    ProductThumb(api: widget.api, url: p['image'] as String?, size: 56)
                  else
                    const Text('🎁', style: TextStyle(fontSize: 28)),
                  OutlinedButton.icon(key: const Key('product-photo'), onPressed: _pick, icon: const Icon(Icons.upload), label: const Text('사진 고르기…')),
                  if (_file != null) Text(_file!.filename, key: const Key('product-photo-name')),
                  if (_file != null) TextButton(onPressed: () => setState(() => _file = null), child: const Text('고른 사진 취소')),
                  if (_file == null && hasImage) TextButton(onPressed: () => setState(() => _removeImage = true), child: const Text('사진 삭제')),
                  if (_removeImage) const Muted('저장하면 사진을 지웁니다.'),
                ],
              ),
              const SizedBox(height: 12),
              RowWrap(
                children: [
                  const Text('협찬사 연결(선택)'),
                  DropdownButton<Object?>(
                    value: sponsors.any((s) => s['id'] == _sponsor) ? _sponsor : null,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('(협찬 연결 없음)')),
                      for (final s in sponsors) DropdownMenuItem(value: s['id'], child: Text('${s['name']}${s['active'] == true ? '' : ' (비활성)'}')),
                    ],
                    onChanged: (v) => setState(() => _sponsor = v),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(value: _show, onChanged: (v) => setState(() => _show = v == true)),
                      const Text('상품 카드에 "OO 협찬" 표시'),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LimitedTextField(key: const Key('product-desc'), label: '설명(선택)', controller: _desc, maxLength: 200, multiline: true),
              const Muted('협찬 연결은 교환 가격·재고·교사 승인 정책에 영향을 주지 않습니다.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('취소')),
        FilledButton(key: const Key('product-save'), onPressed: _busy ? null : _save, child: const Text('저장')),
      ],
    );
  }
}
