// 공통 도우미: Flutter Web 의 접근성(semantics) DOM(flt-semantics)으로 화면을 찾고 누른다.
// 앱은 localStorage cg_semantics=1 일 때만 semantics 를 켠다(Env.semanticsRequested).
'use strict';
let playwright;
try { playwright = require('playwright'); } catch (e) { playwright = require('/opt/node-tools/node_modules/playwright'); }

const LOCAL_HOSTS = new Set(['127.0.0.1', 'localhost', '[::1]']);

async function newPhone(browser, width, opts = {}) {
  const ctx = await browser.newContext({
    viewport: { width, height: opts.height || 720 }, isMobile: true, hasTouch: true, deviceScaleFactor: 2,
    locale: 'ko-KR', ...opts.ctx,
  });
  // semantics:false = 실제 휴대폰과 같은 보통 경로(접근성 트리 꺼짐). 기본은 켬(이 폴더의 검사들이 semantics 로 화면을 찾음).
  if (opts.semantics !== false) await ctx.addInitScript(() => { try { localStorage.setItem('cg_semantics', '1'); } catch (e) { } });
  return ctx;
}

/** 페이지의 모든 요청 주소 기록 (네트워크 감사) */
function audit(page, sink) {
  page.on('request', r => {
    const u = new URL(r.url());
    if (u.protocol === 'data:' || u.protocol === 'blob:') return;
    sink.push({ host: u.hostname, url: r.url() });
  });
}
function externalOf(list) { return list.filter(x => !LOCAL_HOSTS.has(x.host)); }

/** semantics 노드 목록: 가장 안쪽 노드 위주 */
async function nodes(page) {
  return page.evaluate(() => {
    const SEM = '[id^="flt-semantic-node-"]';
    const out = [];
    for (const e of document.querySelectorAll(SEM)) {
      const r = e.getBoundingClientRect();
      const own = e.getAttribute('aria-label') || '';
      const childSem = e.querySelector(SEM);
      // 자기 글자만: 자식 semantics 노드(및 그 컨테이너) 밖의 글자
      let text = '';
      for (const c of e.childNodes) {
        if (c.nodeType === 1 && ((c.id || '').startsWith('flt-semantic-node-') || c.tagName === 'FLT-SEMANTICS-CONTAINER' || c.querySelector(SEM))) continue;
        text += c.textContent || '';
      }
      text = text.trim();
      out.push({ id: e.id, label: own, text, role: e.getAttribute('role') || '', x: r.x, y: r.y, w: r.width, h: r.height,
        right: r.right, bottom: r.bottom, leaf: !childSem });
    }
    return out;
  });
}

function matcher(q) {
  if (q instanceof RegExp) return s => q.test(s);
  return s => s === q || s.startsWith(q);
}

async function find(page, q, { role } = {}) {
  const m = matcher(q);
  const all = await nodes(page);
  return all.filter(n => (m(n.label) || m(n.text)) && (!role || n.role === role) && n.w > 0 && n.h > 0);
}

async function waitFor(page, q, { timeout = 15000, role } = {}) {
  const t0 = Date.now();
  while (Date.now() - t0 < timeout) {
    const f = await find(page, q, { role });
    if (f.length) return f[0];
    await page.waitForTimeout(250);
  }
  throw new Error('not found: ' + q);
}

async function exists(page, q, opts) { return (await find(page, q, opts)).length > 0; }

/** 화면 안에 보일 때까지 스크롤(휠)한 뒤 가운데를 누른다. 다른 노드(하단 메뉴 등)에 가려져 있으면 조금 더 스크롤 */
async function tap(page, q, { role, timeout = 15000, nth = 0 } = {}) {
  const vp = page.viewportSize();
  const t0 = Date.now();
  let dir = 1, scrolled = 0, occluded = 0;
  while (Date.now() - t0 < timeout) {
    const n = (await find(page, q, { role }))[nth];
    if (n) {
      const cx = n.x + n.w / 2, cy = n.y + Math.min(n.h, 120) / 2;
      if (cy > 2 && cy < vp.height - 2) {
        await page.waitForTimeout(150);   // 스크롤이 멈췄는지 확인
        const again = (await find(page, q, { role }))[nth];
        if (!again || Math.abs(again.y - n.y) > 1) continue;
        const top = await page.evaluate(([x, y]) => {
          const e = document.elementFromPoint(x, y);
          const s = e && e.closest('[id^="flt-semantic-node-"]');
          return s ? s.id : null;
        }, [cx, cy]);
        if (top === n.id || occluded >= 3) {
          await page.mouse.click(cx, cy);
          await page.waitForTimeout(300);
          return n;
        }
        occluded++;
        await page.mouse.move(vp.width / 2, vp.height / 2);
        await page.mouse.wheel(0, cy > vp.height / 2 ? 200 : -200);
        await page.waitForTimeout(250);
        continue;
      }
      await page.mouse.move(vp.width / 2, vp.height / 2);
      await page.mouse.wheel(0, cy < 0 ? cy - vp.height / 3 : cy - vp.height / 2);
      await page.waitForTimeout(250);
      continue;
    }
    await page.mouse.move(vp.width / 2, vp.height / 2);
    await page.mouse.wheel(0, 400 * dir);
    scrolled += 400 * dir;
    if (scrolled > 6000) dir = -1;
    if (scrolled < -6000) dir = 1;
    await page.waitForTimeout(250);
  }
  if (process.env.E2E_FAIL_SHOT) await page.screenshot({ path: process.env.E2E_FAIL_SHOT }).catch(() => { });
  throw new Error('tap: not found ' + q);
}

