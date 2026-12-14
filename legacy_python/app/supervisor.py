"""서버 컴퓨터 보호 (v3.5 4항, v3.6 수정 반영).

- ServerSupervisor : 서버 스레드가 멈추면 3초 안에 자동으로 다시 시작하고 logs/server.log 와 창에 알린다.
- AutoBackup       : 서버가 켜져 있는 동안 10분마다 SQLite backup API 로 DB 를 복사(backups/auto, 최근 24개만 유지).
- 절전 방지        : Windows SetThreadExecutionState(ES_CONTINUOUS|ES_SYSTEM_REQUIRED) — 화면 꺼짐은 허용, 서버 중지 시 원래대로.
- 배터리 경고      : Windows GetSystemPowerStatus — 충전기가 빠져 있으면 "충전기를 연결하세요".
- 자동 실행        : 시작프로그램 폴더 바로가기 만들기/지우기 (설정 기본 꺼짐).
- 상태 요약        : 접속 중인 휴대폰 수, 마지막 학생 요청 시각, 서버 IP, 태그에 기록된 주소와 다르면 빨간 경고.

Windows 전용 기능은 다른 OS 에서는 아무 일도 하지 않는다(False 반환).
"""
import logging
import os
import sqlite3
import subprocess
import sys
import threading
import time

from . import config, db, netinfo

log = logging.getLogger("supervisor")

RESTART_CHECK_SEC = 0.5     # 감시 주기 (3초 안 재시작 목표)
BACKUP_INTERVAL_SEC = 600   # 10분
BACKUP_KEEP = 24
IP_CHANGED_MSG = "IP 가 바뀌었습니다. 공유기 DHCP 예약을 확인하거나 태그를 다시 기록하세요"
BATTERY_MSG = "충전기를 연결하세요"


# ---------------------------------------------------------------- 서버 자동 재시작

class ServerSupervisor:
    def __init__(self, make_server, port, on_event=None):
        self._make = make_server
        self.port = port
        self.on_event = on_event or (lambda msg: None)
        self.srv = None
        self.thread = None
        self._stop = threading.Event()
        self._watch = None
        self.restarts = 0
        self.last_restart_msg = ""
        self._lock = threading.Lock()

    def start(self):
        """처음 시작. 포트를 못 쓰면 OSError 를 그대로 올린다(창에서 안내)."""
        self._stop.clear()
        self._launch()
        self._watch = threading.Thread(target=self._watchdog, name="cg-watchdog", daemon=True)
        self._watch.start()

    def _launch(self):
        srv = self._make(self.port)
        th = threading.Thread(target=self._run, args=(srv,), name="cg-server", daemon=True)
        with self._lock:
            self.srv, self.thread = srv, th
        th.start()

    @staticmethod
    def _run(srv):
        try:
            srv.run()
        except Exception:   # 예외로 멈춰도 감시 스레드가 다시 띄운다
            log.exception("server thread crashed")

    def _watchdog(self):
        while not self._stop.wait(RESTART_CHECK_SEC):
            th = self.thread
            if th is not None and th.is_alive():
                continue
            try:
                srv = self.srv
                if srv is not None:
                    try:
                        srv.close()
                    except Exception:
                        pass
                self._launch()
            except OSError:
                log.warning("server restart failed (port busy), retrying")
                continue
            self.restarts += 1
            self.last_restart_msg = "서버를 자동으로 다시 시작했습니다(" + time.strftime("%H:%M:%S") + ")"
            log.warning(self.last_restart_msg)
            try:
                self.on_event(self.last_restart_msg)
            except Exception:
                pass

    def stop(self):
        self._stop.set()
        srv = self.srv
        if srv is not None:
            try:
                srv.close()
            except Exception:
                pass
        self.srv = None

    @property
    def running(self):
        return not self._stop.is_set() and self.thread is not None and self.thread.is_alive()


# ---------------------------------------------------------------- 10분 자동 백업

def auto_backup_dir():
    d = os.path.join(config.data_dir(), "backups", "auto")
    os.makedirs(d, exist_ok=True)
    return d


class AutoBackup:
    """서버가 켜져 있는 동안 10분마다 백업. clock 을 바꿔 끼워 테스트할 수 있다."""

    def __init__(self, interval=BACKUP_INTERVAL_SEC, keep=BACKUP_KEEP, clock=time.time):
        self.interval = interval
        self.keep = keep
        self.clock = clock
        self.last = clock()      # 시작 직후에는 시작 백업이 이미 있으므로 10분 뒤 첫 백업
        self.count = 0
        self._stop = threading.Event()

    def tick(self):
        now = self.clock()
        if now - self.last < self.interval:
            return None
        self.last = now
        return self.backup_now(now)

    def backup_now(self, now=None):
        now = self.clock() if now is None else now
        src_path = db.db_path()
        if not os.path.exists(src_path):
            return None
        d = auto_backup_dir()
        name = time.strftime("christmas_%Y%m%d_%H%M%S", time.localtime(now)) + f"_{self.count:04d}_auto.db"
        dest = os.path.join(d, name)
        try:
            src = sqlite3.connect(src_path)
            dst = sqlite3.connect(dest)
            with dst:
                src.backup(dst)   # SQLite 온라인 백업 API (사용 중에도 안전)
            src.close()
            dst.close()
        except Exception:
            log.exception("auto backup failed")
            return None
        self.count += 1
        self.prune()
        return dest

    def prune(self):
        d = auto_backup_dir()
        files = sorted(f for f in os.listdir(d) if f.endswith("_auto.db"))
        for old in files[:-self.keep]:
            try:
                os.remove(os.path.join(d, old))
            except OSError:
                pass

    def run(self, poll=5):
        while not self._stop.wait(poll):
            try:
                self.tick()
            except Exception:
                log.exception("auto backup tick")

    def start_thread(self):
        self._stop.clear()
        threading.Thread(target=self.run, name="cg-autobackup", daemon=True).start()

    def stop(self):
        self._stop.set()


