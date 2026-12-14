import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'src/env.dart';
import 'src/router.dart';
import 'src/state.dart';
import 'src/text/cg_text.dart';
import 'src/text/emoji.dart';
import 'src/ui/theme.dart';
import 'src/ui/widgets.dart';

void main() {
  setUrlStrategy(const HashUrlStrategy());
  WidgetsFlutterBinding.ensureInitialized();
  if (Env.semanticsRequested) SemanticsBinding.instance.ensureSemantics(); // E2E·접근성 점검용
  installApiHooks();
  EmojiAtlas.load();
  final router = buildRouter();
  runApp(UncontrolledProviderScope(container: appContainer, child: StudentApp(router: router)));
  WidgetsBinding.instance.addPostFrameCallback((_) => Env.removeLoader());
}

class StudentApp extends StatelessWidget {
  const StudentApp({super.key, required this.router});
  final GoRouter router;
  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: '크리스마스 미션',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        routerConfig: router,
        // Scaffold 를 쓰지 않으므로 Material 로 기본 글자 모양(CGKorean)을 준다.
        builder: (context, child) => Material(type: MaterialType.transparency, child: Stack(children: [
          // 글자 크기 설정이 너무 크면 320px 화면이 깨지므로 1.3배까지만 따른다.
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: child ?? const SizedBox.shrink(),
          ),
          const Positioned(left: 0, right: 0, bottom: 0, child: ToastHost()),
          _RotateNotice(router: router),
        ])),
      );
}

/// 휴대폰을 가로로 눕혔을 때 안내 (전광판·시상 화면·도우미 화면 제외). 닫을 수 있다.
class _RotateNotice extends StatefulWidget {
  const _RotateNotice({required this.router});
  final GoRouter router;
  @override
  State<_RotateNotice> createState() => _RotateNoticeState();
}

class _RotateNoticeState extends State<_RotateNotice> {
  bool dismissed = false;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return ListenableBuilder(
      listenable: widget.router.routerDelegate,
      builder: (context, _) {
        final path = widget.router.routerDelegate.currentConfiguration.uri.path;
        final phoneLandscape = size.width > size.height && size.shortestSide < 500 && Env.maxTouchPoints > 0;
        final exempt = path == '/board' || path == '/awards' || path == '/setup';
        if (dismissed || !phoneLandscape || exempt) return const SizedBox.shrink();
        return Positioned.fill(
          child: Semantics(
            label: 'rotate-notice',
            child: Container(
              color: const Color(0xF20F2A45),
              padding: const EdgeInsets.all(20),
              child: SafeArea(
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Emoji('📱', size: 48),
                    const SizedBox(height: 8),
                    const CGText('화면을 세로로 돌려 주세요', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const CGText('이 사이트는 세로 화면에 맞춰져 있어요. 화면 회전 잠금이 켜져 있다면 꺼 주세요.',
                        textAlign: TextAlign.center, style: TextStyle(color: Color(0xDDFFFFFF), fontSize: 15)),
                    const SizedBox(height: 12),
                    Btn('가로로 그냥 볼래요', kind: BtnKind.ghost, onTap: () => setState(() => dismissed = true)),
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
