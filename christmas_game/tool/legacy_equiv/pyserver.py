"""legacy 서버 규칙(legacy_python/app)을 그대로 불러 쓰는 작은 다리 (동등성 테스트 전용, 읽기만 함).

  python3 pyserver.py settings <module>
      → {"lv1": {"normal": {...}, "assist": {...}, "challenge": {...}}, ...}
        = levels.apply_mode(games_registry.effective_settings(manifest, None, lv), mode)  (서버 /api/session/start 와 같은 계산)
  python3 pyserver.py validate <module>   (stdin: [{"settings":{..},"result":{..},"active_sec":12.3}, ...])
      → [[ok, reason], ...]  = games_registry.validate_result
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
LEGACY = os.path.normpath(os.path.join(HERE, "..", "..", "..", "legacy_python"))
sys.path.insert(0, LEGACY)

from app import games_registry as gr, levels  # noqa: E402


def manifest(module):
    with open(os.path.join(LEGACY, "games", module, "manifest.json"), encoding="utf-8") as f:
        return json.load(f)


def main():
    cmd, module = sys.argv[1], sys.argv[2]
    m = manifest(module)
    if cmd == "settings":
        out = {}
        for lv in levels.LEVEL_KEYS:
            base = gr.effective_settings(m, None, lv)
            out[lv] = {mode: levels.apply_mode(m, base, mode) for mode in ("normal", "assist", "challenge")}
        json.dump(out, sys.stdout, ensure_ascii=False)
    elif cmd == "validate":
        items = json.load(sys.stdin)
        res = []
        for it in items:
            ok, reason, _ = gr.validate_result(m, it["settings"], it["result"], it["active_sec"])
            res.append([ok, reason])
        json.dump(res, sys.stdout, ensure_ascii=False)
    else:
        raise SystemExit("unknown command")


if __name__ == "__main__":
    main()
