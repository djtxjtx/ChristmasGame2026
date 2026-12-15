"""ChristmasGame.exe 진입점: 교사용 Windows GUI(서버 시작/중지, 접속 주소, 관리자 페이지 열기).

python -m app.main            → GUI 실행
python -m app.main --headless → 창 없이 서버만 실행 (테스트·부하 시험용)
"""
import argparse
import logging
import os
import sys
import threading
import subprocess
import time
import webbrowser

from . import config, db, netinfo


def make_server(port):
    from waitress.server import create_server
    from .server import create_app

    app = create_app()
    # 학생 50명 이상 동시 접속 목표: 스레드 수를 넉넉히. 로컬 모드는 내부망 전용, v4.7.0 인터넷 모드는 Cloud Run 뒤($PORT).
    srv = create_server(app, host="0.0.0.0", port=port, threads=32, connection_limit=400,
                        channel_timeout=60, ident=config.APP_NAME)
    return srv


def housekeeping(stop):
    from . import play
    while not stop.is_set():
        try:
            play.expire_idle_sessions()
            from . import final_results
            final_results.maybe_finalize()   # 행사 종료 + 보상 유예 끝 → 최종 순위 확정(1회)
        except Exception:
            logging.exception("housekeeping")
        stop.wait(60)


def run_headless(port=None):
    from . import bootstrap
    bootstrap.init_all()
    port = port or int(db.get_setting("port", config.DEFAULT_PORT))
    from . import supervisor
    sup = supervisor.ServerSupervisor(make_server, port)   # 서버 스레드가 멈추면 3초 안에 자동 재시작
    sup.start()
    backup = supervisor.AutoBackup()                        # 서버가 켜져 있는 동안 10분마다 백업(최근 24개)
    backup.start_thread()
    stop = threading.Event()
    threading.Thread(target=housekeeping, args=(stop,), daemon=True).start()
    msg = (f"[{config.APP_NAME}] 서버 시작: {netinfo.base_url()}  (관리자: http://localhost:{port}/admin)\n"
           f"데이터 폴더: {config.data_dir()}")
    logging.info(msg)
    if sys.stdout:   # 창 없는 exe(console=False)에서는 stdout 이 없다
        try:
            print(msg)
        except Exception:
            pass
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        pass
    finally:
        stop.set()
        backup.stop()
        sup.stop()


