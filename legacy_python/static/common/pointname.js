/* v4.6.0 포인트 이름 — 학생·산타 마켓·담당 선생님·랭킹 화면에서 보이는 '코인' 글자를 관리자 설정 이름(기본 "포인트")으로 바꿔 보인다.
 * 서버가 <html data-point-name="포인트"> 를 붙이고, 설정 이름이 '코인'이 아닐 때만 이 스크립트를 넣는다.
 * DB·코드·API 값(coins …)은 바꾸지 않는다. 글자 노드(textContent)·placeholder·aria-label·title·문서 제목만 바꾼다.
 * 받침에 맞춰 조사를 고친다(코인이→포인트가, 코인을→포인트를 …). 입력칸의 값·script·style 은 건드리지 않는다. */
(function () {
  'use strict';
  if (window.XPointName) return;
  var root = document.documentElement;
  var NAME = (root.getAttribute('data-point-name') || '').trim();
  if (!NAME || NAME === '코인' || NAME.indexOf('코인') >= 0) return;

  function batchim(word) {
    var ch = word.charCodeAt(word.length - 1);
    if (ch >= 0xAC00 && ch <= 0xD7A3) return (ch - 0xAC00) % 28 !== 0;
    return /[0-9lmnLMN]$/.test(word);   // 숫자·영문은 대략(1·3·6·7·8·0, l·m·n 받침 소리)
  }
  var HAS = batchim(NAME);
  // '코인' 다음 조사(긴 것부터). 받침 없는 이름이면 바꾼다.
  var MAP = { '이에요': '예요', '이었': '였', '이랑': '랑', '이나': '나', '으로': '로', '이': '가', '을': '를', '은': '는', '과': '와' };
  var RE = /코인(이에요|이었|이랑|이나|으로|이|을|은|과)?/g;

  function fix(s) {
    if (!s || s.indexOf('코인') < 0) return s;
    return s.replace(RE, function (_m, j) {
      if (!j) return NAME;
      return NAME + (HAS ? j : MAP[j]);
    });
  }
  var SKIP = { SCRIPT: 1, STYLE: 1, TEXTAREA: 1, NOSCRIPT: 1 };
  var ATTRS = ['placeholder', 'aria-label', 'title', 'alt'];

  function fixEl(el) {
    if (!el || el.nodeType !== 1 || SKIP[el.tagName]) return;
    for (var i = 0; i < ATTRS.length; i++) {
      var v = el.getAttribute(ATTRS[i]);
      if (v && v.indexOf('코인') >= 0) el.setAttribute(ATTRS[i], fix(v));
    }
  }
  function walk(node) {
    if (!node) return;
    if (node.nodeType === 3) {
      var p = node.parentNode;
      if (p && SKIP[p.nodeName]) return;
      var v = node.nodeValue;
      if (v && v.indexOf('코인') >= 0) node.nodeValue = fix(v);
      return;
    }
    if (node.nodeType !== 1 || SKIP[node.tagName]) return;
    fixEl(node);
    var all = node.querySelectorAll ? node.querySelectorAll('[placeholder],[aria-label],[title],[alt]') : [];
    for (var i = 0; i < all.length; i++) fixEl(all[i]);
    var tw = document.createTreeWalker(node, 4 /* SHOW_TEXT */, null);
    var n, list = [];
    while ((n = tw.nextNode())) if (n.nodeValue && n.nodeValue.indexOf('코인') >= 0) list.push(n);
    for (var k = 0; k < list.length; k++) {
      var pp = list[k].parentNode;
      if (pp && SKIP[pp.nodeName]) continue;
      list[k].nodeValue = fix(list[k].nodeValue);
    }
  }
  function run() {
    if (document.title.indexOf('코인') >= 0) document.title = fix(document.title);
    walk(document.body);
  }
  window.XPointName = { name: NAME, fix: fix, run: run };
  run();
  if (window.MutationObserver) {
    new MutationObserver(function (muts) {
      for (var i = 0; i < muts.length; i++) {
        var m = muts[i];
        if (m.type === 'characterData') walk(m.target);
        else if (m.type === 'attributes') fixEl(m.target);
        else for (var j = 0; j < m.addedNodes.length; j++) walk(m.addedNodes[j]);
      }
      if (document.title.indexOf('코인') >= 0) document.title = fix(document.title);
    }).observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  }
})();
