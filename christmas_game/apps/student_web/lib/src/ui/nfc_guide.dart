// NFC 켜는 법 안내 (legacy XC.nfcGuideCard). 웹페이지는 NFC 를 직접 켤 수 없어 기종별 순서를 보여 준다.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../env.dart';
import '../text/cg_text.dart';
import 'theme.dart';
import 'widgets.dart';

class NfcGuideCard extends StatefulWidget {
  const NfcGuideCard({super.key, this.onDone});
  final VoidCallback? onDone;
  @override
  State<NfcGuideCard> createState() => _NfcGuideCardState();
}

class _NfcGuideCardState extends State<NfcGuideCard> {
  final dev = Env.device();
  late String cur = (dev == 'samsung' || dev == 'android' || dev == 'iphone') ? dev : (dev == 'ipad' ? 'iphone' : 'samsung');
  bool wifiOpen = false;

  Widget _steps(List<String> l) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (i, t) in l.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 22, child: CGText('${i + 1}.', style: const TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: CGText(t, style: const TextStyle(height: 1.45))),
              ]),
            ),
        ]),
      );

  Widget _pic(String t) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFE9F3FF), borderRadius: BorderRadius.circular(12)),
        child: CGText(t, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final body = <Widget>[];
    if (cur == 'samsung') {
      body.add(_pic('⬇️ 화면 맨 위를 아래로 두 번 쓸어내려요 → [ N  NFC ] 아이콘이 파랗게!'));
      body.add(_steps([
        '화면 맨 위에서 손가락으로 아래로 두 번 쓸어내려요(빠른 설정판).',
        '"NFC" 아이콘을 찾아 눌러서 파란색(켜짐)으로 만들어요. 안 보이면 옆으로 넘겨 보세요.',
        '아이콘이 없으면: 설정 → 연결 → "NFC 및 비접촉 결제" → 켜기.',
        '카드는 휴대폰 뒷면 가운데(카메라 아래쪽)에 대요. 화면이 켜져 있고 잠금이 풀려 있어야 해요.',
      ]));
    } else if (cur == 'android') {
      body.add(_steps([
        '화면 맨 위를 아래로 쓸어내려 빠른 설정에서 "NFC" 를 켜요.',
        '없으면: 설정 → "연결된 기기" 또는 "연결" → 연결 환경설정 → NFC → 켜기.',
        '카드는 휴대폰 뒷면에 대요. 화면이 켜져 있고 잠금이 풀려 있어야 해요.',
      ]));
    } else {
      body.add(_pic('🍎 아이폰 XS 이후는 NFC 가 항상 켜져 있어요!'));
      body.add(_steps([
        '화면을 켜고 잠금을 풀어요.',
        '휴대폰 윗부분(카메라 쪽 위 가장자리)을 카드에 가까이 대요.',
        '화면 위에 알림이 뜨면 그 알림을 꼭 눌러야 미션이 열려요!',
        '아이폰 7·8·X: 제어 센터에 "NFC 태그 리더"를 추가해서 켠 다음 카드에 대요(설정 → 제어 센터).',
        '그래도 안 되면 카드 옆 QR코드를 카메라로 찍어도 돼요.',
      ]));
    }
    if ((cur == 'samsung' || cur == 'android') && (dev == 'samsung' || dev == 'android')) {
      body.add(Btn('⚙️ NFC 설정 바로 열기', kind: BtnKind.green, block: true, onTap: () {
        Env.assign('intent:#Intent;action=android.settings.NFC_SETTINGS;end');
        Timer(const Duration(milliseconds: 1200), () {
          if (!Env.hidden) Toast.show('설정 화면이 열리지 않으면 위 순서대로 직접 켜 주세요.', 3500);
        });
      }));
      body.add(const Padding(
          padding: EdgeInsets.only(top: 6), child: Muted('휴대폰·브라우저에 따라 버튼이 동작하지 않을 수 있어요. 그럴 땐 위 순서대로 켜 주세요.', size: 13)));
    }
    return CardBox(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const H2('📱 NFC 를 켜 주세요'),
        const Muted('학원 곳곳의 미션 카드에 휴대폰을 대려면 NFC 가 켜져 있어야 해요. 휴대폰 보안 때문에 이 화면이 대신 켜 줄 수는 없어요. 아래 순서대로 직접 켜 주세요!'),
        const SizedBox(height: 10),
        Row(children: [
          for (final (i, k) in const [('samsung', '삼성 갤럭시'), ('android', '다른 안드로이드'), ('iphone', '아이폰')].indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                selected: cur == k.$1,
                label: k.$2,
                excludeSemantics: true,
                onTap: () => setState(() => cur = k.$1),
                child: GestureDetector(
                  onTap: () => setState(() => cur = k.$1),
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: cur == k.$1 ? C.green : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cur == k.$1 ? C.green : C.line, width: 2),
                    ),
                    child: CGText(k.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: cur == k.$1 ? Colors.white : C.ink)),
                  ),
                ),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 10),
        ...body,
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          decoration: BoxDecoration(color: const Color(0xFFFFF7E0), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              container: true,
              button: true,
              expanded: wifiOpen,
              label: '📶 미션이 안 열리면? (모바일 데이터 쓰는 친구)',
              excludeSemantics: true,
              onTap: () => setState(() => wifiOpen = !wifiOpen),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => wifiOpen = !wifiOpen),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: Alignment.centerLeft,
                  child: CGText('${wifiOpen ? '▼' : '▶'} 📶 미션이 안 열리면? (모바일 데이터 쓰는 친구)', style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ),
            if (wifiOpen)
              for (final t in const [
                '모바일 데이터(LTE·5G)로는 미션이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해요. 입구의 Wi-Fi QR을 카메라로 찍으면 바로 연결돼요.',
                '"인터넷에 연결되어 있지 않음" 알림이 뜨면 "연결 유지"를 눌러요.',
                '삼성: 설정 → 연결 → Wi-Fi → ⋮ → 인텔리전트 Wi-Fi(고급) → "모바일 데이터로 전환" 끄기. 또는 행사 동안 모바일 데이터 끄기.',
                '아이폰: 설정 → 셀룰러 → 맨 아래 "Wi-Fi 지원" 끄기. 또는 행사 동안 셀룰러 데이터 끄기.',
              ])
                Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Muted(t)),
          ]),
        ),
        if (widget.onDone != null) ...[
          const SizedBox(height: 10),
          Btn('✅ NFC 켰어요', block: true, onTap: widget.onDone),
        ],
      ]),
    );
  }
}

Future<void> showNfcGuide(BuildContext context) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '닫기',
      barrierColor: const Color(0xD90A192D),
      pageBuilder: (c, a, b) => SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Material(
                  type: MaterialType.transparency,
                  child: NfcGuideCard(onDone: () {
                    Env.lsSet('xmas_nfc_ok', '1');
                    Navigator.of(c).pop();
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
