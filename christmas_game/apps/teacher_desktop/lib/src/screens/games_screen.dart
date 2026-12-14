/// 미니게임 관리 (legacy admin.js games()).
/// - 게임 추가(설치된 모듈에서, 비활성 상태로), 모든 게임 새 기본값 적용
/// - 게임 표: ▲▼ 순서(미션 지도·지정 순서 모드), 켜기/끄기(검증 규칙 없는 모듈은 서버가 거부 → 오류 창), 수정, 테스트 플레이,
///   난이도 기본값 적용, 보관 / 보관된 게임(보관 해제) / 설치된 게임 모듈(검증 규칙·오류)
/// - 수정 창: 이름·설명·방법·힌트(글자 수 제한), **아이콘 = 학생 웹 이모지 아틀라스에서 고르기 또는 이미지 올리기**(v4.0),
///   모듈 교체(게임 ID 유지), 그림 설명 카드(2~4장, 한국어 14자 + Русский/中文 30자, 기본값으로),
///   보상(별 1/2/3 코인·횟수·완료 기준), 운영(동시 접속·지도 위치), 단계별 설정 lv1~lv6(settings_schema, 빈칸 = 모듈 기본값)
/// - 학생 기록에 영향 있는 변경은 postConfirm(need_confirm → 확인 창). 게임 이름·개수는 코드에 없다(CLAUDE.md 2).
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../state/providers.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/data_table.dart';
import '../widgets/emoji_atlas.dart';
import '../widgets/form_fields.dart';
import '../widgets/file_pickers.dart';
import '../widgets/image_pick.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

typedef Json = Map<String, Object?>;

List<Json> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

/// 손가락 동작 (legacy GEST — 서버 core.gestures 와 같은 값)
const List<(String, String)> howtoGestures = [
  ('', '(손가락 없음)'),
  ('tap', '콕 누르기'),
  ('drag-x', '좌우로 밀기'),
  ('swipe', '쓸어 넘기기(상하좌우)'),
  ('swipe-left', '왼쪽으로 쓸기'),
  ('swipe-right', '오른쪽으로 쓸기'),
  ('swipe-up', '위로 쓸기'),
  ('swipe-down', '아래로 쓸기'),
  ('drag', '끌어다 놓기'),
  ('type', '키보드 입력'),
];

String moduleLabel(Json m) => '${m['title']} [${m['module']}]${m['valid'] == true ? '' : ' (사용 불가)'}';

class GamesScreen extends ConsumerStatefulWidget {
  const GamesScreen({super.key});
  @override
  ConsumerState<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends ConsumerState<GamesScreen> {
  Json? _data;
  List<Json> _mods = [];
  String? _error;
  String? _addModule;
  final _addName = TextEditingController();

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    _addName.dispose();
    super.dispose();
  }

  ApiClient get _api => ref.read(apiClientProvider);

  Future<void> load() async {
    final g = await _api.get('/api/admin/games');
    final m = await _api.get('/api/admin/modules');
    if (!mounted) return;
    setState(() {
      if (g.ok && m.ok) {
        _data = g.data;
        _mods = _maps(m['modules']);
        if (_addModule == null || !_mods.any((x) => x['module'] == _addModule)) {
          _addModule = _mods.isEmpty ? null : '${_mods.first['module']}';
        }
        _error = null;
      } else {
        _error = (g.ok ? m : g).errorText;
      }
    });
  }

  Future<bool> _confirmImpact(String msg) => confirmDialog(context, message: '⚠️ $msg');

  Future<void> _post(String path, Json body, [String? okMsg]) async {
    final r = await _api.postConfirm(path, body, _confirmImpact);
    if (!mounted) return;
    if (await showResult(context, r, okMsg)) await load();
  }

  Future<void> _move(List<Json> active, int i, int dir) async {
    final j = i + dir;
    if (j < 0 || j >= active.length) return;
    final ids = [for (final g in active) '${g['id']}'];
    final t = ids[i];
    ids[i] = ids[j];
    ids[j] = t;
    final r = await _api.post('/api/admin/games/order', {'ids': ids});
    if (!mounted) return;
    await showResult(context, r, '순서를 저장했습니다.');
    await load();
  }

  Future<Json?> _refetchGame(String id) async {
    final g = await _api.get('/api/admin/games');
    if (!g.ok) return null;
    for (final x in _maps(g['games'])) {
      if (x['id'] == id) return x;
    }
    return null;
  }

