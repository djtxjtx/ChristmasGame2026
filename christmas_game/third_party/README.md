# third_party — 고쳐 쓰는 외부 패키지

## barcode 2.2.9 (+cg1)

- 원본: https://pub.dev/packages/barcode 2.2.9 (David PHAM-VAN, **Apache License 2.0** — `barcode/LICENSE`)
- 왜: 교사용 데스크톱 앱의 PDF 인쇄(`pdf` 패키지)가 `barcode` 에 의존하는데, `barcode` 2.2.9 는 `qr ^3` 만 받는다.
  작업 공간(workspace)은 `qr` 4.0.1 하나만 쓰므로(학생 웹 `qr ^4.0.1`) 그대로는 의존성 해결이 안 된다.
- 바꾼 것: `lib/src/qrcode.dart` 의 `convert()` 만 qr 4 API(`QrPayload.fromTypedData`, enum `QrErrorCorrectLevel`)로 바꿈,
  `pubspec.yaml` 의 `qr: ^4.0.1`·SDK 하한, 테스트·예제 폴더 제거. 나머지 파일은 원본 그대로.
- 연결: 작업 공간 루트 `pubspec.yaml` 의 `dependency_overrides: barcode: path: third_party/barcode`.
- 원본 `barcode` 가 qr 4 를 받게 되면 이 폴더와 override 를 지운다.
- 우리 PDF 의 QR 은 `barcode` 가 아니라 `qr` 패키지로 직접 그린다(`apps/teacher_desktop/lib/src/print/pdf_qr.dart`).
