// 수령 번호 QR (Dart qr 패키지 + CustomPainter, 로고 없음, 오류 정정 M, 여백 3칸 — legacy qrcode.make(border=3) 와 같음).
// 서버 PNG(/api/shop/pickup_qr) 대신 기기에서 그린다(요청 0개, 화면 확대에도 선명).
import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 200, this.border = 3, this.semanticLabel});
  final String data;
  final double size;
  final int border;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    QrImage? img;
    try {
      img = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
    } catch (_) {
      img = null;
    }
    return Semantics(
      container: true,
      image: true,
      label: semanticLabel ?? 'QR',
      child: SizedBox(
        width: size,
        height: size,
        child: img == null ? null : CustomPaint(painter: _QrPainter(img, border)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.img, this.border);
  final QrImage img;
  final int border;

  @override
  void paint(Canvas canvas, Size size) {
    final n = img.moduleCount + border * 2;
    final cell = size.width / n;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final dark = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var r = 0; r < img.moduleCount; r++) {
      for (var c = 0; c < img.moduleCount; c++) {
        if (img.isDark(r, c)) {
          // 칸 사이 틈이 생기지 않게 살짝 겹쳐 그린다
          canvas.drawRect(Rect.fromLTWH((c + border) * cell, (r + border) * cell, cell + .5, cell + .5), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.img != img;
}
