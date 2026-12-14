// v3.7 전체 공지 띠 + 🙋 선생님 도와주세요 (legacy notice_bar.js 와 같은 규칙).
// - 새 주기 조회를 만들지 않는다: 서버가 응답에 덧붙인 xnotice 를 읽는다(state.dart NoticeCtl).
// - 게임 조작 화면(stage)에는 넣지 않는다. 게임 중 온 공지는 일시정지·결과 화면에서 보인다.
// - 공지·이유 글은 일반 텍스트. 이유 번역(ru·zh)은 서버 데이터(/api/help 의 ui_helpreq_*).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/dom_text.dart';
import 'theme.dart';
import 'widgets.dart';

const _reasons = [('tag', '📱', '태그가 안 돼요'), ('game', '🎮', '게임이 안 돼요'), ('login', '🔑', '로그인·비밀번호'), ('gift', '🎁', '선물 교환'), ('other', '💬', '기타')];
const _ko = {
  'button': '선생님 도와주세요',
  'sent': '선생님께 알렸어요. 지금 있는 곳에서 기다려 주세요',
  'going': '선생님이 오고 있어요 🏃',
  'title': '무엇을 도와줄까요?',
  'close': '닫기',
  'fail': '보내지 못했어요. Wi-Fi를 확인해 주세요.',
};

class NoticeBanner extends ConsumerWidget {
  const NoticeBanner({super.key, required this.where, this.margin = const EdgeInsets.symmetric(vertical: 8)});
  final String where;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(noticeProvider).current;
    if (a == null) return const SizedBox.shrink();
    final imp = a['important'] == true;
    final fg = imp ? const Color(0xFF7A1D0E) : const Color(0xFF0F2A45);
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'notice-banner $where',
      child: Container(
        margin: margin,
        padding: const EdgeInsets.fromLTRB(12, 4, 2, 4),
        decoration: BoxDecoration(
          color: imp ? const Color(0xFFFFF0E6) : const Color(0xFFE8F1FF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: imp ? const Color(0xFFE5533D) : const Color(0xFF8FB4EA), width: 2),
          boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 8, offset: Offset(0, 2))],
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          const CGText('📢', style: TextStyle(fontSize: 19)),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: CGText('${a['text'] ?? ''}', domFallback: true, style: TextStyle(fontWeight: FontWeight.w800, color: fg, height: 1.4)),
            ),
          ),
          SquareBtn('×', semantic: '공지 닫기', bg: Colors.transparent, fg: fg, onTap: () => ref.read(noticeProvider.notifier).close()),
        ]),
      ),
    );
  }
}

String _trText(HelpData? h, String key, String lang) => uiTranslation(h, 'helpreq_$key', lang);

/// 🙋 선생님 도와주세요 버튼 또는 요청 상태. screen: map|shop|intro|result|pause
class TeacherHelpBox extends ConsumerWidget {
  const TeacherHelpBox({super.key, required this.screen, this.dark = false});
  final String screen;
  final bool dark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(noticeProvider).help;
    final lang = ref.watch(helpLangProvider);
    final tr = ref.watch(helpUiProvider(lang)).value;
    Widget sub(String key, Color color) {
      final t = _trText(tr, key, lang);
      if (t.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: DomText(t, lang: htmlLang(lang), textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color)),
      );
    }

    final st = h?['status'];
    if (st == 'open' || st == 'going') {
      final going = st == 'going';
      final fg = dark ? Colors.white : (going ? const Color(0xFF0F3B80) : const Color(0xFF12502F));
      return Semantics(
        container: true,
        liveRegion: true,
        label: 'help-status $st',
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: dark ? const Color(0x1FFFFFFF) : (going ? const Color(0xFFE3F0FF) : const Color(0xFFE9F8EF)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: going ? const Color(0xFF2A6FD6) : C.green, width: 2),
          ),
          child: Column(children: [
            CGText(going ? _ko['going']! : '🙋 ${_ko['sent']}',
                textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: fg)),
            sub(going ? 'going' : 'sent', fg),
          ]),
        ),
      );
    }
    final fg = dark ? const Color(0xFFFFE39A) : const Color(0xFF5A3E00);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        container: true,
        button: true,
        label: '🙋 ${_ko['button']}',
        excludeSemantics: true,
        onTap: () => openTeacherHelpSheet(context, screen),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openTeacherHelpSheet(context, screen),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: dark ? const Color(0x2EFFD65A) : const Color(0xFFFFF6D6),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: dark ? const Color(0xFFFFD65A) : const Color(0xFFF0B400), width: 2),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CGText('🙋 ${_ko['button']}', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: fg)),
              sub('button', fg),
            ]),
          ),
        ),
      ),
    );
  }
}

