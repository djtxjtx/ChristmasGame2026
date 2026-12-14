// 앱 전역 상태 (Riverpod). 비-위젯 코드(Api 의 xnotice 가로채기 등)도 쓰도록 전역 ProviderContainer 를 둔다.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'env.dart';

final appContainer = ProviderContainer();

// ---------------------------------------------------------------- 도움말 언어 (v3.4)
// 기기(localStorage 'xmas_help_lang') + 로그인한 학생 계정(/api/me/help_lang). 메뉴·게임은 번역하지 않는다.
const kLangs = [('ko', '한국어'), ('ru', 'Русский'), ('zh', '中文')];
const _validLangs = {'ko', 'ru', 'zh'};
const kSpeechLang = {'ko': 'ko-KR', 'ru': 'ru-RU', 'zh': 'zh-CN'};
const kLangKoName = {'ru': '러시아어', 'zh': '중국어'};
String htmlLang(String l) => l == 'zh' ? 'zh-CN' : l;

String? _readLocalLang() {
  final v = Env.ls('xmas_help_lang');
  return _validLangs.contains(v) ? v : null;
}

class HelpLang extends Notifier<String> {
  @override
  String build() => _readLocalLang() ?? 'ko';

  bool get hasLocal => _readLocalLang() != null;

  /// account=true: 로그인한 학생 화면에서만 계정에도 저장
  Future<void> set(String v, {bool account = true}) async {
    if (!_validLangs.contains(v)) v = 'ko';
    state = v;
    Env.lsSet('xmas_help_lang', v);
    if (account) {
      try {
        await Api.post('/api/me/help_lang', {'lang': v});
      } catch (_) {}
    }
  }

  /// 가입·로그인 직후: 기기 값이 있으면 계정에 올리고, 없으면 계정 값을 가져온다 (최대 1.5초)
  Future<void> afterLogin() async {
    final local = _readLocalLang();
    final Future<void> p = () async {
      try {
        if (local != null) {
          await Api.post('/api/me/help_lang', {'lang': local});
        } else {
          final d = await Api.get('/api/me/help_lang');
          final l = d.s('help_lang');
          if (d.ok && _validLangs.contains(l)) {
            state = l;
            Env.lsSet('xmas_help_lang', l);
          }
        }
      } catch (_) {}
    }();
    await Future.any([p, Future<void>.delayed(const Duration(milliseconds: 1500))]);
  }

  /// 로그인된 화면: 계정 값만 있으면 가져오고, 기기 값이 다르면 계정에 올린다.
  Future<void> syncAccount() async {
    try {
      final d = await Api.get('/api/me/help_lang');
      if (!d.ok) return;
      final local = _readLocalLang();
      final acc = d.s('help_lang');
      if (local == null && _validLangs.contains(acc)) {
        state = acc;
        Env.lsSet('xmas_help_lang', acc);
      } else if (local != null && acc != local) {
        Api.post('/api/me/help_lang', {'lang': local}).ignore();
      }
    } catch (_) {}
  }
}

final helpLangProvider = NotifierProvider<HelpLang, String>(HelpLang.new);

// ---------------------------------------------------------------- 도움말 내용 캐시 (/api/help?lang=)
class HelpData {
  HelpData(this.items, this.ui);
  final List<Json> items;
  final Map<String, Json> ui;
}

final Map<String, (DateTime, HelpData)> _helpCache = {};

Future<HelpData> fetchHelp(String lang, {bool uiOnly = false}) async {
  final key = uiOnly ? '$lang|ui' : lang;
  final c = _helpCache[key] ?? (uiOnly ? _helpCache[lang] : null);
  if (c != null && DateTime.now().difference(c.$1).inSeconds < 60) return c.$2;
  final d = await Api.get('/api/help?lang=${Uri.encodeQueryComponent(lang)}${uiOnly ? '&keys=_' : ''}');
  if (!d.ok) throw ApiError('help');
  final ui = <String, Json>{};
  d.m('ui').forEach((k, v) {
    if (v is Map<String, dynamic>) ui[k] = v;
  });
  final h = HelpData(d.l('items'), ui);
  _helpCache[key] = (DateTime.now(), h);
  return h;
}

