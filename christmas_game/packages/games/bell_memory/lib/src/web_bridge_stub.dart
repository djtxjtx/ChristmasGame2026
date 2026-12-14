// VM(테스트)용 대체 구현.
final Map<String, String> _mem = {};

/// `?debug=1` 일 때 `window.<name>()` 으로 게임 상태(JSON)를 읽게 한다 (legacy window.__xxxDebug 와 같은 용도).
void exposeDebug(String name, String Function() json) {}

void removeDebug(String name) {}

/// 기기 저장값 (웹: localStorage).
String? localGet(String key) => _mem[key];

void localSet(String key, String value) => _mem[key] = value;
