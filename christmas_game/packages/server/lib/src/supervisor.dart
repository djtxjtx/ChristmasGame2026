/// 프로그램 창 감시 (Python app/supervisor.py) 중 태그 주소 기억 부분만.
/// 나머지(IP 변경 경고·창 상태)는 데스크톱 앱 쪽에서 옮길 예정(PORTING.md 참고).
library;

import 'dart:io';

import 'clock.dart';
import 'db.dart' as db;

String? _tagHost;

bool isLocalHost(String? host) {
  final h = (host ?? '').split(':').first.toLowerCase();
  return h == 'localhost' || h.isEmpty || h.startsWith('127.');
}

/// 학생 폰이 NFC 태그 URL 로 들어온 Host(= 태그에 기록된 주소)를 기억한다.
void noteTagHost(String host) {
  if (isLocalHost(host)) return;
  if (_tagHost == host) return;
  _tagHost = host;
  try {
    db.tx((c) {
      db.setSetting('tag_host_seen', host, c);
      db.setSetting('tag_host_seen_at', now(), c);
    });
  } catch (e) {
    stderr.writeln('note_tag_host: $e');
  }
}