/// 번역 고정 문구(ui_*): 그 언어의 번역이 실제로 있을 때만(대체 한국어면 빈 글)
String uiTranslation(HelpData? h, String key, String lang) {
  if (h == null || lang == 'ko') return '';
  final u = h.ui['ui_$key'];
  if (u == null || u['fallback'] == true || u['lang'] != lang) return '';
  final t = (u['text'] ?? '').toString();
  if (t.isEmpty || t == (u['ko'] ?? '').toString()) return '';
  return t;
}

final helpUiProvider = FutureProvider.family<HelpData?, String>((ref, lang) async {
  if (lang == 'ko') return null;
  try {
    return await fetchHelp(lang, uiOnly: true);
  } catch (_) {
    return null;
  }
});

// ---------------------------------------------------------------- 공지 띠·도와주세요 상태 (v3.7, xnotice)
class NoticeState {
  const NoticeState({this.announce, this.help, this.board = const [], this.got = false, this.closedId});
  final Json? announce;
  final Json? help;
  final List<Json> board;
  final bool got;
  final String? closedId;

  Json? get current {
    final a = announce;
    if (a == null) return null;
    if (closedId != null && closedId == '${a['id']}') return null;
    return a;
  }

  NoticeState copyWith({Json? announce, bool clearAnnounce = false, Json? help, bool clearHelp = false, List<Json>? board, bool? got, String? closedId}) =>
      NoticeState(
        announce: clearAnnounce ? null : (announce ?? this.announce),
        help: clearHelp ? null : (help ?? this.help),
        board: board ?? this.board,
        got: got ?? this.got,
        closedId: closedId ?? this.closedId,
      );
}

class NoticeCtl extends Notifier<NoticeState> {
  @override
  NoticeState build() => NoticeState(closedId: Env.ls('xmas_ann_closed'));

  /// 서버 응답의 xnotice
  void feed(Json x) {
    if (x.containsKey('board')) {
      final b = x['board'];
      state = state.copyWith(board: b is List ? b.whereType<Json>().toList() : const []);
      return;
    }
    if (!x.containsKey('announce')) return;
    final a = x['announce'];
    final h = x['help'];
    state = NoticeState(
      announce: a is Json ? a : null,
      help: h is Json ? h : null,
      board: state.board,
      got: true,
      closedId: state.closedId,
    );
    _maybeVibrate();
  }

  void setHelp(Json h) => state = state.copyWith(help: h);

  void close() {
    final a = state.announce;
    if (a == null) return;
    Env.lsSet('xmas_ann_closed', '${a['id']}');
    state = state.copyWith(closedId: '${a['id']}');
  }

  /// 중요 공지: 지원하는 휴대폰만 짧게 진동(한 공지에 한 번, 게임 조작 중에는 안 함)
  void _maybeVibrate() {
    final a = state.current;
    if (a == null || a['important'] != true) return;
    if (ref.read(playingProvider)) return;
    if (Env.ls('xmas_ann_vib') == '${a['id']}') return;
    Env.lsSet('xmas_ann_vib', '${a['id']}');
    Env.vibrate(const [180, 90, 180]);
    Env.debugMark('vibrated', '${a['id']}');
  }

  void recheckVibrate() => _maybeVibrate();
}

final noticeProvider = NotifierProvider<NoticeCtl, NoticeState>(NoticeCtl.new);

/// 게임 조작 화면(stage)이 떠 있고 멈춰 있지 않을 때 true — 공지 띠·진동을 막는다.
class _Flag extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool v) => state = v;
}

final playingProvider = NotifierProvider<_Flag, bool>(_Flag.new);

/// 저사양 모드
final lowFxProvider = NotifierProvider<_Flag, bool>(() => _LowFx());

class _LowFx extends _Flag {
  @override
  bool build() => Env.ls('xmas_lowfx') == '1';
  @override
  void set(bool v) {
    Env.lsSet('xmas_lowfx', v ? '1' : '0');
    state = v;
  }
}

void installApiHooks() {
  Api.onXNotice((x, path) => appContainer.read(noticeProvider.notifier).feed(x));
}
