/// 이 컴퓨터 전용 화면 설정 (legacy localStorage: xmas_admin_tab, xmas_admin_help_mute).
/// 데이터 폴더의 `teacher_desktop.json` 에 저장한다(DB 와 따로 — 학생 데이터가 아님).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class AppPrefs {
  final File? _file;
  final Map<String, Object?> _data;

  AppPrefs._(this._file, this._data);

  /// 메모리 전용 (테스트)
  AppPrefs.memory() : this._(null, {});

  static AppPrefs load(String dataDir) {
    final f = File(p.join(dataDir, 'teacher_desktop.json'));
    Map<String, Object?> d = {};
    try {
      if (f.existsSync()) d = (jsonDecode(f.readAsStringSync()) as Map).cast<String, Object?>();
    } catch (_) {}
    return AppPrefs._(f, d);
  }

  Object? operator [](String k) => _data[k];

  void set(String k, Object? v) {
    _data[k] = v;
    try {
      _file?.writeAsStringSync(jsonEncode(_data));
    } catch (_) {}
  }

  bool get helpMute => _data['help_mute'] == true;
  set helpMute(bool v) => set('help_mute', v);

  String? get lastMenu => _data['admin_tab'] as String?;
  set lastMenu(String? v) => set('admin_tab', v);
}
