/* v3.8 NFC 태그 등록 간소화 — 관리자 화면 패널 (admin.js 보다 먼저 불러오고, 호출 시점에 window.XAdmin 도우미를 쓴다).
   - NFC 태그 관리: [📱 휴대폰으로 태그 등록하기] → 큰 등록 도우미 QR(/setup/<토큰>, 30분, 휴대폰 1대), [새로 만들기],
     진행률 "12개 중 7개 확인됨"(3초마다 새로 고침), 태그 기록 순서표 인쇄, 업체 기록 주문용 CSV, 자주 쓰는 설치 장소.
   - 대시보드: 서버 주소가 바뀌어 다시 기록해야 하는 태그 수 경고.
   '확인됨'은 등록 도우미 휴대폰(또는 관리자 휴대폰)으로 태그를 실제로 찍었을 때만 서버가 기록한다. 글자는 textContent 로만. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  function fmt(t) {
    if (!t) return '-';
    var d = new Date(t * 1000);
    return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' });
  }
  function progText(p) {
    if (!p) return '';
    return p.total + '개 중 ' + p.verified + '개 확인됨' + (p.total ? ' (' + Math.round(100 * p.verified / p.total) + '%)' : '');
  }

  function tagsPanel(main, every) {
    var h = A().h, add = A().add, api = A().api, result = A().result;
    var panel = h('div', { cls: 'panel', id: 'tagsetup-panel' });
    main.appendChild(panel);
    var progEl = h('div', { id: 'ts-progress', style: 'font-size:22px;font-weight:bold;margin:6px 0' });
    var rewriteEl = h('div', { id: 'ts-rewrite' });
    var qrBox = h('div', { id: 'ts-qr' });
    var tokInfo = h('div', { id: 'ts-token', cls: 'small' });
    var shownToken = null;

    var nfcEl = h('div', { id: 'ts-nfc-mode' });
    function drawStatus(d) {
      progEl.textContent = '📊 ' + progText(d.progress);
      nfcEl.textContent = '';   // v4.6.4 NFC 등록 담당이 있으면 이 QR 방식은 "이전 방식"
      if (d.nfc_mode) add(nfcEl, h('div', { cls: 'note' }, h('b', {}, '📡 NFC 등록 담당 선생님이 등록되어 있어요. '), d.nfc_mode_msg + ' 아래 등록 도우미 QR 은 이전 방식이라 지금은 쓰지 않습니다.'));
      bigBtn.disabled = renewBtn.disabled = !!d.nfc_mode;
      rewriteEl.textContent = '';
      if (d.progress.rewrite) add(rewriteEl, h('div', { cls: 'note red' }, '⚠️ 태그 ' + d.progress.rewrite + '개 재기록 필요 — 서버 주소가 ' + d.base_url + ' 로 바뀌었습니다. 등록 도우미의 [재기록 필요만 보기]로 다시 기록하세요.'));
      var t = d.token;
      var key = t ? t.url : null;
      if (key !== shownToken) {   // QR 은 토큰이 바뀔 때만 다시 그린다(깜빡임 방지)
        shownToken = key;
        qrBox.textContent = '';
        if (t) add(qrBox, h('img', { src: '/api/admin/tag_setup/qr.png?t=' + Date.now(), alt: '등록 도우미 QR', id: 'ts-qr-img',
          style: 'width:280px;height:280px;image-rendering:pixelated;border:6px solid #fff;background:#fff' }));
      }
      tokInfo.textContent = '';
      if (!t) {
        add(tokInfo, h('span', { cls: 'muted' }, '등록 도우미 QR 이 없습니다(만료되었거나 끝냄). 위 버튼을 누르면 새로 만듭니다.'));
        return;
      }
      add(tokInfo, [
        h('div', {}, t.bound ? h('b', { style: 'color:#0a7d3b' }, '✅ 휴대폰 연결됨 (' + fmt(t.bound_at) + ')') : h('b', { style: 'color:#b36b00' }, '⏳ 아직 휴대폰이 연결되지 않았어요 — QR 을 휴대폰 카메라로 찍으세요')),
        h('div', {}, '만료: ' + fmt(t.expires_at) + ' (만든 때부터 30분 동안만 유효)'),
        t.expected ? h('div', {}, '휴대폰이 기다리는 태그: ' + t.expected) : null,
        h('div', { cls: 'muted' }, '이 QR 은 처음 연 휴대폰 1대만 쓸 수 있습니다. 다른 휴대폰으로 바꾸려면 [새로 만들기]를 누르세요(예전 QR·휴대폰 연결은 바로 무효).')]);
    }
    function load() { return api('GET', '/api/admin/tag_setup/status').then(function (d) { if (d && d.ok) drawStatus(d); return d; }); }

    var bigBtn = h('button', { cls: 'primary', id: 'ts-start', style: 'font-size:20px;padding:14px 22px', onclick: function () {
      if (shownToken && !confirm('새 등록 도우미 QR 을 만들까요? 지금 연결된 휴대폰은 바로 끊깁니다.')) return;
      api('POST', '/api/admin/tag_setup/new', {}).then(function (d) { if (d && d.ok) { shownToken = null; drawStatus(d); } else result(d); });
    } }, '📱 휴대폰으로 태그 등록하기');
    var renewBtn = h('button', { id: 'ts-renew', onclick: function () {
      api('POST', '/api/admin/tag_setup/new', {}).then(function (d) { if (d && d.ok) { shownToken = null; drawStatus(d); } else result(d); });
    } }, '새로 만들기');
    var stopBtn = h('button', { onclick: function () {
      if (!confirm('등록 도우미를 끝낼까요? 연결된 휴대폰은 다시 학생 휴대폰처럼 동작합니다.')) return;
      api('POST', '/api/admin/tag_setup/stop', {}).then(function (d) { if (d && d.ok) { shownToken = null; drawStatus(d); } });
    } }, '도우미 끝내기');

    var presetIn = h('input', { type: 'text', id: 'ts-presets', style: 'width:min(520px,100%)', placeholder: '예: 2층 라운지, 3층 강의실' });
    var presetSave = h('button', { onclick: function () {
      api('POST', '/api/admin/tag_setup/presets', { presets: presetIn.value }).then(function (r) { if (result(r, '자주 쓰는 설치 장소를 저장했습니다.')) presetIn.value = r.presets.join(', '); });
    } }, '저장');

    add(panel, [
      h('h3', {}, '📱 휴대폰 한 대로 태그 등록하기'),
      nfcEl,
      h('p', { cls: 'small' }, '① 아래 큰 버튼 → ② 휴대폰 카메라로 QR 찍기 → ③ 휴대폰에서 [URL 복사] → NFC Tools 에서 쓰기 → ④ 같은 휴대폰으로 태그를 다시 찍으면 "확인됨" + 설치 장소 입력. 태그를 실제로 찍어야만 확인됨이 됩니다. 자세한 방법: docs/NFC_태그_기록_방법_설명서.md'),
      h('div', { cls: 'row' }, bigBtn, renewBtn, stopBtn),
      h('div', { cls: 'row', style: 'align-items:flex-start;gap:16px;margin-top:8px' }, qrBox, h('div', { style: 'flex:1;min-width:240px' }, progEl, tokInfo)),
      rewriteEl,
      h('div', { cls: 'row', style: 'margin-top:8px' },
        h('a', { cls: 'btn', href: '/admin/print/tag_order', target: '_blank', id: 'ts-print' }, '🖨 태그 기록 순서표 인쇄 (번호 스티커 포함)'),
        h('a', { cls: 'btn', href: '/api/admin/tags/order.csv', id: 'ts-order-csv' }, '📦 업체 기록 주문용 파일 내보내기'),
        h('a', { cls: 'btn', href: '/api/admin/tags/vendor.xlsx', id: 'ts-vendor-xlsx' }, '📑 태그 업체용 주소 목록 저장 (엑셀)')),
      h('p', { cls: 'small muted' }, (document.documentElement.getAttribute('data-cloud') === 'on' ? '' : '업체에 기록을 맡기기 전에 서버 컴퓨터의 IP 를 공유기 DHCP 예약으로 먼저 고정하세요. ') + '업체가 기록해 온 태그도 등록 도우미 휴대폰으로 한 번씩 찍어야 "확인됨"이 됩니다.'),
      h('div', { cls: 'row', style: 'margin-top:6px' }, h('b', {}, '자주 쓰는 설치 장소: '), presetIn, presetSave)]);
    load().then(function (d) { if (d && d.ok) presetIn.value = (d.presets || []).join(', '); });
    if (every) every(3, load);   // 진행률 실시간(3초)
  }

  function dashWarn(box, d) {
    var h = A().h, add = A().add;
    var p = d && d.tag_setup;
    var n = d && d.nfc_tags;   // v4.6.4 "태그 확인 완료 N / 전체" · "문제 태그 N개"
    if (n) add(box, h('div', { cls: 'note' + (n.problems ? ' red' : ''), id: 'dash-nfc' }, h('b', {}, '📡 ' + n.text), ' · ' + n.problems_text));
    if (!p) return;
    if (p.rewrite) add(box, h('div', { cls: 'note red', id: 'dash-tag-rewrite' }, h('b', {}, '🏷 태그 ' + p.rewrite + '개 재기록 필요 '),
      '— 서버 주소(IP·포트)가 태그에 기록된 주소와 다릅니다. NFC 태그 관리 > 휴대폰으로 태그 등록하기 > [재기록 필요만 보기].'));
  }

  window.XTagSetup = { tagsPanel: tagsPanel, dashWarn: dashWarn };
})();
