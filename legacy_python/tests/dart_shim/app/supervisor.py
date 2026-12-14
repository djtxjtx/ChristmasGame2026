"""supervisor 대역: Dart 서버의 /__test/rpc 로 Dart 구현(supervisor.dart)을 호출한다.

Python 의 스레드 내부를 Dart 쪽 같은 기능으로 대신한다.
- ServerSupervisor(make_server, port, on_event): Dart 프로세스 안에서 ServerSupervisor 가 그 포트에 감시 대상 서버를 띄운다.
  `.srv` 는 지금 서버를 가리키는 핸들(서버가 다시 시작되면 다른 객체), `.srv.close()` 는 그 서버를 강제로 닫는다
  (Python 의 '서버 스레드 강제 종료'). 감시(500ms)가 이를 알아채고 다시 띄운다. `.restarts` 와 on_event 는 Dart 값을 따른다.
- AutoBackup(clock=...): Dart AutoBackup 을 만들고 tick() 마다 Python 시계 값을 넘긴다(백업 파일은 Dart 가 만든다).
- _tag_host["v"] = None: Dart 의 태그 주소 기억을 지운다.
그 밖의 함수·상수는 그대로 RPC.
"""
from ._rpc_module import make_getattr

_rpc_getattr = make_getattr("supervisor")


def _rpc(fn, *a):
    import cg_dart_adapter as A
    return A.rpc("supervisor." + fn, *a)


class _SrvHandle:
    def __init__(self, sup, srv_id):
        self._sup = sup
        self.srv_id = srv_id

    def close(self):
        _rpc("supervisor_kill_server", self._sup._h, self.srv_id)

    def shutdown(self):
        self.close()


class ServerSupervisor:
    def __init__(self, factory, port, host="127.0.0.1", on_event=None):
        self.factory = factory
        self.port = port
        self.host = host
        self.on_event = on_event
        self._h = None
        self._handles = {}
        self._seen = 0
        self._last = {}

    def _state(self):
        if self._h is None:
            return self._last
        st = _rpc("supervisor_state", self._h)
        ev = st.get("events") or []
        for e in ev[self._seen:]:
            if self.on_event:
                self.on_event(e)
        self._seen = len(ev)
        self._last = st
        return st

    def start(self):
        self._h = _rpc("supervisor_start", self.port)
        self._state()
        return self

    @property
    def srv(self):
        sid = self._state().get("srv_id")
        if sid is None:
            return None
        if sid not in self._handles:
            self._handles[sid] = _SrvHandle(self, sid)
        return self._handles[sid]

    @property
    def restarts(self):
        return self._state().get("restarts", 0)

    @property
    def last_restart_msg(self):
        return self._state().get("last_restart_msg", "")

    def stop(self):
        if self._h is not None:
            self._state()
            _rpc("supervisor_stop", self._h)


class AutoBackup:
    def __init__(self, interval=None, keep=None, clock=None):
        import time
        self.clock = clock or time.time
        args = [self.clock()]
        if interval is not None or keep is not None:
            args += [interval if interval is not None else _rpc_getattr("BACKUP_INTERVAL_SEC"),
                     keep if keep is not None else _rpc_getattr("BACKUP_KEEP")]
        self._h = _rpc("auto_backup_new", *args)

    def tick(self):
        return _rpc("auto_backup_tick", self._h, self.clock())

    def backup_now(self):
        return _rpc("auto_backup_now", self._h, self.clock())


class _TagHost(dict):
    def __setitem__(self, k, v):
        _rpc("reset_tag_host_cache", v)
        super().__setitem__(k, v)


_tag_host = _TagHost(v=None)
__getattr__ = _rpc_getattr
