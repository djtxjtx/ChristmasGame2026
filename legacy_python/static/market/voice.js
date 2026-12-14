/* v4.2.2 마켓 음성 안내 — 문장 만들기(XVoiceText, 순수 함수) + 소리 순서 관리(XVoice).
 * 문장 규칙은 app/market_voice.py 와 같고 같은 예문(tests/data/v422_sentences.json)으로 두 쪽을 함께 테스트한다.
 * 소리: Web Audio 로 "딩동"(외부 소리 파일 없음) → 브라우저 내장 음성 합성(speechSynthesis)의 한국어(ko-KR) 음성.
 *   인터넷·클라우드 음성은 쓰지 않는다. 한국어 음성이 없거나 막히면 "딩동"만 내고 화면 문장으로 대신한다.
 *   여러 안내는 앞 안내를 끊지 않고 순서대로 읽는다(대기열). 기록은 window.__mkVoiceLog (자동 테스트용).
 * 문장 틀·단어는 서버 설정에서 온다(여기 있는 값은 기본값뿐). */
(function (root) {
  'use strict';
  var T = {};
  var PAIRS = [['을', '를'], ['이', '가'], ['은', '는'], ['과', '와'], ['으로', '로']];
  var FIX = {};
  PAIRS.forEach(function (p) { FIX[p[0]] = p; FIX[p[1]] = p; });
  var JONG = ['', 'ㄱ', 'ㄲ', 'ㄳ', 'ㄴ', 'ㄵ', 'ㄶ', 'ㄷ', 'ㄹ', 'ㄺ', 'ㄻ', 'ㄼ', 'ㄽ', 'ㄾ', 'ㄿ', 'ㅀ', 'ㅁ', 'ㅂ', 'ㅄ', 'ㅅ', 'ㅆ', 'ㅇ', 'ㅈ', 'ㅊ', 'ㅋ', 'ㅌ', 'ㅍ', 'ㅎ'];
  var LETTER = { L: 'ㄹ', M: 'ㅁ', N: 'ㄴ', R: 'ㄹ' };
  var DIGIT = { '0': 'ㅇ', '1': 'ㄹ', '3': 'ㅁ', '6': 'ㄱ', '7': 'ㄹ', '8': 'ㄹ' };
  var DEFAULT_WORDS = { unit: '개', and_more: '외 {n}가지' };
  function isAlpha(ch) { return /^[A-Za-z]$/.test(ch); }

  T.finalConsonant = function (word) {
    var s = String(word == null ? '' : word), i = s.length - 1;
    while (i >= 0) {
      var ch = s.charAt(i), o = s.charCodeAt(i);
      if (o >= 0xAC00 && o <= 0xD7A3) return JONG[(o - 0xAC00) % 28];
      if (/^[0-9]$/.test(ch)) return DIGIT[ch] || '';
      if (isAlpha(ch)) {
        var j = i;
        while (j > 0 && isAlpha(s.charAt(j - 1))) j--;
        var tok = s.slice(j, i + 1);
        if (tok === tok.toUpperCase() || tok.length === 1) return LETTER[ch.toUpperCase()] || '';
        var low = tok.toLowerCase();
        if (low.slice(-2) === 'ng') return 'ㅇ';
        return { m: 'ㅁ', n: 'ㄴ', l: 'ㄹ', k: 'ㄱ', t: 'ㅅ', p: 'ㅂ' }[low.slice(-1)] || '';   // Kitkat → 킷캣, Snack → 스낵
      }
      i--;
    }
    return null;
  };
  T.particle = function (word, p) {
    var pair = FIX[p];
    if (!pair) return p;
    var fc = T.finalConsonant(word);
    if (fc === null) return pair[1];
    if (pair[0] === '으로') return (fc === '' || fc === 'ㄹ') ? pair[1] : pair[0];
    return fc ? pair[0] : pair[1];
  };
  T.withParticle = function (word, p) { return String(word) + T.particle(word, p); };
  function qtyText(name, qty, omitOne, w) { return (omitOne && +qty === 1) ? name : name + ' ' + (+qty) + w.unit; }
  T.itemsPhrase = function (items, omitOne, words, spoken) {
    if (omitOne === undefined) omitOne = true;
    if (spoken === undefined) spoken = true;
    var w = { unit: DEFAULT_WORDS.unit, and_more: DEFAULT_WORDS.and_more };
    Object.keys(words || {}).forEach(function (k) { if (words[k]) w[k] = words[k]; });
    var rows = (items || []).filter(function (x) { return (+x.qty || 0) > 0; });
    if (!rows.length) return '';
    function nm(x) { var r = spoken ? String(x.read_name || '').trim() : ''; return r || String(x.name || ''); }
    var first = qtyText(nm(rows[0]), rows[0].qty, omitOne, w);
    if (rows.length === 1) return first;
    if (rows.length === 2) return T.withParticle(first, '와') + ' ' + qtyText(nm(rows[1]), rows[1].qty, omitOne, w);
    return first + ' ' + w.and_more.replace('{n}', String(rows.length - 1));
  };
  var SLOT = /\{([^{}]{1,12})\}(으로|로|을|를|이|가|은|는|과|와)?/g;
  T.fill = function (template, values) {
    var t = String(template || ''), out = '', pos = 0, m;
    SLOT.lastIndex = 0;
    while ((m = SLOT.exec(t)) !== null) {
      out += t.slice(pos, m.index);
      var v = values[m[1]] == null ? '' : String(values[m[1]]), p = m[2];
      out += v;
      if (p) {
        var nx = t.charCodeAt(m.index + m[0].length);
        if (p === '이' && nx >= 0xAC00 && nx <= 0xD7A3) out += p;
        else out += v ? T.particle(v, p) : p;
      }
      pos = m.index + m[0].length;
    }
    out += t.slice(pos);
    return out.split(/\s+/).filter(Boolean).join(' ');
  };
  T.kioskSentence = function (template, name, items, omitOne, words, spoken) {
    return T.fill(template, { '이름': name, '품목': T.itemsPhrase(items, omitOne, words, spoken) });
  };
  T.staffSentence = function (tplAmount, tplMemo, name, amount, memo) {
    memo = String(memo || '').trim();
    if (memo) return T.fill(tplMemo, { '이름': name, '메모': memo, '금액': amount });
    return T.fill(tplAmount, { '이름': name, '금액': amount });
  };

  if (typeof module !== 'undefined' && module.exports) { module.exports = T; return; }
  root.XVoiceText = T;

  /* ---------------- 소리 순서 관리 ---------------- */
  var log = root.__mkVoiceLog = root.__mkVoiceLog || [];
  function L(ev, extra) { var o = { ev: ev, t: Date.now() }; Object.keys(extra || {}).forEach(function (k) { o[k] = extra[k]; }); log.push(o); if (log.length > 300) log.shift(); }
  var V = root.XVoice = { cfg: { enabled: true, sound: true, voiceURI: '', rate: 1, volume: 1, lang: 'ko-KR' }, queue: [], busy: false, ctx: null, primed: false, status: 'unknown', listeners: [] };
  var RATES = { slow: 0.8, normal: 1, fast: 1.2 };
  V.rateOf = function (k) { return RATES[k] || +k || 1; };
  V.setConfig = function (c) { Object.keys(c || {}).forEach(function (k) { V.cfg[k] = c[k]; }); };
  function synth() { return root.speechSynthesis || null; }
  V.voices = function () {
    var s = synth(); if (!s || !s.getVoices) return [];
    var want = String(V.cfg.lang || 'ko-KR').slice(0, 2).toLowerCase();
    try { return s.getVoices().filter(function (v) { return String(v.lang || '').replace('_', '-').toLowerCase().indexOf(want) === 0; }); } catch (e) { return []; }
  };
  V.waitVoices = function (ms) {
    return new Promise(function (res) {
      var s = synth(); if (!s) { res([]); return; }
      if (V.voices().length) { res(V.voices()); return; }
      var done = false, h = function () { if (done) return; done = true; res(V.voices()); };
      try { s.addEventListener && s.addEventListener('voiceschanged', h); } catch (e) { /* 무시 */ }
      setTimeout(h, ms || 1200);
    });
  };
  V.pickVoice = function () {
    var vs = V.voices();
    if (!vs.length) return null;
    return vs.filter(function (v) { return v.voiceURI === V.cfg.voiceURI; })[0] || vs.filter(function (v) { return v.localService; })[0] || vs[0];
  };
  V.onStatus = function (f) { V.listeners.push(f); };
  function setStatus(s) { if (V.status === s) return; V.status = s; V.listeners.forEach(function (f) { try { f(s); } catch (e) { /* 무시 */ } }); }
  V.unlock = function () {   // 화면을 누른 순간에만 부른다(아이폰·아이패드 소리 정책)
    try {
      var AC = root.AudioContext || root.webkitAudioContext;
      if (AC) {
        if (!V.ctx) V.ctx = new AC();
        if (V.ctx.state === 'suspended' && V.ctx.resume) V.ctx.resume();
        var o = V.ctx.createOscillator(), g = V.ctx.createGain(); g.gain.value = 0.0001; o.connect(g); g.connect(V.ctx.destination); o.start(); o.stop(V.ctx.currentTime + 0.02);
      }
    } catch (e) { /* 미지원 */ }
    var s = synth();
    if (s && !V.primed && root.SpeechSynthesisUtterance) {
      try { var u = new root.SpeechSynthesisUtterance(' '); u.volume = 0; u.lang = V.cfg.lang; s.speak(u); V.primed = true; L('prime'); } catch (e) { /* 막힘 */ }
    }
  };
  V.ding = function () {
    var played = false;
    if (V.cfg.sound !== false) {
      try {
        var c = V.ctx;
        if (c && c.state !== 'closed') {
          var t0 = c.currentTime;
          [[988, 0], [784, 0.28]].forEach(function (n) {
            var o = c.createOscillator(), g = c.createGain();
            o.type = 'sine'; o.frequency.value = n[0];
            g.gain.setValueAtTime(0.0001, t0 + n[1]); g.gain.exponentialRampToValueAtTime(0.4 * (+V.cfg.volume || 1), t0 + n[1] + 0.02);
            g.gain.exponentialRampToValueAtTime(0.0001, t0 + n[1] + 0.45);
            o.connect(g); g.connect(c.destination); o.start(t0 + n[1]); o.stop(t0 + n[1] + 0.5);
          });
          played = c.state === 'running';
        }
      } catch (e) { played = false; }
    }
    L('ding', { played: played });
    return played;
  };
  function speakOne(text) {
    return new Promise(function (res) {
      var s = synth();
      if (!V.cfg.enabled) { L('fallback', { text: text, reason: 'off' }); res('off'); return; }
      if (!s || !root.SpeechSynthesisUtterance) { setStatus('none'); L('fallback', { text: text, reason: 'no_speech' }); res('fallback'); return; }
      var v = V.pickVoice();
      if (!v) { setStatus('none'); L('fallback', { text: text, reason: 'no_korean_voice' }); res('fallback'); return; }
      var u, finished = false, guard;
      function end(kind, reason) {
        if (finished) return; finished = true; clearTimeout(guard);
        if (kind === 'error') { setStatus('blocked'); L('fallback', { text: text, reason: reason || 'error' }); res('fallback'); return; }
        setStatus('ok'); L('end', { text: text }); res('spoken');
      }
      try {
        u = new root.SpeechSynthesisUtterance(text);
        u.voice = v; u.lang = v.lang || V.cfg.lang; u.rate = +V.cfg.rate || 1; u.volume = Math.max(0, Math.min(1, +V.cfg.volume || 1));
        u.onend = function () { end('end'); };
        u.onerror = function (e) { end('error', (e && e.error) || 'error'); };
        L('speak', { text: text, voice: v.name || v.voiceURI || '' });
        s.speak(u);
        guard = setTimeout(function () { end('end'); }, Math.min(15000, 2500 + text.length * 250));   // onend 가 오지 않는 기기 대비
      } catch (e) { end('error', 'exception'); }
    });
  }
  /* 안내 1건: 딩동 → (0.7초) → 음성. 반환 Promise(결과: spoken | fallback | off). 앞 안내가 끝날 때까지 기다린다. */
  V.announce = function (text) {
    return new Promise(function (res) {
      V.queue.push({ text: String(text || ''), res: res });
      L('queued', { text: String(text || ''), n: V.queue.length });
      pump();
    });
  };
  function pump() {
    if (V.busy || !V.queue.length) return;
    V.busy = true;
    var it = V.queue.shift();
    V.ding();
    setTimeout(function () {
      speakOne(it.text).then(function (r) {
        V.busy = false; it.res(r); setTimeout(pump, 150);
      });
    }, 700);
  }
  V.test = function (text) { V.unlock(); return V.announce(text); };
})(typeof window !== 'undefined' ? window : this);
