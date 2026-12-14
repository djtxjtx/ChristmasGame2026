/// 이름·비밀번호(PIN) 입력 검증 (Python app/security.py 의 valid_name / valid_pin).
library;

final RegExp nameRe = RegExp(r'^[가-힣]{2,10}$');
final RegExp pinRe = RegExp(r'^[0-9]{4,8}$');

/// 한글 2~10자.
bool validName(String? name) => name != null && name.isNotEmpty && nameRe.hasMatch(name);

/// 숫자 4~8자리.
bool validPin(String? pin) => pin != null && pin.isNotEmpty && pinRe.hasMatch(pin);
