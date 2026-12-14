/// 서버 통신 경계. apps/student_web 이 HTTP 클라이언트로 구현하고, 하네스는 가짜로 구현한다.
///
/// 요청·응답 JSON 은 legacy(v3) 와 **완전히 같다** (app/server.py):
///
/// | 메서드 | HTTP | 요청 본문 / 쿼리 |
/// |---|---|---|
/// | [info] | `GET /api/play/<id>/info` (+ `?preview=1&difficulty=lvN` 미리보기) | — |
/// | [start] | `POST /api/session/start` | `{game_id, preview, difficulty, mode, shift}` |
/// | [pause] | `POST /api/session/pause` (keepalive) | `{session_id}` |
/// | [resume] | `POST /api/session/resume` | `{session_id}` |
/// | [submit] | `POST /api/session/submit` | `{session_id, submit_key, result, client_elapsed}` |
/// | [abandon] | `POST /api/session/abandon` (keepalive) | `{session_id}` |
///
/// 규칙
///  * 서버가 응답했으면(2xx·4xx·5xx 모두) 본문 JSON 을 Map 으로 돌려주고 `_status` 에 HTTP 상태 코드를 넣는다.
///    본문이 JSON 이 아니면 `{}` + `_status`. HTTP 오류인데 `ok` 가 없으면 `ok: false` 를 넣는다 (legacy XC.api 와 같음).
///  * 연결 자체가 실패(오프라인·시간 초과)하면 [GameBackendException] 을 던진다 → 프레임워크가 재전송한다.
library;

/// 네트워크 연결 실패 (서버 응답 없음).
class GameBackendException implements Exception {
  GameBackendException(this.message);
  final String message;
  @override
  String toString() => 'GameBackendException: $message';
}

abstract class GameBackend {
  /// `GET /api/play/<gameId>/info` — 미리보기면 `?preview=1&difficulty=<difficulty>` (+ `&mode=`).
  Future<Map<String, dynamic>> info(String gameId, {bool preview = false, String? difficulty, String? mode});

  /// `POST /api/session/start` 본문 그대로.
  Future<Map<String, dynamic>> start(Map<String, dynamic> body);

  /// `POST /api/session/pause` `{session_id}` — 결과를 기다리지 않는다(keepalive 권장).
  Future<Map<String, dynamic>> pause(String sessionId);

  /// `POST /api/session/resume` `{session_id}` — `{ok:false, expired:true}` 면 게임 종료.
  Future<Map<String, dynamic>> resume(String sessionId);

  /// `POST /api/session/submit` — [item] = `{session_id, submit_key, result, client_elapsed}`.
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item);

  /// `POST /api/session/abandon` `{session_id}` (keepalive 권장).
  Future<Map<String, dynamic>> abandon(String sessionId);
}

/// 응답 Map 의 HTTP 상태 (없으면 200 으로 본다).
int statusOf(Map<String, dynamic> d) => (d['_status'] as num?)?.toInt() ?? 200;
