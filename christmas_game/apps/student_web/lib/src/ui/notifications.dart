// 알림(교환 승인·거절, 선생님 코인·별 지급, 코인 대결) 표시 후 확인 처리 (legacy XC.showNotices)
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'widgets.dart';

class Notifications {
  Notifications._();
  static final Set<String> _shown = {};

  /// 새 알림을 (종류, 글) 로 돌려주고, 서버에 '봤음'을 알린다.
  static List<(NoticeKind, String)> take(List<Json> list) {
    final out = <(NoticeKind, String)>[];
    final ids = <int>[], aids = <int>[];
    for (final n in list) {
      final key = '${n['type'] ?? 'order'}${n['id']}';
      if (!_shown.add(key)) continue;
      var kind = NoticeKind.ok;
      String text;
      if (n['type'] == 'award') {
        final coins = n.i('coins'), stars = n.i('stars');
        final parts = <String>[];
        if (coins != 0) parts.add('코인 ${coins > 0 ? '+' : ''}$coins');
        if (stars != 0) parts.add('별 ${stars > 0 ? '+' : ''}$stars');
        var give = coins >= 0 && stars >= 0;
        final memo = n.s('memo');
        if (n['kind'] == 'duel') {
          text = coins > 0
              ? '⚔️ 코인 대결 승리! 코인 +$coins${memo.isNotEmpty ? ' ($memo)' : ''}'
              : '코인 대결에서 졌어요. 코인 $coins${memo.isNotEmpty ? ' ($memo)' : ''} 다음엔 이길 수 있어요!';
          give = coins > 0;
        } else {
          text = (give ? "🎅 선생님 선물! '${n.s('activity')}' 활동 보상 " : "선생님이 '${n.s('activity')}' 활동 기록을 조정했어요: ") +
              parts.join(' · ') +
              (memo.isNotEmpty ? ' ($memo)' : '');
        }
        if (!give) kind = NoticeKind.plain;
        aids.add(n.i('id'));
        Toast.show(text, 4000);
      } else {
        kind = n['status'] == 'approved' ? NoticeKind.ok : NoticeKind.no;
        final reason = n.s('reason');
        text = n['status'] == 'approved'
            ? "🎁 '${n.s('product')}' 교환이 승인됐어요! 선생님께 선물을 받으세요."
            : "'${n.s('product')}' 교환이 거절됐어요. 코인은 차감되지 않았어요.${reason.isNotEmpty ? ' ($reason)' : ''}";
        ids.add(n.i('id'));
      }
      out.add((kind, text));
    }
    if (ids.isNotEmpty || aids.isNotEmpty) {
      Api.post('/api/notifications/seen', {'ids': ids, 'award_ids': aids}).ignore();
    }
    return out;
  }
}

class NotificationList extends StatelessWidget {
  const NotificationList(this.items, {super.key});
  final List<(NoticeKind, String)> items;
  @override
  Widget build(BuildContext context) => Column(children: [for (final n in items) NoticeBox(n.$2, kind: n.$1)]);
}
