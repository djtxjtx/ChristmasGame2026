/// 프레임워크 단계와, 앱이 공지 띠·도와주세요 버튼을 보일지 정하는 규칙.
library;

enum GamePhase {
  /// 게임 정보(info) 불러오는 중
  loadingInfo,

  /// 소개 화면 (그림 카드·시작 버튼)
  intro,

  /// 세션 시작·게임 코드 내려받기·load()
  starting,

  /// 3·2·1
  countdown,

  /// 게임 중 (조작 화면)
  playing,

  /// 일시정지 화면
  paused,

  /// 결과 저장 중
  ending,

  /// 결과 화면
  result,

  /// 안내 화면(오류·종료)
  message,
}

/// 앱(학생 웹)이 게임 밖 요소를 보일지 정하는 값. [GameHost.onPhaseChanged] 로 받는다.
///
/// legacy notice_bar.js 규칙: 게임 조작 화면에는 아무것도 넣지 않고, 게임 중 온 공지는
/// 일시정지·결과 화면에서 보인다. '🙋 선생님 도와주세요' 는 게임 소개·일시정지·결과에서만.
class GameChrome {
  const GameChrome(this.phase, {this.preview = false});
  final GamePhase phase;
  final bool preview;

  /// 조작 중(카운트다운·플레이·저장 중·준비 중)인가
  bool get inGameplay =>
      phase == GamePhase.starting || phase == GamePhase.countdown || phase == GamePhase.playing || phase == GamePhase.ending;

  /// 공지 띠를 보여도 되는가 (소개·일시정지·결과·안내)
  bool get showNotices => !inGameplay && phase != GamePhase.loadingInfo;

  /// 🙋 선생님 도와주세요 버튼 (관리자 미리보기에서는 숨김)
  bool get showHelpButton => showNotices && !preview;
}
