/// 협찬·홍보 관리 (legacy admin.js promoTab(), 문구 그대로).
///
/// 전체 홍보 일괄 끄기 · 설정 내보내기/가져오기(zip) · 기본 표시 방식·행사 기본 정보(주최·주관·학원 로고) · 협찬사 목록(끌어서 순서,
/// 추가·수정·복제·켜기/끄기·보관, 로고 PNG/JPG/WebP 5MB, 노출 위치·기간·연결 상품) · 협찬 등급 · 노출 위치(슬롯) ·
/// 폭별 미리보기(휴대폰 화면 미리보기 + 앱 안 슬롯 요약) · 변경 이력·되돌리기 · 노출 통계·CSV.
/// 협찬사·등급·슬롯·문구는 모두 서버 데이터에서 온다 — 이 파일에는 협찬 콘텐츠가 없다(CLAUDE.md 1). 글자는 Text 로만.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../panels/phone_preview_panel.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/data_table.dart';
import '../widgets/file_pickers.dart';
import '../widgets/form_fields.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

typedef Json = Map<String, Object?>;
Json _m(Object? x) => x is Map ? x.cast<String, Object?>() : <String, Object?>{};
List<Json> _l(Object? x) => [for (final e in (x as List? ?? const [])) _m(e)];

class PromoScreen extends ConsumerStatefulWidget {
  const PromoScreen({super.key});
  @override
  ConsumerState<PromoScreen> createState() => _PromoScreenState();
}

class _PromoScreenState extends ConsumerState<PromoScreen> {
  Json? _d;
  List<Json> _history = const [];
  List<Json> _stats = const [];
  Json? _preview;
  int _gen = 0; // 다시 불러올 때마다 +1 → 입력칸 상자를 새로 만든다

  // 기본 정보 입력칸
  final Map<String, TextEditingController> _info = {};
  String _defaultMode = 'hidden';
  bool _statsOn = true;

  // 등급
  final List<(Object?, TextEditingController, bool)> _tiers = [];
  final _newTier = TextEditingController();

  // 슬롯 (key → enabled, max, per, rotate)
  final Map<String, (bool, TextEditingController, TextEditingController, TextEditingController)> _slots = {};

  ApiClient get _api => ref.read(apiClientProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _disposeInputs();
    _newTier.dispose();
    super.dispose();
  }

  void _disposeInputs() {
    for (final c in _info.values) {
      c.dispose();
    }
    _info.clear();
    for (final t in _tiers) {
      t.$2.dispose();
    }
    _tiers.clear();
    for (final s in _slots.values) {
      s.$2.dispose();
      s.$3.dispose();
      s.$4.dispose();
    }
    _slots.clear();
  }

  static const _infoKeys = ['event_name', 'host_text', 'organizer_text', 'academy_name', 'academy_text', 'recruit_text', 'celebrate_text'];

  Future<void> _load() async {
    final d = await _api.get('/api/admin/promo');
    if (!mounted || !d.ok) return;
    final st = _m(d['settings']);
    _disposeInputs();
    setState(() {
      _d = d.data;
      _gen++;
      for (final k in _infoKeys) {
        _info[k] = TextEditingController(text: '${st[k] ?? ''}');
      }
      _defaultMode = '${st['promo_default_mode'] ?? 'hidden'}';
      _statsOn = st['promo_stats_enabled'] == true || st['promo_stats_enabled'] == 1;
      for (final t in _l(d['tiers'])) {
        _tiers.add((t['id'], TextEditingController(text: '${t['name'] ?? ''}'), t['archived'] == true || t['archived'] == 1));
      }
      _newTier.clear();
      for (final s in _l(d['slots'])) {
        _slots['${s['key']}'] = (
          s['enabled'] == true || s['enabled'] == 1,
          TextEditingController(text: '${s['max_items'] ?? ''}'),
          TextEditingController(text: '${s['per_page'] ?? ''}'),
          TextEditingController(text: '${s['rotate_sec'] ?? ''}'),
        );
      }
    });
    _loadSide();
  }

  Future<void> _loadSide() async {
    final h = await _api.get('/api/admin/promo/history');
    final s = await _api.get('/api/admin/promo/stats');
    final p = await _api.get('/api/admin/promo/preview');
    if (!mounted) return;
    setState(() {
      if (h.ok) _history = _l(h['history']);
      if (s.ok) _stats = _l(s['stats']);
      if (p.ok) _preview = p.data;
    });
  }

  Future<void> _after(ApiResult r, [String? okMsg]) async {
    if (!mounted) return;
    if (await showResult(context, r, okMsg)) await _load();
  }

  // ------------------------------------------------------------ 동작