Future<void> openTeacherHelpSheet(BuildContext context, String screen) =>
    bottomSheet<void>(context, (c) => _ReasonSheet(screen: screen), maxFactor: .9);

class _ReasonSheet extends ConsumerStatefulWidget {
  const _ReasonSheet({required this.screen});
  final String screen;
  @override
  ConsumerState<_ReasonSheet> createState() => _ReasonSheetState();
}

class _ReasonSheetState extends ConsumerState<_ReasonSheet> {
  bool busy = false;

  Future<void> _send(String reason) async {
    setState(() => busy = true);
    final nav = Navigator.of(context);
    try {
      final d = await Api.post('/api/help_request', {'reason': reason, 'screen': widget.screen});
      final h = d.mo('help');
      if (h != null) ref.read(noticeProvider.notifier).setHelp(h);
      if (d.ok || d.status == 409) {
        nav.maybePop();
        Toast.show(d.ok ? _ko['sent']! : d.s('error', _ko['sent']!), 4000);
        return;
      }
      if (d.loginRequired) {
        Toast.show(d.s('error', '로그인이 필요해요.'));
        nav.maybePop();
        return;
      }
      Toast.show(d.s('error', _ko['fail']!), 4000);
    } catch (_) {
      Toast.show(_ko['fail']!, 4000);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(helpLangProvider);
    final tr = ref.watch(helpUiProvider(lang)).value;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Semantics(header: true, child: CGText('🙋 ${_ko['title']}', style: const TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800)))),
        SquareBtn('×', semantic: _ko['close'], size: 44, onTap: () => Navigator.of(context).maybePop()),
      ]),
      const SizedBox(height: 10),
      Flexible(
        child: SingleChildScrollView(
          child: Column(children: [
            for (final r in _reasons)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  container: true,
                  button: true,
                  enabled: !busy,
                  label: 'reason ${r.$1} ${r.$3}',
                  excludeSemantics: true,
                  onTap: busy ? null : () => _send(r.$1),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: busy ? null : () => _send(r.$1),
                    child: Opacity(
                      opacity: busy ? .55 : 1,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 64),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F8FC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFD5DCE8), width: 2),
                        ),
                        child: Row(children: [
                          CGText(r.$2, style: const TextStyle(fontSize: 28)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              CGText(r.$3, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                              if (_trText(tr, r.$1, lang).isNotEmpty)
                                DomText(_trText(tr, r.$1, lang),
                                    lang: htmlLang(lang), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: C.muted)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
      Btn(_ko['close']!, kind: BtnKind.ghost, block: true, onTap: () => Navigator.of(context).maybePop()),
    ]);
  }
}

/// 교실 대형 화면(/board) 공지: 크게
class BoardNotices extends ConsumerWidget {
  const BoardNotices({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(noticeProvider).board;
    if (list.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.sizeOf(context).width;
    final fs = (w * .034).clamp(28.0, 50.0);
    return Semantics(
      container: true,
      label: 'board-notices',
      child: Column(children: [
        for (final a in list)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            decoration: BoxDecoration(
              color: a['important'] == true ? const Color(0xFFFFE3DC) : const Color(0xFFFFF3C4),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: a['important'] == true ? const Color(0xFFE5533D) : const Color(0xFFF0B400), width: 4),
            ),
            child: Row(children: [
              CGText('📢', style: TextStyle(fontSize: fs)),
              const SizedBox(width: 16),
              Expanded(
                child: CGText('${a['text'] ?? ''}',
                    domFallback: true, style: TextStyle(fontSize: fs, fontWeight: FontWeight.w900, height: 1.25, color: const Color(0xFF4A2F00))),
              ),
              if (a['target'] != 'all' && a['target_name'] != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(color: const Color(0x14000000), borderRadius: BorderRadius.circular(999)),
                  child: CGText('${a['target_name']}', style: TextStyle(fontSize: fs * .45, fontWeight: FontWeight.w800)),
                ),
            ]),
          ),
      ]),
    );
  }
}
