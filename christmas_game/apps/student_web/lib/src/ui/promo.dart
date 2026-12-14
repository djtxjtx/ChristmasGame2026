// 홍보 슬롯 (legacy XC.loadPromo 와 같음): 고정 크기 상자. 내용은 모두 서버(/api/promo)에서 온다.
// - 협찬사 이름·로고·문구를 코드에 넣지 않는다. 게임 조작 화면에는 두지 않는다.
// - 내용 길이와 무관하게 높이 고정(64px, tall 88px, board 110px). 글은 한 줄 말줄임.
// - 같은 화면의 슬롯은 한 번의 요청으로 모아 받는다(다음 마이크로태스크까지 모음).
// - 슬롯을 눌러도 아무 일도 일어나지 않는다(페이지 이동·게임 중단 없음).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../text/cg_text.dart';

class PromoLoader {
  PromoLoader._();
  static final Map<String, Completer<Json?>> _pending = {};
  static bool _scheduled = false;

  static Future<Json?> request(String key) {
    final c = _pending[key] ??= Completer<Json?>();
    if (!_scheduled) {
      _scheduled = true;
      Timer(const Duration(milliseconds: 30), _flush);
    }
    return c.future;
  }

  static Future<void> _flush() async {
    _scheduled = false;
    final batch = Map.of(_pending);
    _pending.clear();
    try {
      final d = await Api.get('/api/promo?slots=${Uri.encodeQueryComponent(batch.keys.join(','))}');
      final slots = d.m('slots');
      batch.forEach((k, c) => c.complete(slots[k] is Json ? slots[k] as Json : null));
    } catch (_) {
      batch.forEach((k, c) => c.complete(null));
    }
  }
}

class PromoSlot extends StatefulWidget {
  const PromoSlot(this.slot, {super.key, this.height = 64, this.refreshSec = 0, this.margin = const EdgeInsets.symmetric(vertical: 12)});
  final String slot;
  final double height;
  final int refreshSec;
  final EdgeInsets margin;

  @override
  State<PromoSlot> createState() => _PromoSlotState();
}

class _PromoSlotState extends State<PromoSlot> {
  Json? data;
  int page = 0;
  Timer? rot, refresh;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.refreshSec > 0) refresh = Timer.periodic(Duration(seconds: widget.refreshSec), (_) => _load());
  }

  Future<void> _load() async {
    final d = await PromoLoader.request(widget.slot);
    if (!mounted) return;
    rot?.cancel();
    setState(() {
      data = d;
      page = 0;
    });
    final pages = _pages();
    final sec = data?.i('rotate_sec') ?? 0;
    if (pages.length > 1 && sec > 0) {
      rot = Timer.periodic(Duration(seconds: sec), (_) {
        if (mounted) setState(() => page = (page + 1) % pages.length);
      });
    }
  }

  List<List<Json>> _pages() {
    final d = data;
    if (d == null || d.s('mode') == 'hidden') return const [];
    final items = d.l('items');
    if (items.isEmpty) return const [];
    final per = d.i('per_page', 1) < 1 ? 1 : d.i('per_page', 1);
    return [for (var i = 0; i < items.length; i += per) items.sublist(i, i + per > items.length ? items.length : i + per)];
  }

  @override
  void dispose() {
    rot?.cancel();
    refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages();
    if (pages.isEmpty) return const SizedBox.shrink();
    final mode = data!.s('mode');
    final darkMode = mode == 'recruit' || mode == 'celebrate';
    final label = data!.s('label');
    final cur = pages[page % pages.length];
    return Semantics(
      container: true,
      label: 'promo-slot ${widget.slot}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {}, // 눌러도 아무 일 없음
        child: Container(
          height: widget.height,
          margin: widget.margin,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: darkMode ? const Color(0x2EFFFFFF) : const Color(0xF0FFFFFF),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Stack(children: [
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 600),
                child: Row(
                  key: ValueKey(page),
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final it in cur)
                      cur.length > 1
                          ? Expanded(child: _item(it, mode, cur.length))
                          : Flexible(child: _item(it, mode, cur.length)),
                  ],
                ),
              ),
            ),
            if (label.isNotEmpty)
              Positioned(
                top: 3,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4), border: Border.all(color: const Color(0xFFD8DDE6))),
                  child: CGText(label, style: const TextStyle(fontSize: 10, color: Color(0xFF8A93A3), height: 1.3)),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _item(Json it, String mode, int n) {
    final dark = mode == 'recruit' || mode == 'celebrate';
    final logo = it.s('logo');
    final name = it.b('show_name') ? it.s('name') : '';
    final text = it.s('text');
    final h = widget.height - 20;
    return LayoutBuilder(builder: (c, cons) {
      final maxLogoW = cons.maxWidth * (n == 1 ? .46 : .4);
      return Row(mainAxisSize: n == 1 ? MainAxisSize.min : MainAxisSize.max, mainAxisAlignment: MainAxisAlignment.center, children: [
        if (logo.startsWith('/'))
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: h, maxWidth: maxLogoW),
            child: Image.network(logo,
                fit: BoxFit.contain,
                semanticLabel: it.s('alt', it.s('name')),
                errorBuilder: (c, e, s) => CGText(it.s('alt', it.s('name')),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          ),
        if (logo.isNotEmpty && (name.isNotEmpty || text.isNotEmpty)) const SizedBox(width: 8),
        if (name.isNotEmpty)
          Flexible(
            child: CGText(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: mode == 'celebrate' ? const Color(0xFFF2B632) : null)),
          ),
        if (name.isNotEmpty && text.isNotEmpty) const SizedBox(width: 8),
        if (text.isNotEmpty)
          Flexible(
            flex: 2,
            child: CGText(text,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: dark ? Colors.white : const Color(0xFF444444))),
          ),
      ]);
    });
  }
}