  Future<void> _toggleGlobal(bool off) async {
    if (!off && !await confirmDialog(context, message: '모든 학생 화면과 인쇄물의 홍보를 즉시 숨길까요?')) return;
    await _after(await _api.post('/api/admin/promo/settings', {'promo_global_off': !off}));
  }

  Future<void> _exportZip() async {
    final stamp = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    await saveDownloadWith(ref.read(filePickersProvider), _api, '/api/admin/promo/export.zip',
        suggestedName: 'promo_settings_${stamp.year}${two(stamp.month)}${two(stamp.day)}_${two(stamp.hour)}${two(stamp.minute)}.zip', types: [zipType]);
  }

  Future<void> _importZip() async {
    final f = await ref.read(filePickersProvider).pickFile(const [zipType], contentType: 'application/zip', maxBytes: 60 * 1024 * 1024);
    if (f == null || !mounted) return;
    if (!await confirmDialog(context, message: '가져오면 현재 협찬사는 삭제하지 않고 "보관" 처리되며, 파일의 협찬사·문구·로고·슬롯 설정이 적용됩니다. 계속할까요?')) return;
    await _after(await _api.upload('/api/admin/promo/import', file: f));
  }

  Future<void> _saveSettings() async {
    await _after(await _api.post('/api/admin/promo/settings', {
      'promo_default_mode': _defaultMode,
      for (final k in _infoKeys) k: _info[k]!.text,
      'promo_stats_enabled': _statsOn,
    }));
  }

  Future<void> _uploadSettingLogo(String which) async {
    final f = await ref.read(filePickersProvider).pickImage();
    if (f == null) return;
    await _after(await _api.upload('/api/admin/promo/settings/logo/$which', file: f));
  }

  Future<void> _sponsorAction(Json s, Map<String, Object?> body, [String? okMsg]) async =>
      _after(await _api.post('/api/admin/promo/sponsors/${s['id']}', body), okMsg);

  Future<void> _reorder(List<Json> live, int oldIndex, int newIndex) async {
    final ids = [for (final s in live) s['id']];
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    setState(() {
      // 바로 화면에 반영 (서버 저장 후 다시 불러옴)
      final all = _l(_d!['sponsors']);
      final byId = {for (final s in all) s['id']: s};
      _d = {
        ..._d!,
        'sponsors': [for (final id in ids) byId[id], ...all.where((s) => !ids.contains(s['id']))],
      };
    });
    await _after(await _api.post('/api/admin/promo/sponsors/order', {'ids': ids}), '노출 순서를 저장했습니다.');
  }

  Future<void> _saveTiers() async {
    final list = <Json>[
      for (final t in _tiers) {'id': t.$1, 'name': t.$2.text, 'archived': t.$3},
      if (_newTier.text.isNotEmpty) {'name': _newTier.text},
    ];
    await _after(await _api.post('/api/admin/promo/tiers', {'tiers': list}));
  }

  Future<void> _saveSlot(String key) async {
    final s = _slots[key]!;
    final r = await _api.post('/api/admin/promo/slots/$key', {
      'enabled': s.$1,
      'max_items': int.tryParse(s.$2.text) ?? 0,
      'per_page': int.tryParse(s.$3.text) ?? 0,
      'rotate_sec': int.tryParse(s.$4.text) ?? 0,
    });
    if (mounted && await showResult(context, r)) _loadSide();
  }

  Future<void> _restore(Json x) async {
    if (!await confirmDialog(context, message: '"${x['summary']}" 직후 상태로 되돌릴까요? 그 뒤에 추가된 협찬사는 삭제되지 않고 보관 처리됩니다.')) return;
    await _after(await _api.post('/api/admin/promo/history/${x['id']}/restore', {}));
  }

