// 실시간 랭킹 (legacy ranking.html / ranking_bands.js). 누적 획득 코인 기준, 같은 코인 = 같은 순위.
// 학생: [내 학년대] [학년대마다 탭…] [전체] — 탭은 서버의 학년대 구성(settings.rank_groups)으로 만든다.
// 교실 화면(/board): 관리자 설정 rank_board_mode = bands | rotate | all, 행사 종료 후 확정 순위면 "최종 순위" + 색종이.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../text/cg_text.dart';
import '../ui/confetti.dart';
import '../ui/notice_bar.dart';
import '../ui/polling.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _emptyBand = '아직 기록이 없어요';
const _emptyDefault = '아직 기록이 없어요. 첫 번째 주인공이 되어 보세요!';
String _medal(int r) => r >= 1 && r <= 3 ? const ['🥇', '🥈', '🥉'][r - 1] : '$r';

class RankingPage extends StatefulWidget {
  const RankingPage({super.key, this.board = false});
  final bool board;
  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> with Polling {
  Json? d;
  String? error;
  String? tab;
  int rotIdx = 0;
  Timer? rotTimer;
  final confetti = ConfettiController();
  DateTime? lastFx;
  final tabsScroll = ScrollController();

  bool get board => widget.board;

  @override
  void initState() {
    super.initState();
    startPolling(Duration(seconds: board ? 5 : 10), _load);
  }

  @override
  void dispose() {
    rotTimer?.cancel();
    tabsScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/ranking/bands${board ? '?board=1' : ''}');
      if (!mounted) return;
      if (!r.ok) {
        setState(() => error = r.s('error'));
        return;
      }
      setState(() {
        d = r;
        error = null;
      });
      if (board) {
        final sec = r.i('rotate_sec', 10) <= 0 ? 10 : r.i('rotate_sec', 10);
        if (r['mode'] == 'rotate' && rotTimer == null) {
          rotTimer = Timer.periodic(Duration(seconds: sec), (_) {
            if (mounted && d?['mode'] == 'rotate') setState(() => rotIdx++);
          });
        }
        if (r['mode'] != 'rotate' && rotTimer != null) {
          rotTimer!.cancel();
          rotTimer = null;
        }
        if (r.b('final') && (lastFx == null || DateTime.now().difference(lastFx!).inSeconds >= 30)) {
          lastFx = DateTime.now();
          confetti.burst(160, life: 240);
        }
      }
    } catch (_) {}
  }

  String _title() {
    final d = this.d;
    final ev = d?.s('event_name') ?? '';
    if (board && d != null && d.b('final')) return '🏆 ${ev.isNotEmpty ? '$ev ' : ''}최종 순위';
    if (ev.isNotEmpty) return '🏆 $ev 랭킹';
    return '🏆 실시간 랭킹';
  }

  @override
  Widget build(BuildContext context) {
    final d = this.d;
    final sz = board ? 1.6 : 1.0;
    final children = <Widget>[
      if (board) const BoardNotices(),
      const SnowTop(),
      const SizedBox(height: 6),
      H1(_title(), color: Colors.white, center: true, size: board ? 42 : 23),
      CGText(error ?? (d == null ? '' : _sub(d)),
          domFallback: true, textAlign: TextAlign.center, style: TextStyle(color: C.light, fontSize: 15 * (board ? 1.4 : 1))),
    ];
    if (d != null) {
      if (board) {
        children.addAll(_boardBody(d, sz));
      } else {
        children.addAll(_studentBody(d));
      }
    }
    children.add(PromoSlot('ranking_board', height: board ? 110 : 64, refreshSec: board ? 60 : 0));
    if (!board) children.add(Center(child: Btn('미션 지도로', kind: BtnKind.ghost, onTap: () => context.go('/map'))));
    return PageShell(
      maxWidth: board ? 1200 : 480,
      top: board ? null : const NoticeBanner(where: 'ranking'),
      overlay: [if (board) Positioned.fill(child: ConfettiLayer(controller: confetti))],
      children: children,
    );
  }

  String _sub(Json d) {
    var sub = '참가 ${d['total']}명';
    final me = d.mo('me');
    if (!board && me != null) {
      sub += me['group_key'] != null
          ? ' · 내 순위 ${me.s('group_name')} ${me['rank']}위 · 전체 ${me['overall_rank']}위'
          : ' · 내 순위 전체 ${me['overall_rank']}위';
      sub += ' (🪙${me['coins']})';
    }
    return sub;
  }

  Json? _group(Json d, String key) {
    for (final g in d.l('groups')) {
      if (g['key'] == key) return g;
    }
    return null;
  }

