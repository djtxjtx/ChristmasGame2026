// legacy game.js 를 Node 에서 그대로 실행하는 최소 DOM·Canvas 흉내 (동등성 테스트 전용).
//
//  * legacy_python/games/<모듈>/game.js 원본을 고치지 않고 불러 XmasGame.define(factory) 를 받는다.
//  * Math.random 은 호출한 함수 이름으로 두 갈래로 나눈다:
//      - 게임 규칙 난수(logicFns 에 있는 함수, 또는 factory 본문) → mulberry32(seed)  ← Dart 쪽에도 같은 수열을 넣는다
//      - 그 밖(배경 별·눈송이·파티클·흔들림 등 그림 전용) → 별도 수열 (결과에 영향 없음)
//  * 프레임 dt 는 dtSeq(dtSeed) 로 정해진 수열(Dart 테스트도 같은 식), ctx.elapsed() = dt 누적.
//  * 한 프레임 순서: elapsed += dt → (봇) 입력 이벤트 → ctx.loop 콜백(dt). Dart 재생도 같은 순서.
//  * 봇(policy)은 게임의 debug=1 읽기 전용 정보(window.__xxxDebug)만 보고 입력을 정한다.
//    실제로 보낸 입력은 events 로 기록 → Dart 쪽이 같은 입력을 재생해 결과·진행 기록(trace)을 비교한다.
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
export const legacyRoot = path.resolve(here, '../../../legacy_python');

/** mulberry32 (spot_diff game.js 와 같은 식). Dart 사본: test/equivalence/equiv_util.dart */
export function mulberry32(a) {
  return function () {
    a |= 0; a = a + 0x6D2B79F5 | 0;
    let t = Math.imul(a ^ a >>> 15, 1 | a);
    t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
    return ((t ^ t >>> 14) >>> 0) / 4294967296;
  };
}

/** 프레임 dt 수열: 대체로 60fps, 가끔 느린 프레임(최대 0.05초로 자름 — legacy framework 와 같음). Dart 사본과 같은 식. */
export function dtSeq(seed) {
  const r = mulberry32(seed);
  return function () {
    const u = r();
    const raw = u < 0.03 ? 0.03 + u * 2 : 1 / 60 + (u - 0.5) * 0.008;
    return Math.min(0.05, raw);
  };
}

// ---------------------------------------------------------------- DOM 흉내
class ClassList {
  constructor(el) { this.el = el; }
  _get() { return (this.el.className || '').split(/\s+/).filter(Boolean); }
  add(...c) { const s = new Set(this._get()); c.forEach((x) => s.add(x)); this.el.className = [...s].join(' '); }
  remove(...c) { this.el.className = this._get().filter((x) => !c.includes(x)).join(' '); }
  toggle(c, on) { const has = this.contains(c); const want = on === undefined ? !has : !!on; if (want) this.add(c); else this.remove(c); return want; }
  contains(c) { return this._get().includes(c); }
}

function ctx2d() {
  const store = {};
  const special = {
    measureText: (t) => ({ width: String(t).length * 9 }),
    createLinearGradient: () => ({ addColorStop() {} }),
    createRadialGradient: () => ({ addColorStop() {} }),
    getImageData: () => ({ data: [0, 0, 0, 0] }),
  };
  return new Proxy(store, {
    get(t, p) { if (p in special) return special[p]; if (p in t) return t[p]; return () => {}; },
    set(t, p, v) { t[p] = v; return true; },
  });
}

