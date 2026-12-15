/* v4.5.0 전문가 모드 [🧪 행사 준비] 탭 — 리허설 시작·끝내기, 연습 학생 만들기·로그인 카드 인쇄,
 * 이전 테스트 기록을 연습으로 바꾸기, 연습 기록 지우기, [행사 시작]. (쉬운 관리 모드에는 없음)
 * 지우기·바꾸기는 미리 보기 → 확인 문장 그대로 입력 + 관리자 비밀번호 → 실행. 화면 출력은 textContent 만 쓴다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  function h() { return A().h.apply(null, arguments); }
  function fmt(t) { if (!t) return '-'; return new Date(t * 1000).toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }
  function fromLocal(v) { return v ? new Date(v).getTime() / 1000 : null; }
  function fail(d) { alert((d && d.error) || '실패했습니다.'); }

  /* 확인 문장 + 관리자 비밀번호 입력 묶음 */
  function confirmBox(sentence, btnText, onGo) {
    var t = h('input', { type: 'text', placeholder: sentence, id: 'pr-confirm-' + btnText.length, style: 'min-width:220px' });
    var pw = h('input', { type: 'password', placeholder: '관리자 비밀번호', autocomplete: 'current-password' });
    var go = h('button', { cls: 'danger', onclick: function () {
      if (t.value.trim() !== sentence) { alert('확인 칸에 "' + sentence + '" 를 그대로 입력해 주세요.'); t.focus(); return; }
      if (!pw.value) { alert('관리자 비밀번호를 입력해 주세요.'); pw.focus(); return; }
      go.disabled = true;
      onGo(t.value.trim(), pw.value, function () { go.disabled = false; });
    } }, btnText);
    return h('div', { cls: 'row', style: 'flex-wrap:wrap;gap:8px' },
      h('span', {}, '계속하려면 "', h('b', {}, sentence), '" 를 그대로 입력: '), t, pw, go);
  }

  function tab(main) {
    main.appendChild(h('h2', {}, '🧪 행사 준비'));
    main.appendChild(h('p', { cls: 'small muted' }, '행사 전 순서: ① 이전 테스트 기록을 연습으로 바꾸기 → ② 리허설 시작 → ③ 연습 학생 만들기·카드 인쇄 → ④ 전체 흐름 연습 → ⑤ 리허설 끝내기 → ⑥ 연습 기록 지우기 → ⑦ 행사 시작'));
    var top = h('div', { cls: 'panel', id: 'pr-state' });
    var stu = h('div', { cls: 'panel', id: 'pr-students' });
    var conv = h('div', { cls: 'panel', id: 'pr-convert' });
    var wipe = h('div', { cls: 'panel', id: 'pr-wipe' });
    [top, stu, conv, wipe].forEach(function (x) { main.appendChild(x); });
    function reload() {
      A().api('GET', '/api/admin/practice').then(function (d) {
        if (!d.ok) return;
        drawTop(top, d, reload); drawStudents(stu, d, reload); drawConvert(conv, d, reload); drawWipe(wipe, d, reload);
      });
    }
    reload();
  }

  function drawTop(box, d, reload) {
    var s = d.state;
    box.textContent = '';
    box.appendChild(h('h3', {}, '리허설'));
    box.appendChild(h('p', { id: 'pr-status', cls: s.on ? 'note red' : '' },
      s.on ? '🧪 지금 리허설 중입니다. 새 기록은 모두 연습 기록으로 남습니다(모든 화면 위에 연습 중 띠).' :
        (s.event_started ? '✅ 행사가 시작되었습니다. 리허설은 더 켤 수 없습니다.' : '리허설이 꺼져 있습니다.'),
      ' · 연습 학생 ' + s.practice_students + '명 · 연습 기록 ' + s.practice_records + '건'));
    var row = h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' });
    if (!s.on) {
      row.appendChild(h('button', { id: 'pr-start', disabled: s.event_started ? true : null, onclick: function () {
        if (!confirm('리허설을 시작할까요? 지금부터 생기는 기록은 모두 연습 기록이 됩니다.')) return;
        A().api('POST', '/api/admin/practice/start', {}).then(function (x) { if (A().result(x, '🧪 리허설을 시작했습니다.')) reload(); });
      } }, '🧪 리허설 시작'));
    } else {
      row.appendChild(h('button', { id: 'pr-stop', onclick: function () {
        if (!confirm('리허설을 끝낼까요? 연습 기록은 [연습 기록 지우기]를 누를 때까지 남아 있습니다(랭킹·통계에는 안 나옴).')) return;
        A().api('POST', '/api/admin/practice/stop', {}).then(function (x) { if (A().result(x, '리허설을 끝냈습니다.')) reload(); });
      } }, '리허설 끝내기'));
    }
    row.appendChild(h('button', { id: 'pr-event-start', cls: 'primary', disabled: s.event_started ? true : null, onclick: function () { eventStart(box, reload); } },
      s.event_started ? '행사 시작됨' : '▶ 행사 시작'));
    box.appendChild(row);
    box.appendChild(h('div', { id: 'pr-event-ask' }));
  }

  function eventStart(box, reload, choice, ct, pw, tagsOk) {
    var ask0 = box.querySelector('#pr-event-ask');
    if (!choice && !tagsOk) {   // v4.6.4 행사 전 점검: 확인 안 된 NFC 태그(그래도 시작할 수 있음)
      A().api('GET', '/api/admin/event/precheck').then(function (p) {
        var n = (p && p.unverified_tags) || 0;
        if (!n || p.rehearsal) { eventStart(box, reload, choice, ct, pw, n ? p.message : true); return; }
        ask0.textContent = '';
        ask0.appendChild(h('div', { cls: 'note red', id: 'pr-tag-warn' }, h('b', {}, '📡 ' + p.message), ' — NFC 등록 담당 휴대폰으로 찍어서 확인하지 않은 태그예요. 그래도 시작할 수 있어요.'));
        ask0.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' },
          h('button', { id: 'pr-tag-go', cls: 'primary', onclick: function () { eventStart(box, reload, choice, ct, pw, true); } }, '그래도 시작'),
          h('button', { id: 'pr-tag-cancel', onclick: function () { ask0.textContent = ''; } }, '취소')));
      });
      return;
    }
    A().api('POST', '/api/admin/event/start', { choice: choice, confirm_text: ct, password: pw }).then(function (x) {
      var ask = box.querySelector('#pr-event-ask');
      if (x.need_choice) {
        ask.textContent = '';
        ask.appendChild(h('div', { cls: 'note red', id: 'pr-event-warn' }, h('b', {}, '⚠️ ' + x.message)));
        if (typeof tagsOk === 'string') ask.appendChild(h('div', { cls: 'note red', id: 'pr-tag-warn' }, h('b', {}, '📡 ' + tagsOk), ' (그래도 시작할 수 있어요)'));
        var row = h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' },
          h('button', { id: 'pr-ev-wipe', cls: 'danger', onclick: function () {
            ask.appendChild(h('p', {}, '연습 기록을 지운 뒤 행사를 시작합니다(지우기 직전 자동 백업).'));
            ask.appendChild(confirmBox('연습 기록 지우기', '리허설 끝내고 지우기', function (c, p, done) {
              A().api('POST', '/api/admin/event/start', { choice: 'end_and_wipe', confirm_text: c, password: p }).then(function (y) {
                done();
                if (!y.ok) { fail(y); return; }
                A().toast('✅ 연습 기록을 지우고 행사를 시작했습니다. 백업: ' + y.wipe.backup);
                reload();
              });
            }));
          } }, '리허설 끝내고 지우기'),
          h('button', { id: 'pr-ev-just', onclick: function () {
            if (!confirm('연습 기록을 남긴 채(랭킹·통계에는 안 나옴) 행사를 시작할까요?')) return;
            eventStart(box, reload, 'just');
          } }, '그냥 시작'),
          h('button', { id: 'pr-ev-cancel', onclick: function () { ask.textContent = ''; } }, '취소'));
        ask.appendChild(row);
        return;
      }
      if (!x.ok) { fail(x); return; }
      A().toast('✅ 행사를 시작했습니다.');
      reload();
    });
  }

  function drawStudents(box, d, reload) {
    var s = d.state;
    box.textContent = '';
    box.appendChild(h('h3', {}, '연습 학생'));
    box.appendChild(h('p', { cls: 'small muted' }, '연습 학생은 리허설 중에만 로그인할 수 있고, 평소에는 학생 목록·랭킹·키오스크 검색에 나오지 않습니다. 이름: ' + s.prefix + '01, ' + s.prefix + '02 …'));
    var n = h('input', { type: 'number', min: 1, max: 100, value: s.count, id: 'pr-count', style: 'width:80px' });
    var pin = h('input', { type: 'text', inputmode: 'numeric', value: s.pin, id: 'pr-pin', style: 'width:100px' });
    var bands = h('span', { id: 'pr-bands' });
    (d.bands || []).forEach(function (b) {
      bands.appendChild(h('label', { style: 'margin-right:8px' }, h('input', { type: 'checkbox', value: b.key, checked: true }), ' ' + b.name));
    });
    box.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' }, '인원 ', n, ' 비밀번호(숫자) ', pin, ' 학년대 ', bands,
      h('button', { id: 'pr-make', disabled: s.on ? null : true, onclick: function () {
        var keys = Array.prototype.filter.call(bands.querySelectorAll('input'), function (c) { return c.checked; }).map(function (c) { return c.value; });
        A().api('POST', '/api/admin/practice/students', { count: +n.value, pin: pin.value.trim(), bands: keys }).then(function (x) {
          if (A().result(x, '연습 학생 ' + (x.made || []).length + '명을 만들었습니다.')) reload();
        });
      } }, '연습 학생 만들기')));
    if (!s.on) box.appendChild(h('p', { cls: 'small' }, '연습 학생은 리허설을 시작한 뒤에 만들 수 있습니다.'));
    var list = d.students || [];
    if (list.length) {
      var ids = list.map(function (x) { return x.id; }).join(',');
      box.appendChild(h('p', {}, h('a', { cls: 'btn', id: 'pr-print', href: '/admin/print/login_cards?ids=' + ids, target: '_blank' }, '🖨 연습 학생 로그인 카드 인쇄 (' + list.length + '명)')));
      var tb = h('tbody');
      list.forEach(function (x) { tb.appendChild(h('tr', {}, h('td', {}, x.name), h('td', {}, x.grade), h('td', {}, String(x.coins_earned)))); });
      box.appendChild(h('table', { cls: 'small' }, h('thead', {}, h('tr', {}, h('th', {}, '이름'), h('th', {}, '학년'), h('th', {}, '획득 코인'))), tb));
    }
  }

  function drawConvert(box, d, reload) {
    box.textContent = '';
    box.appendChild(h('h3', {}, '이전 테스트 기록을 연습으로 바꾸기'));
    box.appendChild(h('p', { cls: 'small muted' }, '행사 전에 시험 삼아 남긴 기록을 연습 기록으로 표시합니다(바로 지우지 않음). 범위를 비우면 전체, 학생을 고르지 않으면 모든 학생입니다. 바꾼 뒤 [연습 기록 지우기]로 지웁니다. 관리 기록(감사 로그)은 바꾸지 않습니다.'));
    var f = h('input', { type: 'datetime-local', id: 'pc-from' }), t = h('input', { type: 'datetime-local', id: 'pc-to' });
    var q = h('input', { type: 'text', id: 'pc-q', placeholder: '학생 이름(쉼표로 여러 명, 비우면 전체)', style: 'min-width:260px' });
    var out = h('div', { id: 'pc-out' });
    box.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' }, '시작 ', f, ' 끝 ', t, ' ', q,
      h('button', { id: 'pc-preview', disabled: d.state.on ? true : null, onclick: preview }, '미리 보기')));
    if (d.state.on) box.appendChild(h('p', { cls: 'small' }, '리허설 중에는 바꿀 수 없습니다. 먼저 리허설을 끝내 주세요.'));
    box.appendChild(out);
    function pickIds() {
      var names = q.value.split(',').map(function (s) { return s.trim(); }).filter(Boolean);
      if (!names.length) return Promise.resolve([]);
      return A().api('GET', '/api/admin/students').then(function (x) {
        var ids = [], miss = [];
        names.forEach(function (nm) {
          var hit = (x.students || []).filter(function (s) { return s.name === nm; });
          if (hit.length) hit.forEach(function (s) { ids.push(s.id); }); else miss.push(nm);
        });
        if (miss.length) { alert('찾지 못한 학생: ' + miss.join(', ')); return null; }
        return ids;
      });
    }
    function preview() {
      pickIds().then(function (ids) {
        if (ids === null) return;
        var body = { from: fromLocal(f.value), to: fromLocal(t.value), student_ids: ids };
        A().api('POST', '/api/admin/practice/convert_preview', body).then(function (x) {
          out.textContent = '';
          if (!x.ok) { fail(x); return; }
          var p = x.preview;
          out.appendChild(h('p', {}, '범위: ' + (p.from ? fmt(p.from) : '처음') + ' ~ ' + (p.to ? fmt(p.to) : '지금') + ' · 학생: ' + (ids.length ? ids.length + '명' : '전체')));
          if (!p.tables.length) { out.appendChild(h('p', { id: 'pc-none' }, '바꿀 기록이 없습니다.')); return; }
          var ul = h('ul', { id: 'pc-counts' });
          p.tables.forEach(function (r) { ul.appendChild(h('li', {}, r.label + ' ' + r.count + '건')); });
          out.appendChild(ul);
          if (p.students.length) {
            var tb = h('tbody');
            p.students.forEach(function (s) {
              tb.appendChild(h('tr', {}, h('td', {}, s.name), h('td', {}, s.grade), h('td', {}, s.earned_before + ' → ' + s.earned_after), h('td', {}, s.balance_before + ' → ' + s.balance_after)));
            });
            out.appendChild(h('table', { cls: 'small', id: 'pc-students' }, h('thead', {}, h('tr', {}, h('th', {}, '학생'), h('th', {}, '학년'), h('th', {}, '랭킹 코인'), h('th', {}, '남은 코인'))), tb));
          }
          out.appendChild(confirmBox(p.confirm_text, '연습으로 바꾸기', function (c, pw, done) {
            A().api('POST', '/api/admin/practice/convert', Object.assign({}, body, { confirm_text: c, password: pw })).then(function (y) {
              done();
              if (!y.ok) { fail(y); return; }
              A().toast('연습 기록으로 바꿨습니다. 이제 [연습 기록 지우기]로 지울 수 있습니다.');
              reload();
            });
          }));
        });
      });
    }
  }

  var lastWipe = null;   // 완료 요약은 화면을 다시 그려도 남긴다
  function drawWipe(box, d, reload) {
    box.textContent = '';
    box.appendChild(h('h3', {}, '🧹 연습 기록 지우기'));
    box.appendChild(h('p', { cls: 'small muted' }, '연습 기록(연습 표시가 된 기록)과 연습 학생만 지웁니다. 실제 기록은 그대로입니다. 지우기 직전에 DB 전체를 자동 백업합니다.'));
    var out = h('div', { id: 'pw-out' });
    box.appendChild(h('button', { id: 'pw-preview', disabled: d.state.on ? true : null, onclick: function () {
      A().api('GET', '/api/admin/practice/preview').then(function (x) {
        out.textContent = '';
        if (!x.ok) { fail(x); return; }
        var p = x.preview;
        var ul = h('ul', { id: 'pw-counts' });
        p.tables.forEach(function (r) { ul.appendChild(h('li', {}, r.label + ' ' + r.count + '건')); });
        ul.appendChild(h('li', {}, '연습 학생 ' + p.practice_students + '명'));
        ul.appendChild(h('li', {}, '연습에 참여한 실제 학생 ' + p.real_students + '명' + (p.real_names.length ? ' (' + p.real_names.slice(0, 20).join(', ') + ')' : '') + ' — 코인·별을 실제 기록으로 다시 계산'));
        p.stock.forEach(function (s) { ul.appendChild(h('li', {}, '재고 되돌리기: ' + s.name + ' +' + s.qty)); });
        out.appendChild(ul);
        if (!p.tables.length && !p.practice_students) { out.appendChild(h('p', { id: 'pw-none' }, '지울 연습 기록이 없습니다.')); return; }
        out.appendChild(confirmBox(p.confirm_text, '연습 기록 지우기', function (c, pw, done) {
          A().api('POST', '/api/admin/practice/wipe', { confirm_text: c, password: pw }).then(function (y) {
            done();
            if (!y.ok) { fail(y); return; }
            done_(y.summary);
          });
        }));
      });
    } }, '미리 보기'));
    if (d.state.on) box.appendChild(h('p', { cls: 'small' }, '리허설 중에는 지울 수 없습니다. 먼저 [리허설 끝내기]를 눌러 주세요.'));
    box.appendChild(out);
    if (lastWipe) show(lastWipe);
    function done_(s) { lastWipe = s; reload(); }
    function show(s) {
      out.textContent = '';
      var ul = h('ul');
      Object.keys(s.deleted).forEach(function (k) { ul.appendChild(h('li', {}, k + ' ' + s.deleted[k] + '건 지움')); });
      ul.appendChild(h('li', {}, '연습 학생 ' + s.practice_students + '명 지움 · 다시 계산한 실제 학생 ' + s.real_students + '명'));
      s.stock.forEach(function (x) { ul.appendChild(h('li', {}, '재고 되돌림: ' + x.name + ' +' + x.qty)); });
      out.appendChild(h('div', { cls: 'note', id: 'pw-done' }, h('b', {}, '✅ 연습 기록을 지웠습니다.'), ul,
        h('p', {}, '백업 파일: ', h('b', { id: 'pw-backup' }, s.backup)),
        h('p', { cls: 'small' }, '[백업으로 되돌리기] 프로그램을 끄고 데이터 폴더 backups 안의 이 파일을 christmas.db 로 복사한 뒤 다시 켜면 지우기 전으로 돌아갑니다(설치_및_운영_설명서 "행사 전 리허설 순서" 참고).')));
    }
  }

  window.XPractice = { tab: tab };
})();
