// v3.6 시상 화면 (/board?mode=awards): 확정 순위로 학년대마다 3위 → 2위 → 1위 공개.
// 다음 공개 = 화면 클릭 · 스페이스 키 · 관리자 화면 [시상: 다음 공개] (관리자 로그인한 브라우저에서만 넘어감).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../text/cg_text.dart';
import '../ui/confetti.dart';
import '../ui/notice_bar.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _icon = {1: '🥇', 2: '🥈', 3: '🥉'};

class AwardsPage extends StatefulWidget {
  const AwardsPage({super.key});
  @override
  State<AwardsPage> createState() => _AwardsPageState();
}

class _AwardsPageState extends State<AwardsPage> {
  Json? d;
  int shown = -1;
  bool busy = false;
  Timer? timer;
  final confetti = ConfettiController();
  final focus = FocusNode();
  int popKey = 0;

  @override
  void initState() {
    super.initState();
    _load();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  @override
  void dispose() {
    timer?.cancel();
    focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/board/awards');
      if (!mounted) return;
      final newShown = r.i('shown', -1);
      if (r.b('ready') && newShown != shown) {
        final steps = r.l('steps');
        if (shown >= 0 && steps.isNotEmpty) confetti.burst(steps.last.i('rank') == 1 ? 220 : 120);
        shown = newShown;
        popKey++;
      }
      setState(() => d = r);
    } catch (_) {}
  }

  Future<void> _next() async {
    final d = this.d;
    if (busy || d == null || !d.b('ready') || d['next'] == null) return;
    busy = true;
    try {
      final r = await Api.call('POST', '/api/admin/awards/next', body: const {}, headers: const {'X-CG': '1'});
      if (r.status == 401) Toast.show('관리자 로그인한 컴퓨터에서 연 시상 화면만 넘길 수 있어요');
      await _load();
    } catch (_) {}
    busy = false;
  }

  @override
  Widget build(BuildContext context) {
    final d = this.d;
    final ev = d?.s('event_name') ?? '';
    final ready = d?.b('ready') ?? false;
    final next = d?.mo('next');
    return KeyboardListener(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: (e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.space || e.logicalKey == LogicalKeyboardKey.arrowRight || e.logicalKey == LogicalKeyboardKey.pageDown)) {
          _next();
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _next,
        child: DecoratedBox(
          decoration: const BoxDecoration(gradient: kBgGradient),
          child: Stack(children: [
            SafeArea(
              child: Column(children: [
                const Padding(padding: EdgeInsets.fromLTRB(24, 12, 24, 0), child: BoardNotices()),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: H1(ev.isNotEmpty ? '🏆 $ev 시상식' : '🏆 시상식', color: Colors.white, center: true, size: 40),
                ),
                if (ready) CGText('최종 순위 · ${d!['shown']} / ${d['total']} 공개', style: const TextStyle(color: C.light, fontSize: 22)),
                Expanded(child: Center(child: _stage(d))),
                if (ready) _bands(d!),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: CGText(
                      next != null ? '화면 클릭 또는 스페이스 키 → 다음: ${next.s('band')} ${next['rank']}위' : (ready ? '모든 순위를 공개했어요! 축하합니다 🎉' : '화면 클릭 또는 스페이스 키 → 다음 순위 공개'),
                      domFallback: true,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: C.light, fontSize: 18)),
                ),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 24), child: PromoSlot('ranking_board', height: 110, refreshSec: 60)),
              ]),
            ),
            Positioned.fill(child: ConfettiLayer(controller: confetti)),
          ]),
        ),
      ),
    );
  }

  Widget _stage(Json? d) {
    if (d == null) return const CGText('준비 중이에요…', style: TextStyle(color: Colors.white, fontSize: 30));
    if (!d.b('ready')) {
      return CGText(d.s('message', '최종 순위가 아직 확정되지 않았어요'), domFallback: true, style: const TextStyle(color: Colors.white, fontSize: 30));
    }
    final steps = d.l('steps');
    if (steps.isEmpty) {
      return CGText(d.i('total') > 0 ? '곧 시상을 시작합니다! 🎄' : '시상할 순위가 없어요', style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800));
    }
    final last = steps.last;
    final names = last.l('names');
    return TweenAnimationBuilder<double>(
      key: ValueKey(popKey),
      tween: Tween(begin: .6, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.elasticOut,
      builder: (c, t, child) => Transform.scale(scale: t, child: child),
      child: Semantics(
        container: true,
        label: 'awards-stage',
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CGText(last.s('band'), domFallback: true, style: const TextStyle(color: C.gold, fontSize: 30, fontWeight: FontWeight.w800)),
          CGText('${_icon[last.i('rank')] ?? ''} ${last['rank']}위${names.length > 1 ? ' (공동 ${names.length}명)' : ''}',
              style: const TextStyle(color: Colors.white, fontSize: 48, fontWeight: FontWeight.w900)),
          Wrap(alignment: WrapAlignment.center, children: [
            for (final (i, n) in names.indexed) ...[
              if (i > 0) const CGText(' · ', style: TextStyle(color: Colors.white, fontSize: 54)),
              CGText(n.s('name'), style: const TextStyle(color: Colors.white, fontSize: 54, fontWeight: FontWeight.w900)),
              Padding(padding: const EdgeInsets.only(left: 6, top: 24), child: CGText(n.s('grade'), style: const TextStyle(color: C.light, fontSize: 22))),
            ],
          ]),
        ]),
      ),
    );
  }

  Widget _bands(Json d) {
    final bands = d.l('bands');
    final steps = d.l('steps');
    final next = d.mo('next');
    return LayoutBuilder(builder: (c, cons) {
      final cols = bands.length.clamp(1, 6);
      final w = (cons.maxWidth - 24 - 10 * (cols - 1)) / cols;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Wrap(spacing: 10, runSpacing: 10, children: [
          for (final b in bands)
            SizedBox(
              width: w,
              height: 190,
              child: CardBox(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CGText(b.s('name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                  if (b.b('empty')) const CGText('아직 기록이 없어요', style: TextStyle(color: C.muted)),
                  for (final s in (steps.where((s) => s['band_key'] == b['key']).toList()..sort((a, x) => a.i('rank') - x.i('rank'))))
                    CGText('${_icon[s.i('rank')] ?? ''}${s['rank']}위  ${s.l('names').map((n) => n.s('name')).join(', ')}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (!b.b('empty') && next != null && next['band'] == b['name'])
                    const CGText('?  다음 공개…', style: TextStyle(fontSize: 18, color: C.muted)),
                ]),
              ),
            ),
        ]),
      );
    });
  }
}
