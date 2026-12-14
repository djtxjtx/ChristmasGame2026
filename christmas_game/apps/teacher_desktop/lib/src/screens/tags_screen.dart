/// NFC 태그 관리 (legacy admin.js tags() + admin_tagsetup.js tagsPanel() v3.8 + admin_treasure.js tagsPanel() v3.7).
/// - 📱 휴대폰 한 대로 태그 등록하기: 등록 도우미 QR(토큰, 30분, 휴대폰 1대)·새로 만들기·도우미 끝내기, 진행률(3초),
///   재기록 필요 경고, 태그 기록 순서표·번호 스티커 인쇄, 업체 기록 주문용 CSV, 자주 쓰는 설치 장소
/// - 태그 표: 코드·이름·연결(게임/현실 게임/회원가입/상점, 미지정 카드 지정)·설치 장소·활성·URL·QR·기록 확인됨(시각, v3.8)·통계·저장·토큰 필수
///   + [재기록 필요만 보기] 거르기, 태그 추가, 태그 안내 카드·QR 인쇄, URL 목록 CSV, 전체 URL 복사
/// - 🎁 숨은 보물 태그 (만들기·수정·랭킹 포함)
/// 태그 URL 에는 태그 코드만(CLAUDE.md 6) — URL 은 서버가 만든다.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../print/print_preview.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../util/ko_format.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/data_table.dart';
import '../widgets/emoji_atlas.dart';
import '../widgets/file_pickers.dart';
import '../widgets/image_upload.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';
import '../widgets/toast.dart';

typedef Json = Map<String, Object?>;

List<Json> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

/// 예비 경로: 서버 HTML 인쇄 페이지를 브라우저로 연다(기본은 PDF 미리보기 `printPdf`).
Future<void> _openHtml(WidgetRef ref, String path, String name) =>
    openPrintPage(ref.read(apiClientProvider), path, dataDir: ref.read(engineInfoProvider).dataDir, name: name);

Future<void> _copy(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  showToast('복사했습니다: ${text.length > 80 ? '${text.substring(0, 80)}…' : text}');
}

class TagsScreen extends ConsumerStatefulWidget {
  const TagsScreen({super.key});
  @override
  ConsumerState<TagsScreen> createState() => _TagsScreenState();
}

/// 표 한 줄의 입력 상태
class _TagEdit {
  final TextEditingController name, loc;
  String? target; // GAME/REAL 연결 대상(게임 ID 또는 활동 ID 문자열)
  String newKind = 'GAME'; // 미지정 카드 종류
  _TagEdit(Json t) : name = TextEditingController(text: '${t['name'] ?? ''}'), loc = TextEditingController(text: '${t['location'] ?? ''}') {
    target = t['game_id']?.toString();
  }
  void dispose() {
    name.dispose();
    loc.dispose();
  }
}

class _TagsScreenState extends ConsumerState<TagsScreen> {
  Json? _d;
  List<Json> _games = [];
  String? _error;
  bool _rewriteOnly = false;
  final Map<String, _TagEdit> _edits = {};
  // 추가 줄
  final _code = TextEditingController();
  final _name = TextEditingController();
  String _kind = 'GAME';
  String? _target;

