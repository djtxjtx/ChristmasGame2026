"""v3.5 4항 서버 컴퓨터 보호 (v3.6 수정: 10분 자동 백업은 '서버가 켜져 있는 동안').

Windows 전용 기능(절전 방지·배터리 상태·.lnk 바로가기)은 이 리눅스 테스트에서 '아무 일도 안 함'만 확인한다 → 실기 미검증.
"""
import os
import socket
import time
import urllib.request

from app import db, supervisor


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def get(port):
    return urllib.request.urlopen(f"http://127.0.0.1:{port}/net-test", timeout=3).status


def test_server_thread_forced_stop_auto_restarts_within_3s(env):
    from app.main import make_server
    port = free_port()
    events = []
    sup = supervisor.ServerSupervisor(make_server, port, on_event=events.append)
    sup.start()
    try:
        time.sleep(0.5)
        assert get(port) == 200
        first = sup.srv
        first.close()                     # 서버 스레드 강제 종료
        t0 = time.time()
        ok = False
        while time.time() - t0 < 3.0:
            try:
                if sup.srv is not first and get(port) == 200:
                    ok = True
                    break
            except Exception:
                pass
            time.sleep(0.1)
        assert ok, "3초 안에 다시 시작되지 않음"
        assert sup.restarts == 1
        assert events and events[0].startswith("서버를 자동으로 다시 시작했습니다(")
        logp = os.path.join(os.environ["CG_DATA_DIR"], "logs")
        assert os.path.isdir(logp)
    finally:
        sup.stop()
    time.sleep(1.0)
    assert sup.restarts == 1            # 사용자가 끈 것은 다시 켜지 않는다


def test_auto_backup_every_10_min_keeps_24_and_ignores_event_state(env):
    from app import event_state
    clk = {"t": 1_000_000.0}
    b = supervisor.AutoBackup(clock=lambda: clk["t"])
    assert b.tick() is None              # 시작 직후는 백업 안 함
    clk["t"] += 599
    assert b.tick() is None
    clk["t"] += 1
    p = b.tick()
    assert p and os.path.exists(p)
    event_state.end_event()              # 행사 종료와 상관없이 서버가 켜져 있는 동안 계속
    made = 1
    for _ in range(30):
        clk["t"] += 600
        assert b.tick()
        made += 1
    files = [f for f in os.listdir(supervisor.auto_backup_dir()) if f.endswith("_auto.db")]
    assert len(files) == 24 and made == 31
    # 시작 백업(backups/ 바로 아래)은 자동 백업 정리에 지워지지 않는다
    import sqlite3
    con = sqlite3.connect(os.path.join(supervisor.auto_backup_dir(), sorted(files)[-1]))
    assert con.execute("SELECT COUNT(*) FROM settings").fetchone()[0] > 0
    con.close()


def test_windows_only_features_are_noops_elsewhere(env, tmp_path):
    if os.name == "nt":
        return
    assert supervisor.prevent_sleep() is False
    assert supervisor.allow_sleep() is False
    assert supervisor.on_battery() is None
    folder = str(tmp_path / "Startup")
    p = supervisor.set_autostart(True, folder)
    assert p and os.path.exists(p) and supervisor.autostart_enabled(folder)
    supervisor.set_autostart(False, folder)
    assert not supervisor.autostart_enabled(folder)


def test_ip_change_warning_from_tag_host(env):
    app, _ = env
    c = app.test_client()
    from app import netinfo
    cur = netinfo.base_url().split("://", 1)[-1]
    supervisor._tag_host["v"] = None
    c.get("/t/JOIN", base_url="http://" + cur)
    assert supervisor.ip_warning() == ""
    c.get("/t/JOIN", base_url="http://10.99.99.99:8080")
    w = supervisor.ip_warning()
    assert w.startswith(supervisor.IP_CHANGED_MSG) and "10.99.99.99:8080" in w
    snap = supervisor.status_snapshot()
    assert set(snap) >= {"phones_online", "last_request", "server_ip", "ip_warning", "battery_warning"}
    assert db.get_setting("autostart_on_boot", False) is False
