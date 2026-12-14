/// 한국어 날짜·시간 표시 (legacy admin.js fmtT / admin_notice.js hhmm·ago / admin_event.js fmtElapsed).
/// 서버 시각은 모두 유닉스 초(double)다.
library;

DateTime? _dt(num? t) => (t == null || t == 0) ? null : DateTime.fromMillisecondsSinceEpoch((t * 1000).round());

String _two(int n) => n.toString().padLeft(2, '0');

/// `12. 14. 오후 03:20` (legacy fmtT = toLocaleString('ko-KR', {month, day, hour:2-digit, minute:2-digit})). 값 없으면 '-'.
String fmtT(num? t) {
  final d = _dt(t);
  if (d == null) return '-';
  final pm = d.hour >= 12;
  var h = d.hour % 12;
  if (h == 0) h = 12;
  return '${d.month}. ${d.day}. ${pm ? '오후' : '오전'} ${_two(h)}:${_two(d.minute)}';
}

/// `15:20`. 값 없으면 '-'.
String hhmm(num? t) {
  final d = _dt(t);
  return d == null ? '-' : '${_two(d.hour)}:${_two(d.minute)}';
}

/// `15:20:05`
String hhmmss(num? t) {
  final d = _dt(t);
  return d == null ? '-' : '${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}';
}

/// `2026년 12월 24일 (목)`
String koDate(num? t) {
  final d = _dt(t);
  if (d == null) return '-';
  const wd = ['월', '화', '수', '목', '금', '토', '일'];
  return '${d.year}년 ${d.month}월 ${d.day}일 (${wd[d.weekday - 1]})';
}

/// `2026-12-24 15:20` (파일 이름·기록용)
String isoMinute(num? t) {
  final d = _dt(t);
  return d == null ? '-' : '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
}

/// `35초 전` / `3분 전` (legacy ago). [now] 는 서버 시각(초), 없으면 이 컴퓨터 시각.
String ago(num t, [num? now]) {
  final n = now ?? DateTime.now().millisecondsSinceEpoch / 1000;
  final s = (n - t).round().clamp(0, 1 << 31);
  return s < 60 ? '$s초 전' : '${s ~/ 60}분 전';
}

/// `1시간 5분` (legacy fmtElapsed). null → '-'
String fmtElapsed(num? sec) {
  if (sec == null) return '-';
  final s = sec.toInt();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60;
  return '${h > 0 ? '$h시간 ' : ''}$m분';
}

/// `남은 1분 5초` 처럼 쓰는 초 → 분·초
String minSec(num sec) {
  final s = sec.toInt();
  return '${s >= 60 ? '${s ~/ 60}분 ' : ''}${s % 60}초';
}