  ApiClient get _api => ref.read(apiClientProvider);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final e in _edits.values) {
      e.dispose();
    }
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final t = await _api.get('/api/admin/tags');
    final g = await _api.get('/api/admin/games');
    if (!mounted) return;
    setState(() {
      if (!t.ok || !g.ok) {
        _error = (t.ok ? g : t).errorText;
        return;
      }
      _error = null;
      _d = t.data;
      _games = [
        for (final x in _maps(g['games']))
          if (x['archived'] != true) x,
      ];
      for (final e in _edits.values) {
        e.dispose();
      }
      _edits
        ..clear()
        ..addAll({for (final x in _maps(t['tags'])) '${x['code']}': _TagEdit(x)});
    });
  }

  List<Json> get _activities => _maps(_d?['activities']);

  Widget _gameSelect(String? value, ValueChanged<String?> onChanged, {Key? key}) => DropdownButton<String?>(
    key: key,
    value: _games.any((g) => '${g['id']}' == value) ? value : null,
    items: [
      const DropdownMenuItem<String?>(value: null, child: Text('(연결 없음)')),
      for (final g in _games) DropdownMenuItem<String?>(value: '${g['id']}', child: Text('${g['name']}${g['active'] == true ? '' : ' (비활성)'}')),
    ],
    onChanged: onChanged,
  );

  Widget _realSelect(String? value, ValueChanged<String?> onChanged, {Key? key}) {
    final acts = _activities;
    return DropdownButton<String?>(
      key: key,
      value: acts.any((a) => '${a['id']}' == value) ? value : (acts.isEmpty ? null : '${acts.first['id']}'),
      items: [for (final a in acts) DropdownMenuItem<String?>(value: '${a['id']}', child: Text('⏱ ${a['name']}${a['timer'] == true ? '' : ' (타이머 없음)'}'))],
      onChanged: onChanged,
    );
  }

  /// REAL 활동 ID 는 서버에서 숫자일 수 있다 → 원래 값으로 돌려 보낸다
  Object? _targetValue(String kind, String? v) {
    if (v == null || v.isEmpty) return null;
    if (kind == 'REAL') {
      for (final a in _activities) {
        if ('${a['id']}' == v) return a['id'];
      }
    }
    return v;
  }

  Future<void> _add() async {
    final kind = _kind;
    var target = _target;
    if (kind == 'REAL' && target == null && _activities.isNotEmpty) target = '${_activities.first['id']}';
    final r = await _api.post('/api/admin/tags', {
      'code': _code.text,
      'name': _name.text,
      'kind': kind,
      'game_id': (kind == 'GAME' || kind == 'REAL') ? _targetValue(kind, target) : null,
    });
    if (!mounted) return;
    if (await showResult(context, r)) {
      _code.clear();
      _name.clear();
      await load();
    }
  }

  Future<void> _saveRow(Json t) async {
    final e = _edits['${t['code']}']!;
    final kind = '${t['kind']}';
    final b = <String, Object?>{'name': e.name.text, 'location': e.loc.text};
    if (kind == 'GAME') b['game_id'] = _targetValue('GAME', e.target);
    if (kind == 'REAL') {
      b['game_id'] = _targetValue('REAL', e.target ?? (_activities.isEmpty ? null : '${_activities.first['id']}'));
    }
    if (kind == 'NEW') {
      b['kind'] = e.newKind;
      var tg = e.target;
      if (e.newKind == 'REAL' && tg == null && _activities.isNotEmpty) tg = '${_activities.first['id']}';
      b['game_id'] = _targetValue(e.newKind, tg);
      if (e.name.text.startsWith('새 카드')) b['name'] = '';
    }
    final r = await _api.postConfirm('/api/admin/tags/${t['code']}', b, (m) => confirmDialog(context, message: '⚠️ $m'));
    if (!mounted) return;
    if (await showResult(context, r, '저장했습니다. (태그 재기록 필요 없음)')) await load();
  }

  Future<void> _toggleRequireToken(Json t, bool on) async {
    if (on && _d?['token_in_url'] != true) {
      final ok = await confirmDialog(context, message: '토큰 필수를 켜면 URL에 토큰(?k=)이 포함되어야 합니다. 설정 > "태그 URL에 관리용 토큰 포함"도 켜고 태그를 다시 기록해야 합니다. 계속할까요?');
      if (!ok) return;
    }
    final r = await _api.post('/api/admin/tags/${t['code']}', {'require_token': on});
    if (!mounted) return;
    await showResult(context, r);
    await load();
  }

  Widget _targetCell(Json t) {
    final e = _edits['${t['code']}']!;
    final code = '${t['code']}';
    final kind = '${t['kind']}';
    final children = <Widget>[];
    if (kind == 'NEW') {
      children.addAll([
        const StatusTag('미지정 카드 — 지정하세요', kind: StatusTagKind.warn),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButton<String>(
              key: Key('tag-newkind-$code'),
              value: e.newKind,
              items: const [
                DropdownMenuItem(value: 'GAME', child: Text('미니게임')),
                DropdownMenuItem(value: 'REAL', child: Text('현실 게임')),
                DropdownMenuItem(value: 'JOIN', child: Text('회원가입')),
                DropdownMenuItem(value: 'SHOP', child: Text('선물 상점')),
              ],
              onChanged: (v) => setState(() {
                e.newKind = v ?? 'GAME';
                e.target = null;
              }),
            ),
            const SizedBox(width: 6),
            if (e.newKind == 'GAME') _gameSelect(e.target, (v) => setState(() => e.target = v), key: Key('tag-target-$code')),
            if (e.newKind == 'REAL') _realSelect(e.target, (v) => setState(() => e.target = v), key: Key('tag-target-$code')),
          ],
        ),
      ]);
    } else if (kind == 'GAME') {
      children.add(_gameSelect(e.target, (v) => setState(() => e.target = v), key: Key('tag-target-$code')));
      if (t['game_id'] != null && t['game_active'] != true) children.add(const StatusTag('연결 게임 비활성', kind: StatusTagKind.warn));
    } else if (kind == 'REAL') {
      children.add(_realSelect(e.target, (v) => setState(() => e.target = v), key: Key('tag-target-$code')));
      children.add(Muted('선생님 휴대폰으로 찍으면 타이머 시작${t['game_active'] == true ? '' : ' (타이머 없음)'}'));
    } else {
      children.add(
        Text(switch (kind) {
          'JOIN' => '회원가입 페이지',
          'TREASURE' => '🎁 숨은 보물 (아래 "숨은 보물 태그"에서 설정)',
          _ => '선물 상점',
        }, style: const TextStyle(color: Colors.black54)),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: children);
  }

  Widget _verified(Json t) {
    final st = t['setup_status'];
    return Column(
      key: Key('tag-verified-${t['code']}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (st == 'rewrite')
          const StatusTag('⚠️ 주소 변경으로 재기록 필요', kind: StatusTagKind.warn)
        else if (t['verified_at'] != null)
          const StatusTag('✅ 기록 확인됨')
        else
          const StatusTag('미확인', kind: StatusTagKind.off),
        if (t['verified_at'] != null) Text('(${fmtT(t['verified_at'] as num?)})', style: const TextStyle(fontSize: 12)),
        if (t['verified_at'] != null && t['verified_host'] != null) Muted('${t['verified_host']}'),
      ],
    );
  }

  List<Object?> _row(Json t) {
    final code = '${t['code']}';
    final e = _edits[code]!;
    final qrOn = _d?['qr_enabled'] == true;
    return [
      Column(
        key: Key('tag-row-$code'),
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(code, style: const TextStyle(fontWeight: FontWeight.bold)),
          Muted('${t['kind']}'),
        ],
      ),
      SizedBox(
        width: 140,
        child: TextField(
          key: Key('tag-name-$code'),
          controller: e.name,
          maxLength: 30,
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), counterText: ''),
        ),
      ),
      _targetCell(t),
      SizedBox(
        width: 140,
        child: TextField(
          key: Key('tag-loc-$code'),
          controller: e.loc,
          maxLength: 60,
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), counterText: '', hintText: '설치 장소'),
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusTag(t['active'] == true ? '활성' : '비활성', kind: t['active'] == true ? StatusTagKind.on : StatusTagKind.off),
          TextButton(
            key: Key('tag-active-$code'),
            onPressed: () async {
              final r = await _api.post('/api/admin/tags/$code', {'active': t['active'] != true});
              if (!mounted) return;
              await showResult(context, r);
              await load();
            },
            child: Text(t['active'] == true ? '비활성화' : '활성화'),
          ),
        ],
      ),
      SizedBox(
        width: 230,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText('${t['url']}', key: Key('tag-url-$code'), style: const TextStyle(fontSize: 12)),
            TextButton(onPressed: () => _copy('${t['url']}'), child: const Text('URL 복사')),
          ],
        ),
      ),
      qrOn
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AdminImage(api: _api, path: '/api/admin/tags/$code/qr.png', width: 78, height: 78),
                TextButton(
                  onPressed: () =>
                      saveDownloadWith(ref.read(filePickersProvider), _api, '/api/admin/tags/$code/qr.png?download=1', suggestedName: 'QR_$code.png'),
                  child: const Text('QR 저장'),
                ),
              ],
            )
          : const Muted('QR 꺼짐'),
      _verified(t),
      Text(
        '접속 ${t['access_count'] ?? 0}회\n마지막 ${fmtT(t['last_access_at'] as num?)}\n방문 ${t['visitors'] ?? 0}명${t['completed'] != null ? '\n완료 ${t['completed']}명' : ''}',
        style: const TextStyle(fontSize: 12),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FilledButton(key: Key('tag-save-$code'), onPressed: () => _saveRow(t), child: const Text('저장')),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(key: Key('tag-reqtoken-$code'), value: t['require_token'] == true, onChanged: (v) => _toggleRequireToken(t, v == true)),
              const Text('토큰 필수', style: TextStyle(fontSize: 12)),
            ],
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final tags = _maps(d?['tags']);
    final rewriteCount = tags.where((t) => t['setup_status'] == 'rewrite').length;
    final shown = _rewriteOnly
        ? [
            for (final t in tags)
              if (t['setup_status'] == 'rewrite') t,
          ]
        : tags;
    final newCnt = tags.where((t) => t['kind'] == 'NEW').length;
    return ListView(
      key: const Key('tags-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('NFC 태그 관리'),
        Note(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'NFC 태그에는 "서버 주소/t/태그코드" 형태의 URL만 기록합니다(NDEF URI 레코드, NTAG215 권장). 게임 이름·협찬 정보는 넣지 않으므로 게임 교체·협찬 변경 시 태그를 다시 기록할 필요가 없습니다. '),
                TextSpan(
                  text: '서버 주소(IP·포트)가 바뀌면 태그를 다시 기록해야 합니다. ',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: '이 프로그램은 태그에 직접 기록하지 않습니다 — URL을 복사해 NFC 기록 앱(예: 스마트폰의 NFC Tools 등)으로 기록하세요. 자세한 방법은 docs/NFC_태그_기록_방법_설명서.md 를 보세요.'),
              ],
            ),
          ),
        ),
        TagSetupPanel(onChanged: load),
        if (_error != null) Note.text(_error!, red: true),
        if (d == null && _error == null) const LinearProgressIndicator(),
        if (d != null) ...[
          Panel(
            children: [
              RowWrap(
                children: [
                  const Text('현재 기준 주소: '),
                  SelectableText(
                    '${d['base_url']}',
                    key: const Key('tags-base-url'),
                    style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold),
                  ),
                  OutlinedButton(
                    key: const Key('tags-print'),
                    onPressed: () => printPdf(context, ref, (ps) => ps.tagCards()),
                    child: const Text('태그 안내 카드·QR 인쇄'),
                  ),
                  OutlinedButton(
                    key: const Key('tags-print-join'),
                    onPressed: () => printPdf(context, ref, (ps) => ps.joinCard()),
                    child: const Text('회원가입 안내 카드 인쇄'),
                  ),
                  TextButton(onPressed: () => _openHtml(ref, '/admin/print/tags', 'tags'), child: const Text('브라우저로 열기')),
                  OutlinedButton(
                    key: const Key('tags-csv'),
                    onPressed: () => saveDownloadWith(
                      ref.read(filePickersProvider),
                      _api,
                      '/api/admin/tags/urls.csv',
                      suggestedName: 'nfc_tag_urls.csv',
                      types: const [csvType],
                    ),
                    child: const Text('URL 목록 CSV'),
                  ),
                  OutlinedButton(onPressed: () => _copy(tags.map((t) => '${t['code']}\t${t['url']}').join('\n')), child: const Text('전체 URL 복사')),
                  if (d['qr_enabled'] != true) const StatusTag('QR 대체 접속 꺼짐(설정에서 변경)', kind: StatusTagKind.warn),
                ],
              ),
            ],
          ),
          if (newCnt > 0) Note.text('📱 관리자 휴대폰에서 등록한 미지정 카드가 $newCnt장 있습니다. 아래 표에서 종류와 게임을 고르고 "저장"하세요. (카드를 다시 쓸 필요 없음)', red: true),
          Note.text('새 카드는 관리자 휴대폰(/teacher) > 카드 등록 에서 만들 수 있습니다. "기록 확인됨(시각)"은 등록 도우미 휴대폰 또는 관리자 휴대폰으로 태그를 실제로 찍어 정상적으로 읽힌 시각입니다.'),
          Panel(
            children: [
              RowWrap(
                children: [
                  const Text('태그 추가: ', style: TextStyle(fontWeight: FontWeight.bold)),
                  SizedBox(
                    width: 130,
                    child: TextField(
                      key: const Key('tag-add-code'),
                      controller: _code,
                      maxLength: 24,
                      decoration: const InputDecoration(hintText: '예: GAME11', isDense: true, border: OutlineInputBorder(), counterText: ''),
                    ),
                  ),
                  SizedBox(
                    width: 180,
                    child: TextField(
                      key: const Key('tag-add-name'),
                      controller: _name,
                      maxLength: 30,
                      decoration: const InputDecoration(hintText: '태그 이름', isDense: true, border: OutlineInputBorder(), counterText: ''),
                    ),
                  ),
                  DropdownButton<String>(
                    key: const Key('tag-add-kind'),
                    value: _kind,
                    items: const [
                      DropdownMenuItem(value: 'GAME', child: Text('게임')),
                      DropdownMenuItem(value: 'REAL', child: Text('현실 게임')),
                      DropdownMenuItem(value: 'JOIN', child: Text('회원가입')),
                      DropdownMenuItem(value: 'SHOP', child: Text('상점')),
                    ],
                    onChanged: (v) => setState(() {
                      _kind = v ?? 'GAME';
                      _target = null;
                    }),
                  ),
                  if (_kind == 'GAME') _gameSelect(_target, (v) => setState(() => _target = v), key: const Key('tag-add-target')),
                  if (_kind == 'REAL') _realSelect(_target, (v) => setState(() => _target = v), key: const Key('tag-add-target')),
                  FilledButton(key: const Key('tag-add'), onPressed: _add, child: const Text('추가')),
                ],
              ),
            ],
          ),
          Panel(
            children: [
              Row(
                children: [
                  Checkbox(key: const Key('tags-rewrite-only'), value: _rewriteOnly, onChanged: (v) => setState(() => _rewriteOnly = v == true)),
                  Text('재기록 필요만 보기 ($rewriteCount)'),
                ],
              ),
              CgTable(
                key: const Key('tags-table'),
                columns: const ['코드', '이름', '연결된 게임', '설치 장소', '상태', 'NFC 기록용 URL', 'QR코드', '기록 확인됨(시각)', '통계', ''],
                emptyText: _rewriteOnly ? '다시 기록해야 하는 태그가 없습니다.' : '태그가 없습니다.',
                rows: [for (final t in shown) _row(t)],
              ),
            ],
          ),
          Note.text(
            '※ 태그 URL 의 토큰은 추측을 어렵게 할 뿐 물리적 NFC 인증이 아닙니다. URL 은 복사·공유될 수 있어 실제로 태그를 대었는지(또는 QR 로 접속했는지) 서버는 구분할 수 없습니다. 위치 방문을 엄격히 확인하려면 교사 확인 등 별도 절차가 필요합니다.',
          ),
          TreasurePanel(onChanged: load),
        ],
      ],
    );
  }
}