  Future<void> _edit(Json? s) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => SponsorEditDialog(data: _d!, sponsor: s, api: _api, pickers: ref.read(filePickersProvider)),
    );
    if (changed == true) await _load();
  }

  // ------------------------------------------------------------ 화면

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final st = _m(d['settings']);
    final globalOff = st['promo_global_off'] == true || st['promo_global_off'] == 1;
    final sponsors = _l(d['sponsors']);
    final live = [for (final s in sponsors) if (s['archived'] != true) s];
    final arch = [for (final s in sponsors) if (s['archived'] == true) s];
    final tierName = {for (final t in _l(d['tiers'])) t['id']: '${t['name']}'};
    final slotLabel = {for (final s in _l(d['slots'])) '${s['key']}': '${s['label']}'};
    return ListView(
      key: const Key('promo-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('협찬·홍보 관리'),
        Note.text(
          '협찬사가 0곳인 상태가 정상 기본 상태입니다. 여기서 저장하면 코드 수정·재빌드·서버 재시작 없이 학생 화면(새로고침·다음 화면 이동 시)과 인쇄물에 반영됩니다. '
          '협찬 내용이 바뀌어도 NFC 태그는 다시 기록할 필요가 없고, 인쇄물만 다시 출력하면 됩니다. 게임 플레이 화면에는 홍보가 표시되지 않습니다.',
        ),
        // 전체 홍보 일괄 끄기 + 내보내기/가져오기
        Panel(
          key: const Key('promo-global-panel'),
          children: [
            RowWrap(
              children: [
                FilledButton(
                  key: const Key('promo-global-toggle'),
                  style: FilledButton.styleFrom(
                    backgroundColor: globalOff ? null : Colors.red.shade700,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  ),
                  onPressed: () => _toggleGlobal(globalOff),
                  child: Text(globalOff ? '▶ 전체 홍보 다시 켜기' : '■ 전체 홍보 일괄 끄기', style: const TextStyle(fontSize: 16)),
                ),
                globalOff ? const StatusTag('현재 모든 홍보가 숨겨져 있습니다', kind: StatusTagKind.off) : const StatusTag('홍보 표시 중'),
                const SizedBox(width: 24),
                OutlinedButton.icon(key: const Key('promo-export'), onPressed: _exportZip, icon: const Icon(Icons.download), label: const Text('설정 전체 내보내기(zip)')),
                OutlinedButton.icon(key: const Key('promo-import'), onPressed: _importZip, icon: const Icon(Icons.upload_file), label: const Text('설정 가져오기(zip)')),
              ],
            ),
          ],
        ),
        _settingsPanel(d, st),
        _sponsorsPanel(live, tierName, slotLabel),
        if (arch.isNotEmpty)
          Panel(
            key: const Key('promo-archived'),
            children: [
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('보관된 협찬사 (${arch.length})'),
                children: [for (final s in arch) _sponsorRow(s, tierName, slotLabel, null)],
              ),
            ],
          ),
        _tiersPanel(),
        _slotsPanel(d),
        _previewPanel(d, slotLabel),
        Panel(
          key: const Key('promo-history'),
          title: '변경 이력 · 되돌리기',
          children: [
            CgTable(
              columns: const ['시각', '내용', ''],
              emptyText: '이력이 없습니다.',
              rows: [
                for (final x in _history.take(40))
                  [
                    fmtT(x['at'] as num?),
                    '${x['summary']}',
                    OutlinedButton(key: Key('promo-restore-${x['id']}'), onPressed: () => _restore(x), child: const Text('이 시점으로 되돌리기')),
                  ],
              ],
            ),
          ],
        ),
        Panel(
          key: const Key('promo-stats'),
          title: '노출 통계(집계)',
          trailing: OutlinedButton(
            key: const Key('promo-stats-csv'),
            onPressed: () => saveDownloadWith(ref.read(filePickersProvider), _api, '/api/admin/promo/stats.csv',
                suggestedName: 'promo_exposure_stats.csv', types: [csvType]),
            child: const Text('CSV(Excel) 내보내기'),
          ),
          children: [
            const Muted('학생 화면에 홍보가 제공된 횟수를 슬롯·협찬사별로만 집계합니다. 어떤 학생이 보았는지는 기록하지 않습니다.'),
            CgTable(
              columns: const ['위치', '협찬사', '횟수'],
              numeric: const {2},
              emptyText: '아직 집계가 없습니다.',
              rows: [for (final x in _stats) ['${x['slot']}', '${x['sponsor']}', '${x['count']}']],
            ),
          ],
        ),
      ],
    );
  }

  Widget _settingsPanel(Json d, Json st) {
    final modes = _m(d['default_modes']);
    final lim = _m(d['limits']);
    int max(String k) => (lim[k] as num?)?.toInt() ?? 60;
    const labels = {
      'event_name': '행사명',
      'host_text': '주최 표시 문구',
      'organizer_text': '주관·후원 표시 문구',
      'academy_name': '학원 이름',
      'academy_text': '학원 소개 문구',
      'recruit_text': '협찬사 모집 안내 문구',
      'celebrate_text': '행사 축하 문구',
    };
    Widget logoCtl(String which, Object? url, String label) => RowWrap(
      children: [
        Text('$label: ', style: const TextStyle(fontWeight: FontWeight.bold)),
        url != null && '$url'.isNotEmpty ? LogoThumb(api: _api, path: '$url') : const Muted('없음'),
        OutlinedButton(key: Key('promo-logo-$which'), onPressed: () => _uploadSettingLogo(which), child: const Text('업로드')),
        if (url != null && '$url'.isNotEmpty)
          OutlinedButton(
            key: Key('promo-logo-$which-del'),
            onPressed: () async => _after(await _api.upload('/api/admin/promo/settings/logo/$which', fields: const {'remove': '1'})),
            child: const Text('삭제'),
          ),
      ],
    );
    return Panel(
      key: ValueKey('promo-settings-$_gen'),
      title: '협찬사가 없을 때 기본 표시 방식 · 행사 기본 정보',
      children: [
        RowWrap(
          children: [
            const Text('활성 협찬사가 없는 홍보 위치에는: '),
            DropdownButton<String>(
              key: const Key('promo-default-mode'),
              value: modes.containsKey(_defaultMode) ? _defaultMode : null,
              items: [for (final e in modes.entries) DropdownMenuItem(value: e.key, child: Text('${e.value}'))],
              onChanged: (v) => setState(() => _defaultMode = v ?? _defaultMode),
            ),
            const Muted('(내용이 비어 있으면 자동으로 숨김 — 빈 상자나 깨진 이미지는 나오지 않습니다)'),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final k in _infoKeys)
              LimitedTextField(key: Key('promo-info-$k'), label: labels[k]!, controller: _info[k]!, maxLength: max(k), width: 300),
          ],
        ),
        const SizedBox(height: 6),
        logoCtl('host', st['host_logo_url'], '주최 로고'),
        const SizedBox(height: 4),
        logoCtl('organizer', st['organizer_logo_url'], '주관·후원 로고'),
        const SizedBox(height: 4),
        logoCtl('academy', st['academy_logo_url'], '학원 로고'),
        Row(
          children: [
            Checkbox(key: const Key('promo-stats-on'), value: _statsOn, onChanged: (v) => setState(() => _statsOn = v ?? false)),
            const Flexible(child: Text('노출 통계 집계(학생 개인별 기록 없이 슬롯·협찬사별 횟수만)')),
          ],
        ),
        FilledButton(key: const Key('promo-settings-save'), onPressed: _saveSettings, child: const Text('저장')),
      ],
    );
  }

  Widget _sponsorsPanel(List<Json> live, Map<Object?, String> tierName, Map<String, String> slotLabel) {
    return Panel(
      key: const Key('promo-sponsors'),
      title: '협찬사',
      trailing: FilledButton(key: const Key('promo-add-sponsor'), onPressed: () => _edit(null), child: const Text('+ 협찬사 추가')),
      children: [
        const Muted('⠿ 를 끌어 노출 순서 변경. 삭제 대신 보관합니다.'),
        _headerRow(),
        if (live.isEmpty)
          const Padding(padding: EdgeInsets.all(10), child: Muted('등록된 협찬사가 없습니다. (정상 기본 상태)'))
        else
          ReorderableListView(
            key: const Key('promo-sponsor-list'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (a, b) => _reorder(live, a, b),
            children: [for (var i = 0; i < live.length; i++) _sponsorRow(live[i], tierName, slotLabel, i)],
          ),
      ],
    );
  }

  static const _colW = [28.0, 170.0, 200.0, 90.0, 170.0, 150.0, 110.0];

  Widget _headerRow() {
    const heads = ['', '로고(밝은/어두운 배경)', '이름', '등급', '노출 위치', '기간', '상태', '관리'];
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < heads.length; i++)
            i < _colW.length
                ? SizedBox(width: _colW[i], child: Text(heads[i], style: const TextStyle(fontWeight: FontWeight.bold)))
                : Expanded(child: Text(heads[i], style: const TextStyle(fontWeight: FontWeight.bold))),
        ],
      ),
    );
  }

  Widget _sponsorRow(Json s, Map<Object?, String> tierName, Map<String, String> slotLabel, int? index) {
    final archived = s['archived'] == true;
    final active = s['active'] == true;
    final start = s['start_at'] as num?, end = s['end_at'] as num?;
    final period = '${start != null ? fmtT(start) : ''}${start != null || end != null ? ' ~ ' : '항상'}${end != null ? fmtT(end) : ''}';
    final slots = [for (final k in (s['slots'] as List? ?? const [])) slotLabel['$k'] ?? '$k'];
    final logo = s['logo_s'];
    return Container(
      key: ValueKey('sponsor-${s['id']}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: _colW[0],
            child: index == null
                ? null
                : ReorderableDragStartListener(
                    index: index,
                    child: const MouseRegion(cursor: SystemMouseCursors.grab, child: Text('⠿', style: TextStyle(fontSize: 20))),
                  ),
          ),
          SizedBox(
            width: _colW[1],
            child: logo != null && '$logo'.isNotEmpty
                ? Row(children: [LogoThumb(api: _api, path: '$logo'), const SizedBox(width: 4), LogoThumb(api: _api, path: '$logo', dark: true)])
                : const Muted('로고 없음(이름으로 표시)'),
          ),
          SizedBox(
            width: _colW[2],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 4,
                  children: [
                    Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (s['is_sample'] == true) const StatusTag('샘플', kind: StatusTagKind.warn),
                  ],
                ),
                if ('${s['short_text'] ?? ''}'.isNotEmpty) Muted('${s['short_text']}'),
              ],
            ),
          ),
          SizedBox(width: _colW[3], child: Text(tierName[s['tier_id']] ?? '-')),
          SizedBox(width: _colW[4], child: slots.isEmpty ? const Muted('없음') : Text(slots.join(', '), style: const TextStyle(fontSize: 12.5))),
          SizedBox(width: _colW[5], child: Text(period, style: const TextStyle(fontSize: 12.5))),
          SizedBox(
            width: _colW[6],
            child: Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                if (archived) const StatusTag('보관', kind: StatusTagKind.off) else StatusTag(active ? '활성' : '비활성', kind: active ? StatusTagKind.on : StatusTagKind.off),
                if (active && s['visible_now'] != true && !archived) const StatusTag('기간 외', kind: StatusTagKind.warn),
              ],
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: archived
                  ? [OutlinedButton(onPressed: () => _sponsorAction(s, {'archived': false}), child: const Text('보관 해제'))]
                  : [
                      active
                          ? OutlinedButton(key: Key('sponsor-toggle-${s['id']}'), onPressed: () => _sponsorAction(s, {'active': false}), child: const Text('끄기'))
                          : FilledButton(key: Key('sponsor-toggle-${s['id']}'), onPressed: () => _sponsorAction(s, {'active': true}), child: const Text('켜기')),
                      OutlinedButton(key: Key('sponsor-edit-${s['id']}'), onPressed: () => _edit(s), child: const Text('수정')),
                      OutlinedButton(
                        key: Key('sponsor-dup-${s['id']}'),
                        onPressed: () async => _after(await _api.post('/api/admin/promo/sponsors/${s['id']}/duplicate', {}), '복제했습니다(비활성).'),
                        child: const Text('복제'),
                      ),
                      OutlinedButton(
                        key: Key('sponsor-archive-${s['id']}'),
                        onPressed: () async {
                          if (await confirmDialog(context, message: '보관하면 화면에서 사라집니다. 연결된 상품·재고·교환 기록은 그대로 유지됩니다.')) {
                            await _sponsorAction(s, {'archived': true});
                          }
                        },
                        child: const Text('보관'),
                      ),
                    ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tiersPanel() {
    return Panel(
      key: ValueKey('promo-tiers-$_gen'),
      title: '협찬 등급 (명칭·개수 수정 가능)',
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < _tiers.length; i++)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFEEF2F6), borderRadius: BorderRadius.circular(8)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 120,
                      child: TextField(
                        key: Key('promo-tier-$i'),
                        controller: _tiers[i].$2,
                        maxLength: 20,
                        decoration: const InputDecoration(isDense: true, counterText: '', border: OutlineInputBorder()),
                      ),
                    ),
                    Checkbox(
                      value: _tiers[i].$3,
                      onChanged: (v) => setState(() => _tiers[i] = (_tiers[i].$1, _tiers[i].$2, v ?? false)),
                    ),
                    const Text('숨김', style: TextStyle(fontSize: 12.5)),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        RowWrap(
          children: [
            SizedBox(
              width: 140,
              child: TextField(
                key: const Key('promo-new-tier'),
                controller: _newTier,
                maxLength: 20,
                decoration: const InputDecoration(isDense: true, counterText: '', hintText: '새 등급 이름', border: OutlineInputBorder()),
              ),
            ),
            FilledButton(key: const Key('promo-tiers-save'), onPressed: _saveTiers, child: const Text('등급 저장')),
          ],
        ),
      ],
    );
  }

  Widget _slotsPanel(Json d) {
    return Panel(
      key: ValueKey('promo-slots-$_gen'),
      title: '홍보 노출 위치(슬롯)',
      children: [
        const Muted('슬롯은 고정 크기 상자이며 게임 버튼을 가리지 않습니다. 전면 팝업·자동 소리·외부 링크 이동은 사용하지 않습니다.'),
        CgTable(
          columns: const ['위치', '표시', '최대 표시 개수', '한 번에 보일 개수', '순환 간격(초, 0=순환 안 함)', ''],
          rows: [
            for (final s in _l(d['slots']))
              if (_slots['${s['key']}'] case final v?)
                [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${s['label']}'), Muted('${s['key']}')]),
                  Checkbox(
                    key: Key('slot-en-${s['key']}'),
                    value: v.$1,
                    onChanged: (x) => setState(() => _slots['${s['key']}'] = (x ?? false, v.$2, v.$3, v.$4)),
                  ),
                  NumberField(controller: v.$2, width: 70, fieldKey: Key('slot-max-${s['key']}')),
                  NumberField(controller: v.$3, width: 70, fieldKey: Key('slot-per-${s['key']}')),
                  NumberField(controller: v.$4, width: 70, fieldKey: Key('slot-rot-${s['key']}')),
                  OutlinedButton(key: Key('slot-save-${s['key']}'), onPressed: () => _saveSlot('${s['key']}'), child: const Text('저장')),
                ],
          ],
        ),
      ],
    );
  }

  Widget _previewPanel(Json d, Map<String, String> slotLabel) {
    final api = _api;
    final pv = _preview;
    const modeNames = {'hidden': '숨김', 'sponsors': '협찬사', 'academy': '학원 자체 홍보', 'recruit': '협찬사 모집 안내', 'celebrate': '행사 축하 문구'};
    return PhonePreviewPanel(
      path: '/static/admin/promo_preview.html',
      title: '스마트폰 화면 폭별 미리보기 (저장된 설정 기준, 통계에 집계되지 않음)',
      buttonLabel: '폭별 미리보기 열기 (320 · 375 · 430 px)',
      extra: [
        OutlinedButton(
          onPressed: () => openPrintPage(api, '/admin/print/tags', dataDir: ref.read(engineInfoProvider).dataDir, name: 'promo_tags'),
          child: const Text('인쇄물 미리보기'),
        ),
        OutlinedButton(key: const Key('promo-preview-refresh'), onPressed: _loadSide, child: const Text('미리보기 새로고침')),
        if (pv != null)
          CgTable(
            key: const Key('promo-preview-table'),
            columns: const ['위치', '지금 보이는 내용'],
            rows: [
              for (final e in _m(pv['slots']).entries)
                [
                  slotLabel[e.key] ?? e.key,
                  () {
                    final v = _m(e.value);
                    final mode = '${v['mode']}';
                    final items = [for (final it in _l(v['items'])) '${it['name'] ?? it['text'] ?? ''}'];
                    return '${modeNames[mode] ?? mode}${items.isNotEmpty ? ' — ${items.join(', ')}' : ''}';
                  }(),
                ],
            ],
          ),
      ],
    );
  }
}

