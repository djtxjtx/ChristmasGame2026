import 'package:sqlite3/sqlite3.dart';
void main(){ final db = sqlite3.openInMemory(); print(db.select('select sqlite_version() v').first['v']); print(sqlite3.version); }