/// 📱 휴대폰 한 대로 태그 등록하기 (legacy admin_tagsetup.js tagsPanel). 3초마다 진행률.
class TagSetupPanel extends ConsumerStatefulWidget {
  final VoidCallback? onChanged;
  const TagSetupPanel({super.key, this.onChanged});
  @override
  ConsumerState<TagSetupPanel> createState() => _TagSetupPanelState();
}

class _TagSetupPanelState extends ConsumerState<TagSetupPanel> with PollingMixin {
  Json? _d;
  final _presets = TextEditingController();
  bool _presetsLoaded = false;
  int _lastVerified = -1;

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 3), load);
  }

  @override
  void dispose() {
    _presets.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final r = await ref.read(apiClientProvider).get('/api/admin/tag_setup/status');
    if (!mounted || !r.ok) return;
    _apply(r.data);
  }

  void _apply(Json d) {
    final v = ((d['progress'] as Map?)?['verified'] as num?)?.toInt() ?? 0;
    final changed = _lastVerified >= 0 && v != _lastVerified;
    _lastVerified = v;
    setState(() {
      _d = d;
      if (!_presetsLoaded) {
        _presets.text = (d['presets'] as List? ?? const []).join(', ');
        _presetsLoaded = true;
      }
    });
    if (changed) widget.onChanged?.call(); // 휴대폰에서 확인됨 → 표도 새로 고침
  }

  Future<void> _newToken({bool ask = false}) async {
    if (ask && _d?['token'] != null) {
      final ok = await confirmDialog(context, message: '새 등록 도우미 QR 을 만들까요? 지금 연결된 휴대폰은 바로 끊깁니다.');
      if (!ok) return;
    }
    final r = await ref.read(apiClientProvider).post('/api/admin/tag_setup/new', {});
    if (!mounted) return;
    if (r.ok) {
      _apply(r.data);
    } else {
      await showResult(context, r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final d = _d;
    final prog = (d?['progress'] as Map?)?.cast<String, Object?>();
    final tok = (d?['token'] as Map?)?.cast<String, Object?>();
    final total = (prog?['total'] as num?) ?? 0;
    final verified = (prog?['verified'] as num?) ?? 0;
    final rewrite = (prog?['rewrite'] as num?) ?? 0;
    return Panel(
      key: const Key('tagsetup-panel'),
      title: '📱 휴대폰 한 대로 태그 등록하기',
      children: [
        const Text(
          '① 아래 큰 버튼 → ② 휴대폰 카메라로 QR 찍기 → ③ 휴대폰에서 [URL 복사] → NFC Tools 에서 쓰기 → ④ 같은 휴대폰으로 태그를 다시 찍으면 "확인됨" + 설치 장소 입력. 태그를 실제로 찍어야만 확인됨이 됩니다. 자세한 방법: docs/NFC_태그_기록_방법_설명서.md',
          style: TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 8),
        RowWrap(
          children: [
            FilledButton(
              key: const Key('ts-start'),
              style: FilledButton.styleFrom(textStyle: const TextStyle(fontSize: 18), padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
              onPressed: () => _newToken(ask: true),
              child: const Text('📱 휴대폰으로 태그 등록하기'),
            ),
            OutlinedButton(key: const Key('ts-renew'), onPressed: () => _newToken(), child: const Text('새로 만들기')),
            OutlinedButton(
              key: const Key('ts-stop'),
              onPressed: () async {
                final ok = await confirmDialog(context, message: '등록 도우미를 끝낼까요? 연결된 휴대폰은 다시 학생 휴대폰처럼 동작합니다.');
                if (!ok) return;
                final r = await api.post('/api/admin/tag_setup/stop', {});
                if (r.ok && mounted) _apply(r.data);
              },
              child: const Text('도우미 끝내기'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.start,
          children: [
            if (tok != null)
              Container(
                key: const Key('ts-qr'),
                color: Colors.white,
                padding: const EdgeInsets.all(6),
                child: AdminImage(api: api, path: '/api/admin/tag_setup/qr.png?t=${tok['created_at']}', width: 260, height: 260),
              ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 240, maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (prog != null)
                    Text(
                      '📊 $total개 중 $verified개 확인됨${total > 0 ? ' (${(100 * verified / total).round()}%)' : ''}',
                      key: const Key('ts-progress'),
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                  const SizedBox(height: 6),
                  if (d != null && tok == null) const Muted('등록 도우미 QR 이 없습니다(만료되었거나 끝냄). 위 버튼을 누르면 새로 만듭니다.'),
                  if (tok != null) ...[
                    tok['bound'] == true
                        ? Text(
                            '✅ 휴대폰 연결됨 (${fmtT(tok['bound_at'] as num?)})',
                            style: const TextStyle(color: Color(0xFF0A7D3B), fontWeight: FontWeight.bold),
                          )
                        : const Text(
                            '⏳ 아직 휴대폰이 연결되지 않았어요 — QR 을 휴대폰 카메라로 찍으세요',
                            key: Key('ts-waiting'),
                            style: TextStyle(color: Color(0xFFB36B00), fontWeight: FontWeight.bold),
                          ),
                    Text('만료: ${fmtT(tok['expires_at'] as num?)} (만든 때부터 30분 동안만 유효)'),
                    if (tok['expected'] != null) Text('휴대폰이 기다리는 태그: ${tok['expected']}'),
                    const Muted('이 QR 은 처음 연 휴대폰 1대만 쓸 수 있습니다. 다른 휴대폰으로 바꾸려면 [새로 만들기]를 누르세요(예전 QR·휴대폰 연결은 바로 무효).'),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (rewrite > 0)
          Note.text('⚠️ 태그 $rewrite개 재기록 필요 — 서버 주소가 ${d?['base_url']} 로 바뀌었습니다. 등록 도우미의 [재기록 필요만 보기]로 다시 기록하세요.', key: const Key('ts-rewrite'), red: true),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            OutlinedButton(
              key: const Key('ts-print'),
              onPressed: () => printPdf(context, ref, (ps) => ps.tagOrderSheet()),
              child: const Text('🖨 태그 기록 순서표 인쇄 (번호 스티커 포함)'),
            ),
            OutlinedButton(
              key: const Key('ts-stickers'),
              onPressed: () => printPdf(context, ref, (ps) => ps.numberStickers()),
              child: const Text('🏷 번호 스티커만 인쇄'),
            ),
            TextButton(onPressed: () => _openHtml(ref, '/admin/print/tag_order', 'tag_order'), child: const Text('브라우저로 열기')),
            OutlinedButton(
              key: const Key('ts-order-csv'),
              onPressed: () =>
                  saveDownloadWith(ref.read(filePickersProvider), api, '/api/admin/tags/order.csv', suggestedName: 'nfc_tag_order.csv', types: const [csvType]),
              child: const Text('📦 업체 기록 주문용 파일 내보내기'),
            ),
          ],
        ),
        const Muted('업체에 기록을 맡기기 전에 서버 컴퓨터의 IP 를 공유기 DHCP 예약으로 먼저 고정하세요. 업체가 기록해 온 태그도 등록 도우미 휴대폰으로 한 번씩 찍어야 "확인됨"이 됩니다.'),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            const Text('자주 쓰는 설치 장소: ', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(
              width: 520,
              child: TextField(
                key: const Key('ts-presets'),
                controller: _presets,
                decoration: const InputDecoration(hintText: '예: 2층 라운지, 3층 강의실', isDense: true, border: OutlineInputBorder()),
              ),
            ),
            OutlinedButton(
              key: const Key('ts-presets-save'),
              onPressed: () async {
                final r = await api.post('/api/admin/tag_setup/presets', {'presets': _presets.text});
                if (!context.mounted) return;
                if (await showResult(context, r, '자주 쓰는 설치 장소를 저장했습니다.')) {
                  _presets.text = (r['presets'] as List? ?? const []).join(', ');
                }
              },
              child: const Text('저장'),
            ),
          ],
        ),
      ],
    );
  }
}

/// 🎁 숨은 보물 태그 (legacy admin_treasure.js tagsPanel)
class TreasurePanel extends ConsumerStatefulWidget {
  final VoidCallback? onChanged;
  const TreasurePanel({super.key, this.onChanged});
  @override
  ConsumerState<TreasurePanel> createState() => _TreasurePanelState();
}

class _TrEdit {
  final TextEditingController name, msg, bonus, first, hint;
  String emoji;
  bool showHint, printQr, active;
  _TrEdit(Json t)
    : name = TextEditingController(text: '${t['name'] ?? ''}'),
      msg = TextEditingController(text: '${t['found_msg'] ?? ''}'),
      bonus = TextEditingController(text: '${t['bonus_coins'] ?? 0}'),
      first = TextEditingController(text: '${t['first_come'] ?? 0}'),
      hint = TextEditingController(text: '${t['hint'] ?? ''}'),
      emoji = '${t['emoji'] ?? '🎁'}',
      showHint = t['show_hint'] == true,
      printQr = t['print_qr'] == true,
      active = t['active'] == true;
  void dispose() {
    for (final c in [name, msg, bonus, first, hint]) {
      c.dispose();
    }
  }
}

class _TreasurePanelState extends ConsumerState<TreasurePanel> {
  Json? _d;
  final Map<String, _TrEdit> _edits = {};
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _bonus = TextEditingController(text: '0');
  final _first = TextEditingController(text: '0');
  final _msg = TextEditingController();
  String _emoji = '🎁';
  String? _fromNew;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final e in _edits.values) {
      e.dispose();
    }
    for (final c in [_code, _name, _bonus, _first, _msg]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final r = await ref.read(apiClientProvider).get('/api/admin/treasures');
    if (!mounted || !r.ok) return;
    setState(() {
      _d = r.data;
      for (final e in _edits.values) {
        e.dispose();
      }
      _edits
        ..clear()
        ..addAll({for (final t in _maps(r['treasures'])) '${t['code']}': _TrEdit(t)});
    });
  }

  Widget _tf(TextEditingController c, double w, {int? max, String? hint, Key? key, bool number = false}) => SizedBox(
    width: w,
    child: TextField(
      key: key,
      controller: c,
      maxLength: max,
      keyboardType: number ? TextInputType.number : null,
      decoration: InputDecoration(hintText: hint, isDense: true, border: const OutlineInputBorder(), counterText: max == null ? null : ''),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);
    final d = _d;
    if (d == null) return const SizedBox.shrink();
    final lim = (d['limits'] as Map?)?.cast<String, Object?>() ?? const {'found_msg': 40, 'hint': 60, 'name': 30, 'max_bonus': 500};
    int l(String k, int def) => (lim[k] as num?)?.toInt() ?? def;
    final trs = _maps(d['treasures']);
    final newCards = [for (final c in (d['new_cards'] as List? ?? const [])) '$c'];
    return Panel(
      key: const Key('treasure-panel'),
      title: '🎁 숨은 보물 태그',
      children: [
        const Muted('학원 곳곳에 숨겨 두는 보너스 태그입니다. 미션 수·완료율·전체 완료에는 들어가지 않습니다. 한 학생은 보물마다 한 번만 받을 수 있습니다. 보너스 코인 0 이면 코인 없이 "찾음"만 기록됩니다. 태그 주소 형식은 같습니다(/t/태그코드).'),
        Row(
          children: [
            Checkbox(
              key: const Key('tr-in-ranking'),
              value: d['in_ranking'] == true,
              onChanged: (v) async {
                final r = await api.post('/api/admin/treasures/settings', {'in_ranking': v == true});
                if (!context.mounted) return;
                await showResult(context, r);
                await load();
              },
            ),
            const Text('보물 코인을 랭킹 점수에 포함'),
          ],
        ),
        const Muted('끄면 보물 코인은 상점에서는 쓸 수 있지만 랭킹 점수(누적 획득 코인)에서는 빠집니다. 이미 받은 보물 코인에도 바로 적용됩니다. 확정된 최종 순위는 [최종 순위 다시 계산] 때만 바뀝니다.'),
        Note.text(
          '⚠️ 태그 주소는 복사·공유될 수 있어 학생이 실제로 보물을 찾았는지 증명할 수 없습니다. 보너스 코인은 작게(예: 5~20) 정하세요. '
          '주소 추측을 어렵게 하려면 설정 > "태그 URL에 관리용 토큰 포함"을 켜고 아래 표의 NFC 태그 관리에서 "토큰 필수"를 켠 뒤 태그를 다시 기록하세요(물리 인증은 아님).'
          '${d['token_in_url'] == true ? ' (현재 토큰 포함 켜짐)' : ''}',
        ),
        RowWrap(
          children: [
            const Text('보물 추가: ', style: TextStyle(fontWeight: FontWeight.bold)),
            DropdownButton<String?>(
              value: newCards.contains(_fromNew) ? _fromNew : null,
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('(새 코드로 만들기)')),
                for (final c in newCards) DropdownMenuItem<String?>(value: c, child: Text('미지정 카드 $c → 보물')),
              ],
              onChanged: (v) => setState(() {
                _fromNew = v;
                if (v != null) _code.text = v;
              }),
            ),
            _tf(_code, 120, max: 24, hint: '코드 예: GIFT01', key: const Key('tr-new-code')),
            _tf(_name, 160, max: l('name', 30), hint: '보물 이름', key: const Key('tr-new-name')),
            EmojiPickButton(value: _emoji, label: '그림', onChanged: (e) => setState(() => _emoji = e)),
            const Text('보너스 코인'),
            _tf(_bonus, 80, number: true, key: const Key('tr-new-bonus')),
            const Text('선착순(0=제한 없음)'),
            _tf(_first, 80, number: true),
            _tf(_msg, 240, max: l('found_msg', 40), hint: '발견 문구(선택)'),
            FilledButton(
              key: const Key('tr-create'),
              onPressed: () async {
                final r = await api.post('/api/admin/treasures', {
                  'code': _code.text,
                  'name': _name.text,
                  'emoji': _emoji.isEmpty ? '🎁' : _emoji,
                  'bonus_coins': int.tryParse(_bonus.text.trim()) ?? 0,
                  'first_come': int.tryParse(_first.text.trim()) ?? 0,
                  'found_msg': _msg.text,
                });
                if (!context.mounted) return;
                if (await showResult(context, r)) {
                  _code.clear();
                  _name.clear();
                  _msg.clear();
                  _fromNew = null;
                  await load();
                  widget.onChanged?.call();
                }
              },
              child: const Text('추가'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            OutlinedButton(onPressed: () => printPdf(context, ref, (ps) => ps.treasureList()), child: const Text('보물 안내 카드 인쇄 (기본 NFC 전용)')),
            OutlinedButton(
              onPressed: () =>
                  saveDownloadWith(ref.read(filePickersProvider), api, '/api/admin/tags/urls.csv', suggestedName: 'nfc_tag_urls.csv', types: const [csvType]),
              child: const Text('URL 목록 CSV (보물 열 표시)'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        CgTable(
          key: const Key('treasure-table'),
          columns: ['코드', '이름', '발견 문구(${l('found_msg', 40)}자)', '보너스 코인', '선착순', '사용', '힌트', '인쇄', '발견', ''],
          emptyText: '아직 보물 태그가 없습니다.',
          rows: [
            for (final t in trs)
              () {
                final e = _edits['${t['code']}']!;
                return <Object?>[
                  Text('${t['code']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      EmojiPickButton(value: e.emoji, label: '그림', size: 22, onChanged: (v) => setState(() => e.emoji = v)),
                      const SizedBox(width: 4),
                      _tf(e.name, 120, max: l('name', 30)),
                    ],
                  ),
                  _tf(e.msg, 200, max: l('found_msg', 40)),
                  _tf(e.bonus, 70, number: true),
                  _tf(e.first, 70, number: true),
                  Checkbox(value: e.active, onChanged: (v) => setState(() => e.active = v == true)),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _tf(e.hint, 200, max: l('hint', 60), hint: '힌트(선택)'),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Checkbox(value: e.showHint, onChanged: (v) => setState(() => e.showHint = v == true)),
                          const Text('지도에 힌트 표시', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(value: e.printQr, onChanged: (v) => setState(() => e.printQr = v == true)),
                      const Text('인쇄 카드에 QR 포함', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                  Text(
                    '${t['found']}${((t['first_come'] as num?) ?? 0) > 0 ? ' / ${t['first_come']}' : ''}\n${t['remaining'] == null ? '선착순 없음' : '남은 자리 ${t['remaining']}'}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  FilledButton(
                    onPressed: () async {
                      final r = await api.post('/api/admin/treasures/${t['code']}', {
                        'name': e.name.text,
                        'emoji': e.emoji,
                        'found_msg': e.msg.text,
                        'bonus_coins': int.tryParse(e.bonus.text.trim()) ?? 0,
                        'first_come': int.tryParse(e.first.text.trim()) ?? 0,
                        'hint': e.hint.text,
                        'show_hint': e.showHint,
                        'print_qr': e.printQr,
                        'active': e.active,
                      });
                      if (!context.mounted) return;
                      if (await showResult(context, r)) await load();
                    },
                    child: const Text('저장'),
                  ),
                ];
              }(),
          ],
        ),
      ],
    );
  }
}
