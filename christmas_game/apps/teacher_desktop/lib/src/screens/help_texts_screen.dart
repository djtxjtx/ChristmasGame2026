/// 도움말 번역 (v3.4, legacy admin_help.js): 항목마다 한국어 / Русский / 中文 을 나란히 고치고 저장(각 칸 서버 max 자 이내),
/// 항목별·전체 기본 번역으로 되돌리기. 번역 문구는 모두 서버(settings.help_texts + seed)에서 온다(CLAUDE.md 14).
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class HelpTextsScreen extends ConsumerStatefulWidget {
  const HelpTextsScreen({super.key});
  @override
  ConsumerState<HelpTextsScreen> createState() => _HelpTextsScreenState();
}

class _HelpTextsScreenState extends ConsumerState<HelpTextsScreen> {
  /// 언어 코드·이름 (서버 langs, 없으면 legacy 와 같은 3개)
  List<(String, String)> _langs = const [('ko', '한국어'), ('ru', 'Русский'), ('zh', '中文')];
  int _max = 200;
  List<Map<String, Object?>> _items = const [];
  final Map<String, TextEditingController> _ctl = {}; // '<key>|<lang>'
  String? _error;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/help_texts');
    if (!mounted) return;
    if (!d.ok) {
      setState(() => _error = d.error ?? '도움말 번역을 불러오지 못했습니다.');
      return;
    }
    final langs = [
      for (final l in (d['langs'] as List? ?? const []))
        if (l is Map) ('${l['code']}', '${l['name']}'),
    ];
    if (langs.isNotEmpty) _langs = langs;
    _render(d.data);
  }

  void _render(Map<String, Object?> d) {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _ctl.clear();
    setState(() {
      _max = (d['max'] as num?)?.toInt() ?? _max;
      _items = [for (final it in (d['items'] as List? ?? const [])) (it as Map).cast<String, Object?>()];
      for (final it in _items) {
        for (final (lg, _) in _langs) {
          _ctl['${it['key']}|$lg'] = TextEditingController(text: '${it[lg] ?? ''}');
        }
      }
      _loaded = true;
      _error = null;
    });
  }

  Future<void> _save() async {
    final items = <String, Map<String, String>>{};
    _ctl.forEach((k, c) {
      final i = k.lastIndexOf('|');
      (items[k.substring(0, i)] ??= {})[k.substring(i + 1)] = c.text;
    });
    final r = await ref.read(apiClientProvider).post('/api/admin/help_texts', {'items': items});
    if (!mounted) return;
    if (r.ok) {
      showToast(r.message ?? '저장했습니다.');
      _render(r.data);
    } else {
      await showErrorDialog(context, r.errorText);
    }
  }

  Future<void> _reset({String? key, String? label}) async {
    final ok = await confirmDialog(
      context,
      message: key != null ? "'$label' 항목을 기본 번역으로 되돌릴까요?" : '모든 도움말 번역을 기본 번역으로 되돌릴까요? (관리자가 고친 내용이 지워집니다)',
    );
    if (!ok || !mounted) return;
    final r = await ref.read(apiClientProvider).post('/api/admin/help_texts', {'reset': true, 'key': ?key});
    if (!mounted) return;
    if (r.ok) {
      showToast(r.message ?? '기본 번역으로 되돌렸습니다.');
      _render(r.data);
    } else {
      await showErrorDialog(context, r.errorText);
    }
  }

  Widget _field(Map<String, Object?> it, String lg, String name) {
    final c = _ctl['${it['key']}|$lg']!;
    final empty = lg != 'ko' && '${it[lg] ?? ''}'.trim().isEmpty;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: c,
      builder: (context, v, _) {
        final left = _max - v.text.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (empty) TextSpan(text: ' (비어 있음 → 학생에게 한국어로 보임)', style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
                ],
              ),
            ),
            const SizedBox(height: 4),
            TextField(
              key: Key('help-${it['key']}-$lg'),
              controller: c,
              minLines: 3,
              maxLines: 4,
              inputFormatters: [LengthLimitingTextInputFormatter(_max)],
              decoration: InputDecoration(isDense: true, border: const OutlineInputBorder(), helperText: '남은 글자 $left / $_max'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return Center(child: Text(_error!));
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return ListView(
      key: const Key('help-texts-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('도움말 번역'),
        Panel(
          key: const Key('help-texts-panel'),
          title: '🌐 도움말 번역 (Русский · 中文)',
          children: [
            Note.text('⚠️ 원어민 교사 검수 필요 — 러시아어·중국어 기본 번역은 자동으로 준비한 초안입니다. 행사 전에 원어민 선생님께 확인받아 고쳐 주세요.', red: true),
            Muted(
              '학생 화면의 메뉴·버튼·게임은 한국어 그대로이고, [?] 도움말·그림 카드 번역 줄·설명 듣기만 학생이 고른 언어로 바뀝니다. 번역 칸을 비우면 그 항목은 한국어로 보입니다. '
              '각 칸 $_max자 이내, 글자는 그대로(HTML 해석 없이) 보입니다. 게임별 그림 카드 번역은 [게임 관리] > 게임 수정 > 그림 설명 카드 에서 고칩니다.',
            ),
            for (final it in _items)
              Container(
                key: Key('help-item-${it['key']}'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFE3E7EE)))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RowWrap(
                      children: [
                        Text('${it['icon'] ?? ''} ${it['label'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        Muted('${it['key']}'),
                        if (it['custom'] == true) const StatusTag('관리자 수정값', kind: StatusTagKind.warn),
                        if (it['custom'] == true)
                          OutlinedButton(
                            key: Key('help-reset-${it['key']}'),
                            onPressed: () => _reset(key: '${it['key']}', label: '${it['label']}'),
                            child: const Text('이 항목 기본 번역으로'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LayoutBuilder(
                      builder: (context, c) {
                        final cols = c.maxWidth >= 700 ? _langs.length : 1;
                        final w = (c.maxWidth - 10 * (cols - 1)) / cols;
                        return Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [for (final (lg, name) in _langs) SizedBox(width: w, child: _field(it, lg, name))],
                        );
                      },
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            RowWrap(
              children: [
                FilledButton(key: const Key('help-texts-save'), onPressed: _save, child: const Text('도움말 번역 저장')),
                OutlinedButton(key: const Key('help-texts-reset'), onPressed: () => _reset(), child: const Text('기본 번역으로 되돌리기')),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
