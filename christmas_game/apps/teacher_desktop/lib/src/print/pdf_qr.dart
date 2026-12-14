/// PDF 안의 QR 코드 — `qr` 패키지로 모듈을 계산해 **벡터 사각형**으로 그린다(확대해도 깨지지 않음).
/// 가운데에 로고를 넣지 않는다(인식률·규칙). 오류 정정 M, 여백(quiet zone)은 [quiet] 모듈 — 서버 PNG(qr_image)와 같은 값.
/// 글은 UTF-8 바이트 모드(ECI 없음).
library;

import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr/qr.dart';

/// [text] 를 담은 QR (흰 바탕 포함 한 변 [size] pt).
pw.Widget pdfQr(String text, double size, {int quiet = 4, QrErrorCorrectLevel level = QrErrorCorrectLevel.medium}) {
  // 서버 PNG(Python qrcode·Dart qr_image)와 같게 UTF-8 바이트 모드, ECI 머리 없음 (한글 Wi-Fi 이름도 기존 인쇄물과 같은 QR).
  final code = QrCode(payload: QrPayload.fromTypedData(utf8.encode(text)), errorCorrectLevel: level);
  final img = QrImage(code);
  final n = code.moduleCount;
  return pw.SizedBox(
    width: size,
    height: size,
    child: pw.CustomPaint(
      size: PdfPoint(size, size),
      painter: (PdfGraphics g, PdfPoint s) {
        final m = s.x / (n + quiet * 2);
        g
          ..setFillColor(PdfColors.white)
          ..drawRect(0, 0, s.x, s.y)
          ..fillPath()
          ..setFillColor(PdfColors.black);
        for (var row = 0; row < n; row++) {
          var col = 0;
          while (col < n) {
            if (!img.isDark(row, col)) {
              col++;
              continue;
            }
            final start = col;
            while (col < n && img.isDark(row, col)) {
              col++;
            }
            // PDF 좌표는 왼쪽 아래가 원점. 아주 조금 겹치게 그려 화면 미리보기의 머리카락 틈을 없앤다.
            final x = (start + quiet) * m;
            final y = s.y - (row + quiet + 1) * m;
            g.drawRect(x, y - 0.01, (col - start) * m, m + 0.02);
          }
        }
        g.fillPath();
      },
    ),
  );
}