def run_gui():
    import tkinter as tk
    from tkinter import messagebox, ttk

    from . import bootstrap
    bootstrap.init_all()

    root = tk.Tk()
    root.title("크리스마스 미션 게임 서버 (교사용)")
    root.geometry("600x600")
    from . import supervisor
    state = {"sup": None, "backup": None, "stop": threading.Event(), "restart_msg": ""}

    port_var = tk.StringVar(value=str(db.get_setting("port", config.DEFAULT_PORT)))
    status_var = tk.StringVar(value="서버가 꺼져 있습니다.")
    url_var = tk.StringVar(value="")

    frm = ttk.Frame(root, padding=14)
    frm.pack(fill="both", expand=True)
    ttk.Label(frm, text="크리스마스 미션 게임 서버", font=("Malgun Gothic", 15, "bold")).pack(anchor="w")
    ttk.Label(frm, text="학생 스마트폰과 이 컴퓨터가 같은 학원 Wi-Fi(공유기)에 연결되어 있어야 합니다.").pack(anchor="w", pady=(2, 10))

    row = ttk.Frame(frm)
    row.pack(fill="x")
    ttk.Label(row, text="포트:").pack(side="left")
    ttk.Entry(row, textvariable=port_var, width=8).pack(side="left", padx=6)
    btn_start = ttk.Button(row, text="서버 시작")
    btn_start.pack(side="left", padx=4)
    btn_stop = ttk.Button(row, text="서버 중지", state="disabled")
    btn_stop.pack(side="left", padx=4)

    ttk.Label(frm, textvariable=status_var, foreground="#0a5").pack(anchor="w", pady=(12, 2))
    ttk.Label(frm, text="학생 접속 주소 (NFC 태그 URL의 앞부분):").pack(anchor="w")
    ent = ttk.Entry(frm, textvariable=url_var, font=("Consolas", 12))
    ent.pack(fill="x", pady=2)

    ips = netinfo.lan_ipv4_candidates()
    ttk.Label(frm, text="검색된 이 컴퓨터의 내부망 IPv4: " + (", ".join(ips) or "없음 (Wi-Fi/랜 연결 확인)")).pack(anchor="w", pady=(4, 4))

    # 행사 당일 상태: 접속 휴대폰 수 · 마지막 학생 요청 · 서버 IP · 경고(IP 변경, 배터리, 자동 재시작)
    live_var = tk.StringVar(value="")
    ttk.Label(frm, textvariable=live_var, font=("Malgun Gothic", 10)).pack(anchor="w")
    warn_var = tk.StringVar(value="")
    tk.Label(frm, textvariable=warn_var, fg="#c00", font=("Malgun Gothic", 11, "bold"), wraplength=560, justify="left").pack(anchor="w", pady=(2, 2))
    info_var = tk.StringVar(value="")
    ttk.Label(frm, textvariable=info_var, foreground="#06c", wraplength=560).pack(anchor="w", pady=(0, 8))

    btns = ttk.Frame(frm)
    btns.pack(fill="x")

    def port():
        return int(port_var.get())

    ttk.Button(btns, text="관리자 페이지 열기", command=lambda: webbrowser.open(f"http://localhost:{port()}/admin")).pack(side="left", padx=2)
    ttk.Button(btns, text="랭킹 대형 화면", command=lambda: webbrowser.open(f"http://localhost:{port()}/board")).pack(side="left", padx=2)
    ttk.Button(btns, text="연결 테스트 페이지", command=lambda: webbrowser.open(f"http://localhost:{port()}/net-test")).pack(side="left", padx=2)

    def open_data():
        path = config.data_dir()
        if os.name == "nt":
            os.startfile(path)  # noqa
        elif sys.platform == "darwin":
            subprocess.Popen(["open", path])
        else:
            messagebox.showinfo("데이터 폴더", path)

    ttk.Button(btns, text="데이터 폴더", command=open_data).pack(side="left", padx=2)

    auto_var = tk.BooleanVar(value=bool(db.get_setting("autostart_on_boot", False)) and supervisor.autostart_enabled())

    def toggle_autostart():
        on = bool(auto_var.get())
        try:
            supervisor.set_autostart(on)
            db.set_setting("autostart_on_boot", on)
        except Exception as e:
            auto_var.set(not on)
            messagebox.showerror("자동 실행", f"설정하지 못했습니다.\n{e}")

    ttk.Checkbutton(frm, text="Windows 시작 시 이 프로그램 자동 실행 (기본 꺼짐)", variable=auto_var,
                    command=toggle_autostart).pack(anchor="w", pady=(8, 0))

    note = ("※ 처음 시작할 때 Windows 방화벽 창이 뜨면 '개인 네트워크' 허용을 눌러 주세요.\n"
            "※ 공유기의 'AP 격리/클라이언트 격리' 기능이 켜져 있으면 학생 폰이 접속하지 못합니다.\n"
            "※ 서버 컴퓨터 IP가 바뀌면 NFC 태그 URL도 바뀝니다. 공유기에서 DHCP 예약(고정 IP)을 권장합니다.\n"
            f"※ 데이터 폴더(학생 기록·협찬 로고 보관): {config.data_dir()}")
    ttk.Label(frm, text=note, wraplength=520, foreground="#555", justify="left").pack(anchor="w", pady=(14, 0))

    def start():
        try:
            p = port()
            if not (1 <= p <= 65535):
                raise ValueError
        except ValueError:
            messagebox.showerror("오류", "포트 번호가 올바르지 않습니다.")
            return
        db.set_setting("port", p)

        def on_restart(msg):
            state["restart_msg"] = msg   # 창 갱신(refresh)이 표시한다

        sup = supervisor.ServerSupervisor(make_server, p, on_event=on_restart)
        try:
            sup.start()
        except OSError as e:
            messagebox.showerror("서버 시작 실패", f"포트 {p} 를 사용할 수 없습니다. 다른 프로그램이 쓰고 있는지 확인하세요.\n{e}")
            return
        state["sup"] = sup
        state["stop"] = threading.Event()
        threading.Thread(target=housekeeping, args=(state["stop"],), daemon=True).start()
        state["backup"] = supervisor.AutoBackup()   # 서버가 켜져 있는 동안 10분마다(최근 24개)
        state["backup"].start_thread()
        supervisor.prevent_sleep()                 # 절전 방지(화면 꺼짐은 허용)
        url_var.set(netinfo.base_url())
        status_var.set("● 서버 실행 중 — 관리자 페이지에서 행사를 관리하세요.")
        btn_start.config(state="disabled")
        btn_stop.config(state="normal")

    def stop():
        sup = state["sup"]
        if sup:
            state["stop"].set()
            sup.stop()
            state["sup"] = None
        if state["backup"]:
            state["backup"].stop()
            state["backup"] = None
        supervisor.allow_sleep()                   # 절전 설정 원래대로
        status_var.set("서버가 꺼져 있습니다.")
        btn_start.config(state="normal")
        btn_stop.config(state="disabled")

    btn_start.config(command=start)
    btn_stop.config(command=stop)

    def on_close():
        if state["sup"] and not messagebox.askyesno("종료", "서버를 끄고 프로그램을 종료할까요? 학생들은 더 이상 접속할 수 없습니다."):
            return
        stop()
        root.destroy()

    root.protocol("WM_DELETE_WINDOW", on_close)

    def refresh():
        try:
            if state["sup"]:
                st = supervisor.status_snapshot()
                live_var.set(f"📱 접속 중인 휴대폰 {st['phones_online']}대 · 마지막 학생 요청 {st['last_request']} · 서버 IP {st['server_ip']}")
                warn_var.set("\n".join(w for w in ("⚠ " + st["ip_warning"] if st["ip_warning"] else "",
                                                     "🔌 " + st["battery_warning"] if st["battery_warning"] else "",
                                                     "🏷 " + st.get("tag_rewrite_warning", "") if st.get("tag_rewrite_warning") else "") if w))
                info_var.set(state["restart_msg"])
            else:
                live_var.set("")
                warn_var.set("")
        except Exception:
            logging.exception("gui refresh")
        root.after(5000, refresh)

    root.after(1500, refresh)
    root.after(300, start)   # 실행하면 바로 서버 시작
    root.mainloop()


def main(argv=None):
    ap = argparse.ArgumentParser(description="크리스마스 미션 게임 서버")
    ap.add_argument("--headless", action="store_true", help="창 없이 서버만 실행")
    ap.add_argument("--port", type=int, default=None)
    a = ap.parse_args(argv)
    from . import cloud
    if cloud.is_cloud():   # v4.7.0 인터넷 사이트(Cloud Run): 창 없이, $PORT 에서, 로그는 표준 출력(Cloud Logging)
        logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
        if not cloud.public_url():
            logging.error("CG_CLOUD=1 인데 PUBLIC_URL 이 없습니다. 태그·QR 주소가 서버 내부 주소로 만들어집니다.")
        run_headless(a.port or cloud.port())
        return
    logging.basicConfig(level=logging.INFO, filename=os.path.join(config.data_dir(), "logs", "server.log"),
                        format="%(asctime)s %(levelname)s %(message)s")
    if a.port:
        from . import bootstrap
        bootstrap.init_all(backup=False)
        db.set_setting("port", a.port)
    if a.headless:
        run_headless(a.port)
        return
    try:
        run_gui()
    except ImportError:
        run_headless(a.port)


if __name__ == "__main__":
    main()
