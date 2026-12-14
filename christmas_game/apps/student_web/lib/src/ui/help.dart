// 도움말(v3.4): [🌐 도움말 언어: 한국어 / Русский / 中文], [?] 도움말 시트.
// 메뉴·버튼·게임 내용은 번역하지 않는다. 러시아어·중국어 글은 DomText(진짜 DOM 글자, 기기 글꼴)로만 그린다.
// 번역이 없으면 한국어(빈 칸 금지). 모든 글은 일반 텍스트.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/dom_text.dart';
import '../text/emoji.dart';
import 'theme.dart';
import 'widgets.dart';

const _uiKo = {'title': '도움말', 'close': '닫기', 'more': '모든 도움말 보기', 'careful': '조심!', 'loadFail': '도움말을 불러오지 못했어요. Wi-Fi를 확인해 주세요.'};

/// 화면(상황)별 핵심 도움말 키 (null = 전체)
const Map<String, List<String>?> kHelpContexts = {
  'join': ['signup', 'wifi_keep', 'nfc_tap'],
  'login': ['login_required', 'signup', 'wifi_keep'],
  'map': ['map_read', 'stars_coins', 'nfc_tap', 'nfc_notification', 'qr_fallback', 'wifi_keep'],
  'shop': ['gift_exchange', 'stars_coins'],
  'intro': ['stars_coins', 'mission_not_running', 'connection_lost'],
  'message': ['mission_not_running', 'login_required', 'connection_lost', 'nfc_tap', 'qr_fallback'],
  'pause': ['paused', 'connection_lost'],
  'rotate': ['rotate_screen'],
  'ending': ['result_save_failed', 'connection_lost', 'wifi_keep'],
  'result': ['stars_coins', 'result_save_failed', 'map_read'],
  'me': null,
};

/// 번역 언어(ru/zh) 글: 항상 DomText. 한국어 글: CGText.
class LangText extends StatelessWidget {
  const LangText(this.text, {super.key, required this.lang, this.style, this.textAlign = TextAlign.start, this.maxLines});
  final String text;
  final String lang;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  @override
  Widget build(BuildContext context) {
    if (lang == 'ko') return CGText(text, style: style, textAlign: textAlign, maxLines: maxLines, domFallback: true);
    return DomText(text, style: style, lang: htmlLang(lang), textAlign: textAlign, maxLines: maxLines);
  }
}

class HelpLangSelector extends ConsumerWidget {
  const HelpLangSelector({super.key, this.compact = false, this.dark = false, this.account = true});
  final bool compact, dark, account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cur = ref.watch(helpLangProvider);
    const h = 48.0; // 터치 48px (compact 도 같은 높이)
    final label = CGText('🌐 도움말 언어',
        maxLines: 1, style: TextStyle(fontWeight: FontWeight.w800, fontSize: compact ? 13 : 14.5, color: dark ? C.light : C.muted));
    final buttons = Row(children: [
      for (final (i, l) in kLangs.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            selected: cur == l.$1,
            inMutuallyExclusiveGroup: true,
            label: l.$2,
            excludeSemantics: true,
            onTap: () {
              if (cur != l.$1) ref.read(helpLangProvider.notifier).set(l.$1, account: account);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (cur != l.$1) ref.read(helpLangProvider.notifier).set(l.$1, account: account);
              },
              child: Container(
                height: h,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cur == l.$1 ? (dark ? Colors.white : C.green) : (dark ? const Color(0x24FFFFFF) : Colors.white),
                  borderRadius: BorderRadius.circular(compact ? 10 : 12),
                  border: Border.all(color: cur == l.$1 ? (dark ? Colors.white : C.green) : (dark ? const Color(0x59FFFFFF) : C.line), width: 2),
                ),
                child: LangText(l.$2,
                    lang: l.$1,
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: compact ? 13.5 : 15,
                        fontWeight: FontWeight.w800,
                        color: cur == l.$1 ? (dark ? C.ink : Colors.white) : (dark ? Colors.white : C.ink))),
              ),
            ),
          ),
        ),
      ],
    ]);
    return Semantics(
      label: '도움말 언어',
      container: true,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 4 : 8),
        child: LayoutBuilder(builder: (c, cons) {
          if (cons.maxWidth >= 340) {
            return Row(children: [label, const SizedBox(width: 8), Expanded(child: buttons)]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [label, const SizedBox(height: 4), buttons]);
        }),
      ),
    );
  }
}

