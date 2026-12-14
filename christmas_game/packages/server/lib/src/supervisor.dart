/// 프로그램 창 감시 (Python app/supervisor.py) 중 태그 주소 기억 + 10분 자동 백업.
/// 나머지(IP 변경 경고·창 상태)는 데스크톱 앱 쪽에서 옮길 예정(PORTING.md 참고).
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'clock.dart';
import 'config.dart';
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

// ---------------------------------------------------------------- 10분 자동 백업

const backupIntervalSec = 600; // 10분
const backupKeep = 24;

String autoBackupDir() {
  final d = p.join(dataDir(), 'backups', 'auto');
  Directory(d).createSync(recursive: true);
  return d;
}

/// 서버가 켜져 있는 동안 10분마다 백업 (backups/auto, 최근 24개). [tick] 을 1분마다 부른다.
class AutoBackup {
  final int interval;
  final int keep;
  double last;
  int count = 0;

  AutoBackup({this.interval = backupIntervalSec, this.keep = backupKeep}) : last = wallNow();

  String? tick() {
    final t = wallNow();
    if (t - last < interval) return null;
    last = t;
    return backupNow(t);
  }

  String? backupNow([double? t]) {
    final src = db.dbPath();
    if (!File(src).existsSync()) return null;
    final d = autoBackupDir();
    final name = '${strftime('christmas_%Y%m%d_%H%M%S', t ?? wallNow())}_${count.toString().padLeft(4, '0')}_auto.db';
    final dest = p.join(d, name);
    try {
      db.connect().raw.execute('VACUUM INTO ?', [dest]); // 사용 중에도 안전한 온라인 복사
    } catch (e) {
      stderr.writeln('auto backup failed: $e');
      return null;
    }
    count++;
    prune();
    return dest;
  }

  void prune() {
    final d = autoBackupDir();
    final files = Directory(d).listSync().whereType<File>().map((f) => p.basename(f.path)).where((n) => n.endsWith('_auto.db')).toList()
      ..sort();
    if (files.length <= keep) return;
    for (final old in files.sublist(0, files.length - keep)) {
      try {
        File(p.join(d, old)).deleteSync();
      } catch (_) {}
    }
  }
}