/// 로고 작은 그림 (밝은/어두운 배경). /media/promo/… 를 앱 세션으로 받아 보여 준다.
class LogoThumb extends StatefulWidget {
  final ApiClient api;
  final String path;
  final bool dark;
  final double height;
  const LogoThumb({super.key, required this.api, required this.path, this.dark = false, this.height = 40});
  @override
  State<LogoThumb> createState() => _LogoThumbState();
}

class _LogoThumbState extends State<LogoThumb> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LogoThumb old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _load();
  }

  Future<void> _load() async {
    final d = await widget.api.download(widget.path);
    if (mounted && d.ok && d.contentType.startsWith('image/')) setState(() => _bytes = d.bytes);
  }

  @override
  Widget build(BuildContext context) => Container(
    width: widget.height * 2,
    height: widget.height,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: widget.dark ? const Color(0xFF263238) : Colors.white,
      border: Border.all(color: const Color(0xFFD0D5DD)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: _bytes == null ? null : Image.memory(_bytes!, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox()),
  );
}

/// 협찬사 추가·수정 창 (legacy editSponsor). 저장 후 로고를 골랐으면 이어서 올린다. 바뀌었으면 true.
class SponsorEditDialog extends StatefulWidget {
  final Json data;
  final Json? sponsor;
  final ApiClient api;
  final FilePickers pickers;
  const SponsorEditDialog({super.key, required this.data, required this.sponsor, required this.api, required this.pickers});
  @override
  State<SponsorEditDialog> createState() => _SponsorEditDialogState();
}

