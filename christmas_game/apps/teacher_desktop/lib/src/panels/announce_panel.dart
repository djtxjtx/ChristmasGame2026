/// v3.7 📢 전체 공지 패널 (legacy admin_notice.js announcePanel). 입력칸은 고정, 게시 중·기록만 5초마다 새로 고침.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../util/ko_format.dart';
import '../widgets/data_table.dart';
import '../widgets/panel.dart';
import '../widgets/polling.dart';
import '../widgets/toast.dart';

class AnnouncePanel extends ConsumerStatefulWidget {
  const AnnouncePanel({super.key});
  @override
  ConsumerState<AnnouncePanel> createState() => _AnnouncePanelState();
}

class _AnnouncePanelState extends ConsumerState<AnnouncePanel> with PollingMixin {
  static const max = 60;
  final _text = TextEditingController();
  final _quickEdit = TextEditingController();
  String _target = 'all';
  int _dur = 0;
  bool _important = false;
  bool _sending = false;
  Map<String, Object?>? _d;
  String _quickSig = '';

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 5), _refresh);
  }

  @override
  void dispose() {
    _text.dispose();
    _quickEdit.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final d = await ref.read(apiClientProvider).get('/api/admin/announce');
    if (!mounted || !d.ok) return;
    setState(() {
      _d = d.data;
      final sig = jsonEncode(d['quick']);
      if (sig != _quickSig) {
        _quickSig = sig;
        _quickEdit.text = [for (final q in (d['quick'] as List? ?? const [])) '$q'].join('\n');
      }
      final bands = (d['bands'] as List? ?? const []);
      if (_target != 'all' && !bands.any((b) => (b as Map)['key'] == _target)) _target = 'all';
    });
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) {
      await showErrorDialog(context, '공지 내용을 입력하세요.');
      return;
    }
    setState(() => _sending = true);
    final r = await ref.read(apiClientProvider).post('/api/admin/announce', {'text': t, 'target': _target, 'duration': _dur, 'important': _important});
    if (!mounted) return;
    setState(() => _sending = false);
    if (await showResult(context, r, '공지를 보냈습니다.')) {
      _text.clear();
      await _refresh();
    }
  }

  Future<void> _clear([Object? id]) async {
    final r = await ref.read(apiClientProvider).post('/api/admin/announce/clear', {'id': ?id});
    if (mounted) await showResult(context, r);
    await _refresh();
  }

  Future<void> _saveQuick() async {
    final r = await ref.read(apiClientProvider).post('/api/admin/announce/quick', {'texts': _quickEdit.text.split('\n')});
    if (!mounted) return;
    if (await showResult(context, r)) {
      _quickSig = '';
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d ?? const {};
    final bands = [for (final b in (d['bands'] as List? ?? const [])) (b as Map).cast<String, Object?>()];
    final quick = [for (final q in (d['quick'] as List? ?? const [])) '$q'];
    final live = [for (final a in (d['live'] as List? ?? const [])) (a as Map).cast<String, Object?>()];
    final hist = [for (final a in (d['history'] as List? ?? const [])) (a as Map).cast<String, Object?>()];
    return Panel(
      key: const Key('announce-panel'),
      title: '📢 전체 공지',
      children: [
        const Muted(
          '학생 휴대폰(지도·게임 소개·결과·상점·랭킹·내 정보) 맨 위 띠와 교실 대형 화면에 크게 보입니다. 게임 조작 중에는 보이지 않고, '
          '일시정지 화면·결과 화면에서 보입니다. 학생 화면에는 10~15초 안에 반영됩니다.',
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('announce-text'),
          controller: _text,
          inputFormatters: [LengthLimitingTextInputFormatter(max)],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            isDense: true,
            hintText: '학생 휴대폰 맨 위에 보일 공지 (60자 이내)',
            helperText: '남은 글자 ${max - _text.text.length} / $max',
          ),
        ),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            const Text('대상'),
            DropdownButton<String>(
              value: _target,
              items: [
                const DropdownMenuItem(value: 'all', child: Text('전체')),
                for (final b in bands)
                  DropdownMenuItem(
                    value: '${b['key']}',
                    child: Text('${b['name']}${(b['grades'] as List? ?? const []).isNotEmpty ? ' (${(b['grades'] as List).join('·')})' : ''}'),
                  ),
              ],
              onChanged: (v) => setState(() => _target = v ?? 'all'),
            ),
            const Text('게시 시간'),
            DropdownButton<int>(
              value: _dur,
              items: const [
                DropdownMenuItem(value: 0, child: Text('내릴 때까지')),
                DropdownMenuItem(value: 60, child: Text('1분')),
                DropdownMenuItem(value: 300, child: Text('5분')),
              ],
              onChanged: (v) => setState(() => _dur = v ?? 0),
            ),
            const Text('중요도'),
            DropdownButton<bool>(
              value: _important,
              items: const [
                DropdownMenuItem(value: false, child: Text('일반')),
                DropdownMenuItem(value: true, child: Text('중요 (진동)')),
              ],
              onChanged: (v) => setState(() => _important = v ?? false),
            ),
            FilledButton(key: const Key('announce-send'), onPressed: _sending ? null : _send, child: const Text('공지 보내기')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              onPressed: () => _clear(),
              child: const Text('공지 내리기'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            const Muted('빠른 공지:'),
            for (final q in quick)
              ActionChip(
                label: Text(q),
                onPressed: () => setState(() {
                  _text.text = q;
                }),
              ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('빠른 공지 문구 편집', style: TextStyle(fontSize: 14)),
          children: [
            const Muted('한 줄에 문구 하나 (각 60자 이내, 최대 8개).'),
            TextField(
              controller: _quickEdit,
              maxLines: 4,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(onPressed: _saveQuick, child: const Text('빠른 공지 문구 저장')),
            ),
          ],
        ),
        Text('지금 게시 중 (${live.length})', style: const TextStyle(fontWeight: FontWeight.bold)),
        if (live.isEmpty) const Muted('게시 중인 공지가 없습니다.'),
        for (final a in live)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: RowWrap(
              children: [
                Text(
                  '${a['text']}',
                  style: TextStyle(fontWeight: FontWeight.bold, color: a['important'] == true ? Colors.red.shade800 : null),
                ),
                Muted(
                  '대상 ${a['target_name']} · ${a['important'] == true ? '중요' : '일반'} · '
                  '${a['expires_at'] != null ? '남은 ${minSec((a['remaining_sec'] as num?) ?? 0)}' : '내릴 때까지'}',
                ),
                OutlinedButton(onPressed: () => _clear(a['id']), child: const Text('내리기')),
              ],
            ),
          ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('보낸 공지 기록 (${hist.length}건)', style: const TextStyle(fontSize: 14)),
          children: [
            if (hist.isEmpty)
              const Muted('아직 보낸 공지가 없습니다.')
            else
              CgTable(
                columns: const ['시각', '공지', '대상', '게시 시간', '중요도', '상태'],
                rows: [
                  for (final a in hist)
                    [
                      hhmm(a['created_at'] as num?),
                      a['text'],
                      a['target_name'],
                      (a['duration_sec'] as num? ?? 0) > 0 ? '${(a['duration_sec'] as num) ~/ 60}분' : '내릴 때까지',
                      a['important'] == true ? '중요' : '일반',
                      a['live'] == true ? '게시 중' : (a['cleared_at'] != null ? '내림 ${hhmm(a['cleared_at'] as num?)}' : '시간 끝'),
                    ],
                ],
              ),
          ],
        ),
      ],
    );
  }
}
