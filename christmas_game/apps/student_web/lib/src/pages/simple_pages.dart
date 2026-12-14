// 내 정보(/me), 안내 화면(/msg, legacy message.html), 숨은 보물(/treasure), 연결 테스트(/net-test), 정보(/about).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../env.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/emoji.dart';
import '../ui/confetti.dart';
import '../ui/help.dart';
import '../ui/notice_bar.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

// ---------------------------------------------------------------- 내 정보 (v3.4)
class MePage extends ConsumerStatefulWidget {
  const MePage({super.key});
  @override
  ConsumerState<MePage> createState() => _MePageState();
}

class _MePageState extends ConsumerState<MePage> {
  Json? me;
  @override
  void initState() {
    super.initState();
    ref.read(helpLangProvider.notifier).syncAccount();
    Api.get('/api/me/status').then((d) {
      if (!mounted) return;
      if (d.loginRequired) {
        context.go(loginPath('/me'));
        return;
      }
      if (d.ok) setState(() => me = d.m('me'));
    }).catchError((Object _) {
      Toast.show('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.');
    });
  }

  Widget _row(String k, String v) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.line))),
        child: Semantics(
          label: '$k $v',
          excludeSemantics: true,
          child: Row(children: [
            CGText(k, style: const TextStyle(color: C.muted, fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Expanded(child: CGText(v, textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = me;
    return PageShell(top: const NoticeBanner(where: 'me'), children: [
      Row(children: [
        ChipBox('← 지도', onTap: () => context.go('/map')),
        const SizedBox(width: 8),
        const Expanded(child: CGText('🙂 내 정보', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17.5))),
        const HelpQ('me'),
      ]),
      CardBox(
        child: Column(children: [
          _row('이름', m?.s('name') ?? '-'),
          _row('학년', (m?.s('grade') ?? '').isEmpty ? '-' : m!.s('grade')),
          _row('사용 가능 코인', '🪙 ${m?['coins_available'] ?? '-'}'),
          _row('별', '⭐ ${m?['stars'] ?? '-'}'),
        ]),
      ),
      const CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          HelpLangSelector(),
          SizedBox(height: 4),
          Muted('도움말([?] 버튼, 그림 설명 카드, 설명 듣기)만 바뀌어요. 메뉴와 게임은 한국어 그대로예요.'),
        ]),
      ),
      Center(
        child: Btn('로그아웃', kind: BtnKind.ghost, onTap: () async {
          if (!await confirmBox(context, '로그아웃할까요?')) return;
          try {
            await Api.post('/api/logout');
          } catch (_) {}
          if (context.mounted) context.go('/login');
        }),
      ),
      const SizedBox(height: 12),
      Center(child: Btn('정보 · 라이선스', kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: () => context.go('/about'))),
    ]);
  }
}

// ---------------------------------------------------------------- 안내 화면 (서버가 만든 제목·본문을 그대로 표시)
class MessagePage extends StatelessWidget {
  const MessagePage({super.key, required this.title, required this.body, required this.link, required this.linkText});
  final String title, body, link, linkText;

  @override
  Widget build(BuildContext context) {
    Env.setTitle(title);
    return PageShell(children: [
      const SnowTop(),
      CardBox(
        child: Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 8),
            const Center(child: Emoji('🎄', size: 56)),
            H1(title, center: true),
            Muted(body, center: true, domFallback: true),
            const SizedBox(height: 14),
            Btn(linkText, block: true, onTap: () => goPath(context, safeNext(link) ?? '/map')),
          ]),
          const Positioned(top: -6, right: -6, child: HelpQ('message', light: true)),
        ]),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- 숨은 보물 (v3.7) — 글은 서버가 만들어 보낸다
class TreasurePage extends StatefulWidget {
  const TreasurePage({super.key, required this.q});
  final Map<String, String> q;
  @override
  State<TreasurePage> createState() => _TreasurePageState();
}

class _TreasurePageState extends State<TreasurePage> {
  final confetti = ConfettiController();
  @override
  void initState() {
    super.initState();
    if (widget.q['state'] == 'new') {
      WidgetsBinding.instance.addPostFrameCallback((_) => confetti.burst(36, life: 160));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.q;
    final isNew = q['state'] == 'new';
    return PageShell(
      overlay: [Positioned.fill(child: ConfettiLayer(controller: confetti))],
      children: [
        const SnowTop(),
        CardBox(
          child: Semantics(
            container: true,
            label: 'treasure ${isNew ? 'new' : 'already'}',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(child: CGText(q['emoji'] ?? '🎁', style: const TextStyle(fontSize: 64))),
              H1(q['title'] ?? '', center: true),
              if ((q['sub'] ?? '').isNotEmpty) CGText(q['sub']!, domFallback: true, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              if ((q['note'] ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Muted(q['note']!, center: true, domFallback: true)),
              if ((q['progress'] ?? '').isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 8), child: CGText(q['progress']!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, color: C.green))),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: Btn('미션 지도로 가기', onTap: () => context.go('/map'))),
                const SizedBox(width: 10),
                Expanded(child: Btn('🎁 선물 상점', kind: BtnKind.green, onTap: () => context.go('/shop'))),
              ]),
            ]),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 연결 테스트 (/net-test)
class NetTestPage extends StatefulWidget {
  const NetTestPage({super.key});
  @override
  State<NetTestPage> createState() => _NetTestPageState();
}

class _NetTestPageState extends State<NetTestPage> {
  String r1 = '확인 중…';
  NoticeKind kind = NoticeKind.warn;
  String detail = '';

  @override
  void initState() {
    super.initState();
    _test();
  }

  Future<void> _test() async {
    setState(() {
      r1 = '확인 중…';
      kind = NoticeKind.warn;
    });
    final sw = Stopwatch()..start();
    try {
      final d = await Api.get('/api/ping');
      final ms = sw.elapsedMilliseconds;
      setState(() {
        kind = d.ok ? NoticeKind.ok : NoticeKind.no;
        r1 = d.ok ? '✅ 서버 연결 성공! (응답 ${ms}ms)' : '❌ 서버 응답 이상';
        final ua = Env.userAgent;
        detail = '접속 주소: ${Env.host} · 브라우저: ${ua.length > 80 ? ua.substring(0, 80) : ua}';
      });
    } catch (_) {
      setState(() {
        kind = NoticeKind.no;
        r1 = '❌ 서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PageShell(children: [
      const SnowTop(),
      CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const H1('📶 학원 Wi-Fi 연결 테스트'),
          Semantics(label: 'net-result', child: NoticeBox(r1, kind: kind)),
          Muted(detail, size: 13, domFallback: true),
          const SizedBox(height: 8),
          for (final (i, t) in const [
            '학원 Wi-Fi(공유기)에 연결되어 있어야 해요. 모바일 데이터(LTE/5G)는 잠시 꺼 주세요.',
            '"인터넷 연결 없음" 알림이 떠도 Wi-Fi 연결을 유지해 주세요. (휴대폰 설정: Wi-Fi → 이 네트워크 → 인터넷 없이 연결 유지)',
            '이 화면이 보이면 서버와 연결된 것이에요!',
          ].indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 22, child: Muted('${i + 1}.')),
                Expanded(child: Muted(t)),
              ]),
            ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Btn('다시 테스트', onTap: _test)),
            const SizedBox(width: 10),
            Expanded(child: Btn('로그인하러 가기', kind: BtnKind.green, onTap: () => context.go('/login'))),
          ]),
        ]),
      ),
      const PromoSlot('net_test'),
    ]);
  }
}

