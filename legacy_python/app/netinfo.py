"""서버 LAN IPv4 주소 검색과 URL 생성. 외부 인터넷 공개·포트포워딩은 하지 않는다."""
import ipaddress
import socket
import threading

from . import db


_host_lock = threading.Lock()
_host_done = threading.Event()
_host_ips = []
_host_started = False


def _lookup_hostname():
    try:
        found = []
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in found:
                found.append(ip)
        _host_ips.extend(found)
    except OSError:
        pass
    finally:
        _host_done.set()


def _hostname_ipv4s(wait=2.0):
    """호스트 이름으로 찾은 IPv4 목록(처음 한 번만 조회). 조회가 늦으면 빈 목록을 돌려주고 나중에 채운다."""
    global _host_started
    with _host_lock:
        if not _host_started:
            _host_started = True
            threading.Thread(target=_lookup_hostname, name="hostname-lookup", daemon=True).start()
    _host_done.wait(wait)
    return list(_host_ips) if _host_done.is_set() else []


def lan_ipv4_candidates():
    ips = []
    # 1) 기본 경로 인터페이스 (UDP connect 는 실제 패킷을 보내지 않음)
    for probe in ("10.255.255.255", "192.168.255.255", "172.31.255.255"):
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.connect((probe, 1))
            ip = s.getsockname()[0]
            if ip not in ips:
                ips.append(ip)
        except OSError:
            pass
        finally:
            s.close()
    # 2) 호스트 이름으로 조회되는 모든 주소
    #    v4.8.2: Mac 에서는 이 조회가 한 번에 30초 넘게 걸리기도 해서(이름 조회 시간 초과),
    #    한 번만 백그라운드로 조회해 기억해 두고 최대 2초만 기다린다. Windows 는 바로 끝나 동작이 같다.
    for ip in _hostname_ipv4s():
        if ip not in ips:
            ips.append(ip)
    good = []
    for ip in ips:
        try:
            a = ipaddress.ip_address(ip)
        except ValueError:
            continue
        if a.is_loopback or a.is_link_local:
            continue
        good.append(ip)
    # 사설 주소(학원 내부망)를 우선
    good.sort(key=lambda x: (not ipaddress.ip_address(x).is_private, x))
    return good


def venue_ok(addr):
    """담당 선생님·호출판·마켓 화면을 열어 줄 접속인지.
    학원 PC 방식: 학원 Wi-Fi(사설 주소)에서만. v4.8.3 인터넷 사이트 방식: 어느 Wi-Fi·모바일 데이터에서든(비밀번호·PIN 은 그대로 필요)."""
    from . import cloud
    if cloud.is_cloud():
        return True
    try:
        ip = ipaddress.ip_address(addr or "")
    except ValueError:
        return False
    return ip.is_private or ip.is_loopback or ip.is_link_local


def seen_host(host):
    """태그를 찍어 들어온 주소(tags.verified_host 등에 남길 값).
    v4.8.3 인터넷 사이트 방식: Firebase Hosting 이 요청을 Cloud Run 의 내부 주소(….run.app)로 넘기므로 Host 가 태그에 쓴 주소와 다르다.
    → 사이트 주소(PUBLIC_URL)로 본다. (학원 PC 주소가 적힌 태그는 여기까지 올 수 없다.)"""
    from . import cloud
    if cloud.is_cloud() and cloud.public_url():
        return cloud.public_url().split("://", 1)[-1]
    return host


def server_ip():
    override = (db.get_setting("host_ip_override", "") or "").strip()
    if override:
        return override
    c = lan_ipv4_candidates()
    return c[0] if c else "127.0.0.1"


def base_url():
    from . import cloud
    if cloud.is_cloud() and cloud.public_url():   # v4.7.0 인터넷 사이트: 태그·QR·카드·엑셀 주소 = PUBLIC_URL
        return cloud.public_url()
    port = int(db.get_setting("port", 8080))
    ip = server_ip()
    return f"http://{ip}" + ("" if port == 80 else f":{port}")


def tag_url(tag, base=None):
    """태그 URL 에는 태그 관리 코드만 넣는다(게임 이름·모듈 경로·협찬 정보 없음)."""
    base = base or base_url()
    url = f"{base}/t/{tag['code']}"
    if db.get_setting("tag_token_in_url", False) and tag["token"]:
        url += f"?k={tag['token']}"
    return url


def qr_url(tag, base=None):
    """v4.6.4 인쇄용 QR 주소 = 태그 주소 + q=1. NFC 태그를 [잠시 끄기] 해도 QR 로는 열리고, QR 로 연 것은 태그 확인으로 세지 않는다."""
    url = tag_url(tag, base)
    return url + ("&" if "?" in url else "?") + "q=1"
