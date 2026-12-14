/// v3.7 🙋 선생님 도와주세요 (Python app/helpreq.py 중 스키마 부분).
/// 라우트·기능은 아직 옮기지 않았다(PORTING.md 참고).
library;

import 'db.dart' as db;

const schema = '''
CREATE TABLE IF NOT EXISTS help_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  student_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  grade TEXT NOT NULL DEFAULT '',
  reason TEXT NOT NULL,
  screen TEXT NOT NULL DEFAULT '',
  tag_code TEXT,
  tag_name TEXT NOT NULL DEFAULT '',
  tag_location TEXT NOT NULL DEFAULT '',
  tag_at REAL,
  status TEXT NOT NULL DEFAULT 'open',      -- open | going | resolved
  created_at REAL NOT NULL,
  going_at REAL,
  resolved_at REAL
);
CREATE INDEX IF NOT EXISTS idx_help_requests_student ON help_requests(student_id, id);
CREATE INDEX IF NOT EXISTS idx_help_requests_status ON help_requests(status, id);
''';

void ensureSchema() => db.connect().script(schema);