// ---------------------------------------------------------------- 정보 (라이선스·저작권 표시)
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) {
    return PageShell(children: [
      Row(children: [
        ChipBox('← 지도', onTap: () => context.go('/map')),
        const SizedBox(width: 8),
        const Expanded(child: CGText('정보', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17.5))),
      ]),
      const CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          H2('글꼴'),
          CGText('Pretendard (CGKorean·CGKoreanExt 는 Pretendard 의 글자 일부만 담은 파일) — Copyright (c) 2021, Kil Hyung-jin. '
              'SIL Open Font License 1.1 에 따라 사용합니다.'),
          SizedBox(height: 14),
          H2('이모지 그림'),
          CGText('Twemoji graphics — Copyright 2020 Twitter, Inc and other contributors. '
              'Licensed under CC BY 4.0 (creativecommons.org/licenses/by/4.0). '
              '원본 SVG 를 그림 한 장(아틀라스)으로 바꾸어 사용합니다. npm 묶음 @twemoji/svg 는 MIT 라이선스입니다.'),
          SizedBox(height: 14),
          H2('프로그램'),
          CGText('Flutter, Riverpod, go_router, qr 패키지 (BSD·MIT 라이선스). 이 화면은 학원 안 Wi-Fi 에서만 동작하며 외부 인터넷 주소에 연결하지 않습니다.'),
        ]),
      ),
    ]);
  }
}
