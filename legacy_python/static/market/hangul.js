/* v4.2.0 한글 도우미 — 초성·부분 검색(app/hangul.py 와 같은 규칙) + 화면 한글 키보드 조합(두벌식).
 * XHangul.matches(name, query), XHangul.choseong(s), XHangul.compose([자모...]) → 완성된 글자. */
(function (root) {
  'use strict';
  var H = {};
  var CHO = 'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ';
  var JUNG = 'ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ';
  var JONG = ['', 'ㄱ', 'ㄲ', 'ㄳ', 'ㄴ', 'ㄵ', 'ㄶ', 'ㄷ', 'ㄹ', 'ㄺ', 'ㄻ', 'ㄼ', 'ㄽ', 'ㄾ', 'ㄿ', 'ㅀ', 'ㅁ', 'ㅂ', 'ㅄ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
  var COMP_V = { 'ㅗㅏ': 'ㅘ', 'ㅗㅐ': 'ㅙ', 'ㅗㅣ': 'ㅚ', 'ㅜㅓ': 'ㅝ', 'ㅜㅔ': 'ㅞ', 'ㅜㅣ': 'ㅟ', 'ㅡㅣ': 'ㅢ' };
  var COMP_J = { 'ㄱㅅ': 'ㄳ', 'ㄴㅈ': 'ㄵ', 'ㄴㅎ': 'ㄶ', 'ㄹㄱ': 'ㄺ', 'ㄹㅁ': 'ㄻ', 'ㄹㅂ': 'ㄼ', 'ㄹㅅ': 'ㄽ', 'ㄹㅌ': 'ㄾ', 'ㄹㅍ': 'ㄿ', 'ㄹㅎ': 'ㅀ', 'ㅂㅅ': 'ㅄ' };
  var SPLIT_J = {}; Object.keys(COMP_J).forEach(function (k) { SPLIT_J[COMP_J[k]] = [k.charAt(0), k.charAt(1)]; });
  var COMPOUND_FIRST = {}; Object.keys(SPLIT_J).forEach(function (k) { COMPOUND_FIRST[k] = SPLIT_J[k][0]; });

  H.CONSONANTS = 'ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎ'.split('');
  H.split = function (ch) {
    var o = String(ch).charCodeAt(0);
    if (o >= 0xAC00 && o <= 0xD7A3) { var i = o - 0xAC00; return [CHO.charAt(Math.floor(i / 588)), JUNG.charAt(Math.floor((i % 588) / 28)), JONG[i % 28]]; }
    return null;
  };
  H.join = function (c, v, j) { return String.fromCharCode(0xAC00 + CHO.indexOf(c) * 588 + JUNG.indexOf(v) * 28 + JONG.indexOf(j || '')); };
  H.choseong = function (s) { return String(s || '').split('').map(function (ch) { var p = H.split(ch); return p ? p[0] : ch; }).join(''); };
  function eq(qc, nc) {
    if (CHO.indexOf(qc) >= 0) { var p = H.split(nc); return nc === qc || !!(p && p[0] === qc); }
    return qc.toLowerCase() === nc.toLowerCase();
  }
  function lastOk(qc, nc, nxt) {
    if (eq(qc, nc)) return true;
    var q = H.split(qc), n = H.split(nc);
    if (!q || !n || q[0] !== n[0] || q[1] !== n[1]) return false;
    if (!q[2]) return true;
    if (!n[2] && nxt) { var p = H.split(nxt); return !!(p && p[0] === q[2]); }
    return COMPOUND_FIRST[n[2]] === q[2];
  }
  H.matches = function (name, query) {
    var q = String(query || '').replace(/\s+/g, ''), n = String(name || '');
    if (!q) return true;
    for (var i = 0; i + q.length <= n.length; i++) {
      var ok = true;
      for (var j = 0; j < q.length; j++) {
        var last = j === q.length - 1;
        if (last ? !lastOk(q.charAt(j), n.charAt(i + j), n.charAt(i + j + 1)) : !eq(q.charAt(j), n.charAt(i + j))) { ok = false; break; }
      }
      if (ok) return true;
    }
    return false;
  };
  /* 자모 배열 → 글자 (두벌식 자동 조합) */
  H.compose = function (jamos) {
    var out = '', c = '', v = '', j = '';
    function flush() {
      if (c && v) out += H.join(c, v, j); else out += c + v;
      c = ''; v = ''; j = '';
    }
    (jamos || []).forEach(function (k) {
      var isV = JUNG.indexOf(k) >= 0;
      if (!isV) {
        if (c && v && !j) { if (JONG.indexOf(k) > 0) { j = k; return; } flush(); c = k; return; }
        if (c && v && j) { var cj = COMP_J[j + k]; if (cj) { j = cj; return; } flush(); c = k; return; }
        flush(); c = k; return;
      }
      if (c && !v) { v = k; return; }
      if (c && v && !j) { var cv = COMP_V[v + k]; if (cv) { v = cv; return; } flush(); out += k; return; }
      if (c && v && j) {
        var nc;
        if (SPLIT_J[j]) { nc = SPLIT_J[j][1]; j = SPLIT_J[j][0]; } else { nc = j; j = ''; }
        flush(); c = nc; v = k; return;
      }
      flush(); out += k;
    });
    flush();
    return out;
  };
  if (typeof module !== 'undefined' && module.exports) module.exports = H; else root.XHangul = H;
})(typeof window !== 'undefined' ? window : this);
