/// 화면 하나만 띄워 보는 위젯 테스트용 가짜 ApiClient·파일 창 (협찬·홍보 관리, 운영 설정, 랭킹 학년대, 도움말 번역).
/// FakeBackend(fakes.dart)와 달리 응답을 테스트마다 함수로 정하고, 보낸 본문을 모두 기록한다.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:cg_teacher_desktop/src/widgets/file_pickers.dart';
import 'package:cg_teacher_desktop/src/widgets/toast.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class Call {
  final String method, path;
  final Map<String, Object?> json;
  final String raw; // multipart 본문(글자로)
  Call(this.method, this.path, this.json, this.raw);
  @override
  String toString() => '$method $path ${json.isEmpty ? '' : jsonEncode(json)}';
}

typedef Handler = Map<String, Object?>? Function(String method, String path, Map<String, Object?> body);

class ScriptedApi extends ApiClient {
  final Handler handler;
  final List<Call> calls = [];
  ScriptedApi(this.handler) : super(baseUrl: 'http://127.0.0.1:8080');

  List<Call> posts(String path) => [for (final c in calls) if (c.method == 'POST' && c.path == path) c];

  @override
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) async {
    var json = <String, Object?>{};
    var raw = '';
    final ct = headers?['Content-Type'] ?? '';
    if (body != null && body.isNotEmpty) {
      if (ct.contains('json')) {
        json = (jsonDecode(utf8.decode(body)) as Map).cast<String, Object?>();
      } else {
        raw = latin1.decode(body);
      }
    }
    calls.add(Call(method, path, json, raw));
    final r = handler(method, path, json);
    if (r == null) return RawResponse(404, Uint8List(0), const {'content-type': 'text/plain'});
    if (r['__bytes'] is List<int>) {
      return RawResponse(200, Uint8List.fromList(r['__bytes'] as List<int>), {'content-type': '${r['__type'] ?? 'application/octet-stream'}'});
    }
    final status = r['admin_login'] == true ? 401 : (r['ok'] == true ? 200 : 400);
    return RawResponse(status, Uint8List.fromList(utf8.encode(jsonEncode(r))), const {'content-type': 'application/json'});
  }
}

class FakePickers extends FilePickers {
  final List<Uri> opened = [];
  final List<String> saved = [];
  UploadFile? image;
  UploadFile? file;
  String? saveTo;
  FakePickers({this.image, this.file, this.saveTo});

  @override
  Future<UploadFile?> pickImage({String field = 'file'}) async => image;
  @override
  Future<UploadFile?> pickFile(List<XTypeGroup> types, {String field = 'file', String contentType = 'application/octet-stream', int? maxBytes}) async =>
      file;
  @override
  Future<String?> saveLocation(String suggestedName, List<XTypeGroup> types) async {
    saved.add(suggestedName);
    return saveTo;
  }

  @override
  Future<bool> openUrl(Uri url) async {
    opened.add(url);
    return true;
  }
}

Widget hostScreen(Widget screen, ScriptedApi api, {FakePickers? pickers}) => ProviderScope(
  overrides: [
    apiClientProvider.overrideWithValue(api),
    engineInfoProvider.overrideWithValue(const EngineInfo(dataDir: '/tmp/cg-test-data', programDir: '/tmp/cg-program')),
    filePickersProvider.overrideWithValue(pickers ?? FakePickers()),
  ],
  child: MaterialApp(scaffoldMessengerKey: messengerKey, home: Scaffold(body: screen)),
);

Future<void> bigView(WidgetTester t, {double height = 2400}) async {
  t.view.physicalSize = Size(1600, height);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}
