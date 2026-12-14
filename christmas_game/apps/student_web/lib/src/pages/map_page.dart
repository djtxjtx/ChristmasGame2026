// 크리스마스 스탬프 투어 지도 (legacy map.html / map.js / treasure_map.js).
// 게임 수·이름·위치는 모두 서버 데이터에서 온다(개수 고정 없음).
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../env.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../ui/help.dart';
import '../ui/nfc_guide.dart';
import '../ui/notice_bar.dart';
import '../ui/notifications.dart';
import '../ui/polling.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class MapPage extends ConsumerStatefulWidget {
  const MapPage({super.key, this.welcome = false, this.joined = false});
  final bool welcome, joined;
  @override
  ConsumerState<MapPage> createState() => _MapPageState();
}

class _MapPageState extends ConsumerState<MapPage> with Polling {
  Json? d;
  Json? treasure;
  Json? detail;
  final notes = <(NoticeKind, String)>[];
  List<String>? prevDone;
  bool allShown = false, allClear = false;
  final detailKey = GlobalKey();
  Timer? trTimer;

  @override
  void initState() {
    super.initState();
    try {
      final v = Env.ss('xmas_done');
      prevDone = v == null ? null : (jsonDecode(v) as List).cast<String>();
    } catch (_) {}
    startPolling(const Duration(seconds: 15), _load);
    _loadTreasure();
    trTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!Env.hidden) _loadTreasure();
    });
    ref.read(helpLangProvider.notifier).syncAccount();
    if (widget.joined) Toast.show('이미 로그인되어 있어요!');
    if (widget.welcome) {
      Toast.show('가입 완료! 메리 크리스마스 🎄');
      if (Env.ls('xmas_nfc_ok') != '1') {
        Timer(const Duration(milliseconds: 900), () {
          if (mounted) showNfcGuide(context);
        });
      }
    }
  }

  @override
  void dispose() {
    trTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/map');
      if (!mounted) return;
      if (r.loginRequired) {
        context.go(loginPath('/map'));
        return;
      }
      if (!r.ok) return;
      final newNotes = Notifications.take(r.l('notifications'));
      setState(() {
        d = r;
        notes.addAll(newNotes);
      });
      final doneIds = [for (final g in r.l('games')) if (g.b('done')) g.s('id')];
      Env.ssSet('xmas_done', jsonEncode(doneIds));
      if (r.m('progress').b('all_complete') && !allShown) {
        if (Env.ss('xmas_allclear') != '1') {
          allShown = true;
          Env.ssSet('xmas_allclear', '1');
          setState(() => allClear = true);
        }
      }
    } catch (_) {
      Toast.show('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.');
    }
  }

  Future<void> _loadTreasure() async {
    try {
      final r = await Api.get('/api/treasures/summary');
      if (mounted) setState(() => treasure = r);
    } catch (_) {}
  }

  void _showDetail(Json g) {
    setState(() => detail = g);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = detailKey.currentContext;
      if (c != null) Scrollable.ensureVisible(c, alignment: .5, duration: const Duration(milliseconds: 300));
    });
  }

  Future<void> _logout() async {
    if (!await confirmBox(context, '로그아웃할까요?')) return;
    try {
      await Api.post('/api/logout');
    } catch (_) {}
    if (mounted) context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final d = this.d;
    final me = d?.m('me') ?? const <String, dynamic>{};
    final prog = d?.m('progress') ?? const <String, dynamic>{};
    final mode = d?.s('mode') ?? '';
    final ev = d?.m('event') ?? const <String, dynamic>{};
    final rec = d?.mo('recommend');
    final rb = d?.mo('rank_band');
    String rankText = '-', rankLabel = '현재 순위';
    if (d?['rank'] != null) rankText = '${d!['rank']}위';
    if (rb != null && rb['rank'] != null) {
      rankText = '${rb['rank']}위';
      rankLabel = '${rb.s('group_name')} 순위';
    }
    final games = d?.l('games') ?? const <Json>[];
    return PageShell(
      top: const NoticeBanner(where: 'map'),
      bottom: Row(children: [
        Expanded(child: Btn('🎁 선물 상점', kind: BtnKind.green, minHeight: 54, onTap: () => context.go('/shop'))),
        const SizedBox(width: 8),
        Expanded(child: Btn('🏆 랭킹', kind: BtnKind.ghost, minHeight: 54, onTap: () => context.go('/ranking'))),
      ]),
      overlay: [if (allClear) _allClear()],
      children: [
        Row(children: [
          Expanded(
            child: CGText('🎅 ${me.s('name', '...')}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17.5)),
          ),
          const SizedBox(width: 6),
          ChipBox('🪙 ${me['coins_available'] ?? '-'}', gold: true),
          const SizedBox(width: 6),
          ChipBox('⭐ ${me['stars'] ?? '-'}'),
          const SizedBox(width: 4),
          const HelpQ('map'),
        ]),
        const TeacherHelpBox(screen: 'map'),
        NotificationList(notes),
        if (ev.b('ended'))
          Container(
            margin: const EdgeInsets.symmetric(vertical: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: const Color(0xFFFFF3C4), borderRadius: BorderRadius.circular(14)),
            child: Semantics(
              liveRegion: true,
              child: CGText('🎁 ${ev.s('ended_msg')}',
                  domFallback: true, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF6B4300), fontWeight: FontWeight.w700, height: 1.4)),
            ),
          ),
        CardBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            H1(d?.s('event_name').isNotEmpty == true ? d!.s('event_name') : '크리스마스 미션 지도', size: 19),
            const SizedBox(height: 6),
            Row(children: [
              _stat(d == null ? '-' : '${prog['completed']}/${prog['total']}', '완료 미션'),
              const SizedBox(width: 8),
              _stat(d == null ? '-' : '${prog['remaining']}', '남은 미션'),
              const SizedBox(width: 8),
              _stat(rankText, rankLabel),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Stack(children: [
                  Container(color: const Color(0xFFE8ECF3)),
                  FractionallySizedBox(
                    widthFactor: ((prog['rate'] as num?)?.toDouble() ?? 0).clamp(0, 100) / 100,
                    child: Container(decoration: const BoxDecoration(gradient: LinearGradient(colors: [C.green, Color(0xFF4CAF50)]))),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 10),
            Muted(mode == 'tour'
                ? '📱 학원 곳곳의 NFC 태그를 찾아 스마트폰을 대면 미션이 열려요!'
                : mode == 'ordered'
                    ? '🧭 정해진 순서대로 미션을 진행해요.'
                    : mode.isEmpty
                        ? ''
                        : '🎮 원하는 미션을 골라 도전하세요!'),
            if (rec != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: const Color(0xFFE8F8EE), borderRadius: BorderRadius.circular(12)),
                child: Semantics(
                  label: 'crowd-rec',
                  child: CGText('✨ ${rec.s('text')}', domFallback: true, style: const TextStyle(color: Color(0xFF17663A), fontWeight: FontWeight.w700, fontSize: 14.5)),
                ),
              ),
          ]),
        ),
        _map(games, mode, rec),
        if (treasure != null && treasure!.ok && treasure!.i('total') > 0) _treasureBox(treasure!),
        if (detail != null) _detail(detail!, mode),
        const PromoSlot('map_banner'),
        const SizedBox(height: 4),
        Center(
          child: Btn('🙂 내 정보 · 🌐 도움말 언어', kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: () => context.go('/me')),
        ),
        const SizedBox(height: 10),
        Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Btn('📱 NFC 켜는 법', kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: () => showNfcGuide(context)),
          Btn('로그아웃', kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: _logout),
          _lowFx(),
        ]),
        const SizedBox(height: 6),
        Center(
          child: Semantics(
            container: true,
            link: true,
            label: '정보 · 라이선스',
            excludeSemantics: true,
            onTap: () => context.go('/about'),
            child: GestureDetector(
              onTap: () => context.go('/about'),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                child: const CGText('정보 · 라이선스', style: TextStyle(color: C.light, fontSize: 13.5, decoration: TextDecoration.underline)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _lowFx() {
    final on = ref.watch(lowFxProvider);
    return Semantics(
      container: true,
      checked: on,
      label: '저사양 모드',
      excludeSemantics: true,
      onTap: () => ref.read(lowFxProvider.notifier).set(!on),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ref.read(lowFxProvider.notifier).set(!on),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: on ? C.green : Colors.white, borderRadius: BorderRadius.circular(5), border: Border.all(color: C.line, width: 2)),
              child: on ? const Center(child: Text('✓', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))) : null,
            ),
            const SizedBox(width: 6),
            const CGText('저사양 모드', style: TextStyle(color: C.light, fontSize: 14.5)),
          ]),
        ),
      ),
    );
  }

  Widget _stat(String big, String small) => Expanded(
        child: Semantics(
          label: '$small $big',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            decoration: BoxDecoration(color: C.statBg, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              CGText(big, maxLines: 1, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              CGText(small, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: C.muted)),
            ]),
          ),
        ),
      );

  Widget _map(List<Json> games, String mode, Json? rec) {
    final freePos = games.isNotEmpty && games.every((g) => g['map_x'] != null && g['map_y'] != null);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFE9F6FF), Colors.white, Color(0xFFEEF8F1)], stops: [0, .4, 1]),
        boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 20, offset: Offset(0, 6))],
      ),
      child: LayoutBuilder(builder: (c, cons) {
        final w = cons.maxWidth;
        if (freePos) {
          final h = math.min(MediaQuery.sizeOf(context).width * 1.2, 640.0);
          return SizedBox(
            height: h,
            child: Stack(clipBehavior: Clip.none, children: [
              for (final g in games)
                Positioned(
                  left: ((g['map_x'] as num).toDouble() / 100 * w - 46).clamp(0, math.max(0, w - 92)).toDouble(),
                  top: ((g['map_y'] as num).toDouble() / 100 * h - 56).clamp(0, math.max(0, h - 112)).toDouble(),
                  width: 92,
                  child: _mission(g, mode, rec),
                ),
            ]),
          );
        }
        final cols = math.max(1, ((w + 10) / (92 + 10)).floor());
        final cw = (w - 10 * (cols - 1)) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [for (final g in games) SizedBox(width: cw, child: _mission(g, mode, rec))]);
      }),
    );
  }

  Widget _mission(Json g, String mode, Json? rec) {
    final done = g.b('done'), playable = g.b('playable');
    final locked = !playable && !done;
    final recommended = rec != null && rec['game_id'] == g['id'] && !done;
    final crowd = g.mo('crowd');
    final stars = g.i('stars').clamp(0, 3);
    final isNew = done && prevDone != null && !prevDone!.contains(g.s('id'));
    final status = g.b('paused') ? '잠시 쉬는 중' : playable ? '도전 가능!' : (mode == 'tour' ? '🔍 태그 찾기' : '🔒 잠김');
    final icon = g.s('icon_url');
    final tile = Container(
      constraints: const BoxConstraints(minHeight: 112),
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
      decoration: BoxDecoration(
        color: done ? const Color(0xFFF0FBF4) : (locked ? const Color(0xFFF4F5F8) : Colors.white),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: done ? C.green : C.line, width: 2),
        boxShadow: recommended ? const [BoxShadow(color: Color(0xFF2FB36A), spreadRadius: 3)] : null,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: 40,
          child: Center(
            child: icon.startsWith('/')
                ? Image.network(icon, width: 40, height: 40, fit: BoxFit.contain,
                    errorBuilder: (c, e, s) => CGText(g.s('icon_emoji', '🎄'), style: const TextStyle(fontSize: 32)))
                : CGText(g.s('icon_emoji').isEmpty ? '🎄' : g.s('icon_emoji'), style: const TextStyle(fontSize: 32)),
          ),
        ),
        const SizedBox(height: 4),
        CGText(g.s('name'),
            textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.2)),
        if (crowd != null) ...[
          const SizedBox(height: 4),
          _crowd(crowd),
        ],
        const SizedBox(height: 4),
        if (done)
          Text('${'★' * stars}${'☆' * (3 - stars)}', style: const TextStyle(color: C.gold, fontSize: 13, letterSpacing: 1))
        else
          CGText(status, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: C.muted)),
      ]),
    );
    return Semantics(
      container: true,
      button: true,
      label: 'mission ${g.s('name')} ${done ? '완료' : status}',
      excludeSemantics: true,
      onTap: () => _showDetail(g),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showDetail(g),
        child: Opacity(
          opacity: locked ? .6 : 1,
          child: Stack(clipBehavior: Clip.none, children: [
            tile,
            if (done) Positioned(top: -6, right: -6, child: _Stamp(animate: isNew && !Env.lowFx)),
          ]),
        ),
      ),
    );
  }

  Widget _crowd(Json c) {
    final (bg, fg, bd) = switch (c.s('level')) {
      'free' => (const Color(0xFFE8F8EE), const Color(0xFF17663A), const Color(0xFFBFE8CF)),
      'busy' => (const Color(0xFFFDEAEA), const Color(0xFF9B1C1C), const Color(0xFFF3C0C0)),
      _ => (const Color(0xFFFFF6DC), const Color(0xFF7A5A00), const Color(0xFFF0DC9C)),
    };
    return Semantics(
      label: 'crowd-${c.s('level')}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999), border: Border.all(color: bd)),
        child: CGText('${c.s('emoji')} ${c.s('label')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg, height: 1.25)),
      ),
    );
  }

  Widget _treasureBox(Json t) {
    final hints = t.l('hints');
    return CardBox(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: H2('🎁 숨은 보물')),
          Semantics(
            label: 'treasure-count',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: const Color(0xFFFFF3C4), borderRadius: BorderRadius.circular(999)),
              child: CGText('찾은 보물 ${t['found']}/${t['total']}', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF6B4300), fontSize: 14)),
            ),
          ),
        ]),
        if (hints.isEmpty)
          const Muted('학원 곳곳에 숨은 보물 태그를 찾아보세요!')
        else
          for (final x in hints)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CGText(x.b('found') ? '✅' : x.s('emoji', '🎁'), style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(
                  child: CGText((x.b('found') && x.s('name').isNotEmpty ? '${x.s('name')} — ' : '힌트: ') + x.s('hint'),
                      domFallback: true, style: TextStyle(color: x.b('found') ? C.green : C.ink, fontSize: 14.5)),
                ),
              ]),
            ),
      ]),
    );
  }

  Widget _detail(Json g, String mode) {
    final lines = <String>[];
    if (g.b('done')) lines.add('✅ 완료한 미션이에요! (별 ${g['stars']}개) 다시 도전해서 기록을 올릴 수 있어요.');
    if (!g.b('playable') && g.s('reason').isNotEmpty) lines.add(g.s('reason'));
    final c = g.mo('crowd');
    if (c != null) lines.add('👥 지금 혼잡도: ${c.s('emoji')} ${c.s('label')}');
    if (g.s('location').isNotEmpty) lines.add('📍 설치 장소: ${g.s('location')}');
    if (g.s('hint').isNotEmpty) lines.add('💡 힌트: ${g.s('hint')}');
    return CardBox(
      key: detailKey,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // 선생님이 올린 게임 아이콘 그림이 있으면 그림, 없으면(또는 못 받으면) 이모지 — 지도 타일과 같은 규칙
        if (g.s('icon_url').startsWith('/'))
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Image.network(g.s('icon_url'), width: 28, height: 28, fit: BoxFit.contain,
                  errorBuilder: (c, e, s) => CGText(g.s('icon_emoji', '🎄'), style: const TextStyle(fontSize: 22))),
            ),
            Expanded(child: H2(g.s('name'))),
          ])
        else
          H2('${g.s('icon_emoji')} ${g.s('name')}'.trim()),
        Semantics(label: 'mission-detail', child: CGText(lines.join('\n'), domFallback: true, style: const TextStyle(height: 1.5))),
        const SizedBox(height: 12),
        Row(children: [
          if (g.b('playable')) ...[
            Expanded(child: Btn('미션 시작', onTap: () => context.go('/play/${Uri.encodeComponent(g.s('id'))}'))),
            const SizedBox(width: 10),
          ],
          Expanded(child: Btn('닫기', kind: BtnKind.ghost, onTap: () => setState(() => detail = null))),
        ]),
      ]),
    );
  }

  Widget _allClear() => Positioned.fill(
        child: Container(
          color: const Color(0xEB0A192D),
          padding: const EdgeInsets.all(24),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CGText('🎉🎅🎄', style: TextStyle(fontSize: 56)),
                    const H1('모든 미션 완료!', color: Colors.white, center: true),
                    const CGText('정말 대단해요! 선물 상점에서 선물을 골라 보세요.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
                    const PromoSlot('all_clear', height: 88),
                    Row(children: [
                      Expanded(child: Btn('선물 상점 가기', kind: BtnKind.green, onTap: () => context.go('/shop'))),
                      const SizedBox(width: 10),
                      Expanded(child: Btn('닫기', kind: BtnKind.ghost, onTap: () => setState(() => allClear = false))),
                    ]),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class _Stamp extends StatelessWidget {
  const _Stamp({required this.animate});
  final bool animate;
  @override
  Widget build(BuildContext context) {
    final stamp = Transform.rotate(
      angle: -14 * math.pi / 180,
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: C.red,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: const Text('완료', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 11.5)),
      ),
    );
    if (!animate) return stamp;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 550),
      curve: Curves.elasticOut,
      builder: (c, t, child) => Opacity(opacity: t.clamp(0, 1), child: Transform.scale(scale: 3 - 2 * t, child: child)),
      child: stamp,
    );
  }
}
