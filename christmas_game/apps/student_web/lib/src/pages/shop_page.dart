// 산타의 선물 상점 (legacy shop.html / shop.js / mygifts.js).
// 신청 = 코인 예약만. 선생님이 승인할 때만 실제 차감(서버). 자동 승인 없음.
// [내 선물]: 승인된 선물은 큰 카드(사진·이름·5자리 수령 번호·QR·"선생님께 이 화면을 보여주세요").
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../ui/help.dart';
import '../ui/notice_bar.dart';
import '../ui/notifications.dart';
import '../ui/polling.dart';
import '../ui/promo.dart';
import '../ui/qr_view.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

const _statusText = {
  'pending': '승인 대기(코인 예약됨)',
  'approved': '승인됨 - 선물을 받으세요',
  'delivered': '수령 완료',
  'rejected': '거절됨(차감 없음)',
  'cancelled': '취소함',
};

class ShopPage extends ConsumerStatefulWidget {
  const ShopPage({super.key});
  @override
  ConsumerState<ShopPage> createState() => _ShopPageState();
}

class _ShopPageState extends ConsumerState<ShopPage> with Polling {
  Json? d;
  Json? gifts;
  String giftsSig = '';
  final notes = <(NoticeKind, String)>[];
  final busyIds = <int>{};

  @override
  void initState() {
    super.initState();
    startPolling(const Duration(seconds: 10), () async {
      await Future.wait([_load(), _loadGifts()]);
    });
    ref.read(helpLangProvider.notifier).syncAccount();
  }

  Future<void> _load() async {
    try {
      final r = await Api.get('/api/shop');
      if (!mounted) return;
      if (r.loginRequired) {
        context.go(loginPath('/shop'));
        return;
      }
      if (!r.ok) return;
      final n = Notifications.take(r.l('notifications'));
      setState(() {
        d = r;
        notes.addAll(n);
      });
    } catch (_) {
      Toast.show('서버에 연결할 수 없어요.');
    }
  }

  Future<void> _loadGifts() async {
    try {
      final r = await Api.get('/api/shop/mygifts');
      if (!mounted || !r.ok) return;
      final sig = jsonEncode([r['gifts'], r['shop_open'], r['shop_closed_msg']]);
      if (sig == giftsSig) return; // 바뀐 것이 없으면 다시 그리지 않음(QR 깜빡임 방지)
      giftsSig = sig;
      setState(() => gifts = r);
    } catch (_) {}
  }

  Future<void> _order(Json p) async {
    final ok = await confirmBox(context, "'${p.s('name')}'을(를) ${p['price']}코인으로 교환 신청할까요?\n선생님이 승인하면 코인이 차감돼요.");
    if (!ok) return;
    setState(() => busyIds.add(p.i('id')));
    try {
      final r = await Api.post('/api/shop/order', {'product_id': p.i('id'), 'qty': 1});
      Toast.show(r.ok ? r.s('message') : r.s('error'));
    } catch (_) {
      Toast.show('서버에 연결할 수 없어요.');
    }
    busyIds.remove(p.i('id'));
    await Future.wait([_load(), _loadGifts()]);
  }

  Future<void> _cancel(Json o) async {
    try {
      await Api.post('/api/shop/cancel', {'order_id': o.i('id')});
    } catch (_) {}
    await Future.wait([_load(), _loadGifts()]);
  }

