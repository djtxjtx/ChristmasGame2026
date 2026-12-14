/// 관리자 화면의 기본 상자들 (legacy admin.css: .panel, .note, .note.red, .kpi, .tag, .small.muted).
library;

import 'package:material_ui/material_ui.dart';

/// 흰 상자 + 제목 (legacy `.panel` + `<h3>`)
class Panel extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final List<Widget> children;
  final Color? color;
  final Color? borderColor;
  const Panel({super.key, this.title, this.trailing, required this.children, this.color, this.borderColor});

  @override
  Widget build(BuildContext context) {
    // Material(색·테두리) — 안의 ListTile/ExpansionTile 잉크가 보이도록 DecoratedBox 대신 Material 을 쓴다.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: color ?? Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: borderColor ?? Theme.of(context).dividerColor),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null || trailing != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        if (title != null)
                          Expanded(
                            child: Text(title!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                          ),
                        ?trailing,
                      ],
                    ),
                  ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 안내 띠 (legacy `.note` / `.note.red`)
class Note extends StatelessWidget {
  final Widget child;
  final bool red;
  const Note({super.key, required this.child, this.red = false});
  factory Note.text(String text, {Key? key, bool red = false}) => Note(key: key, red: red, child: Text(text));

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: red ? const Color(0xFFFDECEC) : const Color(0xFFFFF8E1),
        border: Border.all(color: red ? const Color(0xFFE57373) : const Color(0xFFFFD54F)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: red ? const Color(0xFFB71C1C) : null),
        child: child,
      ),
    );
  }
}

/// 숫자 카드 (legacy `.kpi`)
class Kpi extends StatelessWidget {
  final String value;
  final String label;
  final bool alert;
  const Kpi({super.key, required this.value, required this.label, this.alert = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 170,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: alert ? const Color(0xFFFDECEC) : Theme.of(context).colorScheme.surface,
        border: Border.all(color: alert ? const Color(0xFFE57373) : Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(fontSize: value.length > 6 ? 17 : 26, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 12.5, color: alert ? const Color(0xFFB71C1C) : Theme.of(context).hintColor)),
        ],
      ),
    );
  }
}

/// 작은 상태 표시 (legacy `.tag on/off/warn`)
class StatusTag extends StatelessWidget {
  final String text;
  final StatusTagKind kind;
  const StatusTag(this.text, {super.key, this.kind = StatusTagKind.on});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (kind) {
      StatusTagKind.on => (const Color(0xFFE3F5E8), const Color(0xFF1B6B33)),
      StatusTagKind.off => (const Color(0xFFEEEEEE), const Color(0xFF666666)),
      StatusTagKind.warn => (const Color(0xFFFFF3CD), const Color(0xFF8A6100)),
      StatusTagKind.danger => (const Color(0xFFFDECEC), const Color(0xFFB71C1C)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(
        text,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

enum StatusTagKind { on, off, warn, danger }

/// 회색 작은 설명 글 (legacy `.small.muted`)
class Muted extends StatelessWidget {
  final String text;
  const Muted(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Text(text, style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
  );
}

/// 버튼·입력칸을 한 줄에 (넘치면 다음 줄) — legacy `.row`
class RowWrap extends StatelessWidget {
  final List<Widget> children;
  const RowWrap({super.key, required this.children});
  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: children);
}

/// 화면 제목 (legacy `<h2>`)
class ScreenTitle extends StatelessWidget {
  final String text;
  const ScreenTitle(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
  );
}
