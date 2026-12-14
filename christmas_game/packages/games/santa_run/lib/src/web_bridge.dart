/// 브라우저 기능 (자동 테스트용 디버그 창구·기기 저장값). 웹이 아니면(테스트) 아무것도 하지 않는다.
library;

export 'web_bridge_stub.dart' if (dart.library.js_interop) 'web_bridge_web.dart';
