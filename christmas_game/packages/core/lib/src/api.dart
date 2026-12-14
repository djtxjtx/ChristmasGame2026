/// API 계약(경로·쿠키·공통 키) 상수.
///
/// 서버(packages/server)와 Flutter 클라이언트(apps/*)가 같은 문자열을 쓰도록 여기에 모은다.
/// 요청·응답 JSON 키와 한국어 문구는 레거시 Python 서버와 같아야 한다(바꾸지 말 것).
library;

/// 쿠키 이름 (Python: SESSION_COOKIE_NAME="xmas_session", tag_setup.COOKIE="xmas_helper").
abstract final class CgCookies {
  static const session = 'xmas_session';
  static const helper = 'xmas_helper';
}

/// 관리자·상태 변경 API 가 요구하는 헤더 (값 "1").
abstract final class CgHeaders {
  static const xcg = 'X-CG';
}

/// 학생·관리자 API 경로 (자주 쓰는 것).
abstract final class ApiPaths {
  static const ping = '/api/ping';
  static const config = '/api/config';
  static const signup = '/api/signup';
  static const login = '/api/login';
  static const logout = '/api/logout';
  static const meStatus = '/api/me/status';
  static const notificationsSeen = '/api/notifications/seen';
  static const map = '/api/map';
  static String playInfo(String gameId) => '/api/play/$gameId/info';
  static const sessionStart = '/api/session/start';
  static const sessionPause = '/api/session/pause';
  static const sessionResume = '/api/session/resume';
  static const sessionAbandon = '/api/session/abandon';
  static const sessionSubmit = '/api/session/submit';
  static const shop = '/api/shop';
  static const shopOrder = '/api/shop/order';
  static const shopCancel = '/api/shop/cancel';
  static const ranking = '/api/ranking';
  static const promo = '/api/promo';
  static const event = '/api/event';
  static const adminLogin = '/api/admin/login';
  static const adminLogout = '/api/admin/logout';
  static const adminSetup = '/api/admin/setup';
  static String tag(String code) => '/t/$code';
}

/// 공통 응답 키.
abstract final class ApiKeys {
  static const ok = 'ok';
  static const error = 'error';
  static const loginRequired = 'login_required';
  static const adminLogin = 'admin_login';
  static const needConfirm = 'need_confirm';
  static const message = 'message';
}

/// 게임 세션 상태 (play_sessions.status).
abstract final class SessionStatus {
  static const active = 'active';
  static const paused = 'paused';
  static const completed = 'completed';
  static const abandoned = 'abandoned';
  static const rejected = 'rejected';
  static const expired = 'expired';
  static const terminal = [completed, abandoned, rejected, expired];
}

/// 단계 이동 모드.
abstract final class PlayMode {
  static const normal = 'normal';
  static const assist = 'assist';
  static const challenge = 'challenge';
}

/// 세션 시작 응답 (POST /api/session/start).
class SessionStartDto {
  final String sessionId;
  final String submitKey;
  final Map<String, Object?> settings;
  final String difficulty;
  final String mode;
  final int coinPct;
  final bool preview;
  const SessionStartDto({
    required this.sessionId,
    required this.submitKey,
    required this.settings,
    required this.difficulty,
    required this.mode,
    required this.coinPct,
    required this.preview,
  });

  Map<String, Object?> toJson() => {
        'session_id': sessionId,
        'submit_key': submitKey,
        'settings': settings,
        'difficulty': difficulty,
        'mode': mode,
        'coin_pct': coinPct,
        'preview': preview,
      };

  factory SessionStartDto.fromJson(Map<String, Object?> j) => SessionStartDto(
        sessionId: j['session_id'] as String,
        submitKey: j['submit_key'] as String,
        settings: Map<String, Object?>.from(j['settings'] as Map),
        difficulty: j['difficulty'] as String,
        mode: j['mode'] as String,
        coinPct: (j['coin_pct'] as num).toInt(),
        preview: j['preview'] as bool,
      );
}

/// 학생 요약 (student_summary): /api/me/status 의 "me".
class StudentSummaryDto {
  final int id;
  final String name;
  final String grade;
  final int coinsEarned;
  final int coinsBalance;
  final int coinsReserved;
  final int coinsAvailable;
  final int stars;
  const StudentSummaryDto({
    required this.id,
    required this.name,
    required this.grade,
    required this.coinsEarned,
    required this.coinsBalance,
    required this.coinsReserved,
    required this.coinsAvailable,
    required this.stars,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'grade': grade,
        'coins_earned': coinsEarned,
        'coins_balance': coinsBalance,
        'coins_reserved': coinsReserved,
        'coins_available': coinsAvailable,
        'stars': stars,
      };

  factory StudentSummaryDto.fromJson(Map<String, Object?> j) => StudentSummaryDto(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        grade: j['grade'] as String,
        coinsEarned: (j['coins_earned'] as num).toInt(),
        coinsBalance: (j['coins_balance'] as num).toInt(),
        coinsReserved: (j['coins_reserved'] as num).toInt(),
        coinsAvailable: (j['coins_available'] as num).toInt(),
        stars: (j['stars'] as num).toInt(),
      );
}
