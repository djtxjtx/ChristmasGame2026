/// 선물 수령 (legacy static/admin/pickup.html 단독 화면 + pickup.js).
/// - 수령 번호(5자리) 또는 `#주문번호` 입력 → 학생 이름·학년·선물·수량 확인 → [✅ 수령 완료] (추가 차감 없음) — PickupPanel
/// - USB 바코드·QR 스캐너(키보드 웨지)는 입력 칸에 그대로. 웹캠은 브라우저 /admin/pickup(localhost) 로 연다(README 참고).
/// - "미수령 선물이 n건 남았습니다" + 미수령 목록·인쇄 (15초마다 새로 고침, legacy 와 같음)
/// - 선생님 휴대폰·다른 컴퓨터용 /admin/pickup 웹 화면은 서버에 그대로 있다(원격 관리 정책).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../panels/pickup_panel.dart';
import '../panels/unpicked_panel.dart';
import '../print/print_service.dart';
import '../widgets/panel.dart';

class PickupScreen extends ConsumerStatefulWidget {
  const PickupScreen({super.key});
  @override
  ConsumerState<PickupScreen> createState() => _PickupScreenState();
}

class _PickupScreenState extends ConsumerState<PickupScreen> {
  int? _left;
  int _reload = 0;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const Key('pickup-screen'),
      padding: const EdgeInsets.all(18),
      children: [
        const ScreenTitle('🎁 선물 수령 처리'),
        PickupPanel(
          onChange: (n) => setState(() {
            _left = n;
            _reload++;
          }),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: RowWrap(
            children: [
              Text.rich(
                key: const Key('pk-left'),
                TextSpan(
                  children: [
                    const TextSpan(text: '미수령 선물이 '),
                    TextSpan(text: _left == null ? '-' : '$_left', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const TextSpan(text: '건 남았습니다.'),
                  ],
                ),
              ),
              TextButton(onPressed: () => printPdf(context, ref, (ps) => ps.unpickedList()), child: const Text('미수령 목록 인쇄')),
            ],
          ),
        ),
        UnpickedPanel(
          every: const Duration(seconds: 15),
          reloadToken: _reload,
          onCount: (n) {
            if (n != _left) setState(() => _left = n);
          },
        ),
      ],
    );
  }
}
