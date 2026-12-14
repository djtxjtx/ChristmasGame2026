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
