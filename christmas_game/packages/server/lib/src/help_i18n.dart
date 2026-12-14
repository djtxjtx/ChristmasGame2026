/// v3.4 도움말 번역 (Python app/help_i18n.py) 중 학생 언어 읽기 부분.
/// 도움말 API·/me 화면은 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'package:cg_core/cg_core.dart';

import 'db.dart' as db;

const List<String> langs = ['ko', 'ru', 'zh'];

String? normLang(Object? v) {
  var s = pyStr(v ?? '').trim().toLowerCase();
  if (const ['zh-cn', 'zh_cn', 'zh-hans', 'cn'].contains(s)) s = 'zh';
  if (s == 'ru-ru') s = 'ru';
  return langs.contains(s) ? s : null;
}

String? studentLang(db.Row? st) => (st != null && st.has('help_lang')) ? normLang(st['help_lang']) : null;
