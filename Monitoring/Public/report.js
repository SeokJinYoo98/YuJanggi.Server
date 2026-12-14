'use strict';
const el = id => document.getElementById(id);
const number = n => n.toLocaleString('ko-KR');
const hits = n => number(n) + '건';
const node = (tag, text, cls) => {
  const item = document.createElement(tag);
  if (text !== undefined) item.textContent = text;
  if (cls) item.className = cls;
  return item;
};

function explain(value) {
  const buffer = new DataView(new ArrayBuffer(4));
  buffer.setInt32(0, value, false);
  const bytes = [...new Uint8Array(buffer.buffer)];
  const hex = bytes.map(b => b.toString(16).padStart(2, '0').toUpperCase()).join(' ');
  const chars = bytes.map(b => b === 32 ? '␠' : b >= 33 && b <= 126 ? String.fromCharCode(b) : '·').join('');
  const method = ['GET␠','PUT␠'].includes(chars) ? chars.slice(0, 3) : null;
  const meaning = method ? 'HTTP ' + method + ' 요청 시작과 일치'
    : chars.includes('·') ? '미분류' : '문자열 ' + chars + ', 용도 미확인';
  const evidence = method ? 'HTTP ' + method + ' 메서드 이름 뒤에 공백이 오는 형식과 일치합니다.'
    : chars.includes('·') ? '표시할 수 없는 바이트가 있어 문자열로 분류하지 않았습니다.'
    : 'ASCII 문자로 읽을 수 있지만 어떤 용도로 보냈는지 확인되지 않았습니다.';
  const limit = method ? '전체 HTTP 요청인지, 어느 주소를 요청했는지, 공격 의도가 있었는지 알 수 없습니다.'
    : '이 네 바이트만으로는 프로토콜이나 전송 의도를 알 수 없습니다.';
  return {meaning, evidence, limit, conversion: [value, hex, chars].join(' → ')};
}

function showRow({value, count}) {
  const info = explain(value);
  const row = node('tr', undefined, 'result');
  const button = node('button', value);
  button.type = 'button';
  button.setAttribute('aria-expanded', 'false');
  const cell = node('td');
  cell.append(button);
  row.append(cell, node('td', number(count) + '회'), node('td', info.meaning));
  const detail = node('tr', undefined, 'detail');
  detail.id = 'detail-' + value;
  detail.hidden = true;
  button.setAttribute('aria-controls', detail.id);
  const content = node('td');
  content.colSpan = 3;
  content.append(node('b','어떻게 알아냈나'),
    node('p','예외 스택에서 MessageFramer.DecodeBodyLength가 확인되어 수신 오류로 분류했습니다.'),
    node('p','서버가 앞 4바이트를 빅엔디언 정수로 읽어 본문 길이를 검사했습니다. 같은 순서로 값을 다시 써서 바이트를 복원했습니다.'),
    node('code', info.conversion), node('p','␠는 공백, ·는 표시할 수 없는 바이트입니다.'),
    node('p', info.evidence + ' ' + info.limit));
  detail.append(content);
  row.addEventListener('click', () => {
    detail.hidden = !detail.hidden;
    button.setAttribute('aria-expanded', String(!detail.hidden));
  });
  el('values').append(row, detail);
}

function render(data) {
  const days = data.days;
  if (typeof data.sample !== 'boolean' || !Array.isArray(days) || days.length > 7 ||
      (!data.sample && days.some(d => d.date < '2026-12-15'))) throw new Error();
  el('source').textContent = data.sample ? '합성 데이터 시연' : '실제 운영 집계';
  el('start').textContent = data.sample ? '' : '집계 시작일 2026.12.15 · 매일 00:10 KST 집계 · ';
  if (!days.length) {
    el('timestamp').textContent = '집계 시작일 2026.12.15';
    el('waiting').hidden = false;
    el('status').hidden = true;
    el('report').hidden = false;
    return;
  }
  el('timestamp').textContent = '마지막 집계 ' + data.generatedAt.slice(0,16).replace('T',' ') + ' KST';
  el('period').textContent = days.length === 1 ? days[0].date : days[0].date + ' — ' + days.at(-1).date;
  el('plot').style.gridTemplateColumns = 'repeat(' + days.length + ',1fr)';
  el('stats').hidden = false;
  const totals = days.filter(d => d.received !== null).map(d => d.received);
  const total = totals.reduce((sum,n) => sum+n, 0);
  el('total').textContent = totals.length ? hits(total) : '미수집';
  el('coverage').textContent = '수집 ' + totals.length + ' / ' + days.length + '일';
  el('sent').textContent = totals.length ? hits(data.sent) : '—';
  el('unknown').textContent = totals.length ? hits(data.unknown) : '—';
  const max = Math.max(1,...totals);
  for (const {date, received} of days) {
    const day = node('div', undefined, 'day');
    const track = node('div', undefined, 'track');
    if (received === null) track.append(node('span','미수집','missing'));
    else {
      const bar = node('div', undefined, 'bar');
      bar.style.height = received ? Math.max(2, received / max * 116) + 'px' : '0px';
      track.append(node('b',number(received)), bar);
    }
    day.append(track, node('span',date.slice(5).replace('-','.')));
    el('plot').append(day);
  }
  if (!totals.length) el('empty').textContent = '수집된 날짜가 없습니다.';
  data.top.forEach(showRow);
  el('empty').hidden = data.top.length > 0;
  el('status').hidden = true;
  el('report').hidden = false;
}

fetch('./report.json', {cache:'no-store', credentials:'omit'})
  .then(response => {
    if (!response.ok) throw new Error();
    return response.json();
  })
  .then(render)
  .catch(() => { el('status').textContent = '집계를 불러올 수 없습니다. 잠시 후 다시 시도해 주세요.'; });
