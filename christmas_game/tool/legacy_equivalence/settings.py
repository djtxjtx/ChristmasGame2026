"""legacy 서버 코드(app/games_registry.py · app/levels.py)로 lv1~lv6 × normal/assist/challenge 실제 설정값을 뽑는다.
usage: python3 settings.py <module>   → JSON {"lv1/normal": {...}, ...}"""
import json, os, sys, tempfile
here = os.path.dirname(os.path.abspath(__file__))
legacy = os.path.abspath(os.path.join(here, '../../../legacy_python'))
os.environ.setdefault('CG_DATA_DIR', tempfile.mkdtemp(prefix='cg_eq_'))
sys.path.insert(0, legacy)
os.chdir(legacy)
from app import games_registry, levels  # noqa: E402
games_registry.load_modules(force=True)
m = games_registry.get_module(sys.argv[1])['manifest']
out = {}
for lv in levels.LEVEL_KEYS:
    for mode in ('normal', 'assist', 'challenge'):
        out[lv + '/' + mode] = levels.apply_mode(m, games_registry.effective_settings(m, {}, lv), mode)
print(json.dumps(out, ensure_ascii=False))
