/* v4.8.0 협찬 아이템 — 관리자 화면 [🎁 협찬 아이템] 탭 (admin.js 보다 먼저 불러오고, 호출 시점에 window.XAdmin 도우미를 쓴다).
   - 아이템 만들기·고치기: 협찬사 연결, 이름·이모지·그림·설명·사용 방법·등급, 미션 성공 시 나올 확률, 전체 수량·1인 최대, 사용 가능, 켜기
   - 학생에게 주기(전체·학년·이름), 사용 기록(사용 번호 확인·사용 취소)
   협찬사 로고·간판 자리(map_top·item_bag 등)는 [협찬·홍보 관리]에서 정한다. 글자는 textContent 로만 넣는다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  var RAR_COLORS = { common: '#8d93a6', rare: '#3d8bfd', epic: '#a64dff', legendary: '#ffb21e' };

  function fmtT(t) { if (!t) return '-'; var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }

  function tab(main) {
    var h = A().h, add = A().add, api = A().api, result = A().result;
    var data = null;
    var wrap = h('div', { id: 'items-tab' });
    main.appendChild(wrap);

    function load() { return api('GET', '/api/admin/sponsor_items').then(function (d) { data = d; render(); }); }

    function thumb(it) {
      if (it.image) return h('img', { src: it.image, alt: '', style: 'width:44px;height:44px;object-fit:contain;image-rendering:auto' });
      return h('span', { style: 'font-size:30px' }, it.emoji || '🎁');
    }
    function rarityTag(it) {
      return h('span', { cls: 'tag', style: 'background:' + (RAR_COLORS[it.rarity] || '#999') + ';color:#fff;font-weight:bold' }, it.rarity_label || it.rarity);
    }

    function render() {
      wrap.textContent = '';
      if (!data || !data.ok) { add(wrap, h('div', { cls: 'note red' }, (data && data.error) || '불러오지 못했습니다.')); return; }
      add(wrap, h('h2', {}, '🎁 협찬 아이템'));
      add(wrap, h('div', { cls: 'note' },
        '협찬 기업의 상품을 학생 휴대폰의 "게임 아이템"으로 보여 줍니다. 학생은 미션에 성공하면 정한 확률로 아이템을 얻고(성공 1번에 최대 1개), ' +
        '[🎒 아이템 가방]에서 협찬사 로고와 함께 모으고, [사용하기]를 누르면 4자리 사용 번호가 나와 부스·선생님께 보여 주고 실제 상품으로 바꿉니다. ' +
        '아이템은 코인·별·랭킹에 영향을 주지 않습니다. 협찬사 로고와 간판 자리(미션 지도 맨 위 메인 간판 등)는 [협찬·홍보 관리]에서 정합니다.'));
      if (!data.sponsors.length) add(wrap, h('div', { cls: 'note red' }, '아직 협찬사가 없습니다. [협찬·홍보 관리]에서 협찬사(이름·로고)를 먼저 추가하면 아이템에 로고가 함께 보입니다. 협찬사 없이도 아이템은 만들 수 있습니다.'));
      add(wrap, h('div', { cls: 'row', style: 'margin:10px 0' }, h('button', { cls: 'primary', onclick: function () { edit(null); } }, '+ 아이템 추가')));

      var p = h('div', { cls: 'panel' });
      var tb = h('tbody');
      data.items.forEach(function (it) {
        tb.appendChild(h('tr', {},
          h('td', {}, thumb(it)),
          h('td', {}, h('b', {}, it.name), h('div', { cls: 'small muted' }, it.description || '')),
          h('td', {}, it.sponsor_name || h('span', { cls: 'muted' }, '-')),
          h('td', {}, rarityTag(it)),
          h('td', { cls: 'num' }, it.drop_pct + '%'),
          h('td', { cls: 'num' }, it.given + (it.total_limit ? ' / ' + it.total_limit : ' / 무제한')),
          h('td', { cls: 'num' }, String(it.used)),
          h('td', {}, h('span', { cls: 'tag ' + (it.active ? 'on' : 'off') }, it.active ? '켜짐' : '꺼짐')),
          h('td', {}, h('div', { cls: 'row' },
            h('button', { onclick: function () { edit(it); } }, '수정'),
            h('button', { onclick: function () { grant(it); } }, '학생에게 주기'),
            h('button', { onclick: function () { toggle(it); } }, it.active ? '끄기' : '켜기')))
        ));
      });
      if (!data.items.length) tb.appendChild(h('tr', {}, h('td', { colspan: 9, cls: 'muted' }, '아직 아이템이 없습니다. [+ 아이템 추가]를 눌러 첫 협찬 아이템을 만들어 보세요.')));
      add(p, h('div', { cls: 'tbl-wrap' }, h('table', {},
        h('thead', {}, h('tr', {}, ['그림', '아이템', '협찬사', '등급', '나올 확률', '나간 수량', '사용', '상태', ''].map(function (x) { return h('th', {}, x); }))), tb)));
      add(wrap, p);

      var u = h('div', { cls: 'panel' });
      add(u, h('h3', {}, '🎫 사용 기록 (최근 200건)'));
      add(u, h('p', { cls: 'small muted' }, '학생이 [사용하기]를 누르면 4자리 사용 번호가 생깁니다. 부스에서 학생 화면의 번호와 이 목록을 비교해 주세요. 잘못 누른 경우 [사용 취소]로 다시 쓸 수 있게 되돌립니다.'));
      var ub = h('tbody');
      (data.uses || []).forEach(function (r) {
        ub.appendChild(h('tr', {}, h('td', {}, fmtT(r.used_at)), h('td', {}, r.student + ' (' + (r.grade || '-') + ')'), h('td', {}, r.item),
          h('td', {}, h('b', { style: 'font-size:18px;letter-spacing:2px' }, r.use_code || '-')),
          h('td', {}, h('button', { onclick: function () {
            if (!confirm(r.student + ' 학생의 "' + r.item + '" 사용을 취소할까요? 학생이 다시 사용할 수 있게 됩니다.')) return;
            api('POST', '/api/admin/sponsor_items/uses/' + r.id + '/undo', {}).then(function (d) { result(d, '사용을 취소했습니다.'); load(); });
          } }, '사용 취소'))));
      });
      if (!(data.uses || []).length) ub.appendChild(h('tr', {}, h('td', { colspan: 5, cls: 'muted' }, '아직 사용한 아이템이 없습니다.')));
      add(u, h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['사용 시각', '학생', '아이템', '사용 번호', ''].map(function (x) { return h('th', {}, x); }))), ub)));
      add(wrap, u);
    }

    function toggle(it) {
      api('POST', '/api/admin/sponsor_items/' + it.id, { active: !it.active }).then(function (d) { result(d, it.active ? '아이템을 껐습니다.' : '아이템을 켰습니다.'); load(); });
    }

    function edit(it) {
      var isNew = !it; it = it || { name: '', emoji: '🎁', description: '', use_text: '', rarity: 'rare', drop_pct: 10, total_limit: 0, per_student: 1, usable: 1, show_locked: 1, active: 0, sponsor_id: null, sort_order: 0 };
      var lim = data.limits;
      function inp(v, max) { var i = h('input', { type: 'text', maxlength: max }); i.value = v || ''; return i; }
      function num(v, lo, hi) { var i = h('input', { type: 'number', min: lo, max: hi }); i.value = v; return i; }
      function chk(v) { return h('input', { type: 'checkbox', checked: !!v }); }
      var f = {
        name: inp(it.name, lim.name), emoji: inp(it.emoji, lim.emoji), description: inp(it.description, lim.description), use_text: inp(it.use_text, lim.use_text),
        drop_pct: num(it.drop_pct, 0, 100), total_limit: num(it.total_limit, 0, 100000), per_student: num(it.per_student, 1, 99), sort_order: num(it.sort_order, -9999, 9999),
        usable: chk(it.usable), show_locked: chk(it.show_locked), active: chk(it.active)
      };
      var sp = h('select', {}, h('option', { value: '' }, '(협찬사 없음)'));
      data.sponsors.forEach(function (s) { sp.appendChild(h('option', { value: String(s.id) }, s.name + (s.archived ? ' (보관)' : s.active ? '' : ' (꺼짐)'))); });
      sp.value = it.sponsor_id ? String(it.sponsor_id) : '';
      var rar = h('select', {});
      Object.keys(data.rarity).forEach(function (k) { rar.appendChild(h('option', { value: k }, data.rarity[k])); });
      rar.value = it.rarity;
      var file = h('input', { type: 'file', accept: 'image/png,image/jpeg,image/webp' });
      var rm = h('input', { type: 'checkbox' });
      var err = h('p', { cls: 'err' });
      var box = h('div', {},
        h('h2', {}, isNew ? '🎁 협찬 아이템 추가' : '🎁 아이템 수정: ' + it.name),
        h('div', { cls: 'form-grid' },
          h('label', {}, '아이템 이름 *', f.name),
          h('label', {}, '협찬사 (로고가 아이템과 함께 보여요)', sp),
          h('label', {}, '등급 (테두리 색)', rar),
          h('label', {}, '이모지 (그림이 없을 때)', f.emoji),
          h('label', {}, '설명 (학생 화면)', f.description),
          h('label', {}, '사용 방법 (예: 1층 부스에서 쿠키 1개로 교환)', f.use_text),
          h('label', {}, '미션 성공 시 나올 확률 % (0 = 선생님이 주기만)', f.drop_pct),
          h('label', {}, '전체 수량 (0 = 제한 없음)', f.total_limit),
          h('label', {}, '학생 1명당 최대 개수', f.per_student),
          h('label', {}, '정렬 순서 (작을수록 앞)', f.sort_order),
          h('label', {}, '아이템 그림 (PNG·JPG·WebP, 5MB 이하, 투명 배경 권장)', file,
            it.image ? h('span', { cls: 'small' }, rm, ' 지금 그림 지우기') : '')
        ),
        h('div', { cls: 'row', style: 'margin:10px 0' },
          h('label', {}, f.usable, ' [사용하기] 가능 (끄면 모으기 아이템)'),
          h('label', {}, f.show_locked, ' 도감에 그림자로 미리 보이기'),
          h('label', {}, f.active, ' 켜기 (학생에게 보이고 나오기 시작)')),
        err,
        h('div', { cls: 'row' },
          h('button', { cls: 'primary', onclick: save }, '저장'),
          h('button', { onclick: function () { document.getElementById('modal').hidden = true; } }, '닫기')));
      var m = document.getElementById('modal'), b = document.getElementById('modal-body');
      b.textContent = ''; b.appendChild(box); m.hidden = false; m.scrollTop = 0;

      function save() {
        var fd = new FormData();
        ['name', 'emoji', 'description', 'use_text', 'drop_pct', 'total_limit', 'per_student', 'sort_order'].forEach(function (k) { fd.append(k, f[k].value); });
        ['usable', 'show_locked', 'active'].forEach(function (k) { fd.append(k, f[k].checked ? '1' : '0'); });
        fd.append('sponsor_id', sp.value || '');
        fd.append('rarity', rar.value);
        if (file.files[0]) fd.append('image', file.files[0]);
        if (rm.checked) fd.append('remove_image', '1');
        api('POST', '/api/admin/sponsor_items' + (isNew ? '' : '/' + it.id), fd, true).then(function (d) {
          if (!d.ok) { err.textContent = d.error || '저장하지 못했습니다.'; return; }
          document.getElementById('modal').hidden = true; result(d, '저장했습니다.'); load();
        });
      }
    }

    function grant(it) {
      var mode = h('select', {}, h('option', { value: 'names' }, '이름으로 (한 줄에 한 명)'), h('option', { value: 'grades' }, '학년으로'), h('option', { value: 'all' }, '모든 학생'));
      var names = h('textarea', { placeholder: '예)\n김산타\n이루돌프', rows: 5 });
      var gbox = h('div', { cls: 'row' });
      var gchecks = (data.grades || []).map(function (g) { var c = h('input', { type: 'checkbox', value: g }); gbox.appendChild(h('label', {}, c, ' ' + g)); return c; });
      if (!gchecks.length) gbox.appendChild(h('span', { cls: 'muted' }, '아직 가입한 학생이 없습니다.'));
      var out = h('p', {});
      function sync() { names.hidden = mode.value !== 'names'; gbox.hidden = mode.value !== 'grades'; }
      mode.onchange = sync;
      var box = h('div', {},
        h('h2', {}, '🎁 학생에게 주기: ' + it.name),
        h('p', { cls: 'small muted' }, '학생 1명당 최대 개수와 전체 수량을 넘으면 건너뜁니다. 학생은 다음에 미션 지도를 열 때 "NEW ITEM!" 화면으로 받습니다.'),
        h('div', { cls: 'row' }, '누구에게: ', mode), names, gbox, out,
        h('div', { cls: 'row' },
          h('button', { cls: 'primary', onclick: function () {
            var body = {};
            if (mode.value === 'all') { if (!confirm('모든 학생에게 "' + it.name + '"을(를) 줄까요?')) return; body.all = true; }
            else if (mode.value === 'grades') body.grades = gchecks.filter(function (c) { return c.checked; }).map(function (c) { return c.value; });
            else body.names = names.value.split(/\n|,/).map(function (s) { return s.trim(); }).filter(Boolean);
            api('POST', '/api/admin/sponsor_items/' + it.id + '/grant', body).then(function (d) {
              if (!d.ok) { out.textContent = '⚠️ ' + (d.error || '주지 못했습니다.'); return; }
              out.textContent = '✅ ' + d.got + '명 받음' + (d.skipped ? ', ' + d.skipped + '명 건너뜀(한도)' : '') + (d.missing && d.missing.length ? ' · 못 찾은 이름: ' + d.missing.join(', ') : '');
              load();
            });
          } }, '주기'),
          h('button', { onclick: function () { document.getElementById('modal').hidden = true; } }, '닫기')));
      sync();
      var m = document.getElementById('modal'), b = document.getElementById('modal-body');
      b.textContent = ''; b.appendChild(box); m.hidden = false; m.scrollTop = 0;
    }

    load();
  }

  window.XItemsAdmin = { tab: tab };
})();