class El {
  constructor(tag, env) {
    this.tagName = String(tag).toUpperCase();
    this.env = env;
    this.style = {};
    this.className = '';
    this.classList = new ClassList(this);
    this.children = [];
    this.parentNode = null;
    this.attrs = {};
    this.listeners = {};
    this.textContent = '';
    this.hidden = false;
    this.disabled = false;
    this.width = 0; this.height = 0;
    this._ctx = null;
  }
  appendChild(c) { c.parentNode = this; this.children.push(c); return c; }
  remove() { if (this.parentNode) { const a = this.parentNode.children; const i = a.indexOf(this); if (i >= 0) a.splice(i, 1); this.parentNode = null; } }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
  addEventListener(ev, fn) { (this.listeners[ev] = this.listeners[ev] || []).push(fn); }
  removeEventListener(ev, fn) { const a = this.listeners[ev] || []; const i = a.indexOf(fn); if (i >= 0) a.splice(i, 1); }
  dispatch(ev, e) { (this.listeners[ev] || []).slice().forEach((fn) => fn(e)); }
  getContext() { return this._ctx || (this._ctx = ctx2d()); }
  get clientWidth() { return this.env.W; }
  get clientHeight() { return this.env.H; }
  getBoundingClientRect() { return { left: 0, top: 0, width: this.env.W, height: this.env.H, right: this.env.W, bottom: this.env.H }; }
  setPointerCapture() {}
  releasePointerCapture() {}
  closest(sel) {
    const cls = sel.replace(/^\./, '');
    for (let e = this; e; e = e.parentNode) if (e.classList && e.classList.contains(cls)) return e;
    return null;
  }
  querySelectorAll(sel) {
    const cls = sel.replace(/^\./, ''), out = [];
    const walk = (e) => { e.children.forEach((c) => { if (c.classList.contains(cls)) out.push(c); walk(c); }); };
    walk(this);
    return out;
  }
}

/** 포인터 이벤트 객체 */
export function ptr(target, x, y, id = 1, extra = {}) {
  return { clientX: x, clientY: y, pointerId: id, isPrimary: id === 1, target, currentTarget: target, preventDefault() {}, ...extra };
}

/**
 * legacy 게임 한 판을 끝까지 돌린다.
 * @param o.module, o.settings, o.level, o.mode, o.seed(규칙 난수), o.dtSeed, o.W, o.H, o.lowFx
 * @param o.logicFns  규칙 난수를 쓰는 함수 이름 목록 (그 밖의 Math.random 은 그림 전용)
 * @param o.policy(api) 매 프레임 불림 → api.debug() 로 상태를 보고 api.emit(...) 로 입력
 * @param o.trace(api)  traceEvery 프레임마다 진행 기록 한 줄
 */
export function runLegacy(o) {
  const src = fs.readFileSync(path.join(legacyRoot, 'games', o.module, 'game.js'), 'utf8');
  const env = { W: o.W, H: o.H };
  const logicRand = mulberry32(o.seed);
  const fxRand = mulberry32((o.seed ^ 0x5bd1e995) >>> 0);
  const logicFns = new Set(o.logicFns || []);
  let inFactory = false;
  const origRandom = Math.random;
  const counts = { logic: 0, fx: 0 };
  Math.random = function rand() {
    if (inFactory) { counts.logic++; return logicRand(); }
    const line = (new Error().stack.split('\n')[2] || '').trim();
    const m = /^at (?:Object\.)?([A-Za-z0-9_$]+) /.exec(line);
    if (m && logicFns.has(m[1])) { counts.logic++; return logicRand(); }
    counts.fx++;
    return fxRand();
  };
  const origNow = Date.now;
  Date.now = () => 1734000000000; // spot_diff 시드 계산용 (Math.random 과 XOR)

  let factory = null;
  const window = {
    devicePixelRatio: 1,
    addEventListener() {}, removeEventListener() {},
  };
  const document = { createElement: (t) => new El(t, env) };
  const sandbox = {
    XmasGame: { define(f) { factory = f; } },
    window, document, location: { search: '?debug=1' }, navigator: { vibrate() { return true; } },
    Math, Date, JSON, Object, Array, Number, String, Set, Map, console, Infinity, NaN, isNaN, parseInt, parseFloat,
  };
  sandbox.window.document = document;
  vm.createContext(sandbox);
  vm.runInContext(src, sandbox, { filename: o.module + '.js' });

  const root = new El('div', env);
  let elapsed = 0, completed = false, completeFrame = -1;
  const loops = [];
  const swipes = [];
  const hudLog = [];
  const ctx = {
    root, settings: o.settings, difficulty: o.level, level: o.level,
    levelNum: parseInt(o.level.replace('lv', ''), 10), mode: o.mode,
    bigTouch: o.level === 'lv1' || o.mode === 'assist', lowFx: !!o.lowFx, preview: true, gameId: 'g1',
    get width() { return env.W; }, get height() { return env.H; },
    asset: (p) => p,
    elapsed: () => elapsed,
    loop(fn) { loops.push(fn); return () => { const i = loops.indexOf(fn); if (i >= 0) loops.splice(i, 1); }; },
    onResize() {},
    hud(h) { hudLog.push(h); },
    vibrate() {},
    onSwipe(el, cb, minDist) { swipes.push({ el, cb, minDist }); return () => {}; },
    complete() { if (!completed) { completed = true; } },
    isPaused: () => false,
  };
  let mod;
  try {
    inFactory = true;
    mod = factory(ctx) || {};
    inFactory = false;
    mod.load && mod.load();
    mod.start && mod.start();
    const dt = dtSeq(o.dtSeed);
    const events = [], trace = [];
    const api = {
      frame: 0, root, env, swipes, elapsed: () => elapsed,
      debug: o.debug,
      emit(ev, apply) { events.push([api.frame, ...ev]); apply(); },
    };
    const maxFrames = o.maxFrames || 20000;
    for (let f = 0; f < maxFrames && !completed; f++) {
      api.frame = f;
      const d = dt();
      elapsed += d;
      o.policy(api, sandbox.window);
      for (const fn of loops.slice()) { fn(d); if (completed) break; }
      if (completed) completeFrame = f;
      if (o.trace && (f % (o.traceEvery || 30) === 0 || completed)) trace.push([f, ...o.trace(api, sandbox.window)]);
    }
    if (!completed) throw new Error('game did not complete');
    mod.end && mod.end();
    const result = mod.submit ? mod.submit() : {};
    const extra = o.extra ? o.extra(api, sandbox.window) : undefined;
    mod.destroy && mod.destroy();
    return { events, trace, completeFrame, elapsed, result, randomCalls: counts, extra, hudLast: hudLog[hudLog.length - 1] };
  } finally {
    Math.random = origRandom;
    Date.now = origNow;
  }
}