# ---------------------------------------------------------------- Windows 전용

ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001


def prevent_sleep():
    """절전 모드 진입 방지(화면 꺼짐은 허용). 호출한 스레드 기준이므로 GUI 메인 스레드에서 부른다."""
    if os.name != "nt":
        return False
    try:
        import ctypes
        return bool(ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED))
    except Exception:
        return False


def allow_sleep():
    if os.name != "nt":
        return False
    try:
        import ctypes
        return bool(ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS))
    except Exception:
        return False


def on_battery():
    """True = 충전기 빠짐(배터리로만 동작), False = 전원 연결, None = 알 수 없음(데스크톱·다른 OS)."""
    if os.name != "nt":
        return None
    try:
        import ctypes

        class SPS(ctypes.Structure):
            _fields_ = [("ACLineStatus", ctypes.c_byte), ("BatteryFlag", ctypes.c_byte),
                        ("BatteryLifePercent", ctypes.c_byte), ("SystemStatusFlag", ctypes.c_byte),
                        ("BatteryLifeTime", ctypes.c_ulong), ("BatteryFullLifeTime", ctypes.c_ulong)]
        s = SPS()
        if not ctypes.windll.kernel32.GetSystemPowerStatus(ctypes.byref(s)):
            return None
        if s.ACLineStatus == 0:
            return True
        if s.ACLineStatus == 1:
            return False
        return None
    except Exception:
        return None


def startup_folder():
    appdata = os.environ.get("APPDATA")
    if not appdata:
        return None
    return os.path.join(appdata, "Microsoft", "Windows", "Start Menu", "Programs", "Startup")


SHORTCUT_NAME = "ChristmasGame"


def _target_cmd():
    if getattr(sys, "frozen", False):
        return sys.executable, ""
    return sys.executable, "-m app.main"


def set_autostart(enabled, folder=None):
    """시작프로그램 폴더에 바로가기(.lnk, 실패 시 .cmd)를 만들거나 지운다. 결과 경로 또는 None."""
    folder = folder or startup_folder()
    if not folder:
        return None
    lnk = os.path.join(folder, SHORTCUT_NAME + ".lnk")
    cmd = os.path.join(folder, SHORTCUT_NAME + ".cmd")
    if not enabled:
        for p in (lnk, cmd):
            try:
                os.remove(p)
            except OSError:
                pass
        return None
    os.makedirs(folder, exist_ok=True)
    exe, args = _target_cmd()
    workdir = os.path.dirname(exe) if getattr(sys, "frozen", False) else os.getcwd()
    if os.name == "nt":
        ps = ("$s=(New-Object -ComObject WScript.Shell).CreateShortcut($env:CG_LNK);"
              "$s.TargetPath=$env:CG_EXE;$s.Arguments=$env:CG_ARGS;$s.WorkingDirectory=$env:CG_WD;$s.Save()")
        try:
            env = dict(os.environ, CG_LNK=lnk, CG_EXE=exe, CG_ARGS=args, CG_WD=workdir)
            subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-Command", ps], env=env,
                           timeout=20, check=True, capture_output=True,
                           creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            if os.path.exists(lnk):
                return lnk
        except Exception:
            log.warning("shortcut via powershell failed; writing .cmd")
    with open(cmd, "w", encoding="utf-8") as f:
        f.write(f'@echo off\r\ncd /d "{workdir}"\r\nstart "" "{exe}" {args}\r\n')
    return cmd


def autostart_enabled(folder=None):
    folder = folder or startup_folder()
    if not folder:
        return False
    return any(os.path.exists(os.path.join(folder, SHORTCUT_NAME + ext)) for ext in (".lnk", ".cmd"))


# ---------------------------------------------------------------- 상태 요약 (프로그램 창)

_tag_host = {"v": None}


def _is_local(host):
    h = (host or "").split(":")[0].lower()
    return h in ("localhost", "") or h.startswith("127.")


def note_tag_host(host):
    """학생 폰이 NFC 태그 URL 로 들어온 Host(= 태그에 기록된 주소)를 기억한다."""
    if _is_local(host):
        return
    if _tag_host["v"] == host:
        return
    _tag_host["v"] = host
    try:
        with db.tx() as c:
            db.set_setting("tag_host_seen", host, c)
            db.set_setting("tag_host_seen_at", time.time(), c)
    except Exception:
        log.exception("note_tag_host")


def ip_warning():
    seen = db.get_setting("tag_host_seen")
    if not seen:
        return ""
    cur = netinfo.base_url().split("://", 1)[-1].rstrip("/")
    if seen.lower() != cur.lower():
        return IP_CHANGED_MSG + f" (태그 주소 {seen} → 지금 {cur})"
    return ""


def status_snapshot(now=None):
    now = time.time() if now is None else now
    online = db.q1("SELECT COUNT(*) AS c FROM students WHERE last_seen>?", (now - 120,))["c"]
    last = db.q1("SELECT MAX(last_seen) AS m FROM students")["m"]
    batt = on_battery()
    return {
        "phones_online": online,
        "last_request": time.strftime("%H:%M:%S", time.localtime(last)) if last else "아직 없음",
        "server_ip": netinfo.server_ip(),
        "ip_warning": ip_warning(),
        "battery_warning": BATTERY_MSG if batt else "",
        "tag_rewrite_warning": _tag_rewrite_warning(),   # v3.8 "태그 n개 재기록 필요" (app/tag_setup.py)
    }


def _tag_rewrite_warning():
    from . import tag_setup
    return tag_setup.rewrite_warning()
