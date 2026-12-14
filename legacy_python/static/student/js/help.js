/* 도움말 번역(v3.4): 한국어 기본 + 러시아어(ru)·중국어 간체(zh).
 * - 메뉴·버튼·게임 내용은 번역하지 않는다. 도움말만: 그림 카드 아래 작은 번역 줄, 시작 직후 시범 문구, [🔊 설명 듣기], [?] 도움말 시트.
 * - 언어 선택은 기기(localStorage 'xmas_help_lang')에 저장하고, 로그인한 학생은 계정(students.help_lang)에도 저장한다.
 * - 번역이 없으면 한국어를 보여 준다(빈 칸 금지). 모든 글은 textContent 로만 넣는다(HTML 해석 안 함).
 * 이 파일에는 특정 게임 이름·개수가 없다. */
(function () {
  'use strict';
  var XC = window.XC;
  var KEY = 'xmas_help_lang';
  var LANGS = [['ko', '한국어'], ['ru', 'Русский'], ['zh', '中文']];
  var VALID = { ko: 1, ru: 1, zh: 1 };
  var SPEECH_LANG = { ko: 'ko-KR', ru: 'ru-RU', zh: 'zh-CN' };
  var LANG_KO_NAME = { ru: '러시아어', zh: '중국어' };
  // 도움말 창 고정 문구: 한국어 기본값만 코드에 두고, 번역은 서버 데이터(settings.help_texts 의 ui_* 항목)에서 받는다.
  var UI_KO = { title: '도움말', close: '닫기', more: '모든 도움말 보기', careful: '조심!', loadFail: '도움말을 불러오지 못했어요. Wi-Fi를 확인해 주세요.' };
  var uiData = {};   // lang → { ui_title: {text, ko, fallback}, ... }
  function uiText(key, lang) {
    var u = (uiData[lang] || {})['ui_' + key];
    return u && !u.fallback && u.lang === lang ? u.text : '';
  }
  // 화면(상황)별로 보여 줄 핵심 도움말 키
  var CONTEXTS = {
    join: ['signup', 'wifi_keep', 'nfc_tap'],
    login: ['login_required', 'signup', 'wifi_keep'],
    map: ['map_read', 'stars_coins', 'nfc_tap', 'nfc_notification', 'qr_fallback', 'wifi_keep'],
    shop: ['gift_exchange', 'stars_coins'],
    intro: ['stars_coins', 'mission_not_running', 'connection_lost'],
    message: ['mission_not_running', 'login_required', 'connection_lost', 'nfc_tap', 'qr_fallback'],
    pause: ['paused', 'connection_lost'],
    rotate: ['rotate_screen'],
    ending: ['result_save_failed', 'connection_lost', 'wifi_keep'],
    result: ['stars_coins', 'result_save_failed', 'map_read'],
    me: null   // 전체
  };

  function readLocal() { try { var v = localStorage.getItem(KEY); return VALID[v] ? v : null; } catch (e) { return null; } }
  function writeLocal(v) { try { localStorage.setItem(KEY, v); } catch (e) { /* 저장 불가 환경 */ } }
  var cur = readLocal() || 'ko';
  var listeners = [];

  var XH = window.XH = { LANGS: LANGS, CONTEXTS: CONTEXTS };
  XH.lang = function () { return cur; };
  XH.hasLocal = function () { return !!readLocal(); };
  XH.onChange = function (fn) { listeners.push(fn); };
  function fire() {
    listeners.forEach(function (f) { try { f(cur); } catch (e) { console.error(e); } });
    Array.prototype.forEach.call(document.querySelectorAll('.help-lang'), syncSelector);
    document.documentElement.setAttribute('data-hl', cur);
  }
  /* 로그인한 학생 화면(body[data-help-sync])에서만 계정에 저장한다. 가입·로그인 화면·관리자 미리보기는 기기에만 저장
     (가입·로그인 직후 XH.afterLogin 이 계정에 올린다). 불필요한 401 요청을 만들지 않는다. */
  function accountPage() {
    return !!(document.body && document.body.hasAttribute('data-help-sync')) && XC.qs('preview') !== '1';
  }
  /* opts.noAccount: 계정에 저장하지 않음 / opts.silent: 화면 갱신 없음 */
  XH.setLang = function (v, opts) {
    opts = opts || {};
    if (!VALID[v]) v = 'ko';
    cur = v; writeLocal(v);
    var p = (opts.noAccount || !accountPage()) ? Promise.resolve(null) : XC.api('POST', '/api/me/help_lang', { lang: v }).catch(function () { return null; });
    if (!opts.silent) fire();
    return p;
  };

  /* ---------- 그림 카드 번역 줄 ---------- */
  XH.cardText = function (c, lang) {
    lang = lang || cur;
    if (!c || lang === 'ko') return '';
    return String(c['text_' + lang] || '').trim();
  };
  /* parent 에 작은 번역 줄을 붙인다(한국어 선택 또는 번역 없음 → 아무것도 붙이지 않음 = 한국어만). */
  XH.addCardSub = function (parent, c, cls) {
    var t = XH.cardText(c);
    if (!t) return null;
    var el = XC.el('div', cls || 'hc-sub', t);
    el.setAttribute('lang', cur === 'zh' ? 'zh-CN' : cur);
    parent.appendChild(el);
    return el;
  };

  /* ---------- 언어 선택 [🌐 도움말 언어: 한국어 / Русский / 中文] ---------- */
  function syncSelector(box) {
    Array.prototype.forEach.call(box.querySelectorAll('button[data-lang]'), function (b) {
      var on = b.getAttribute('data-lang') === cur;
      b.classList.toggle('on', on);
      b.setAttribute('aria-checked', on ? 'true' : 'false');
    });
  }
  XH.selector = function (opts) {
    opts = opts || {};
    var box = XC.el('div', 'help-lang' + (opts.compact ? ' compact' : '') + (opts.dark ? ' dark' : ''));
    box.setAttribute('role', 'radiogroup');
    box.setAttribute('aria-label', '도움말 언어');
    box.appendChild(XC.el('span', 'help-lang-label', '🌐 도움말 언어'));
    var btns = XC.el('span', 'help-lang-btns');
    LANGS.forEach(function (l) {
      var b = XC.el('button', 'help-lang-btn', l[1]);
      b.type = 'button';
      b.setAttribute('role', 'radio');
      b.setAttribute('data-lang', l[0]);
      b.setAttribute('lang', l[0] === 'zh' ? 'zh-CN' : l[0]);
      b.onclick = function (e) { e.stopPropagation(); if (cur !== l[0]) XH.setLang(l[0]); };
      btns.appendChild(b);
    });
    box.appendChild(btns);
    syncSelector(box);
    return box;
  };

  /* ---------- [?] 도움말 시트 (아래에서 올라오는 판) ---------- */
  var cache = {};
  function fetchHelp(lang) {
    if (cache[lang]) return Promise.resolve(cache[lang]);
    return XC.api('GET', '/api/help?lang=' + encodeURIComponent(lang)).then(function (d) {
      if (!d || !d.ok) throw new Error('help');
      cache[lang] = d; setTimeout(function () { delete cache[lang]; }, 60000);
      uiData[lang] = d.ui || {};
      return d;
    });
  }
  XH.prefetch = function (lang) { return fetchHelp(lang || cur).catch(function () { return null; }); };
  var sheet = null;
  XH.closeSheet = function () {
    if (sheet && sheet.parentNode) sheet.parentNode.removeChild(sheet);
    sheet = null;
    document.removeEventListener('keydown', escClose);
  };
  function escClose(e) { if (e.key === 'Escape') XH.closeSheet(); }
  function uiLine(key) {
    var ko = UI_KO[key], tr = cur !== 'ko' ? uiText(key, cur) : '';
    return tr ? ko + ' · ' + tr : ko;
  }
  XH.openSheet = function (ctxName) {
    XH.closeSheet();
    var showAll = !CONTEXTS[ctxName];
    var back = XC.el('div', 'help-sheet-back');
    back.setAttribute('data-ctx', ctxName || '');
    var panel = XC.el('div', 'help-sheet');
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-modal', 'true');
    panel.setAttribute('aria-label', '도움말');
    var head = XC.el('div', 'help-sheet-head');
    var title = XC.el('h2', 'help-sheet-title', '❓ ' + uiLine('title'));
    var x = XC.el('button', 'help-sheet-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', '닫기');
    x.onclick = XH.closeSheet;
    head.appendChild(title); head.appendChild(x);
    panel.appendChild(head);
    panel.appendChild(XH.selector({ compact: true }));
    var list = XC.el('div', 'help-sheet-list');
    panel.appendChild(list);
    var moreBtn = XC.el('button', 'btn btn-ghost help-more', uiLine('more')); moreBtn.type = 'button';
    moreBtn.onclick = function () { showAll = true; moreBtn.hidden = true; draw(); };
    moreBtn.hidden = showAll;
    panel.appendChild(moreBtn);
    var closeBtn = XC.el('button', 'btn btn-primary btn-block help-close', uiLine('close')); closeBtn.type = 'button';
    closeBtn.onclick = XH.closeSheet;
    panel.appendChild(closeBtn);
    back.appendChild(panel);
    back.addEventListener('click', function (e) { if (e.target === back) XH.closeSheet(); });
    // 시트 안의 터치가 뒤쪽(오버레이·게임)으로 전달되지 않게
    ['click', 'pointerdown', 'touchstart'].forEach(function (t) { panel.addEventListener(t, function (e) { e.stopPropagation(); }); });
    document.body.appendChild(back);
    sheet = back;
    document.addEventListener('keydown', escClose);

    function draw() {
      title.textContent = '❓ ' + uiLine('title');
      moreBtn.textContent = uiLine('more');
      closeBtn.textContent = uiLine('close');
      var lang = cur;
      fetchHelp(lang).then(function (d) {
        if (sheet !== back || lang !== cur) return;
        title.textContent = '❓ ' + uiLine('title');   // 서버의 번역 고정 문구로 다시
        moreBtn.textContent = uiLine('more');
        closeBtn.textContent = uiLine('close');
        list.textContent = '';
        var keys = showAll ? null : CONTEXTS[ctxName];
        var items = d.items || [];
        if (keys) {
          var by = {}; items.forEach(function (it) { by[it.key] = it; });
          items = keys.map(function (k) { return by[k]; }).filter(Boolean);
        }
        items.forEach(function (it) {
          var row = XC.el('div', 'help-item' + (it.fallback ? ' fallback' : ''));
          row.setAttribute('data-key', it.key);
          row.appendChild(XC.el('span', 'help-icon', it.icon || '💡'));
          var txt = XC.el('div', 'help-texts');
          var main = XC.el('p', 'help-main', it.text);
          main.setAttribute('lang', it.lang === 'zh' ? 'zh-CN' : (it.lang || 'ko'));
          txt.appendChild(main);
          if (it.lang !== 'ko' && it.ko) {
            var ko = XC.el('p', 'help-ko', it.ko); ko.setAttribute('lang', 'ko');
            txt.appendChild(ko);
          }
          row.appendChild(txt);
          list.appendChild(row);
        });
      }).catch(function () {
        if (sheet !== back) return;
        list.textContent = '';
        list.appendChild(XC.el('p', 'help-main', UI_KO.loadFail));
      });
    }
    back._draw = draw;
    draw();
    return back;
  };
  XH.onChange(function () { if (sheet && sheet._draw) sheet._draw(); });

  XH.helpButton = function (ctxName, cls) {
    var b = XC.el('button', 'help-q' + (cls ? ' ' + cls : ''), '?');
    b.type = 'button';
    b.setAttribute('aria-label', '도움말');
    b.setAttribute('data-help', ctxName);
    bindHelp(b);
    return b;
  };
  function bindHelp(b) {
    if (b._helpBound) return;
    b._helpBound = true;
    b.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); XH.openSheet(b.getAttribute('data-help')); });
  }

  /* ---------- 🔊 설명 듣기 (고른 언어 음성, 없으면 한국어 + 안내) ---------- */
  function voices() { try { return window.speechSynthesis.getVoices() || []; } catch (e) { return []; } }
  function findVoice(list, lang) {
    if (lang === 'zh') {
      return list.filter(function (v) { return /^(zh[-_](CN|Hans)|cmn)/i.test(v.lang || ''); })[0] ||
             list.filter(function (v) { return /^zh/i.test(v.lang || ''); })[0] || null;
    }
    var re = new RegExp('^' + lang, 'i');
    return list.filter(function (v) { return re.test(v.lang || ''); })[0] || null;
  }
  XH.findVoice = function (lang) { return findVoice(voices(), lang); };
  XH.lastSpeech = null;
  XH.setupSpeech = function (btn, cards, name) {
    function check() {
      var list = voices();
      // 목록을 아직 모르면(빈 목록) 버튼을 보여 둔다. 한국어도, 고른 언어 음성도 없으면 숨긴다.
      btn.hidden = !!(list.length && !findVoice(list, 'ko') && !(cur !== 'ko' && findVoice(list, cur)));
    }
    check();
    try { window.speechSynthesis.addEventListener('voiceschanged', check); } catch (e) { }
    XH.onChange(check);
    // '조심!' 등 번역 고정 문구를 미리 받아 둔다(번역 언어일 때만)
    if (cur !== 'ko') XH.prefetch(cur);
    XH.onChange(function (l) { if (l !== 'ko') XH.prefetch(l); });
    btn.onclick = function () {
      try {
        window.speechSynthesis.cancel();
        var list = voices(), lang = cur, useLang = 'ko', voice = null, text;
        if (lang !== 'ko') {
          var allTr = cards.length && cards.every(function (c) { return !!XH.cardText(c, lang); });
          var v = findVoice(list, lang);
          if (list.length && !v) {
            XC.toast('이 기기에는 ' + LANG_KO_NAME[lang] + ' 음성이 없어요. 한국어로 읽어 줄게요.', 3500);
          } else if (allTr) {
            useLang = lang; voice = v;
          }
        }
        if (useLang === 'ko') {
          voice = findVoice(list, 'ko');
          text = name + '. ' + cards.map(function (c, i) { return (i + 1) + '번. ' + (c.bad ? UI_KO.careful + ' ' : '') + c.text; }).join('. ');
        } else {
          // 번역 언어로 읽을 때는 한국어 게임 이름을 빼고 카드 번역만 읽는다('조심!' 번역은 서버 데이터, 없으면 생략)
          var careful = uiText('careful', useLang);
          text = cards.map(function (c, i) { return (i + 1) + '. ' + (c.bad && careful ? careful + ' ' : '') + XH.cardText(c, useLang); }).join(useLang === 'zh' ? '。' : '. ');
        }
        var u = new SpeechSynthesisUtterance(text);
        u.lang = SPEECH_LANG[useLang]; u.rate = 0.95;
        if (voice) { try { u.voice = voice; } catch (e) { /* 흉내 음성 등 */ } }
        XH.lastSpeech = { lang: u.lang, text: text, chosen: lang, fallback: useLang !== lang };
        window.speechSynthesis.speak(u);
      } catch (e) { XC.toast('이 휴대폰에서는 소리로 들을 수 없어요'); }
    };
  };

  /* ---------- 계정 동기화 ---------- */
  /* 로그인·가입 직후: 이 기기에서 고른 언어가 있으면 계정에 저장, 없으면 계정 값을 이 기기로 가져온다. */
  XH.afterLogin = function () {
    var local = readLocal();
    var p = local ? XC.api('POST', '/api/me/help_lang', { lang: local })
      : XC.api('GET', '/api/me/help_lang').then(function (d) { if (d && d.ok && VALID[d.help_lang]) { cur = d.help_lang; writeLocal(cur); } return d; });
    return Promise.race([p.catch(function () { return null; }), new Promise(function (r) { setTimeout(r, 1500); })]);
  };
  /* 로그인된 화면: 계정 값이 있고 기기 값이 없으면 계정 값을 쓴다. 기기 값만 있으면 계정에 올린다. */
  XH.syncAccount = function () {
    return XC.api('GET', '/api/me/help_lang').then(function (d) {
      if (!d || !d.ok) return;
      var local = readLocal();
      if (!local && VALID[d.help_lang]) { if (d.help_lang !== cur) { cur = d.help_lang; writeLocal(cur); fire(); } else writeLocal(cur); }
      else if (local && d.help_lang !== local) XC.api('POST', '/api/me/help_lang', { lang: local }).catch(function () { });
    }).catch(function () { });
  };

  /* ---------- 자동 연결: <div data-help-lang> , <button data-help="상황"> ---------- */
  XH.mount = function (root) {
    root = root || document;
    Array.prototype.forEach.call(root.querySelectorAll('[data-help-lang]'), function (box) {
      if (box._helpMounted) return; box._helpMounted = true;
      var mode = box.getAttribute('data-help-lang') || '';
      box.appendChild(XH.selector({ compact: mode.indexOf('compact') >= 0, dark: mode.indexOf('dark') >= 0 }));
    });
    Array.prototype.forEach.call(root.querySelectorAll('button[data-help], a[data-help]'), function (b) {
      if (b.classList.contains('help-lang-btn')) return;
      bindHelp(b);
    });
  };
  document.documentElement.setAttribute('data-hl', cur);
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', function () { XH.mount(); });
  else XH.mount();
  if (document.body) { if (accountPage()) XH.syncAccount(); }
  else document.addEventListener('DOMContentLoaded', function () { if (accountPage()) XH.syncAccount(); });
})();