class _SponsorEditDialogState extends State<SponsorEditDialog> {
  late final Json s;
  late final Map<String, TextEditingController> f;
  Object? _tier;
  bool _showName = true, _active = false;
  num? _start, _end;
  final Set<String> _slots = {};
  final Set<Object?> _products = {};
  UploadFile? _logo;
  Object? _logoUrl;
  bool _busy = false;

  static const _fields = ['name', 'alt_text', 'short_text', 'long_text', 'memo', 'website'];

  @override
  void initState() {
    super.initState();
    s = widget.sponsor ?? const {};
    f = {for (final k in _fields) k: TextEditingController(text: '${s[k] ?? ''}')};
    _tier = s['tier_id'];
    _showName = widget.sponsor == null ? true : s['show_name'] == true;
    _active = s['active'] == true;
    _start = s['start_at'] as num?;
    _end = s['end_at'] as num?;
    _slots.addAll([for (final k in (s['slots'] as List? ?? const [])) '$k']);
    _products.addAll([for (final p in _l(s['products'])) p['id']]);
    _logoUrl = s['logo_s'];
  }

  @override
  void dispose() {
    for (final c in f.values) {
      c.dispose();
    }
    super.dispose();
  }

  int _lim(String k) => (_m(widget.data['limits'])[k] as num?)?.toInt() ?? 200;