async function scrollTop(page) {
  const vp = page.viewportSize();
  await page.mouse.move(vp.width / 2, vp.height / 2);
  for (let i = 0; i < 6; i++) { await page.mouse.wheel(0, -3000); await page.waitForTimeout(80); }
}

const INPUTS = '[id^="flt-semantic-node-"] input, [id^="flt-semantic-node-"] textarea';

/** idx 번째 입력칸이 화면 안에 오도록 휠로 스크롤한 뒤 가운데를 눌러 초점을 준다 */
async function focusInput(page, idx) {
  const vp = page.viewportSize();
  for (let i = 0; i < 40; i++) {
    const r = await page.evaluate(([sel, k]) => {
      const e = document.querySelectorAll(sel)[k];
      if (!e) return null;
      const b = (e.closest('[id^="flt-semantic-node-"]') || e).getBoundingClientRect();
      return { y: b.y, h: b.height, x: b.x, w: b.width };
    }, [INPUTS, idx]);
    if (r) {
      const cy = r.y + Math.min(r.h, 48) / 2;
      if (cy > 8 && cy < vp.height - 8) {
        await page.mouse.click(r.x + Math.min(r.w, 200) / 2, cy);
        await page.waitForTimeout(200);
        return;
      }
      await page.mouse.move(vp.width / 2, vp.height / 2);
      await page.mouse.wheel(0, cy - vp.height / 2);
    } else {
      await page.mouse.move(vp.width / 2, vp.height / 2);
      await page.mouse.wheel(0, 300);
    }
    await page.waitForTimeout(200);
  }
  throw new Error('input not reachable ' + idx);
}

/** 입력칸(semantics <input>) 을 눌러 글자를 넣는다. idx 번째 입력칸 */
async function typeInto(page, idx, text, { ime = false } = {}) {
  await focusInput(page, idx);
  if (ime) await page.keyboard.insertText(text); else await page.keyboard.type(text, { delay: 20 });
  await page.waitForTimeout(150);
}

/** 입력칸 비우기 (Flutter 가 글자를 관리하므로 fill('') 대신 지우기 키) */
async function clearInput(page, idx) {
  await focusInput(page, idx);
  await page.keyboard.press('End');
  for (let i = 0; i < 12; i++) await page.keyboard.press('Backspace');
  await page.waitForTimeout(100);
}

/** 가로 넘침 검사: 문서 폭 + 모든 semantics 노드가 화면 폭 안 */
async function overflow(page) {
  return page.evaluate(() => {
    const SEM = '[id^="flt-semantic-node-"]';
    const w = innerWidth;
    const bad = [];
    for (const e of document.querySelectorAll(SEM)) {
      const r = e.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      // 가로 스크롤 상자(예: 랭킹 탭 줄) 안에서 잘려 보이지 않는 노드는 넘침이 아니다
      let clipped = false;
      for (let a = e.parentElement; a && a.tagName !== 'FLT-SEMANTICS-HOST'; a = a.parentElement) {
        const cs = getComputedStyle(a);
        if (cs.overflowX !== 'visible') { const ar = a.getBoundingClientRect(); if (ar.right <= w + 1 && ar.left >= -1) { clipped = true; break; } }
      }
      if (clipped) continue;
      if (r.right > w + 1 || r.left < -1) bad.push(((e.getAttribute('aria-label') || e.textContent || '').trim().slice(0, 40)) + ' @' + Math.round(r.left) + '..' + Math.round(r.right));
    }
    return { docW: document.documentElement.scrollWidth, w, ok: document.documentElement.scrollWidth <= w && bad.length === 0, bad: bad.slice(0, 5) };
  });
}

/** 해시 화면 이동 (앱 안 라우팅) */
async function go(page, base, hashPath) {
  await page.goto(base + '/#' + hashPath);
  await page.waitForTimeout(600);
}

/** 해시 주소 바뀜까지 기다림 (같은 문서 안 이동은 load 이벤트가 없다) */
async function waitUrl(page, re, timeout = 15000) {
  const t0 = Date.now();
  while (Date.now() - t0 < timeout) {
    if (re.test(page.url())) return page.url();
    await page.waitForTimeout(200);
  }
  if (process.env.E2E_FAIL_SHOT) await page.screenshot({ path: process.env.E2E_FAIL_SHOT }).catch(() => { });
  throw new Error('url timeout ' + re + ' (now ' + page.url() + ')');
}

module.exports = { waitUrl, clearInput, focusInput, INPUTS, playwright, newPhone, audit, externalOf, nodes, find, waitFor, exists, tap, typeInto, overflow, go, scrollTop };
