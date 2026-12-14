/// ⚙️ 행사 종료 설정(보상 유예) · 📜 미션 완주 인증서(A5) (legacy admin_event.js staticPanel).
/// 입력칸이 있어 주기적 새로 고침과 분리한다(입력 중에 지워지지 않도록).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../print/print_service.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/form_fields.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

class EventSettingsPanel extends ConsumerStatefulWidget {
  const EventSettingsPanel({super.key});
  @override
  ConsumerState<EventSettingsPanel> createState() => _EventSettingsPanelState();
}

class _EventSettingsPanelState extends ConsumerState<EventSettingsPanel> {
  final _grace = TextEditingController();
  final _names = TextEditingController();
  final _title = TextEditingController();
  final _text = TextEditingController();
  final _date = TextEditingController();
  String _band = 'all';
  bool _onlyDone = true;
  List<Map<String, Object?>> _bands = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_grace, _names, _title, _text, _date]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final f = await ref.read(apiClientProvider).get('/api/admin/final');
    if (!mounted || !f.ok) return;
    final c = (f['certificate'] as Map?)?.cast<String, Object?>() ?? const {};
    setState(() {
      _grace.text = '${((f['event'] as Map?)?['grace_sec']) ?? ''}';
      _title.text = '${c['certificate_title'] ?? ''}';
      _text.text = '${c['certificate_text'] ?? ''}';
      _date.text = '${c['certificate_date'] ?? ''}';
      _bands = [for (final b in (f['bands'] as List? ?? const [])) (b as Map).cast<String, Object?>()];
      _loaded = true;
    });
  }

  Future<void> _saveGrace() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/event', {'action': 'grace', 'grace_sec': int.tryParse(_grace.text.trim()) ?? _grace.text});
    if (mounted) await showResult(context, r, '보상 유예 시간을 저장했습니다.');
  }

  Future<void> _saveCert() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/final/certificate', {
      'certificate_title': _title.text,
      'certificate_text': _text.text,
      'certificate_date': _date.text,
    });
    if (mounted) await showResult(context, r, '인증서 문구를 저장했습니다.');
  }

  /// PDF (A5) — 기본 인쇄 경로
  Future<void> _print() async {
    final names = _names.text.replaceAll(RegExp(r'\s'), '');
    await printPdf(
      context,
      ref,
      (ps) => names.isNotEmpty
          ? ps.certificates(names: names.split(','), doneOnly: _onlyDone)
          : ps.certificates(band: _band, doneOnly: _onlyDone),
    );
  }

  /// 예전 HTML 인쇄 페이지(브라우저) — 예비 경로
  Future<void> _printHtml() async {
    final names = _names.text.replaceAll(RegExp(r'\s'), '');
    final q = names.isNotEmpty ? 'names=${Uri.encodeQueryComponent(names)}' : 'band=${Uri.encodeQueryComponent(_band)}';
    await openPrintPage(
      ref.read(apiClientProvider),
      '/admin/print/certificates?$q${_onlyDone ? '&done_only=1' : ''}',
      dataDir: ref.read(engineInfoProvider).dataDir,
      name: 'certificates',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      key: const Key('event-settings-panel'),
      title: '⚙️ 행사 종료 설정 · 📜 미션 완주 인증서 (A5)',
      children: !_loaded
          ? const [LinearProgressIndicator()]
          : [
              RowWrap(
                children: [
                  const Text('종료 후 보상 유예: [행사 종료] 전에 시작한 게임은 종료 후'),
                  NumberField(controller: _grace, width: 90, fieldKey: const Key('grace-sec')),
                  const Text('초 안에 제출하면 보상을 인정합니다.'),
                  OutlinedButton(onPressed: _saveGrace, child: const Text('저장')),
                ],
              ),
              const Divider(height: 24),
              RowWrap(
                children: [
                  const Text('대상'),
                  DropdownButton<String>(
                    value: _bands.any((b) => b['key'] == _band) ? _band : 'all',
                    items: [
                      const DropdownMenuItem(value: 'all', child: Text('전체 학생')),
                      for (final b in _bands) DropdownMenuItem(value: '${b['key']}', child: Text('${b['name']}')),
                    ],
                    onChanged: (v) => setState(() => _band = v ?? 'all'),
                  ),
                  const Text('또는'),
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _names,
                      decoration: const InputDecoration(isDense: true, border: OutlineInputBorder(), hintText: '학생 이름(쉼표로 여러 명, 선택)'),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(value: _onlyDone, onChanged: (v) => setState(() => _onlyDone = v ?? true)),
                      const Text('완료 미션 1개 이상만'),
                    ],
                  ),
                  FilledButton(onPressed: _print, child: const Text('인증서 인쇄')),
                  TextButton(onPressed: _printHtml, child: const Text('브라우저로 열기')),
                ],
              ),
              const SizedBox(height: 12),
              RowWrap(
                children: [
                  LimitedTextField(label: '제목', controller: _title, maxLength: 30, width: 260),
                  LimitedTextField(label: '날짜 표시', controller: _date, maxLength: 30, width: 260, hint: '비우면 인쇄하는 날짜'),
                ],
              ),
              const SizedBox(height: 8),
              LimitedTextField(label: '본문 문구', controller: _text, maxLength: 120),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _saveCert, child: const Text('문구 저장')),
            ],
    );
  }
}
