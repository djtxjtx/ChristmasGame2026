/// 명단 등록 · 로그인 카드 (legacy static/admin/admin_roster.js v3.5 mountStudents) — [학생] 화면 위쪽 상자.
/// - 스위치: 로그인 QR 사용 / 현장 회원가입 허용 (POST /api/admin/settings)
/// - 📋 명단으로 한꺼번에 등록: 1) 양식(.xlsx/.csv) 저장 2) 채운 파일 올리기 → 미리보기(아직 등록 안 됨) →
///   칸을 바로 고치고 [다시 검사] → [등록 (n명)] (확인 창) → 결과(등록/건너뜀/오류) + 결과 파일 저장(이 컴퓨터에서만) + 새 학생 로그인 카드 인쇄
/// - 🪪 로그인 카드 인쇄: 학생 고르기(검색·모두) → 인쇄 (PrintService.loginCards)
/// 사용자 입력·서버 값은 모두 Text 로만 그린다.
library;

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../print/print_service.dart';
import '../state/providers.dart';
import '../util/files.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

const rosterFileType = XTypeGroup(
  label: '명단 (엑셀·CSV)',
  extensions: ['xlsx', 'csv'],
  mimeTypes: ['application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'text/csv'],
  uniformTypeIdentifiers: ['org.openxmlformats.spreadsheetml.sheet', 'public.comma-separated-values-text'],
);

/// 파일 고르기 (테스트에서 바꿔 끼울 수 있게)
typedef RosterFilePicker = Future<UploadFile?> Function();

/// 통합 테스트용: 설정하면 파일 창 대신 이것을 부른다(실제 앱에서는 null).
RosterFilePicker? debugRosterFilePicker;

Future<UploadFile?> pickRosterFile() async {
  if (debugRosterFilePicker != null) return debugRosterFilePicker!();
  final f = await openFile(acceptedTypeGroups: const [rosterFileType]);
  if (f == null) return null;
  final bytes = await f.readAsBytes();
  final isCsv = f.name.toLowerCase().endsWith('.csv');
  return UploadFile(
    filename: f.name,
    bytes: bytes,
    contentType: isCsv ? 'text/csv' : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );
}

/// 화면을 옮겨 다녀도 유지 (legacy 모듈 변수 state)
class _RosterState {
  bool open = false;
  List<Map<String, Object?>>? rows;
  Map<String, Object?>? summary;
  Map<String, Object?>? result;
  final Set<int> selected = {};
}

final _st = _RosterState();

List<Map<String, Object?>> _maps(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, Object?>()];

class RosterPanel extends ConsumerStatefulWidget {
  /// 등록 뒤 학생 표를 다시 불러오게 한다.
  final VoidCallback? onRegistered;

  /// 학생 목록(로그인 카드 고르기). 학생 화면이 이미 불러온 것을 넘긴다.
  final List<Map<String, Object?>> students;
  final RosterFilePicker picker;
  const RosterPanel({super.key, this.onRegistered, this.students = const [], this.picker = pickRosterFile});

  @override
  ConsumerState<RosterPanel> createState() => _RosterPanelState();
}

class _RosterPanelState extends ConsumerState<RosterPanel> {
  Map<String, Object?>? _status;
  bool _busy = false;
  final _cardQ = TextEditingController();
  // 미리보기 칸 (행 i, 필드) → controller
  final Map<String, TextEditingController> _ctl = {};

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  @override
  void dispose() {
    _cardQ.dispose();
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStatus() async {
    final st = await ref.read(apiClientProvider).get('/api/admin/roster/status');
    if (mounted && st.ok) setState(() => _status = st.data);
  }

  void _setRows(List<Map<String, Object?>>? rows, Map<String, Object?>? summary) {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _ctl.clear();
    _st.rows = rows;
    _st.summary = summary;
  }

  TextEditingController _c(int i, String field) =>
      _ctl.putIfAbsent('$i/$field', () => TextEditingController(text: '${_st.rows![i][field] ?? ''}')..addListener(() => _st.rows![i][field] = _ctl['$i/$field']!.text));

  List<Map<String, Object?>> _plainRows() => [
    for (final r in _st.rows!) {'name': r['name'], 'grade': r['grade'], 'pin': r['pin']},
  ];

  Future<void> _toggleSetting(String key, String label, bool v) async {
    final d = await ref.read(apiClientProvider).post('/api/admin/settings', {key: v});
    if (!mounted) return;
    if (d.ok) {
      showToast('$label${v ? ' 켬' : ' 끔'}');
      setState(() => _status = {...?_status, key: v});
    } else {
      await showErrorDialog(context, d.errorText);
    }
  }

  Future<void> _upload() async {
    final f = await widget.picker();
    if (f == null || !mounted) return;
    setState(() => _busy = true);
    final d = await ref.read(apiClientProvider).upload('/api/admin/roster/preview', file: f);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!d.ok) {
      await showErrorDialog(context, d.error ?? '파일을 읽지 못했습니다.');
      return;
    }
    setState(() {
      _setRows(_maps(d['rows']), (d['summary'] as Map).cast<String, Object?>());
      _st.result = null;
    });
  }

  Future<void> _revalidate() async {
    final d = await ref.read(apiClientProvider).post('/api/admin/roster/validate', {'rows': _plainRows()});
    if (!mounted) return;
    if (!d.ok) {
      await showErrorDialog(context, d.error ?? '검사하지 못했습니다.');
      return;
    }
    setState(() => _setRows(_maps(d['rows']), (d['summary'] as Map).cast<String, Object?>()));
  }

  Future<void> _register() async {
    final s = _st.summary ?? const {};
    final okN = s['ok'] ?? 0, skip = (s['skip'] as num?) ?? 0, error = (s['error'] as num?) ?? 0;
    final msg =
        '$okN명을 등록합니다.${skip > 0 ? '\n이미 등록된 $skip명은 건너뜁니다(기존 학생은 바꾸지 않음).' : ''}'
        '${error > 0 ? '\n오류 $error명은 등록하지 않습니다.' : ''}\n계속할까요?';
    if (!await confirmDialog(context, message: msg)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final d = await ref.read(apiClientProvider).post('/api/admin/roster/register', {'rows': _plainRows()});
    if (!mounted) return;
    setState(() => _busy = false);
    if (!d.ok) {
      await showErrorDialog(context, d.error ?? '등록하지 못했습니다.');
      return;
    }
    setState(() {
      _st.result = d.data;
      _setRows(null, null);
    });
    showToast(d.message ?? '');
    widget.onRegistered?.call();
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    if (st == null) return const Panel(title: '명단 등록 · 로그인 카드', children: [LinearProgressIndicator()]);
    final api = ref.read(apiClientProvider);
    return Panel(
      key: const Key('roster-panel'),
      title: '명단 등록 · 로그인 카드',
      children: [
        _switch(st, 'login_qr_enabled', '로그인 QR 사용', '끄면 로그인 카드의 QR 을 찍어도 로그인되지 않고 이름·비밀번호로 로그인하라고 안내합니다.'),
        _switch(st, 'allow_signup', '현장 회원가입 허용', '끄면 회원가입 카드(JOIN)·회원가입 화면에 "선생님께 로그인 카드를 받으세요"가 나옵니다.'),
        const SizedBox(height: 6),
        OutlinedButton(key: const Key('roster-open'), onPressed: () => setState(() => _st.open = !_st.open), child: const Text('📋 명단으로 한꺼번에 등록')),
        if (_st.open) ...[
          const SizedBox(height: 8),
          RowWrap(
            children: [
              const Text('1) 양식 내려받기: '),
              OutlinedButton(
                key: const Key('roster-template-xlsx'),
                onPressed: () => saveDownload(api, '/api/admin/roster/template.xlsx', suggestedName: 'student_roster_template.xlsx', types: const [xlsxType]),
                child: const Text('엑셀 양식(.xlsx)'),
              ),
              OutlinedButton(
                key: const Key('roster-template-csv'),
                onPressed: () => saveDownload(api, '/api/admin/roster/template.csv', suggestedName: 'student_roster_template.csv', types: const [csvType]),
                child: const Text('CSV 양식'),
              ),
              const Muted(' — 열: 이름, 학년(초1~고3), 비밀번호(선택, 숫자 4~8자리 · 빈 칸이면 쉬운 번호를 피해 4자리 자동)'),
            ],
          ),
          const SizedBox(height: 8),
          RowWrap(
            children: [
              const Text('2) 채운 파일 올리기 (아직 등록되지 않고 미리보기만 나옵니다): '),
              FilledButton.tonal(key: const Key('roster-file'), onPressed: _busy ? null : _upload, child: const Text('파일 고르기…')),
            ],
          ),
          if (_st.rows != null) _preview(),
        ],
        if (_st.result != null) _resultBox(_st.result!),
        const SizedBox(height: 14),
        _cardPanel(st),
      ],
    );
  }

  Widget _switch(Map<String, Object?> st, String key, String label, String help) => Row(
    children: [
      Switch(key: Key('roster-sw-$key'), value: st[key] == true, onChanged: (v) => _toggleSetting(key, label, v)),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
      Expanded(child: Muted(' — $help')),
    ],
  );

  Widget _preview() {
    final rows = _st.rows!;
    final s = _st.summary ?? const {};
    final okN = (s['ok'] as num?)?.toInt() ?? 0;
    final err = (s['error'] as num?)?.toInt() ?? 0;
    Widget cell(int i, String field, String ph, double w) {
      final bad = ((rows[i]['errors'] as Map?) ?? const {}).containsKey(field);
      return SizedBox(
        width: w,
        child: TextField(
          key: Key('rr-$i-$field'),
          controller: _c(i, field),
          decoration: InputDecoration(
            isDense: true,
            hintText: ph,
            border: const OutlineInputBorder(),
            enabledBorder: bad ? const OutlineInputBorder(borderSide: BorderSide(color: Color(0xFFC62828), width: 2)) : null,
          ),
          onSubmitted: (_) => _revalidate(),
        ),
      );
    }

    return Column(
      key: const Key('roster-preview'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        RowWrap(
          key: const Key('roster-summary'),
          children: [
            Text('등록 가능 $okN명', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('건너뜀 ${s['skip'] ?? 0}명', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('오류 $err명', style: TextStyle(fontWeight: FontWeight.bold, color: err > 0 ? const Color(0xFFC62828) : null)),
            const Muted('빨간 줄은 칸을 고친 뒤 [다시 검사]를 누르세요. 오류 줄은 등록하지 않습니다.'),
          ],
        ),
        const SizedBox(height: 6),
        const Row(
          children: [
            SizedBox(width: 44, child: Text('#', style: TextStyle(fontWeight: FontWeight.bold))),
            SizedBox(width: 160, child: Text('이름', style: TextStyle(fontWeight: FontWeight.bold))),
            SizedBox(width: 6),
            SizedBox(width: 100, child: Text('학년', style: TextStyle(fontWeight: FontWeight.bold))),
            SizedBox(width: 6),
            SizedBox(width: 140, child: Text('비밀번호(선택)', style: TextStyle(fontWeight: FontWeight.bold))),
            SizedBox(width: 10),
            Text('검사 결과', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (c, i) {
              final r = rows[i];
              final status = '${r['status']}';
              final bg = switch (status) {
                'error' => const Color(0xFFFDECEC),
                'skip' => const Color(0xFFF1F1F1),
                _ => const Color(0xFFF3FBF5),
              };
              return Container(
                key: Key('rr-row-$i'),
                color: bg,
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(width: 44, child: Text('${i + 1}')),
                    cell(i, 'name', '이름', 160),
                    const SizedBox(width: 6),
                    cell(i, 'grade', '학년', 100),
                    const SizedBox(width: 6),
                    cell(i, 'pin', '빈 칸 = 자동', 140),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${status == 'skip' ? '건너뜀 · ' : status == 'error' ? '오류 · ' : ''}${r['message'] ?? ''}',
                        key: Key('rr-msg-$i'),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: status == 'error' ? const Color(0xFFC62828) : (status == 'skip' ? const Color(0xFF777777) : null),
                          fontWeight: status == 'error' ? FontWeight.bold : null,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        RowWrap(
          children: [
            OutlinedButton(key: const Key('roster-revalidate'), onPressed: _busy ? null : _revalidate, child: const Text('다시 검사')),
            FilledButton(
              key: const Key('roster-register'),
              onPressed: okN == 0 || _busy ? null : _register,
              child: Text(_busy ? '등록 중… (비밀번호 암호화에 몇 초 걸려요)' : '등록 ($okN명)'),
            ),
            TextButton(onPressed: () => setState(() => _setRows(null, null)), child: const Text('취소')),
          ],
        ),
      ],
    );
  }

  Widget _resultBox(Map<String, Object?> d) {
    final api = ref.read(apiClientProvider);
    final rid = Uri.encodeComponent('${d['result_id']}');
    final ids = [
      for (final r in _maps(d['rows']))
        if (r['status'] == 'registered' && r['id'] != null) (r['id'] as num).toInt(),
    ];
    return Note(
      key: const Key('roster-result'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${d['message']}', key: const Key('roster-result-msg'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          RowWrap(
            children: [
              if (d['can_download'] == true) ...[
                const Text('결과 파일(이름·학년·비밀번호·결과): '),
                OutlinedButton(
                  key: const Key('roster-result-xlsx'),
                  onPressed: () => saveDownload(api, '/api/admin/roster/result/$rid.xlsx', suggestedName: 'student_roster_result.xlsx', types: const [xlsxType]),
                  child: const Text('엑셀 내려받기'),
                ),
                OutlinedButton(
                  key: const Key('roster-result-csv'),
                  onPressed: () => saveDownload(api, '/api/admin/roster/result/$rid.csv', suggestedName: 'student_roster_result.csv', types: const [csvType]),
                  child: const Text('CSV 내려받기'),
                ),
              ] else
                const Text('결과 파일·로그인 카드(비밀번호 포함)는 서버 컴퓨터에서만 내려받을 수 있습니다. '),
              if (ids.isNotEmpty)
                FilledButton(
                  key: const Key('roster-result-print'),
                  onPressed: () => printPdf(context, ref, (ps) => ps.loginCards(ids: ids)),
                  child: Text('새로 등록한 ${ids.length}명 로그인 카드 인쇄'),
                ),
              TextButton(onPressed: () => setState(() => _st.result = null), child: const Text('닫기')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cardPanel(Map<String, Object?> st) {
    final students = [for (final s in widget.students) if (s['disabled'] != true) s];
    final q = _cardQ.text;
    final visible = [for (final s in students) if (q.isEmpty || '${s['name']}'.contains(q)) s];
    final selCount = students.where((s) => _st.selected.contains((s['id'] as num).toInt())).length;
    final allOn = students.isNotEmpty && selCount == students.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('🪪 로그인 카드 인쇄 (A4 한 장에 8명)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
        if (st['can_print_cards'] != true) Note.text('비밀번호·로그인 QR 이 들어간 카드는 보안을 위해 서버 컴퓨터(localhost)에서만 인쇄할 수 있습니다.', red: true),
        Muted(
          '카드: 이름·학년·비밀번호·바로 로그인 QR${st['has_wifi'] == true ? '·Wi-Fi QR' : ' (Wi-Fi 를 설정하면 Wi-Fi QR 도 들어갑니다)'}'
          '. 카드는 비밀번호와 같으니 학생에게 직접 나눠 주세요. 잃어버리면 학생 표의 [로그인 카드 다시 발급]을 누르세요.',
        ),
        RowWrap(
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Checkbox(
                  key: const Key('roster-card-all'),
                  value: allOn,
                  onChanged: (v) => setState(() {
                    for (final s in students) {
                      final id = (s['id'] as num).toInt();
                      v == true ? _st.selected.add(id) : _st.selected.remove(id);
                    }
                  }),
                ),
                const Text('모두'),
              ],
            ),
            SizedBox(
              width: 160,
              child: TextField(
                controller: _cardQ,
                decoration: const InputDecoration(hintText: '이름 검색', isDense: true, border: OutlineInputBorder()),
                onChanged: (_) => setState(() {}),
              ),
            ),
            FilledButton(
              key: const Key('roster-print-selected'),
              onPressed: () {
                final ids = [for (final s in students) if (_st.selected.contains((s['id'] as num).toInt())) (s['id'] as num).toInt()];
                if (ids.isEmpty) {
                  showErrorDialog(context, '카드를 인쇄할 학생을 고르세요.');
                  return;
                }
                printPdf(context, ref, (ps) => ps.loginCards(ids: ids));
              },
              child: const Text('선택한 학생 로그인 카드 인쇄'),
            ),
            Muted('선택 $selCount명 / 전체 ${students.length}명'),
          ],
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: SingleChildScrollView(
            child: Wrap(
              key: const Key('roster-card-list'),
              spacing: 4,
              runSpacing: 2,
              children: [
                for (final s in visible)
                  SizedBox(
                    width: 170,
                    child: Row(
                      children: [
                        Checkbox(
                          value: _st.selected.contains((s['id'] as num).toInt()),
                          onChanged: (v) => setState(() {
                            final id = (s['id'] as num).toInt();
                            v == true ? _st.selected.add(id) : _st.selected.remove(id);
                          }),
                        ),
                        Flexible(child: Text('${s['name']} (${s['grade']})', overflow: TextOverflow.ellipsis)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