  Future<num?> _pickDateTime(num? cur) async {
    final init = cur != null ? DateTime.fromMillisecondsSinceEpoch((cur * 1000).round()) : DateTime.now();
    final date = await showDatePicker(context: context, initialDate: init, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (date == null || !mounted) return cur;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(init));
    final dt = DateTime(date.year, date.month, date.day, time?.hour ?? 0, time?.minute ?? 0);
    return dt.millisecondsSinceEpoch / 1000;
  }

  Future<void> _pickLogo() async {
    final file = await widget.pickers.pickImage();
    if (file != null && mounted) setState(() => _logo = file);
  }

  Future<void> _removeLogo() async {
    if (!await confirmDialog(context, message: '로고를 삭제할까요?')) return;
    final r = await widget.api.post('/api/admin/promo/sponsors/${s['id']}', {'remove_logo': true});
    if (mounted && await showResult(context, r)) setState(() => _logoUrl = null);
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final body = {
      'name': f['name']!.text,
      'alt_text': f['alt_text']!.text,
      'short_text': f['short_text']!.text,
      'long_text': f['long_text']!.text,
      'memo': f['memo']!.text,
      'website': f['website']!.text,
      'tier_id': _tier,
      'show_name': _showName,
      'active': _active,
      'start_at': _start,
      'end_at': _end,
      'slots': [for (final sl in _l(widget.data['slots'])) if (_slots.contains('${sl['key']}')) '${sl['key']}'],
      'product_ids': [for (final p in _l(widget.data['products'])) if (_products.contains(p['id'])) p['id']],
    };
    final url = s['id'] != null ? '/api/admin/promo/sponsors/${s['id']}' : '/api/admin/promo/sponsors';
    final r = await widget.api.post(url, body);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _busy = false);
      await showErrorDialog(context, r.errorText);
      return;
    }
    final sid = s['id'] ?? r['id'];
    if (_logo != null) {
      final r2 = await widget.api.upload('/api/admin/promo/sponsors/$sid/logo', file: _logo);
      if (!mounted) return;
      setState(() => _busy = false);
      if (await showResult(context, r2) && mounted) Navigator.pop(context, true);
      return;
    }
    showToast('저장했습니다.');
    Navigator.pop(context, true);
  }

  Widget _h3(String t) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
  );

  Widget _chk(Key key, bool v, ValueChanged<bool> on, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Checkbox(key: key, value: v, onChanged: (x) => on(x ?? false)),
      Text(label),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final tiers = [for (final t in _l(widget.data['tiers'])) if (t['archived'] != true || t['id'] == s['tier_id']) t];
    final slots = _l(widget.data['slots']);
    final products = _l(widget.data['products']);
    Widget field(String k, String label, {bool multi = false}) =>
        LimitedTextField(key: Key('sp-$k'), label: label, controller: f[k]!, maxLength: _lim(k), multiline: multi, width: 330);
    return AlertDialog(
      key: const Key('sponsor-dialog'),
      title: Text(s['id'] != null ? '협찬사 수정' : '협찬사 추가'),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  field('name', '협찬사 이름 (화면 표시용)'),
                  field('alt_text', '로고 대체 텍스트 (이미지를 못 불러올 때)'),
                  field('short_text', '짧은 홍보 문구 (한 줄)'),
                  SizedBox(
                    width: 330,
                    child: Row(
                      children: [
                        const Text('협찬 등급 '),
                        Expanded(
                          child: DropdownButton<Object?>(
                            key: const Key('sp-tier'),
                            isExpanded: true,
                            value: tiers.any((t) => t['id'] == _tier) ? _tier : null,
                            items: [
                              const DropdownMenuItem<Object?>(value: null, child: Text('(등급 없음)')),
                              for (final t in tiers) DropdownMenuItem<Object?>(value: t['id'], child: Text('${t['name']}')),
                            ],
                            onChanged: (v) => setState(() => _tier = v),
                          ),
                        ),
                      ],
                    ),
                  ),
                  field('website', '웹사이트 (선택, 학생 화면에서는 기본 링크 비활성)'),
                  field('long_text', '긴 홍보 문구 (상세용)', multi: true),
                  field('memo', '내부 메모 (학생 화면에 표시 안 됨)', multi: true),
                ],
              ),
              _h3('로고 (PNG·JPG·WebP, 5MB 이하, SVG 불가, 투명 배경 권장)'),
              RowWrap(
                children: [
                  if (_logo != null) ...[
                    _MemThumb(bytes: _logo!.bytes),
                    _MemThumb(bytes: _logo!.bytes, dark: true),
                    Muted('새 로고: ${_logo!.filename} (저장할 때 올립니다)'),
                  ] else if (_logoUrl != null && '$_logoUrl'.isNotEmpty) ...[
                    LogoThumb(api: widget.api, path: '$_logoUrl', height: 56),
                    LogoThumb(api: widget.api, path: '$_logoUrl', height: 56, dark: true),
                  ] else
                    const Muted('로고 없음 — 이름이 글자로 표시됩니다.'),
                  OutlinedButton.icon(key: const Key('sp-logo-pick'), onPressed: _pickLogo, icon: const Icon(Icons.image_outlined), label: const Text('로고 파일 선택')),
                  if (s['id'] != null && _logoUrl != null && '$_logoUrl'.isNotEmpty)
                    OutlinedButton(key: const Key('sp-logo-remove'), onPressed: _removeLogo, child: const Text('로고 삭제')),
                ],
              ),
              Wrap(
                spacing: 16,
                children: [
                  _chk(const Key('sp-show-name'), _showName, (v) => setState(() => _showName = v), '로고 옆에 이름도 표시'),
                  _chk(const Key('sp-active'), _active, (v) => setState(() => _active = v), '활성화'),
                ],
              ),
              _h3('노출 위치 (복수 선택)'),
              Wrap(
                spacing: 6,
                children: [
                  for (final sl in slots)
                    _chk(
                      Key('sp-slot-${sl['key']}'),
                      _slots.contains('${sl['key']}'),
                      (v) => setState(() => v ? _slots.add('${sl['key']}') : _slots.remove('${sl['key']}')),
                      '${sl['label']}${sl['enabled'] == true || sl['enabled'] == 1 ? '' : ' (슬롯 꺼짐)'}',
                    ),
                ],
              ),
              _h3('노출 기간 (선택, 비우면 항상)'),
              RowWrap(
                children: [
                  const Text('시작'),
                  OutlinedButton(
                    key: const Key('sp-start'),
                    onPressed: () async {
                      final v = await _pickDateTime(_start);
                      setState(() => _start = v);
                    },
                    child: Text(_start != null ? fmtT(_start) : '날짜 선택'),
                  ),
                  if (_start != null) IconButton(tooltip: '시작 지우기', onPressed: () => setState(() => _start = null), icon: const Icon(Icons.clear)),
                  const Text('종료'),
                  OutlinedButton(
                    key: const Key('sp-end'),
                    onPressed: () async {
                      final v = await _pickDateTime(_end);
                      setState(() => _end = v);
                    },
                    child: Text(_end != null ? fmtT(_end) : '날짜 선택'),
                  ),
                  if (_end != null) IconButton(tooltip: '종료 지우기', onPressed: () => setState(() => _end = null), icon: const Icon(Icons.clear)),
                ],
              ),
              _h3('연결된 상점 상품 (선택)'),
              products.isEmpty
                  ? const Muted('등록된 상품이 없습니다.')
                  : Wrap(
                      spacing: 6,
                      children: [
                        for (final p in products)
                          _chk(
                            Key('sp-prod-${p['id']}'),
                            _products.contains(p['id']),
                            (v) => setState(() => v ? _products.add(p['id']) : _products.remove(p['id'])),
                            '${p['name']}',
                          ),
                      ],
                    ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('취소')),
        FilledButton(key: const Key('sp-save'), onPressed: _busy ? null : _save, child: const Text('저장')),
      ],
    );
  }
}

class _MemThumb extends StatelessWidget {
  final Uint8List bytes;
  final bool dark;
  const _MemThumb({required this.bytes, this.dark = false});
  @override
  Widget build(BuildContext context) => Container(
    width: 112,
    height: 56,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: dark ? const Color(0xFF263238) : Colors.white,
      border: Border.all(color: const Color(0xFFD0D5DD)),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox()),
  );
}
