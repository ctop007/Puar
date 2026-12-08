'use strict';
const el = id => document.getElementById(id);
const entries = window.SH_REVIEW;
const page = el('page'), pass = el('pass'), theme = el('theme');
for (const entry of entries) {
  const opt = document.createElement('option');
  opt.value = entry.id;
  opt.textContent = entry.id + '　' + entry.page + ' · ' + entry.state;
  page.append(opt);
}
function selectHash() {
  const selected = entries.find(item => item.id === location.hash.slice(1)) || entries[0];
  page.value = selected.id;
  pass.replaceChildren(...selected.rounds.map((_, i) => {
    const opt = document.createElement('option');
    opt.value = String(i + 1);
    opt.textContent = i === 0 ? '初稿' : '第 ' + i + ' 次修订';
    return opt;
  }));
  pass.value = String(selected.rounds.length);
  update();
}
function update() {
  const entry = entries.find(item => item.id === page.value);
  const alternate = (entry.id === 'D01-04') !== (theme.value === 'dark');
  const directory = Number(pass.value) === entry.rounds.length ? '../boards/spec/' : 'passes/R' + pass.value + '/';
  const file = directory + entry.id + (alternate ? '-alt' : '') + '.svg';
  const board = el('board');
  board.alt = entry.page + ' · ' + entry.state + '，R' + pass.value;
  board.src = file;
  el('original').href = file;
  el('back').href = '../gallery/index.html#' + entry.id;
  el('decision').textContent = entry.rounds[Number(pass.value) - 1];
  document.title = entry.id + ' ' + entry.state + ' · 画板审校';
}
page.onchange = () => { location.hash = page.value; };
pass.onchange = theme.onchange = update;
window.addEventListener('hashchange', selectHash);
selectHash();