/// [?] 도움말 버튼 (44px 원, 안쪽 터치 영역 48px)
class HelpQ extends StatelessWidget {
  const HelpQ(this.ctx, {super.key, this.light = false, this.size = 44});
  final String ctx;
  final bool light;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        label: '도움말',
        excludeSemantics: true,
        onTap: () => openHelpSheet(context, ctx),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => openHelpSheet(context, ctx),
          child: SizedBox(
            width: size < 48 ? 48 : size,
            height: size < 48 ? 48 : size,
            child: Center(
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: light ? C.ghost : const Color(0x2EFFFFFF),
                  border: Border.all(color: light ? C.line : const Color(0x8CFFFFFF), width: 2),
                ),
                child: Text('?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: light ? C.ink : Colors.white)),
              ),
            ),
          ),
        ),
      );
}

Future<void> openHelpSheet(BuildContext context, String ctx) =>
    bottomSheet<void>(context, (c) => _HelpSheet(ctx: ctx));

class _HelpSheet extends ConsumerStatefulWidget {
  const _HelpSheet({required this.ctx});
  final String ctx;
  @override
  ConsumerState<_HelpSheet> createState() => _HelpSheetState();
}

class _HelpSheetState extends ConsumerState<_HelpSheet> {
  late bool showAll = !kHelpContexts.containsKey(widget.ctx) || kHelpContexts[widget.ctx] == null;
  HelpData? data;
  bool failed = false;
  String? loadedLang;

  void _load(String lang) {
    if (loadedLang == lang) return;
    loadedLang = lang;
    failed = false;
    fetchHelp(lang).then((d) {
      if (mounted && loadedLang == lang) setState(() => data = d);
    }).catchError((Object _) {
      if (mounted) setState(() => failed = true);
    });
  }

  String _ui(String key, String lang) {
    final ko = _uiKo[key]!;
    final tr = uiTranslation(data, key, lang);
    return tr.isEmpty ? ko : '$ko · $tr';
  }

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(helpLangProvider);
    _load(lang);
    final keys = showAll ? null : kHelpContexts[widget.ctx];
    var items = data?.items ?? const <Json>[];
    if (keys != null) {
      final by = {for (final it in items) it.s('key'): it};
      items = [for (final k in keys) if (by[k] != null) by[k]!];
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Emoji('❓', size: 22),
        const SizedBox(width: 6),
        Expanded(child: _mixed(_ui('title', lang), lang, const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        SquareBtn('×', semantic: '닫기', size: 44, onTap: () => Navigator.of(context).maybePop()),
      ]),
      const HelpLangSelector(compact: true),
      Flexible(
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (failed) Padding(padding: const EdgeInsets.all(8), child: CGText(_uiKo['loadFail']!, style: const TextStyle(fontWeight: FontWeight.w700))),
            if (data == null && !failed) const Padding(padding: EdgeInsets.all(16), child: Center(child: CGText('불러오는 중…'))),
            for (final it in items) _item(it),
          ]),
        ),
      ),
      if (!showAll) ...[
        const SizedBox(height: 4),
        Btn(_ui('more', lang), kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: () => setState(() => showAll = true),
            child: _mixed(_ui('more', lang), lang, const TextStyle(fontSize: 15, fontWeight: FontWeight.w700), center: true)),
      ],
      const SizedBox(height: 8),
      Btn(_ui('close', lang), block: true, onTap: () => Navigator.of(context).maybePop(),
          child: _mixed(_ui('close', lang), lang, const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white), center: true)),
    ]);
  }

  /// "한국어 · 번역" — 번역 부분이 있으면 DOM 글자
  Widget _mixed(String t, String lang, TextStyle st, {bool center = false}) {
    if (lang == 'ko' || !t.contains(' · ')) return CGText(t, style: st, textAlign: center ? TextAlign.center : TextAlign.start);
    return DomText(t, style: st, lang: htmlLang(lang), textAlign: center ? TextAlign.center : TextAlign.start);
  }

  Widget _item(Json it) {
    final l = it.s('lang', 'ko');
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: const Color(0xFFF5F8FC), borderRadius: BorderRadius.circular(14)),
      child: Semantics(
        container: true,
        label: 'help-item ${it.s('key')}',
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CGText(it.s('icon', '💡'), style: const TextStyle(fontSize: 24)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LangText(it.s('text'), lang: l, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.45, color: C.ink)),
              if (l != 'ko' && it.s('ko').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: CGText(it.s('ko'), domFallback: true, style: const TextStyle(fontSize: 13, color: C.muted, height: 1.4)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// 그림 카드 아래 작은 번역 줄 (한국어 선택 또는 번역 없음 → 없음)
class CardSub extends ConsumerWidget {
  const CardSub(this.card, {super.key, this.style});
  final Json card;
  final TextStyle? style;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(helpLangProvider);
    if (lang == 'ko') return const SizedBox.shrink();
    final t = card.s('text_$lang').trim();
    if (t.isEmpty) return const SizedBox.shrink();
    return DomText(t,
        lang: htmlLang(lang),
        textAlign: TextAlign.center,
        style: style ?? const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.2, color: Color(0xFF2F5D8A)));
  }
}
