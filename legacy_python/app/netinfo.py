"""서버 LAN IPv4 주소 검색과 URL 생성. 외부 인터넷 공개·포트포워딩은 하지 않는다."""
import ipaddress
import socket

from . import db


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
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in ips:
                ips.append(ip)
    except OSError:
        pass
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
