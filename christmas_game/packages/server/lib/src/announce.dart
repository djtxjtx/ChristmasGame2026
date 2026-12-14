/// v3.7 전체 공지 (Python app/announce.py 중 스키마 부분).
/// 라우트·기능은 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'db.dart' as db;

const schema = '''
CREATE TABLE IF NOT EXISTS announcements (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  text TEXT NOT NULL,
  target TEXT NOT NULL DEFAULT 'all',          -- all | 학년대 key (settings.rank_groups)
  target_name TEXT NOT NULL DEFAULT '전체',     -- 보낼 때의 학년대 이름(기록용)
  important INTEGER NOT NULL DEFAULT 0,
  duration_sec INTEGER NOT NULL DEFAULT 0,      -- 0 = 내릴 때까지
  created_at REAL NOT NULL,
  expires_at REAL,
  cleared_at REAL
);
CREATE INDEX IF NOT EXISTS idx_announcements_live ON announcements(cleared_at, expires_at);
''';

void ensureSchema() => db.connect().script(schema);