/** 서버(legacy python) 설정값: {lv: {mode: settings}} */
export function serverSettings(module) {
  return JSON.parse(execFileSync('python3', [path.join(here, 'pyserver.py'), 'settings', module], { encoding: 'utf8' }));
}

/** 서버(legacy python) validate_result */
export function serverValidate(module, items) {
  return JSON.parse(execFileSync('python3', [path.join(here, 'pyserver.py'), 'validate', module], { input: JSON.stringify(items), encoding: 'utf8' }));
}

export const LEVELS = ['lv1', 'lv2', 'lv3', 'lv4', 'lv5', 'lv6'];
export const MODES = ['normal', 'assist', 'challenge'];
/** 화면 크기(게임 영역): 휴대폰 폭 몇 가지를 돌아가며 */
export const SIZES = [[320, 470], [360, 600], [430, 780], [390, 650]];

/** 준비 시간(카운트다운 3초)을 더한 서버 측 활동 시간 */
export const READY_SEC = 3;

/** 모든 단계×모드×시드 조합을 돌려 fixtures JSON 으로 저장 */
export function generateFixtures({ module, outFile, seeds = [1, 2], runOne }) {
  const all = serverSettings(module);
  const runs = [];
  let k = 0;
  for (const level of LEVELS) for (const mode of MODES) for (const seed of seeds) {
    const [W, H] = SIZES[k++ % SIZES.length];
    const settings = all[level][mode];
    const lowFx = k % 3 === 0;
    const dtSeed = (seed * 7919 + k) >>> 0;
    const r = runOne({ module, level, mode, seed: seed * 1000 + k, dtSeed, W, H, settings, lowFx, variant: seed });
    runs.push({ level, mode, seed: seed * 1000 + k, dtSeed, W, H, lowFx, variant: seed, settings, ...r });
  }
  const verdicts = serverValidate(module, runs.map((r) => ({ settings: r.settings, result: r.result, active_sec: r.elapsed + READY_SEC })));
  runs.forEach((r, i) => { r.server = { ok: verdicts[i][0], reason: verdicts[i][1], active_sec: r.elapsed + READY_SEC }; });
  fs.mkdirSync(path.dirname(outFile), { recursive: true });
  fs.writeFileSync(outFile, JSON.stringify({ module, generated_by: 'tool/legacy_equiv + legacy game.js', runs }) + '\n');
  const bad = runs.filter((r) => !r.server.ok);
  console.log(`${module}: ${runs.length} runs → ${outFile}`);
  for (const r of runs) console.log(`  ${r.level} ${r.mode.padEnd(9)} seed=${r.seed} ${r.W}x${r.H} frames=${r.completeFrame} t=${r.elapsed.toFixed(2)} ${JSON.stringify(r.result)} server=${r.server.ok ? 'ok' : r.server.reason}`);
  if (bad.length) console.log(`  !! ${bad.length} runs rejected by server rules`);
  return runs;
}
