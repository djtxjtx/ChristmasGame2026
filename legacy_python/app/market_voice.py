"""v4.2.2 마켓 안내 문장 만들기 (순수 함수 — static/market/voice.js 의 XVoiceText 와 같은 규칙, 같은 예문으로 테스트).

- 품목 문장: 1종류 "초코과자 1개", 2종류 "초코과자 1개와 주스 2개", 3종류 이상 "초코과자 1개 외 2가지".
  수량 1개 빼기 옵션(omit_one, 기본 켬): "초코과자와 주스 2개", "초코과자 외 2가지".
- 읽기용 이름(read_name)이 있으면 그 이름을 읽는다(예: "C콘" → "씨콘"). 화면용 문장은 원래 이름을 쓴다(spoken=False).
- 받침에 맞는 조사: 을/를, 이/가, 은/는, 과/와, 으로/로. 문장 틀의 "{품목}을" 처럼 자리 표시 바로 뒤 조사를 고친다.
  한글은 받침, 숫자는 마지막 자리 읽기(0 은 십·백·천 → 받침 있음), 영어는 대문자 약어 = 알파벳 이름(엘·엠·엔·알 → 받침),
  소문자 단어 = m·n·l·ng 로 끝나면 받침 있음(어림 규칙 — 틀리면 읽기용 이름을 쓰세요). 그 밖의 글자(기호·이모지)는 건너뛴다.
- 단어("개", "외 {n}가지")와 문장 틀은 설정값(관리자 화면)이다. 여기에는 기본값만 있다.
"""
import re

DEFAULT_WORDS = {"unit": "개", "and_more": "외 {n}가지"}
PARTICLES = (("을", "를"), ("이", "가"), ("은", "는"), ("과", "와"), ("으로", "로"))
_P_FIX = {}
for _a, _b in PARTICLES:
    _P_FIX[_a] = (_a, _b)
    _P_FIX[_b] = (_a, _b)
_LETTER_BATCHIM = {"L": "ㄹ", "M": "ㅁ", "N": "ㄴ", "R": "ㄹ"}   # 엘·엠·엔·알
_DIGIT_BATCHIM = {"0": "ㅇ", "1": "ㄹ", "3": "ㅁ", "6": "ㄱ", "7": "ㄹ", "8": "ㄹ"}   # 영(십·백·천)·일·삼·육·칠·팔
_JONG = ["", "ㄱ", "ㄲ", "ㄳ", "ㄴ", "ㄵ", "ㄶ", "ㄷ", "ㄹ", "ㄺ", "ㄻ", "ㄼ", "ㄽ", "ㄾ", "ㄿ", "ㅀ", "ㅁ", "ㅂ", "ㅄ", "ㅅ", "ㅆ",
         "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"]


def final_consonant(word):
    """마지막 '읽히는' 글자의 받침: '' = 받침 없음, 'ㄹ' 등 = 받침, None = 판단할 글자 없음."""
    s = str(word or "")
    i = len(s) - 1
    while i >= 0:
        ch = s[i]
        o = ord(ch)
        if 0xAC00 <= o <= 0xD7A3:
            return _JONG[(o - 0xAC00) % 28]
        if ch.isdigit() and ch.isascii():
            return _DIGIT_BATCHIM.get(ch, "")
        if ch.isascii() and ch.isalpha():
            j = i
            while j > 0 and s[j - 1].isascii() and s[j - 1].isalpha():
                j -= 1
            tok = s[j:i + 1]
            if tok.isupper() or len(tok) == 1:   # 약어·한 글자: 알파벳 이름으로 읽음 (BBQ → 큐, HDL → 엘)
                return _LETTER_BATCHIM.get(ch.upper(), "")
            low = tok.lower()
            if low.endswith("ng"):
                return "ㅇ"
            return {"m": "ㅁ", "n": "ㄴ", "l": "ㄹ", "k": "ㄱ", "t": "ㅅ", "p": "ㅂ"}.get(low[-1], "")   # Kitkat → 킷캣, Snack → 스낵
        i -= 1   # 기호·공백·이모지·괄호는 건너뜀
    return None


def particle(word, p):
    """word 뒤에 붙일 조사. p 는 짝 중 아무거나(을/를 …)."""
    pair = _P_FIX.get(p)
    if not pair:
        return p
    fc = final_consonant(word)
    if fc is None:
        return pair[1]   # 판단 불가 → 받침 없는 쪽
    if pair[0] == "으로":
        return pair[1] if fc in ("", "ㄹ") else pair[0]
    return pair[0] if fc else pair[1]


def with_particle(word, p):
    return str(word) + particle(word, p)


def _qty_text(name, qty, omit_one, words):
    if omit_one and int(qty) == 1:
        return name
    return f"{name} {int(qty)}{words['unit']}"


def items_phrase(items, omit_one=True, words=None, spoken=True):
    """items: [{"name", "qty", "read_name"?}] → 품목 문장."""
    w = dict(DEFAULT_WORDS)
    w.update({k: v for k, v in (words or {}).items() if v})
    rows = [x for x in (items or []) if int(x.get("qty") or 0) > 0]
    if not rows:
        return ""

    def nm(x):
        r = str(x.get("read_name") or "").strip() if spoken else ""
        return r or str(x.get("name") or "")
    first = _qty_text(nm(rows[0]), rows[0]["qty"], omit_one, w)
    if len(rows) == 1:
        return first
    if len(rows) == 2:
        return with_particle(first, "와") + " " + _qty_text(nm(rows[1]), rows[1]["qty"], omit_one, w)
    return first + " " + w["and_more"].replace("{n}", str(len(rows) - 1))


_SLOT_RE = re.compile(r"\{([^{}]{1,12})\}(으로|로|을|를|이|가|은|는|과|와)?")


def fill(template, values):
    """문장 틀 채우기. "{이름} 학생이 {품목}을 주문했어요" — 자리 바로 뒤 조사는 넣은 값의 받침에 맞게 바꾼다.
    모르는 자리는 빈칸. 조사 '이'는 바로 뒤가 한글이면(예: '{이름}이에요') 그대로 둔다."""
    t = str(template or "")
    out, pos = [], 0
    for m in _SLOT_RE.finditer(t):
        out.append(t[pos:m.start()])
        key, p = m.group(1), m.group(2)
        val = str(values.get(key, "")) if values.get(key) is not None else ""
        out.append(val)
        if p:
            nxt = t[m.end():m.end() + 1]
            if p == "이" and nxt and 0xAC00 <= ord(nxt) <= 0xD7A3:
                out.append(p)
            else:
                out.append(particle(val, p) if val else p)
        pos = m.end()
    out.append(t[pos:])
    return " ".join("".join(out).split())


def kiosk_sentence(template, name, items, omit_one=True, words=None, spoken=True):
    return fill(template, {"이름": name, "품목": items_phrase(items, omit_one, words, spoken)})


def staff_sentence(tpl_amount, tpl_memo, name, amount, memo=""):
    memo = str(memo or "").strip()
    if memo:
        return fill(tpl_memo, {"이름": name, "메모": memo, "금액": amount})
    return fill(tpl_amount, {"이름": name, "금액": amount})