  Future<void> _edit(Json g) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => GameEditDialog(
        game: g,
        modules: _mods,
        difficulties: _maps(_data?['difficulties']),
        api: _api,
        pickers: ref.read(filePickersProvider),
        refetch: () => _refetchGame('${g['id']}'),
      ),
    );
    if (saved == true || mounted) await load();
  }

  void _preview(Json g) {
    final port = ref.read(serverControllerProvider).port;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('테스트 플레이: ${g['name']}'),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('관리자 테스트 플레이 결과는 기록·랭킹·코인에 반영되지 않습니다. 스마트폰 화면 크기로 보려면 새 창 크기를 줄이거나 휴대폰에서 관리자 로그인 후 여세요.'),
              const SizedBox(height: 6),
              const Muted('브라우저에서 열립니다. 브라우저에 관리자 로그인이 되어 있지 않으면 관리자 비밀번호를 한 번 입력하세요.'),
              const SizedBox(height: 10),
              RowWrap(
                children: [
                  for (final d in _maps(_data?['difficulties']))
                    FilledButton(
                      key: Key('preview-${d['key']}'),
                      onPressed: () =>
                          ref.read(filePickersProvider).openUrl(Uri.parse('http://localhost:$port/play/${g['id']}?preview=1&difficulty=${d['key']}')),
                      child: Text('${d['label']}'),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('닫기'))],
      ),
    );
  }

  static final _sm = ButtonStyle(
    visualDensity: VisualDensity.compact,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
    textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5)),
  );

  Widget _icon(Json g, {double size = 26}) {
    final url = g['icon_url'] as String?;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        '${_api.baseUrl}$url',
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (c, e, s) => AtlasEmoji('${g['icon_emoji'] ?? ''}', size: size),
      );
    }
    final e = '${g['icon_emoji'] ?? ''}';
    return e.isEmpty ? SizedBox(width: size) : AtlasEmoji(e, size: size);
  }

  List<Object?> _row(Json g, {List<Json>? active, int index = -1}) {
    final id = '${g['id']}';
    final archived = g['archived'] == true;
    final active_ = g['active'] == true;
    final cbs = (g['coins_by_stars'] as List? ?? const []).skip(1).join(' / ');
    final rl = (g['reward_limit'] as num?) ?? 0;
    return [
      if (active != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: Key('game-up-$id'),
              tooltip: '위로',
              visualDensity: VisualDensity.compact,
              onPressed: index > 0 ? () => _move(active, index, -1) : null,
              icon: const Icon(Icons.arrow_upward, size: 18),
            ),
            IconButton(
              key: Key('game-down-$id'),
              tooltip: '아래로',
              visualDensity: VisualDensity.compact,
              onPressed: index < active.length - 1 ? () => _move(active, index, 1) : null,
              icon: const Icon(Icons.arrow_downward, size: 18),
            ),
          ],
        )
      else
        '',
      Text(id, key: Key('game-row-$id'), style: const TextStyle(fontSize: 12)),
      Row(mainAxisSize: MainAxisSize.min, children: [_icon(g), const SizedBox(width: 6), Text('${g['name']}')]),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${g['module']}', style: const TextStyle(fontSize: 12)),
          if (g['module_valid'] != true) ...[
            const StatusTag('모듈 오류', kind: StatusTagKind.off),
            SizedBox(
              width: 240,
              child: Text(
                (g['module_errors'] as List? ?? const []).join(' / '),
                key: Key('game-module-errors-$id'),
                style: const TextStyle(fontSize: 11.5, color: Color(0xFFB71C1C)),
              ),
            ),
          ],
        ],
      ),
      Wrap(
        spacing: 4,
        children: [
          if (archived)
            const StatusTag('보관', kind: StatusTagKind.off)
          else
            StatusTag(active_ ? '활성' : '비활성', key: Key('game-state-$id'), kind: active_ ? StatusTagKind.on : StatusTagKind.off),
          if (g['paused'] == true) const StatusTag('일시 중지', kind: StatusTagKind.warn),
        ],
      ),
      (g['tags'] as List? ?? const []).isEmpty ? const Text('없음', style: TextStyle(color: Colors.black45)) : (g['tags'] as List).join(', '),
      Text('$cbs 코인, ${rl > 0 ? '$rl회' : '무제한'}', style: const TextStyle(fontSize: 12)),
      '${g['records'] ?? 0}',
      archived
          ? OutlinedButton(
              key: Key('game-unarchive-$id'),
              onPressed: () => _post('/api/admin/games/$id/state', {'archived': false}),
              child: const Text('보관 해제'),
            )
          : SizedBox(
              width: 250,
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  active_
                      ? OutlinedButton(
                          style: _sm,
                          key: Key('game-toggle-$id'),
                          onPressed: () => _post('/api/admin/games/$id/state', {'active': false}),
                          child: const Text('끄기'),
                        )
                      : FilledButton(
                          style: _sm,
                          key: Key('game-toggle-$id'),
                          onPressed: () => _post('/api/admin/games/$id/state', {'active': true}),
                          child: const Text('켜기'),
                        ),
                  OutlinedButton(style: _sm, key: Key('game-edit-$id'), onPressed: () => _edit(g), child: const Text('수정')),
                  OutlinedButton(style: _sm, key: Key('game-preview-$id'), onPressed: () => _preview(g), child: const Text('테스트 플레이')),
                  Tooltip(
                    message: '관리자가 바꿔 둔 난이도 값을 지우고 게임의 새 기본 난이도를 씁니다',
                    child: OutlinedButton(
                      style: _sm,
                      key: Key('game-reset-$id'),
                      onPressed: () async {
                        final ok = await confirmDialog(
                          context,
                          message: '[${g['name']}] 에 새 기본 난이도를 적용할까요?${g['has_custom_settings'] == true ? '\n(관리자가 바꿔 둔 난이도 값은 지워집니다)' : ''}',
                        );
                        if (ok) await _post('/api/admin/games/$id/reset_settings', {});
                      },
                      child: const Text('난이도 기본값 적용'),
                    ),
                  ),
                  if (g['has_custom_settings'] == true) const StatusTag('난이도 수정됨', kind: StatusTagKind.warn),
                  OutlinedButton(
                    style: _sm,
                    key: Key('game-archive-$id'),
                    onPressed: () async {
                      final ok = await confirmDialog(context, message: '보관하면 학생 화면에서 사라집니다. 이미 받은 별·코인·기록은 유지됩니다. 보관할까요?');
                      if (ok) await _post('/api/admin/games/$id/state', {'archived': true});
                    },
                    child: const Text('보관'),
                  ),
                ],
              ),
            ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final games = _maps(d?['games']);
    final active = [
      for (final g in games)
        if (g['archived'] != true) g,
    ];
    final arch = [
      for (final g in games)
        if (g['archived'] == true) g,
    ];
    return ListView(
      key: const Key('games-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('미니게임 관리'),
        Note.text(
          '게임은 서로 독립된 모듈입니다. 게임 목록·이름·설명·보상·난이도 값·태그 연결은 여기서 바꾸며 코드 수정이나 NFC 태그 재기록이 필요 없습니다. 기록·별·코인은 게임 고유 ID 로 저장되므로 이름을 바꿔도 이어집니다. 비활성화·보관해도 이미 지급된 별·코인·랭킹은 회수하지 않습니다. 결과 검증 규칙이 없는 모듈은 활성화할 수 없습니다.',
        ),
        if (_error != null) Note.text(_error!, red: true),
        if (d == null && _error == null) const LinearProgressIndicator(),
        if (d != null) ...[
          Panel(
            children: [
              RowWrap(
                children: [
                  const Text('게임 추가: ', style: TextStyle(fontWeight: FontWeight.bold)),
                  DropdownButton<String>(
                    key: const Key('game-add-module'),
                    value: _addModule,
                    items: [for (final m in _mods) DropdownMenuItem(value: '${m['module']}', child: Text(moduleLabel(m)))],
                    onChanged: (v) => setState(() => _addModule = v),
                  ),
                  SizedBox(
                    width: 260,
                    child: TextField(
                      key: const Key('game-add-name'),
                      controller: _addName,
                      maxLength: 30,
                      decoration: const InputDecoration(hintText: '표시 이름(비우면 모듈 기본 이름)', isDense: true, border: OutlineInputBorder(), counterText: ''),
                    ),
                  ),
                  FilledButton(
                    key: const Key('game-add'),
                    onPressed: () async {
                      final r = await _api.post('/api/admin/games', {'module': _addModule ?? '', 'name': _addName.text});
                      if (!context.mounted) return;
                      if (await showResult(context, r)) {
                        _addName.clear();
                        await load();
                      }
                    },
                    child: const Text('추가(비활성 상태로)'),
                  ),
                  const SizedBox(width: 24),
                  OutlinedButton(
                    key: const Key('game-reset-all'),
                    onPressed: () async {
                      final ok = await confirmDialog(context, message: '모든 게임에 새 기본 난이도를 적용할까요?\n관리자가 바꿔 둔 난이도 값은 지워지고, 이미 받은 별·코인·랭킹은 그대로입니다.');
                      if (ok) await _post('/api/admin/games/reset_all_settings', {});
                    },
                    child: const Text('모든 게임 새 기본값 적용'),
                  ),
                ],
              ),
            ],
          ),
          Panel(
            children: [
              const Muted('▲▼ 로 미션 지도 표시 순서(지정 순서 모드의 순서)를 바꿉니다.'),
              CgTable(
                key: const Key('games-table'),
                columns: const ['순서', '게임 ID', '이름', '모듈', '상태', '연결 태그', '보상(별1/2/3)', '기록 수', '관리'],
                numeric: const {7},
                emptyText: '게임이 없습니다. 위에서 게임 모듈을 골라 추가하세요.',
                rows: [for (var i = 0; i < active.length; i++) _row(active[i], active: active, index: i)],
              ),
            ],
          ),
          if (arch.isNotEmpty)
            Panel(
              children: [
                ExpansionTile(
                  key: const Key('games-archived'),
                  tilePadding: EdgeInsets.zero,
                  title: Text('보관된 게임 (${arch.length}) — 기록은 학생 기록에 남고 진행률 계산에서는 제외'),
                  children: [
                    CgTable(columns: const ['', '게임 ID', '이름', '모듈', '상태', '연결 태그', '보상(별1/2/3)', '기록 수', '관리'], rows: [for (final g in arch) _row(g)]),
                  ],
                ),
              ],
            ),
          Panel(
            children: [
              ExpansionTile(
                key: const Key('games-modules'),
                tilePadding: EdgeInsets.zero,
                title: Text('설치된 게임 모듈 (${_mods.length}) — games 폴더에 모듈 폴더를 넣으면 자동으로 나타납니다'),
                children: [
                  CgTable(
                    columns: const ['모듈', '기본 이름', '방향', '상태', '검증 규칙/오류'],
                    rows: [
                      for (final m in _mods)
                        [
                          '${m['module']}',
                          '${m['title']}',
                          m['orientation'] == 'landscape' ? '가로' : '세로',
                          m['valid'] == true ? const StatusTag('사용 가능') : const StatusTag('사용 불가', kind: StatusTagKind.off),
                          Text(
                            (m['errors'] as List? ?? const []).isNotEmpty
                                ? (m['errors'] as List).join(' / ')
                                : (m['validation'] is Map
                                      ? '검증: 최대 ${jsonEncode((m['validation'] as Map)['max_score'])}점, 최소 ${jsonEncode((m['validation'] as Map)['min_duration_sec'])}초'
                                      : ''),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 그림 설명 카드 한 장 편집 상태
class _CardEdit {
  String icon;
  String gesture;
  bool bad;
  final TextEditingController text, ru, zh;
  _CardEdit(Json c)
    : icon = '${c['icon'] ?? ''}',
      gesture = '${c['gesture'] ?? ''}',
      bad = c['bad'] == true,
      text = TextEditingController(text: '${c['text'] ?? ''}'),
      ru = TextEditingController(text: '${c['text_ru'] ?? ''}'),
      zh = TextEditingController(text: '${c['text_zh'] ?? ''}');

  Json toJson() {
    final o = <String, Object?>{'icon': icon.trim(), 'text': text.text.trim()};
    if (gesture.isNotEmpty) o['gesture'] = gesture;
    if (bad) o['bad'] = true;
    if (ru.text.trim().isNotEmpty) o['text_ru'] = ru.text.trim();
    if (zh.text.trim().isNotEmpty) o['text_zh'] = zh.text.trim();
    return o;
  }

  void dispose() {
    text.dispose();
    ru.dispose();
    zh.dispose();
  }
}

/// 게임 수정 창 (legacy editGame). 저장하면 true.
class GameEditDialog extends StatefulWidget {
  final Json game;
  final List<Json> modules;
  final List<Json> difficulties;
  final ApiClient api;
  final FilePickers pickers;
  final Future<Json?> Function() refetch;
  const GameEditDialog({
    super.key,
    required this.game,
    required this.modules,
    required this.difficulties,
    required this.api,
    required this.refetch,
    this.pickers = const FilePickers(),
  });

  @override
  State<GameEditDialog> createState() => _GameEditDialogState();
}

class _GameEditDialogState extends State<GameEditDialog> {
  late Json g;
  late final TextEditingController _name, _desc, _howto, _hint, _rl, _mc, _mx, _my;
  late final List<TextEditingController> _coins;
  late String _icon;
  late String _module;
  late int _minStars;
  final List<_CardEdit> _cards = [];
  bool _cardsDirty = false;
  final Map<String, TextEditingController> _set = {};
  bool _busy = false;

  Json get _schema {
    for (final m in widget.modules) {
      if (m['module'] == g['module']) return (m['settings_schema'] as Map?)?.cast<String, Object?>() ?? const {};
    }
    return const {};
  }

  @override
  void initState() {
    super.initState();
    g = widget.game;
    String s(String k) => '${g[k] ?? ''}';
    _name = TextEditingController(text: s('name'));
    _desc = TextEditingController(text: s('description'));
    _howto = TextEditingController(text: s('howto'));
    _hint = TextEditingController(text: s('hint'));
    _icon = s('icon_emoji');
    _module = s('module');
    final cbs = (g['coins_by_stars'] as List? ?? const [0, 0, 0, 0]);
    _coins = [for (var i = 1; i < 4; i++) TextEditingController(text: '${i < cbs.length ? cbs[i] : 0}')];
    _rl = TextEditingController(text: '${g['reward_limit'] ?? 0}');
    _minStars = ((g['min_stars_complete'] as num?) ?? 0).toInt().clamp(0, 3);
    _mc = TextEditingController(text: '${g['max_concurrent'] ?? 0}');
    _mx = TextEditingController(text: g['map_x'] == null ? '' : _numText(g['map_x']));
    _my = TextEditingController(text: g['map_y'] == null ? '' : _numText(g['map_y']));
    _loadCards(_maps(g['howto_cards']));
    final settings = (g['settings'] as Map?) ?? const {};
    for (final d in widget.difficulties) {
      final cur = (settings[d['key']] as Map?) ?? const {};
      for (final k in _schema.keys) {
        final v = cur[k];
        _set['${d['key']}|$k'] = TextEditingController(text: v == null ? '' : _numText(v));
      }
    }
  }

  static String _numText(Object? v) {
    if (v is double && v == v.roundToDouble()) return v.toInt().toString();
    return '$v';
  }

  void _loadCards(List<Json> cards) {
    for (final c in _cards) {
      c.dispose();
    }
    _cards
      ..clear()
      ..addAll(cards.map(_CardEdit.new));
  }

  @override
  void dispose() {
    for (final c in [_name, _desc, _howto, _hint, _rl, _mc, _mx, _my, ..._coins, ..._set.values]) {
      c.dispose();
    }
    for (final c in _cards) {
      c.dispose();
    }
    super.dispose();
  }

  Future<bool> _confirmImpact(String msg) => confirmDialog(context, message: '⚠️ $msg');

  Map<String, Map<String, num>> _settingsFrom(Map? src) => {
    for (final d in widget.difficulties) '${d['key']}': {for (final k in _schema.keys) k: ?num.tryParse('${((src ?? const {})[d['key']] as Map?)?[k]}')},
  };

  Future<void> _save() async {
    final id = '${g['id']}';
    final settingsData = <String, Map<String, num>>{
      for (final d in widget.difficulties) '${d['key']}': {for (final k in _schema.keys) k: ?num.tryParse(_set['${d['key']}|$k']!.text.trim())},
    };
    final body = <String, Object?>{
      'name': _name.text,
      'description': _desc.text,
      'howto': _howto.text,
      'hint': _hint.text,
      'icon_emoji': _icon,
      'coins_by_stars': [0, for (final c in _coins) int.tryParse(c.text.trim()) ?? 0],
      'reward_limit': int.tryParse(_rl.text.trim()) ?? 0,
      'min_stars_complete': _minStars,
      'max_concurrent': int.tryParse(_mc.text.trim()) ?? 0,
      'map_x': _mx.text.trim(),
      'map_y': _my.text.trim(),
    };
    if (_module != g['module']) {
      final ok = await confirmDialog(context, message: '게임 모듈을 교체하면 이 게임(ID $id)에 연결된 NFC 태그는 그대로 두고 새 모듈이 실행됩니다. 난이도 값은 새 모듈 기본값으로 바뀝니다. 계속할까요?');
      if (!ok) return;
      body['module'] = _module;
    } else if (jsonEncode(_settingsFrom(g['settings'] as Map?)) != jsonEncode(settingsData)) {
      body['settings'] = settingsData; // 바뀐 경우에만(불필요한 확인 창 방지)
    }
    if (_cardsDirty) body['howto_cards'] = [for (final c in _cards) c.toJson()];
    setState(() => _busy = true);
    final r = await widget.api.postConfirm('/api/admin/games/$id', body, _confirmImpact);
    if (!mounted) return;
    setState(() => _busy = false);
    if (await showResult(context, r) && mounted) Navigator.pop(context, true);
  }

  Future<void> _uploadIcon({bool remove = false}) async {
    final id = '${g['id']}';
    ApiResult r;
    if (remove) {
      r = await widget.api.upload('/api/admin/games/$id/image/icon', fields: const {'remove': '1'});
    } else {
      final f = await pickCheckedImage(widget.pickers);
      if (f == null) return;
      r = await widget.api.upload('/api/admin/games/$id/image/icon', file: f);
    }
    if (!mounted) return;
    if (await showResult(context, r, remove ? '아이콘 이미지를 지웠습니다.' : '아이콘 이미지를 올렸습니다.')) {
      final fresh = await widget.refetch();
      if (fresh != null && mounted) setState(() => g = {...g, 'icon_url': fresh['icon_url']});
    }
  }

  Future<void> _resetCards() async {
    final ok = await confirmDialog(context, message: '그림 설명 카드를 게임 기본값으로 되돌릴까요?');
    if (!ok) return;
    final r = await widget.api.post('/api/admin/games/${g['id']}', {'howto_cards': null});
    if (!mounted) return;
    if (await showResult(context, r, '카드를 기본값으로 되돌렸습니다.')) {
      final fresh = await widget.refetch();
      if (!mounted) return;
      setState(() {
        if (fresh != null) g = {...g, 'howto_cards': fresh['howto_cards'], 'howto_cards_custom': fresh['howto_cards_custom']};
        _loadCards(_maps(g['howto_cards']));
        _cardsDirty = false;
      });
    }
  }

  Widget _h3(String t) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
  );

  Widget _numField(TextEditingController c, {String? label, double width = 90, String? hint, Key? key}) => SizedBox(
    width: width,
    child: TextField(
      key: key,
      controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, hintText: hint, isDense: true, border: const OutlineInputBorder()),
    ),
  );

  Widget _cardRow(int i) {
    final c = _cards[i];
    void dirty() => setState(() => _cardsDirty = true);
    return Container(
      key: Key('card-row-$i'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EmojiPickButton(
            value: c.icon,
            label: '그림',
            buttonKey: Key('card-icon-$i'),
            onChanged: (e) => setState(() {
              c.icon = e;
              _cardsDirty = true;
            }),
          ),
          const SizedBox(width: 8),
          DropdownButton<String>(
            key: Key('card-gesture-$i'),
            value: howtoGestures.any((x) => x.$1 == c.gesture) ? c.gesture : '',
            items: [for (final x in howtoGestures) DropdownMenuItem(value: x.$1, child: Text(x.$2))],
            onChanged: (v) => setState(() {
              c.gesture = v ?? '';
              _cardsDirty = true;
            }),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              children: [
                _cardText(c.text, '문구(14자)', 14, Key('card-text-$i'), dirty),
                const SizedBox(height: 4),
                _cardText(c.ru, 'Русский', 30, Key('card-ru-$i'), dirty),
                const SizedBox(height: 4),
                _cardText(c.zh, '中文', 30, Key('card-zh-$i'), dirty),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: c.bad,
                onChanged: (v) => setState(() {
                  c.bad = v == true;
                  _cardsDirty = true;
                }),
              ),
              const Text('피할 것'),
            ],
          ),
          TextButton(
            key: Key('card-del-$i'),
            onPressed: () async {
              if (_cards.length <= 2) {
                await showErrorDialog(context, '카드는 2장 이상이어야 합니다.');
                return;
              }
              setState(() {
                _cards.removeAt(i).dispose();
                _cardsDirty = true;
              });
            },
            child: const Text('삭제'),
          ),
        ],
      ),
    );
  }

  Widget _cardText(TextEditingController c, String label, int max, Key key, VoidCallback onChanged) => TextField(
    key: key,
    controller: c,
    maxLength: max,
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(labelText: label, isDense: true, border: const OutlineInputBorder(), counterText: '${c.text.length}/$max'),
  );

  @override
  Widget build(BuildContext context) {
    final schema = _schema;
    final iconUrl = g['icon_url'] as String?;
    final eff = (g['effective_settings'] as Map?) ?? const {};
    return Dialog(
      key: const Key('game-edit-dialog'),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('게임 수정 — ID: ${g['id']} (고유 ID 는 바꿀 수 없습니다)', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        LimitedTextField(key: const Key('game-name'), label: '표시 이름', controller: _name, maxLength: 30, width: 300),
                        LimitedTextField(key: const Key('game-hint'), label: '설치 장소 힌트(지도에 표시)', controller: _hint, maxLength: 60, width: 340),
                        SizedBox(
                          width: 360,
                          child: InputDecorator(
                            decoration: const InputDecoration(labelText: '사용할 게임 모듈 (교체 가능)', border: OutlineInputBorder(), isDense: true),
                            child: DropdownButton<String>(
                              key: const Key('game-module'),
                              isExpanded: true,
                              isDense: true,
                              underline: const SizedBox.shrink(),
                              value: widget.modules.any((m) => m['module'] == _module) ? _module : null,
                              items: [for (final m in widget.modules) DropdownMenuItem(value: '${m['module']}', child: Text(moduleLabel(m)))],
                              onChanged: (v) => setState(() => _module = v ?? _module),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_module != g['module']) const Muted('모듈을 교체하면 저장할 때 확인합니다. 게임 ID·태그 연결·학생 기록은 그대로이고, 난이도 값은 새 모듈 기본값이 됩니다.'),
                    _h3('대표 아이콘'),
                    RowWrap(
                      children: [
                        const Text('이모지: '),
                        EmojiPickButton(
                          key: const Key('game-icon-emoji'),
                          value: _icon,
                          label: '이모지 고르기…',
                          buttonKey: const Key('game-icon-pick'),
                          onChanged: (e) => setState(() => _icon = e),
                        ),
                        const SizedBox(width: 16),
                        const Text('아이콘 이미지: '),
                        if (iconUrl != null)
                          Image.network(
                            '${widget.api.baseUrl}$iconUrl',
                            key: const Key('game-icon-image'),
                            width: 40,
                            height: 40,
                            errorBuilder: (c, e, s) => const Icon(Icons.broken_image),
                          )
                        else
                          const Text('없음(이모지 사용)', style: TextStyle(color: Colors.black54)),
                        OutlinedButton.icon(
                          key: const Key('game-icon-upload'),
                          onPressed: () => _uploadIcon(),
                          icon: const Icon(Icons.upload),
                          label: const Text('업로드'),
                        ),
                        if (iconUrl != null)
                          TextButton(key: const Key('game-icon-remove'), onPressed: () => _uploadIcon(remove: true), child: const Text('삭제')),
                      ],
                    ),
                    const Muted('이모지는 학생 휴대폰과 같은 그림 목록에서 고릅니다. 이미지(PNG·JPG·WebP, 5MB 이하)를 올리면 학생 미션 지도에는 이미지가 먼저 보입니다.'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        LimitedTextField(key: const Key('game-desc'), label: '게임 설명', controller: _desc, maxLength: 300, multiline: true, width: 500),
                        LimitedTextField(
                          key: const Key('game-howto'),
                          label: '조작 방법 안내 (터치 기준)',
                          controller: _howto,
                          maxLength: 300,
                          multiline: true,
                          width: 500,
                        ),
                      ],
                    ),
                    _h3('그림 설명 카드 (학생 소개 화면) ${g['howto_cards_custom'] == true ? '— 관리자 수정값 사용 중' : '— 게임 기본값'}'),
                    const Muted('카드 2~4장. 그림은 이모지 1개, 문구는 14자 이내. 동작을 고르면 카드에 손가락 시범이 반복되고, 첫 번째 동작 카드는 게임 시작 직후 2.5초 동안 화면 위에 보입니다.'),
                    const Muted('🌐 도움말 번역(선택, 각 30자 이내): 학생이 도움말 언어를 Русский·中文 으로 고르면 한국어 아래에 작은 글씨로 보입니다. 비우면 한국어만 보입니다. ⚠️ 원어민 교사 검수 필요.'),
                    for (var i = 0; i < _cards.length; i++) _cardRow(i),
                    const SizedBox(height: 6),
                    RowWrap(
                      children: [
                        OutlinedButton(
                          key: const Key('card-add'),
                          onPressed: () async {
                            if (_cards.length >= 4) {
                              await showErrorDialog(context, '카드는 4장까지입니다.');
                              return;
                            }
                            setState(() {
                              _cards.add(_CardEdit(const {'icon': '⭐', 'text': ''}));
                              _cardsDirty = true;
                            });
                          },
                          child: const Text('+ 카드 추가'),
                        ),
                        OutlinedButton(key: const Key('card-reset'), onPressed: _resetCards, child: const Text('기본값으로')),
                      ],
                    ),
                    _h3('보상'),
                    RowWrap(
                      children: [
                        const Text('별 1개'),
                        _numField(_coins[0], key: const Key('coins-1')),
                        const Text('별 2개'),
                        _numField(_coins[1], key: const Key('coins-2')),
                        const Text('별 3개'),
                        _numField(_coins[2], key: const Key('coins-3')),
                        const Text('코인 · 보상 가능 횟수(학생당, 0=무제한)'),
                        _numField(_rl, key: const Key('reward-limit')),
                        const Text('· 완료 기준'),
                        DropdownButton<int>(
                          key: const Key('min-stars'),
                          value: _minStars,
                          items: [
                            for (final x in [0, 1, 2, 3]) DropdownMenuItem(value: x, child: Text(x == 0 ? '결과 제출만 하면 완료' : '별 $x개 이상')),
                          ],
                          onChanged: (v) => setState(() => _minStars = v ?? 0),
                        ),
                      ],
                    ),
                    _h3('운영'),
                    RowWrap(
                      children: [
                        const Text('동시 접속 제한(0=없음)'),
                        _numField(_mc, key: const Key('max-concurrent')),
                        const Text('· 지도 위치 X%'),
                        _numField(_mx, hint: '자동', width: 80),
                        const Text('Y%'),
                        _numField(_my, hint: '자동', width: 80),
                        const Muted('(모든 게임에 위치를 넣으면 그 위치에, 아니면 자동 배치)'),
                      ],
                    ),
                    _h3('난이도별 설정 (빈칸 = 모듈 기본값, 회색 글자)'),
                    if (_module != g['module'])
                      const Muted('모듈을 교체하면 난이도 값은 새 모듈 기본값으로 바뀝니다(저장 후 다시 수정하세요).')
                    else
                      CgTable(
                        key: const Key('settings-table'),
                        columns: ['항목', for (final d in widget.difficulties) '${d['label']}'],
                        rows: [
                          for (final e in schema.entries)
                            [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${(e.value as Map?)?['label'] ?? e.key}'),
                                  Text(
                                    '${e.key} (${(e.value as Map?)?['min'] ?? ''}~${(e.value as Map?)?['max'] ?? ''})',
                                    style: const TextStyle(fontSize: 11, color: Colors.black54),
                                  ),
                                ],
                              ),
                              for (final d in widget.difficulties)
                                _numField(
                                  _set['${d['key']}|${e.key}']!,
                                  key: Key('set-${d['key']}-${e.key}'),
                                  hint: ((eff[d['key']] as Map?)?[e.key])?.toString(),
                                ),
                            ],
                        ],
                      ),
                    const Muted('별 기준(star1~3)은 점수 기준입니다. 결과 검증 규칙(최대 점수·최소 시간)은 모듈이 정합니다.'),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('취소')),
                  const SizedBox(width: 8),
                  FilledButton(key: const Key('game-save'), onPressed: _busy ? null : _save, child: const Text('저장')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
