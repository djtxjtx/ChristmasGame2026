/// v3.7 공지·도움 요청 상태를 '이미 있는' 주기 조회 응답에 덧붙인다 (Python app/notice_feed.py 전체).
///
/// 학생(로그인) 응답: /api/map, /api/shop, /api/ranking/bands, /api/me/status, /api/play/<id>/info,
///   /api/session/pause·resume·submit → JSON 에 "xnotice": {"announce": {...}|null, "help": {...}|null}
/// 교실 대형 화면(/api/ranking/bands?board=1, /api/ranking?board=1, /api/board/awards)
///   → "xnotice": {"board": [공지...]}
/// Flask after_request 와 같은 규칙: 200 + JSON + /api/ 경로만, 미리보기(preview=1) 제외, 실패하면 원래 응답 그대로.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart';
import 'package:shelf/shelf.dart' as shelf;

import 'announce.dart' as announce;
import 'helpers.dart';
import 'helpreq.dart' as helpreq;
import 'web.dart';

const Set<String> studentPaths = {
  '/api/map', '/api/shop', '/api/me/status', '/api/ranking/bands',
  '/api/session/pause', '/api/session/resume', '/api/session/submit',
};
final RegExp playInfoRe = RegExp(r'^/api/play/[^/]+/info$');
const Set<String> boardPaths = {'/api/ranking/bands', '/api/ranking', '/api/board/awards'};

String? _kind(Req req) {
  final p = req.path;
  final board = req.arg('board') == '1' || p == '/api/board/awards';
  if (board && boardPaths.contains(p)) return 'board';
  if (studentPaths.contains(p) || playInfoRe.hasMatch(p)) {
    if (req.arg('preview') == '1') return null;
    return 'student';
  }
  return null;
}

bool _isJson(shelf.Response resp) {
  final m = (resp.headers['content-type'] ?? '').split(';').first.trim().toLowerCase();
  return m == 'application/json' || (m.startsWith('application/') && m.endsWith('+json'));
}

/// 응답 후처리 훅 (shelf 미들웨어 자리, App.afterRequest 로 등록).
Future<shelf.Response> xnotice(Req req, shelf.Response resp) async {
  if (resp.statusCode != 200 || !_isJson(resp) || !req.path.startsWith('/api/')) return resp;
  final kind = _kind(req);
  if (kind == null) return resp;
  final Map<String, Object?> extra;
  try {
    if (kind == 'board') {
      extra = {'board': announce.forBoard()};
    } else {
      final st = currentStudent(req);
      if (st == null) return resp;
      extra = {'announce': announce.forStudent(st), 'help': helpreq.forStudent(st)};
    }
  } catch (e) {
    stderr.writeln('xnotice: $e');
    return resp; // 덧붙이기 실패가 원래 응답을 망치지 않게
  }
  // 본문은 한 번만 읽을 수 있으므로 여기부터는 읽은 본문으로 응답을 다시 만든다.
  final text = await resp.readAsString();
  Object? data;
  try {
    data = jsonDecode(text);
  } catch (_) {
    data = null;
  }
  if (data is! Map) return resp.change(body: text);
  final out = Map<String, Object?>.from(data);
  out['xnotice'] = extra;
  return resp.change(body: '${pyDumps(out, compact: true, sortKeys: true)}\n');
}

void register(App app) {
  app.afterRequest(xnotice);
  announce.register(app);
  helpreq.register(app);
}
