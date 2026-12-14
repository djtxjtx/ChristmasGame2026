/// 중복 제출 방지: 한 세션(session_id)의 결과는 이 앱에서 한 번만 보낸다.
///
/// 화면이 다시 그려지거나 게임이 ctx.finish 를 여러 번 불러도 서버 요청은 한 번.
/// (그래도 같은 요청이 두 번 가면 서버가 submit_key 로 처음 응답을 그대로 돌려준다 — 이중 안전장치.)
/// 재전송(네트워크 끊김)은 같은 항목을 다시 보내는 것이라 이 검사와 별개다.
library;

class SubmitGuard {
  final Set<String> _claimed = {};

  /// 앱 전체 공용.
  static final SubmitGuard global = SubmitGuard();

  /// 처음이면 true (이후 같은 ID 는 false).
  bool claim(String sessionId) => sessionId.isNotEmpty && _claimed.add(sessionId);

  bool claimed(String sessionId) => _claimed.contains(sessionId);
}
