// 화면 주소 (해시 라우트 /#/...). 서버 주소와의 대응표: apps/student_web/ROUTES.md
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'env.dart';
import 'nav.dart';
import 'pages/auth_page.dart';
import 'pages/awards_page.dart';
import 'pages/map_page.dart';
import 'pages/ranking_page.dart';
import 'pages/setup_page.dart';
import 'pages/shop_page.dart';
import 'pages/simple_pages.dart';
import 'play/play_host.dart';
import 'text/cg_text.dart';
import 'ui/widgets.dart';

/// 해시 바깥 경로(서버가 index.html 을 그대로 준 경우: /board, /net-test, /join …)를 앱 경로로.
/// 해시가 있으면 해시가 이긴다.
String initialLocation() {
  final h = Env.hash;
  if (h.length > 1 && h.startsWith('#/')) return h.substring(1);
  final p = Env.pathname;
  final q = Uri.splitQueryString(Env.search.startsWith('?') ? Env.search.substring(1) : Env.search);
  String withQ(String path) => q.isEmpty ? path : Uri(path: path, queryParameters: q).toString();
  if (p == '/board') return q['mode'] == 'awards' ? '/awards' : '/board';
  if (p == '/' || p.isEmpty || p == '/index.html') return '/';
  final seg = p.split('/').where((s) => s.isNotEmpty).toList();
  if (seg.isNotEmpty && !isServerPath(p)) return withQ(p);
  return '/';
}

String? _q(GoRouterState s, String k) => s.uri.queryParameters[k];

GoRouter buildRouter() => GoRouter(
      initialLocation: initialLocation(),
      errorBuilder: (c, s) => const MessagePage(title: '페이지를 찾을 수 없어요', body: '주소를 확인해 주세요.', link: '/map', linkText: '미션 지도로 가기'),
      routes: [
        GoRoute(path: '/', builder: (c, s) => const _RootGate()),
        GoRoute(path: '/join', builder: (c, s) => AuthPage(join: true, next: safeNext(_q(s, 'next')))),
        GoRoute(path: '/login', builder: (c, s) => AuthPage(join: false, next: safeNext(_q(s, 'next')))),
        GoRoute(
            path: '/map',
            builder: (c, s) => MapPage(key: ValueKey(s.uri.toString()), welcome: _q(s, 'welcome') == '1', joined: _q(s, 'joined') == '1')),
        GoRoute(
            path: '/play/:id',
            builder: (c, s) => PlayRoute(
                key: ValueKey(s.uri.toString()),
                gameId: s.pathParameters['id']!,
                preview: _q(s, 'preview') == '1',
                difficulty: _q(s, 'difficulty'),
                mode: _q(s, 'mode'))),
        GoRoute(path: '/shop', builder: (c, s) => const ShopPage()),
        GoRoute(path: '/ranking', builder: (c, s) => const RankingPage()),
        GoRoute(path: '/board', builder: (c, s) => _q(s, 'mode') == 'awards' ? const AwardsPage() : const RankingPage(board: true)),
        GoRoute(path: '/awards', builder: (c, s) => const AwardsPage()),
        GoRoute(path: '/me', builder: (c, s) => const MePage()),
        GoRoute(
            path: '/msg',
            builder: (c, s) => MessagePage(
                key: ValueKey(s.uri.toString()),
                title: _q(s, 'title') ?? '안내',
                body: _q(s, 'body') ?? '',
                link: safeNext(_q(s, 'link')) ?? '/map',
                linkText: _q(s, 'link_text') ?? '미션 지도로 가기')),
        GoRoute(path: '/treasure', builder: (c, s) => TreasurePage(key: ValueKey(s.uri.toString()), q: s.uri.queryParameters)),
        GoRoute(path: '/net-test', builder: (c, s) => const NetTestPage()),
        GoRoute(path: '/setup', builder: (c, s) => SetupPage(scan: _q(s, 'scan'))),
        GoRoute(path: '/about', builder: (c, s) => const AboutPage()),
      ],
    );

/// legacy '/': 로그인했으면 /map, 아니면 /login
class _RootGate extends StatefulWidget {
  const _RootGate();
  @override
  State<_RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<_RootGate> {
  @override
  void initState() {
    super.initState();
    Api.get('/api/me/status').then((d) {
      if (!mounted) return;
      goPath(context, d.ok ? '/map' : '/login', replace: true);
    }, onError: (_) {
      if (mounted) goPath(context, '/login', replace: true);
    });
  }

  @override
  Widget build(BuildContext context) =>
      const PageShell(children: [SizedBox(height: 120), Center(child: CGText('불러오는 중…', style: TextStyle(color: Colors.white, fontSize: 17)))]);
}