  @override
  Widget build(BuildContext context) {
    final d = this.d;
    final me = d?.m('me') ?? const <String, dynamic>{};
    final shopOpen = d?['shop_open'] != false;
    final g = gifts;
    final closed = g != null && g['shop_open'] == false;
    return PageShell(
      top: const NoticeBanner(where: 'shop'),
      children: [
        Row(children: [
          ChipBox('← 지도', onTap: () => context.go('/map')),
          const SizedBox(width: 8),
          const Expanded(child: CGText('🎁 선물 상점', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17.5))),
          ChipBox('🪙 ${me['coins_available'] ?? '-'}', gold: true),
          const SizedBox(width: 4),
          const HelpQ('shop'),
        ]),
        const TeacherHelpBox(screen: 'shop'),
        const PromoSlot('shop_top'),
        NotificationList(notes),
        if (closed)
          NoticeBox('🔒 ${g.s('shop_closed_msg', '교환 신청이 마감되었어요').isEmpty ? '교환 신청이 마감되었어요' : g.s('shop_closed_msg')} (이미 승인된 선물은 받을 수 있어요)',
              kind: NoticeKind.no),
        if (g != null && g.l('gifts').isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(2, 12, 2, 8),
            child: CGText('🎁 내 선물', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
          ),
          for (final x in g.l('gifts')) _GiftCard(x),
        ],
        CardBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CGText('사용 가능 코인 ${me['coins_available'] ?? '-'} · 승인 대기 중 예약 ${me['coins_reserved'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Muted('교환 신청을 하면 코인이 예약되고, 선생님이 승인하면 그때 차감돼요. 거절되면 코인은 그대로예요.'),
          ]),
        ),
        if (d != null) _products(d, me, shopOpen),
        CardBox(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const H2('내 교환 신청'),
            if (d != null && d.l('orders').isEmpty) const Muted('아직 신청한 선물이 없어요.'),
            for (final o in d?.l('orders') ?? const <Json>[]) _orderRow(o),
          ]),
        ),
      ],
    );
  }

  Widget _products(Json d, Json me, bool shopOpen) {
    final list = d.l('products');
    if (list.isEmpty) return const CardBox(child: Muted('아직 준비된 선물이 없어요.'));
    return LayoutBuilder(builder: (c, cons) {
      final cols = ((cons.maxWidth + 10) / 150).floor().clamp(1, 4);
      final w = (cons.maxWidth - 10 * (cols - 1)) / cols;
      return Wrap(spacing: 10, runSpacing: 10, children: [for (final p in list) SizedBox(width: w, child: _product(p, me, shopOpen, w))]);
    });
  }

  Widget _product(Json p, Json me, bool shopOpen, double w) {
    final avail = p.i('available'), price = p.i('price'), limit = p.i('limit'), mine = p.i('mine');
    final coins = me.i('coins_available');
    final limitHit = limit > 0 && mine >= limit;
    final disabled = avail <= 0 || coins < price || limitHit || !shopOpen || busyIds.contains(p.i('id'));
    var label = '교환 신청';
    if (!shopOpen) {
      label = '신청 마감';
    } else if (avail <= 0) {
      label = '품절';
    } else if (limitHit) {
      label = '교환 한도 도달';
    } else if (coins < price) {
      label = '코인 부족';
    }
    final img = p.s('image');
    return Semantics(
      container: true,
      label: 'product ${p.s('name')}',
      child: Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 12, offset: Offset(0, 4))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: w,
            color: const Color(0xFFF3F5F9),
            alignment: Alignment.center,
            child: img.startsWith('/')
                ? Image.network(img, fit: BoxFit.contain, width: w, height: w, semanticLabel: p.s('name'),
                    errorBuilder: (c, e, s) => const CGText('🎁', style: TextStyle(fontSize: 46)))
                : const CGText('🎁', style: TextStyle(fontSize: 46)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CGText(p.s('name'), domFallback: true, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, height: 1.25)),
              if (p.s('badge').isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFFFFF3CC), borderRadius: BorderRadius.circular(6)),
                  child: CGText(p.s('badge'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: Color(0xFF6A5200))),
                ),
              if (p.s('description').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Muted(p.s('description'), size: 13.5, domFallback: true)),
              const SizedBox(height: 4),
              CGText('🪙 $price', style: const TextStyle(color: C.red, fontWeight: FontWeight.w800)),
              CGText('남은 수량 $avail${limit > 0 ? ' · 1인 $limit개' : ''}', style: const TextStyle(color: C.muted, fontSize: 13.5)),
              const SizedBox(height: 6),
              Btn(label, block: true, minHeight: 48, fontSize: 15, onTap: disabled ? null : () => _order(p)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _orderRow(Json o) {
    final st = o.s('status');
    final color = switch (st) {
      'pending' => const Color(0xFFA66B00),
      'approved' || 'delivered' => C.green,
      _ => C.red,
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.line))),
      child: Semantics(
        container: true,
        label: 'order ${o.s('name')} $st',
        child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          CGText(o.s('name'), domFallback: true, style: const TextStyle(fontWeight: FontWeight.w800)),
          CGText('🪙${o.i('qty') * o.i('price_each')}'),
          CGText(_statusText[st] ?? st, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          if (st == 'pending') Btn('신청 취소', kind: BtnKind.ghost, minHeight: 48, fontSize: 15, onTap: () => _cancel(o)),
        ]),
      ),
    );
  }
}