  List<Widget> _studentBody(Json d) {
    final me = d.mo('me');
    final tabs = <(String, String)>[
      if (me != null && me['group_key'] != null) ('mine', '내 학년대'),
      for (final g in d.l('groups')) (g.s('key'), g.s('name')),
      ('all', '전체'),
    ];
    if (tab == null || !tabs.any((t) => t.$1 == tab)) tab = tabs.first.$1;
    final key = tab == 'mine' ? me!.s('group_key') : tab!;
    final g = key == 'all' ? null : _group(d, key);
    final rows = g != null ? g.l('rows') : d.m('all').l('rows');
    final count = g != null ? g['count'] : d.m('all')['count'];
    final grades = (g?['grades'] as List?)?.join('·') ?? '';
    return [
      const SizedBox(height: 8),
      SizedBox(
        height: 56,
        child: ListView(
          controller: tabsScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
          children: [
            for (final t in tabs)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Semantics(
                  container: true,
                  button: true,
                  selected: t.$1 == tab,
                  label: 'tab ${t.$2}',
                  excludeSemantics: true,
                  onTap: () => setState(() => tab = t.$1),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => tab = t.$1),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 64, minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: t.$1 == tab ? C.gold : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(24)),
                      child: CGText(t.$2, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: t.$1 == tab ? C.ink : Colors.white)),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      CardBox(
        margin: const EdgeInsets.only(top: 4, bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            label: 'band-title',
            child: CGText('${g != null ? '${g.s('name')} ($grades)' : '전체'} · $count명',
                domFallback: true, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 6),
          _table(rows, g != null && (g['count'] ?? 0) == 0 ? _emptyBand : _emptyDefault, 1),
        ]),
      ),
    ];
  }

  Widget _table(List<Json> rows, String empty, double sz) {
    if (rows.isEmpty) {
      return Padding(padding: const EdgeInsets.all(12), child: Muted(empty, center: true, size: 14.5 * sz));
    }
    return Column(children: [
      for (final r in rows)
        Container(
          color: r.b('me') ? const Color(0xFFFFF7E0) : null,
          padding: EdgeInsets.symmetric(vertical: 10 * sz, horizontal: 6),
          decoration: null,
          child: Semantics(
            container: true,
            label: 'rank-row ${r['rank']} ${r.s('name')}${r.b('me') ? ' me' : ''}',
            child: Row(children: [
              SizedBox(
                width: 44 * sz,
                child: CGText(_medal(r.i('rank')), textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16 * sz)),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    WidgetSpan(alignment: PlaceholderAlignment.baseline, baseline: TextBaseline.alphabetic, child: CGText(r.s('name'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16 * sz))),
                    TextSpan(text: ' ${r.s('grade')}', style: TextStyle(color: C.muted, fontSize: 14 * sz)),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              CGText('🪙${r['coins']} ⭐${r['stars']}', maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5 * sz)),
            ]),
          ),
        ),
    ]);
  }

  List<Widget> _boardBody(Json d, double sz) {
    final mode = d.s('mode');
    final groups = d.l('groups');
    if (mode == 'bands' && groups.isNotEmpty) {
      return [
        const SizedBox(height: 12),
        Semantics(
          label: 'board-mode bands',
          child: LayoutBuilder(builder: (c, cons) {
            final cols = (cons.maxWidth / 280).floor().clamp(1, 6);
            final w = (cons.maxWidth - 12 * (cols - 1)) / cols;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final g in groups)
                SizedBox(
                  width: w,
                  child: CardBox(
                    margin: EdgeInsets.zero,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      CGText(g.s('name'), domFallback: true, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                      CGText('${(g['grades'] as List? ?? []).join('·')} · ${g['count']}명', style: const TextStyle(color: C.muted, fontSize: 17)),
                      const SizedBox(height: 8),
                      if ((g['count'] ?? 0) == 0)
                        const CGText(_emptyBand, style: TextStyle(color: C.muted, fontSize: 20))
                      else
                        for (final r in g.l('rows'))
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(children: [
                              SizedBox(width: 48, child: CGText(_medal(r.i('rank')), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
                              Expanded(child: CGText(r.s('name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
                              CGText('🪙${r['coins']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                            ]),
                          ),
                    ]),
                  ),
                ),
            ]);
          }),
        ),
      ];
    }
    if (mode == 'rotate' && groups.isNotEmpty) {
      final i = rotIdx % groups.length;
      final g = groups[i];
      return [
        CardBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              label: 'board-mode rotate',
              child: CGText('${g.s('name')} (${(g['grades'] as List? ?? []).join('·')}) · ${g['count']}명  ${i + 1}/${groups.length}',
                  domFallback: true, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
            ),
            _table(g.l('rows'), (g['count'] ?? 0) == 0 ? _emptyBand : _emptyDefault, sz),
          ]),
        ),
      ];
    }
    return [
      CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (mode == 'all') Semantics(label: 'board-mode all', child: const CGText('전체', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800))),
          _table(d.m('all').l('rows'), _emptyDefault, sz),
        ]),
      ),
    ];
  }
}
