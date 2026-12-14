/// 플랫폼별 기능 (웹: package:web, 그 밖/테스트: 아무것도 하지 않는 대체 구현).
library;

export 'stub.dart' if (dart.library.js_interop) 'web.dart';
