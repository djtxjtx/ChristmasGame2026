"""v4.2.0·v4.2.1 이름 찾기 도우미 — 부분 검색 · 초성 검색(ㄱㅎㄴ → 김하늘) · 한글 입력 조합 중 검색.
static/market/hangul.js 의 XHangul.matches 와 같은 규칙이다.

- 질문 글자가 자음(ㄱ~ㅎ)이면 그 초성으로 시작하는 글자와 맞는다.
- 완성 글자는 같은 글자와 맞는다. 단, 마지막 글자는 아직 조합 중일 수 있으므로
  받침 없는 글자('하')는 '한·할' 같은 받침 있는 글자와도 맞고, 받침 있는 글자('한')는
  '하' + 다음 글자 초성 'ㄴ'(하늘)이나 겹받침(달 → 닭)과도 맞는다.
"""
CHO = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
JUNG = "ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ"
JONG = ["", "ㄱ", "ㄲ", "ㄳ", "ㄴ", "ㄵ", "ㄶ", "ㄷ", "ㄹ", "ㄺ", "ㄻ", "ㄼ", "ㄽ", "ㄾ", "ㄿ", "ㅀ", "ㅁ", "ㅂ", "ㅄ", "ㅅ", "ㅆ",
        "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"]


def split(ch):
    o = ord(ch)
    if 0xAC00 <= o <= 0xD7A3:
        i = o - 0xAC00
        return CHO[i // 588], JUNG[(i % 588) // 28], JONG[i % 28]
    return None


def choseong(s):
    out = []
    for ch in str(s or ""):
        p = split(ch)
        out.append(p[0] if p else ch)
    return "".join(out)


def _eq(qc, nc):
    if qc in CHO:
        p = split(nc)
        return nc == qc or bool(p and p[0] == qc)
    return qc.lower() == nc.lower()


def _last_ok(qc, nc, nxt):
    if _eq(qc, nc):
        return True
    q, n = split(qc), split(nc)
    if not q or not n or q[0] != n[0] or q[1] != n[1]:
        return False
    if not q[2]:
        return True                                  # '하' → 한·할·하
    if not n[2] and nxt:
        p = split(nxt)
        return bool(p and p[0] == q[2])              # '한' → 하늘
    return _compound(q[2], n[2])                     # '달' → 닭


_COMPOUND = {"ㄳ": "ㄱ", "ㄵ": "ㄴ", "ㄶ": "ㄴ", "ㄺ": "ㄹ", "ㄻ": "ㄹ", "ㄼ": "ㄹ", "ㄽ": "ㄹ", "ㄾ": "ㄹ", "ㄿ": "ㄹ", "ㅀ": "ㄹ", "ㅄ": "ㅂ"}


def _compound(qj, nj):
    return _COMPOUND.get(nj) == qj


def matches(name, query):
    q = "".join(str(query or "").split())
    n = str(name or "")
    if not q:
        return True
    for i in range(0, len(n) - len(q) + 1):
        ok = True
        for j, qc in enumerate(q):
            nc = n[i + j]
            last = j == len(q) - 1
            if last:
                nxt = n[i + j + 1] if i + j + 1 < len(n) else ""
                if not _last_ok(qc, nc, nxt):
                    ok = False
                    break
            elif not _eq(qc, nc):
                ok = False
                break
        if ok:
            return True
    return False
