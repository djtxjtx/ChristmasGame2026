"""main 대역: make_server 는 표시(sentinel)일 뿐이다.

supervisor.ServerSupervisor(make_server, port) 를 받으면 Dart 서버 프로세스 안에서 같은 앱 라우트를 가진
감시 대상 HTTP 서버(supervisor.dart ServerSupervisor)를 그 포트에 띄운다.
"""


def make_server(*_a, **_kw):
    raise RuntimeError("dart shim: make_server 는 supervisor.ServerSupervisor 에만 넘길 수 있습니다")
