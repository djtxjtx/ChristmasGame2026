"""legacy_python/app/<name>.py 소스를 shim 모듈의 이름공간에서 그대로 실행한다(상대 import 는 shim 패키지로 풀린다)."""
import os

LEGACY_APP = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))), "app")


def exec_legacy(name, g):
    path = os.path.join(LEGACY_APP, name + ".py")
    with open(path, encoding="utf-8") as f:
        code = compile(f.read(), path, "exec")
    exec(code, g)
