"""비밀번호·입력값 검증 도우미."""
import hashlib
import hmac
import ipaddress
import os
import re
import secrets

from cryptography.fernet import Fernet, InvalidToken

from . import config

NAME_RE = re.compile(r"^[가-힣]{2,10}$")
PIN_RE = re.compile(r"^[0-9]{4,8}$")


def valid_name(name):
    return bool(name) and bool(NAME_RE.match(name))


def valid_pin(pin):
    return bool(pin) and bool(PIN_RE.match(pin))


def hash_secret(secret, iterations=120_000):
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", secret.encode(), salt.encode(), iterations)
    return f"pbkdf2${iterations}${salt}${dk.hex()}"


def check_secret(secret, stored):
    try:
        _algo, it, salt, hx = stored.split("$")
        dk = hashlib.pbkdf2_hmac("sha256", secret.encode(), salt.encode(), int(it))
        return hmac.compare_digest(dk.hex(), hx)
    except (ValueError, AttributeError):
        return False


_LEGACY_SHA_RE = re.compile(r"^[0-9a-f]{64}$")


def check_pin_hash(pin, stored):
    """선생님·직원 4자리 PIN 확인. 반환 (맞음, 새 형식으로 바꿔야 함).
    - 현재 형식: pbkdf2$반복$소금$해시 (hash_secret)
    - 예전 형식: 소금 없는 SHA-256 16진수 64자 — 확인만 하고, 맞으면 호출한 쪽이 hash_secret 으로 바꿔 저장한다."""
    if not stored or not isinstance(stored, str):
        return False, False
    if stored.startswith("pbkdf2$"):
        return check_secret(pin, stored), False
    if _LEGACY_SHA_RE.match(stored.lower()):
        ok = hmac.compare_digest(hashlib.sha256(str(pin).encode()).hexdigest(), stored.lower())
        return ok, ok
    return False, False


def is_legacy_hash(stored):
    return bool(stored) and isinstance(stored, str) and bool(_LEGACY_SHA_RE.match(stored.lower()))


_fernet = None


def _fernet_obj():
    """학생 행사용 비밀번호를 관리자가 '확인'할 수 있도록 데이터 폴더의 키로 암호화 보관.
    (조회는 서버 컴퓨터 localhost 에서만 허용)"""
    global _fernet
    if _fernet is None:
        path = os.path.join(config.data_dir(), "pin.key")
        if not os.path.exists(path):
            with open(path, "wb") as f:
                f.write(Fernet.generate_key())
        with open(path, "rb") as f:
            _fernet = Fernet(f.read().strip())
    return _fernet


def reset_key_cache():
    global _fernet
    _fernet = None


def enc_pin(pin):
    return _fernet_obj().encrypt(pin.encode()).decode()


def dec_pin(token):
    if not token:
        return None
    try:
        return _fernet_obj().decrypt(token.encode()).decode()
    except (InvalidToken, ValueError):
        return None


def is_local(addr):
    try:
        return ipaddress.ip_address(addr).is_loopback
    except ValueError:
        return False
