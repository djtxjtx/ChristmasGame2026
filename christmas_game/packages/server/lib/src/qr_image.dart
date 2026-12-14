/// QR 코드 PNG 생성 (Python qrcode.make(..., ERROR_CORRECT_M, box_size, border) 와 같은 크기 규칙).
/// 흑백 1비트 느낌의 PNG(검정 모듈, 흰 바탕). 픽셀 단위 결과는 Python 과 같지 않을 수 있지만 같은 내용으로 디코드된다.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';

/// [text] 를 UTF-8 로 담은 QR PNG 바이트. 버전은 내용에 맞게 자동(qrcode fit=True 와 같음).
Uint8List qrPng(String text, {int boxSize = 10, int border = 4}) {
  final code = QrCode(
      payload: QrPayload.fromTypedData(Uint8List.fromList(utf8.encode(text))),
      errorCorrectLevel: QrErrorCorrectLevel.medium);
  final q = QrImage(code);
  final n = q.moduleCount;
  final size = (n + border * 2) * boxSize;
  final im = img.Image(width: size, height: size, numChannels: 1);
  img.fill(im, color: img.ColorUint8.rgb(255, 255, 255));
  final black = img.ColorUint8.rgb(0, 0, 0);
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (!q.isDark(r, c)) continue;
      final x0 = (c + border) * boxSize, y0 = (r + border) * boxSize;
      img.fillRect(im, x1: x0, y1: y0, x2: x0 + boxSize - 1, y2: y0 + boxSize - 1, color: black);
    }
  }
  return img.encodePng(im);
}

/// data:image/png;base64,... (roster.qr_data_uri)
String qrDataUri(String text, {int boxSize = 8, int border = 4}) =>
    'data:image/png;base64,${base64Encode(qrPng(text, boxSize: boxSize, border: border))}';