class _GiftCard extends StatelessWidget {
  const _GiftCard(this.g);
  final Json g;

  Widget _photo(double s) {
    final img = g.s('image');
    return Container(
      width: s,
      height: s,
      clipBehavior: Clip.hardEdge,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: const Color(0xFFF3F5F9), borderRadius: BorderRadius.circular(12)),
      child: img.startsWith('/')
          ? Image.network(img, fit: BoxFit.cover, width: s, height: s, semanticLabel: g.s('name'),
              errorBuilder: (c, e, st) => const CGText('🎁', style: TextStyle(fontSize: 30)))
          : const CGText('🎁', style: TextStyle(fontSize: 30)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = g.s('status');
    final approved = st == 'approved';
    final narrow = MediaQuery.sizeOf(context).width <= 360;
    final code = g.s('code', '-');
    return Semantics(
      container: true,
      label: 'gift ${g.i('id')} $st',
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: EdgeInsets.all(approved ? 14 : 11),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: approved ? Border.all(color: C.green, width: 4) : null,
          boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 20, offset: Offset(0, 6))],
        ),
        child: Column(children: [
          Row(children: [
            _photo(approved ? 84 : 64),
            const SizedBox(width: 12),
            Expanded(
              child: CGText(g.s('name') + (g.i('qty') > 1 ? ' × ${g.i('qty')}' : ''),
                  domFallback: true, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
          ]),
          if (approved) ...[
            const SizedBox(height: 12),
            const CGText('수령 번호', style: TextStyle(color: C.muted, fontWeight: FontWeight.w700)),
            Semantics(
              container: true,
              label: '수령 번호 $code',
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(code.split('').join(' '),
                    style: TextStyle(fontSize: narrow ? 35 : 41, fontWeight: FontWeight.w900, height: 1.2, letterSpacing: narrow ? 3 : 6)),
              ),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (c, cons) {
              final s = (MediaQuery.sizeOf(context).width * .7).clamp(160.0, 200.0).clamp(0.0, cons.maxWidth);
              return QrView(code, size: s.toDouble(), semanticLabel: '수령 번호 QR');
            }),
            const SizedBox(height: 8),
            const CGText('선생님께 이 화면을 보여주세요', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: C.red)),
          ] else if (st == 'delivered') ...[
            const SizedBox(height: 8),
            const CGText('받았어요 ✅', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: C.green)),
            if (g.s('delivered_hhmm').isNotEmpty) Muted('${g.s('delivered_hhmm')}에 받았어요'),
          ] else if (st == 'pending') ...[
            const SizedBox(height: 8),
            const CGText('선생님 승인을 기다리고 있어요 (코인 예약됨)', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF7A5A00))),
          ] else if (st == 'rejected') ...[
            const SizedBox(height: 8),
            const CGText('교환이 거절됐어요. 코인은 차감되지 않았어요.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, color: C.red)),
            if (g.s('reason').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: CGText('사유: ${g.s('reason')}', domFallback: true)),
          ],
        ]),
      ),
    );
  }
}
