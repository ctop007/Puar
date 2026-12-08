// D05 has one external desktop per appearance. Only the clipped foreground varies by state.
const serif = "Georgia, 'Times New Roman', serif";
const sans = "Helvetica Neue, Helvetica, Arial, sans-serif";
const chinese = "PingFang SC, Hiragino Sans GB, Heiti SC, Arial Unicode MS, sans-serif";
const ivory = '#fffdf5';
const article = { x: 151, y: 234, width: 716, height: 208 };
const columns = { x: 151, y: 470, width: 716, height: 178 };
const compact = { x: 507, y: 536, width: 356, height: 92 };
const mapPatch = { x: 913, y: 227, width: 222, height: 87 };
export const fieldAtlasCapture = Object.freeze([158, 201, 1104, 432]);

const esc = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
const rect = (x, y, w, h, fill, attrs = '') => `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="${fill}" ${attrs}/>`;
const circle = (x, y, r, fill) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}"/>`;
const line = (d, color, width = 1, attrs = '') => `<path d="${d}" fill="none" stroke="${color}" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round" ${attrs}/>`;
const path = (d, fill) => `<path d="${d}" fill="${fill}"/>`;
const text = (x, y, value, size, fill, extra = '') => `<text x="${x}" y="${y}" font-size="${size}" fill="${fill}" ${extra}>${esc(value)}</text>`;
const face = family => `font-family="${family}"`;
const articlePaper = dark => dark ? '#232926' : '#f9f8ef';
const articleRule = dark => dark ? '#48534a' : '#c6cbbd';
const lines = (x, y, content, step, size, fill, attrs = '') => content.map((value, i) => text(x, y + i * step, value, size, fill, attrs)).join('');
const clip = (id, contents) => `<g clip-path="url(#${id})">${contents}</g>`;

function wallpaper(dark) {
  const colors = dark ? ['#2a314c', '#435273', '#57537b', '#60597c', '#536579', '#2f4556', '#233248']
    : ['#b2cad2', '#9fbec9', '#eed2be', '#d6a9a6', '#92abb0', '#6d959a', '#496e77'];
  return `<defs>
    <linearGradient id="d05-sky" x2=".9" y2=".9"><stop stop-color="${colors[0]}"/><stop offset=".44" stop-color="${colors[1]}"/><stop offset="1" stop-color="${colors[2]}"/></linearGradient>
    <linearGradient id="d05-ridge" x1="0" y1="0" x2=".8" y2="1"><stop stop-color="${colors[3]}"/><stop offset="1" stop-color="${colors[4]}"/></linearGradient>
    <linearGradient id="d05-hills" x1=".2" y1="0" x2=".7" y2="1"><stop stop-color="${colors[5]}"/><stop offset="1" stop-color="${colors[6]}"/></linearGradient>
  </defs>` + rect(0, 0, 1440, 810, 'url(#d05-sky)') +
    path('M0 379C174 357 290 209 465 213S741 358 908 322 1234 174 1440 214V810H0Z', 'url(#d05-ridge)') +
    path('M0 502C167 432 245 481 429 470S730 301 930 362 1275 465 1440 367V810H0Z', 'url(#d05-hills)') +
    path('M0 713C232 528 420 572 611 579S1019 717 1440 466V810H0Z', dark ? '#273b49' : '#7d9f9c') +
    path('M0 789C278 623 454 649 712 701S1239 695 1440 630V810H0Z', dark ? '#20303c' : '#628589');
}

function menuBar(dark) {
  const ink = dark ? '#f1f1ec' : '#172c32';
  const apple = '<g transform="translate(21 5) scale(.81)">' +
    path('M12 5C12 2 14 0 17 0c0 3-2 5-5 5zm6 2c-1-1-3-2-5-1-1 1-2 1-3 0-3-1-6 0-7 3-2 4 1 11 4 13 2 1 3-1 5-1s3 2 5 1c2-1 4-4 5-7-4-2-5-6-1-8l-3 0z', ink) + '</g>';
  const menus = [['Safari', 60], ['File', 125], ['Edit', 166], ['View', 211], ['History', 264], ['Bookmarks', 331], ['Window', 429], ['Help', 506]];
  const status = line('M1185 13q7-7 14 0m-11 3q4-4 8 0m-5 3q1-1 2 0', ink, 1.8) +
    rect(1214, 10, 21, 10, 'none', `rx="2.5" stroke="${ink}" stroke-width="1.3"`) + rect(1216.5, 12.2, 15, 5.5, ink, 'rx="1"') +
    line('M1238 13v4', ink, 1.5) + line('M1254 12h14m-14 7h14', ink, 1.5) +
    circle(1258, 12, 2.6, ink) + circle(1265, 19, 2.6, ink);
  return rect(0, 0, 1440, 31, dark ? '#111b26' : '#fbfbf3', 'fill-opacity=".34"') + apple +
    menus.map(([value, x], i) => text(x, 21, value, 14, ink, i === 0 ? 'font-weight="700"' : '')).join('') +
    status + text(1414, 21, 'Sat Nov 28   10:24 AM', 14, ink, 'text-anchor="end"');
}

function dock(dark) {
  const finder = rect(0, 0, 36, 36, '#53b9ff', 'rx="8"') + path('M18 0h10q8 0 8 8v20q0 8-8 8H17l2-16h-5z', '#b8e5ff') +
    line('M9 10v4m17-4v4M8 24q9 7 21 0', '#244e6d', 1.6);
  const safari = rect(0, 0, 36, 36, '#e9f4ff', 'rx="8"') + circle(18, 18, 14, '#2e9ede') +
    circle(18, 18, 11.5, 'none').replace('/>', ' stroke="#f4fbff" stroke-dasharray="1 3" stroke-width="1.6"/>') +
    path('M25 8l-4 13-6-5z', '#f2635d') + path('M11 28l4-12 6 5z', '#fff');
  const calendar = rect(0, 0, 36, 36, '#fffdfa', 'rx="7"') + path('M7 0h22q7 0 7 7v4H0V7q0-7 7-7', '#df544e') +
    text(18, 8, 'SAT', 6.5, '#fff', 'text-anchor="middle" font-weight="700"') + text(18, 29, '28', 21, '#26343b', 'text-anchor="middle"');
  const notes = rect(0, 0, 36, 36, '#fffdf5', 'rx="7"') + path('M7 0h22q7 0 7 7v4H0V7q0-7 7-7', '#f3c849') + line('M6 17h24M6 22h24M6 27h18', '#c0bab0');
  const photos = rect(0, 0, 36, 36, '#fffdf7', 'rx="8"') + ['#efab34', '#f88d40', '#ea6178', '#bd6bb9', '#7098d0', '#69baca', '#99bd66', '#d5c558'].map((c, i) =>
    `<ellipse cx="18" cy="10" rx="4.6" ry="7" fill="${c}" fill-opacity=".89" transform="rotate(${i * 45} 18 18)"/>`).join('');
  const mail = rect(0, 0, 36, 36, '#4e9ae3', 'rx="8"') + rect(5, 9, 26, 19, '#fff', 'rx="3"') + line('M6 11l12 9 12-9', '#5790c6', 1.5);
  const folder = path('M2 8q0-3 4-3h9l3 4h13q3 0 3 3v17q0 3-3 3H5q-3 0-3-3z', '#4694c5') + rect(2, 12, 33, 19, '#86c7e5', 'rx="3"');
  const trash = path('M8 8q10 4 20 0l-2 23q-8 3-16 0z', '#dae2e0') + line('M8 8q10-5 20 0-10 5-20 0zm4 5 1 14m5-13v14m5-15-1 14', '#8a9b9e', 1.4);
  const apps = [[finder, 0], [safari, 49], [mail, 98], [calendar, 147], [notes, 196], [photos, 245], [folder, 310], [trash, 359]];
  return rect(507, 744, 427, 59, dark ? '#d4dbde' : '#f7f9f7', `rx="17" fill-opacity="${dark ? '.21' : '.48'}" stroke="#f6fff8" stroke-opacity=".37"`) +
    line('M817 754v37', dark ? '#9ca6a8' : '#a3b7b4') +
    apps.map(([art, dx]) => `<g transform="translate(${524 + dx} 752)">${art}</g>`).join('') +
    [542, 591].map(x => circle(x, 794, 1.7, dark ? '#d0dcdb' : '#546867')).join('');
}

function toolbar(dark) {
  const bar = dark ? '#353a3b' : '#eeefed', field = dark ? '#4a4f50' : '#dedfdd', glyph = dark ? '#d9dddd' : '#596362';
  return rect(106, 55, 1228, 51, bar) +
    ['#fd625b', '#f7bd49', '#50c454'].map((c, i) => circle(129 + i * 20, 81, 6.6, c)).join('') +
    line('M201 74h19v14h-19zM207 74v14m34-14-7 7 7 7', glyph, 1.7) +
    line('m263 74 7 7-7 7', glyph, 1.7, 'opacity=".4"') +
    rect(436, 65, 568, 31, field, 'rx="7"') +
    line('M655 80h8v7h-8zm1-1v-2a3 3 0 0 1 6 0v2', glyph, 1.1) +
    text(729, 86, 'fieldatlas.example', 15, glyph, 'text-anchor="middle"') +
    line('M984 80a5 5 0 1 0 1 5m-1-10v5h-5M1194 78v10h15V78m-7 4V69m-4 4 4-4 4 4M1238 74v14m-7-7h14M1270 76h13v12h-13zM1275 75v-4h14v13h-4', glyph, 1.55);
}

// Original vector coastline. The survey graphic belongs to the English article.
function coastChart(dark, showLabels = true) {
  const water = dark ? '#334a4b' : '#dbe9e6', land = dark ? '#697959' : '#d3d9b9';
  const shore = 'M50-10C37 11 43 26 56 38S56 68 68 89 96 114 106 134 114 155 126 170 122 185 111 194 103 211 91 219 64 226 58 239 66 249 90 243 126 233 150 239 184 232 200 221 229 217 248 198 280 181 298 161 333 142 347 118 379 108 393 87';
  const landShape = shore + 'V-10Z';
  const ink = dark ? '#d2dbbc' : '#3f554e';
  let art = rect(0, 0, 365, 349, water) + path(landShape, land);
  const contours = Array.from({ length: 21 }, (_, i) => `<g transform="translate(${9 + i * 8},${-2 - i * 6})">${line(shore, dark ? '#a4af88' : '#8c9b73', i % 4 === 0 ? 1.15 : .65, 'opacity=".72"')}</g>`).join('');
  art += clip('d05-land', contours);
  art += [10, 24, 45, 69].map((n, i) => `<g transform="translate(${-n},${n * .53})">${line(shore, dark ? '#536d6e' : '#a6c7c4', i ? .65 : 1)}</g>`).join('');
  art += line(shore, ink, 1.45);
  if (showLabels) art += text(177, 292, 'D R A K E S   B A Y', 14, dark ? '#b4cfcd' : '#608482', `${face(serif)} font-style="italic"`);
  art += line('M119 203q24-21 23-46t25-44q11-7 17-31t29-35', dark ? '#e6c698' : '#936044', 2.2, 'stroke-dasharray="4 4"');
  art += circle(119, 203, 4, dark ? '#f7e8c9' : '#fff9e7') + circle(119, 203, 2.1, '#9f694b');
  if (showLabels) art += text(132, 210, 'Chimney Rock', 13, ink, `${face(serif)} font-style="italic"`) +
    text(177, 79, 'POINT REYES', 13, ink, 'letter-spacing="1.8" font-weight="600"');
  art += line('M20 326h51m-51-4v6m25-4v4m26-6v6', ink, 1.15);
  if (showLabels) art += text(20, 316, '1 km', 11, ink) + text(338, 26, 'N', 11, ink, 'text-anchor="middle" font-weight="600"');
  art += path('M338 32l-4.5 14 4.5-3 4.5 3z', ink);
  const defs = showLabels ? `<defs><clipPath id="d05-map">${rect(0, 0, 365, 349, '#fff')}</clipPath><clipPath id="d05-land">${path(landShape, '#fff')}</clipPath></defs>` : '';
  return `<g transform="translate(901 220)">${defs}${clip('d05-map', art)}</g>`;
}

function webPage(dark, showCoordinates) {
  const paper = articlePaper(dark), ink = dark ? '#eeeede' : '#23362e';
  const secondary = dark ? '#b7c3b3' : '#4d5a4e', rule = articleRule(dark);
  const accent = dark ? '#d1b08b' : '#8d533d';
  const type = face(serif);
  let page = rect(106, 106, 1228, 615, paper) +
    '<g transform="translate(165 137)">' + line('M0 12C0 2 9-5 24-5c-2 12-10 20-24 17zm1-1 16-11M7 6l-1-5m8 0 5 2', ink, 1.6) + '</g>' +
    text(202, 153, 'The Field Atlas', 31, ink, type) +
    text(986, 148, 'Journal', 16, ink) + text(1085, 148, 'Field guides', 16, secondary) + text(1217, 148, 'About', 16, secondary) +
    line('M164 176h1104', rule) + text(174, 219, 'COASTAL JOURNAL', 13, accent, 'font-weight="700" letter-spacing="2.2"') +
    text(174, 306, 'Reading the tide', 64, ink, type);
  const body = secondary;
  page += lines(176, 356, [
    'At low tide, the ocean reveals a second shoreline.',
    'Shallow pools hold small worlds until the water',
    'returns and the rocks disappear again.',
  ], 34, 23, body, type);
  page += line('M174 458h672M496 482v155', rule);
  page += text(174, 511, 'When to go', 30, ink, type) + text(528, 511, 'How to return', 30, ink, type) +
    lines(175, 557, ['Arrive one hour before low tide.', 'Take time to explore the pools', 'before the sea begins to rise.'], 28, 18, body) +
    lines(529, 557, ['Take the upper path back. If the tide', 'has covered your route, stay on high', 'ground and wait for it to fall.'], 28, 18, body);
  page += coastChart(dark) + text(901, 599, 'Fig. 1', 14, accent, `${type} font-style="italic"`) +
    text(948, 599, 'The headland at Drakes Bay', 15, secondary, type);
  if (showCoordinates) page += text(901, 625, '37° 59′ N, 122° 58′ W', 12, secondary, 'letter-spacing="1"');
  page += line('M164 662h1104', rule) + text(174, 689, 'FIELD NOTES   /   POINT REYES, CALIFORNIA', 11, secondary, 'letter-spacing="1.25"') +
    text(1268, 690, 'The Field Atlas', 15, secondary, `${type} font-style="italic" text-anchor="end"`);
  return page;
}

function desktop(dark, showCoordinates = true) {
  const window = rect(106, 55, 1228, 666, 'white', 'rx="13"');
  return `<g id="d05-desktop">${wallpaper(dark)}${menuBar(dark)}
    <defs><clipPath id="d05-browser">${window}</clipPath><filter id="d05-shadow" x="-12%" y="-15%" width="124%" height="135%"><feGaussianBlur stdDeviation="12"/></filter></defs>
    ${rect(104, 66, 1232, 665, '#132021', 'rx="16" fill-opacity=".28" filter="url(#d05-shadow)"')}
    ${clip('d05-browser', toolbar(dark) + webPage(dark, showCoordinates))}
    ${rect(106.5, 55.5, 1227, 665, 'none', 'rx="13" stroke="#ffffff" stroke-opacity=".23"')}
    ${dock(dark)}</g>`;
}

function selectedRegion(state) {
  if (state === 10) {
    const [x, y, width, height] = fieldAtlasCapture;
    return { x, y, width, height };
  }
  if (state === 4) return columns;
  if (state === 5) return compact;
  if (state === 3) return mapPatch;
  return article;
}

function capturedTranslation() {
  const type = face(chinese);
  const heading = face("Songti SC, STSong, Songti TC, serif") + ' font-weight="600"';
  const secondary = '#ebebe0';
  return text(174, 219, '海岸手记', 15, secondary, type + ' font-weight="600" letter-spacing="1.5"')
    + text(174, 306, '读懂潮汐', 54, ivory, heading)
    + lines(176, 356, ['退潮时，海边显出第二道岸线。', '浅浅的潮池各自藏着一个小世界，', '直到海水回涨，礁石再次隐没。'], 34, 24, ivory, type)
    + text(174, 511, '何时出发', 29, ivory, heading) + text(528, 511, '如何返回', 29, ivory, heading)
    + lines(175, 557, ['在最低潮前一小时到达。', '趁海水还没回涨，', '慢慢探索潮池。'], 28, 20, ivory, type)
    + lines(529, 557, ['沿高处的小径返回。', '若潮水已淹没归路，', '请留在高地，等待退潮。'], 28, 20, ivory, type)
    + path('M1239 252l-4.5 14 4.5-3 4.5 3z', secondary)
    + line('M921 546h51m-51-4v6m25-4v4m26-6v6', secondary, 1.2)
    + circle(1020, 423, 3.3, secondary) + circle(1020, 423, 1.5, '#535647')
    + text(1078, 299, '雷耶斯角', 17, ivory, type + ' font-weight="600"') + text(1033, 430, '烟囱岩', 16, ivory, type)
    + text(1078, 512, '德雷克斯湾', 17, ivory, type + ' letter-spacing="1.8"') + text(1239, 246, '北', 14, ivory, type + ' text-anchor="middle"')
    + text(921, 536, '1 千米', 14, ivory, type) + text(901, 599, '图 1', 15, secondary, type)
    + text(948, 599, '德雷克斯湾的海岬', 17, ivory, type)
    + text(901, 623, '北纬 37°59′　西经 122°58′', 15, secondary, type);
}

function translation(state, dark) {
  const box = selectedRegion(state);
  const { x, y, width, height } = box;
  const type = face(chinese);
  const backdrop = '<use href="#d05-desktop" filter="url(#d05-soften)"/>';
  const mask = backdrop + rect(x, y, width, height, '#000000', 'fill-opacity=".80"');
  if (state === 10) {
    // Keep the source map and rules visible under the translucent mask. Repaint the source's
    // paper behind the translated text so its English lettering cannot bleed into the Chinese.
    return rect(x, y, width, height, articlePaper(dark)) + line('M174 458h672M496 482v155', articleRule(dark))
      + coastChart(dark, false) + rect(x, y, width, height, '#000000', `fill-opacity="${dark ? '.56' : '.70'}"`) + capturedTranslation();
  }
  if (state === 0) {
    const edge = rect(x + 1, y + 1, width - 2, height - 2, '#65adff', 'fill-opacity=".045" stroke="#3989df" stroke-width="2"');
    const inner = rect(x + 3, y + 3, width - 6, height - 6, 'none', 'stroke="#ffffff" stroke-width="1" stroke-dasharray="5 4"');
    // Lower-right crosshair stays inside the footprint, as does the selection stroke.
    const crosshair = 'M844 438h22m-5-21v24';
    return edge + inner + line(crosshair, '#ffffff', 4) + line(crosshair, '#151b1f', 1.7);
  }
  if (state === 1) return mask + text(x + 24, y + 61, '正在本机识别文字…', 23, ivory, type);
  if (state === 3) return mask + text(x + 16, y + 36, '未识别到文字', 21, ivory, type) +
    text(x + 16, y + 66, '请重新框选更清晰的文字。', 16, ivory, type);
  if (state === 6) return mask + lines(x + 24, y + 62, ['缺少离线语言包', '联网后，可前往设置下载。'], 41, 23, ivory, type);
  if (state === 4) {
    return mask + [ [174, '何时出发', ['在最低潮前一小时到达。', '趁海水尚未回涨，', '留些时间探索潮池。']],
      [528, '如何返回', ['沿高处的小径返回。', '若潮水淹没归路，', '请在高地等待退潮。']] ].map(([left, heading, body]) =>
        text(left, 512, heading, 29, ivory, type) + lines(left, 557, body, 31, 22, ivory, type)).join('');
  }
  if (state === 5) {
    const full = ['返回时请沿高处的小径走。', '若上涨的潮水已淹没归路，', '请在高地等待海水退去。'];
    return mask + lines(529, 568, full, 42, 23, ivory, type) +
      rect(x + width - 8, y + 5, 3, height - 10, '#faf7ed', 'rx="1.5" fill-opacity=".18"') +
      rect(x + width - 8, y + 5, 3, 54, '#faf7ed', 'rx="1.5" fill-opacity=".71"');
  }
  if (state === 9) {
    const rtl = 'xml:lang="ar" direction="rtl" unicode-bidi="embed" text-anchor="start" font-family="Geeza Pro, Arial, sans-serif"';
    return mask + text(839, 302, 'قراءة المدّ والجزر', 44, ivory, rtl) +
      lines(839, 354, ['عند الجزر، يكشف البحر عن ساحل ثانٍ.', 'تحتضن البرك الضحلة عوالم صغيرة حتى يعود الماء', 'وتختفي الصخور من جديد.'], 35, 26, ivory, rtl);
  }
  return mask + text(174, 305, '读懂潮汐', 49, ivory, type) + lines(176, 356, [
    '潮水退去时，海边显出第二道岸线。',
    '浅浅的潮池里藏着一个个小世界。',
    '等海水回涨，礁石又会隐入浪中。',
  ], 34, 25, ivory, type);
}

export function renderD05(group, state, dark) {
  const [name, , notes] = group[5][state];
  const id = 'D05-' + String(state + 1).padStart(2, '0');
  const box = selectedRegion(state);
  const {x, y, width, height} = box;
  const overlay = state === 7 ? '' :
    `<defs><clipPath id="d05-region">${rect(x, y, width, height, '#fff')}</clipPath><filter id="d05-soften" filterUnits="userSpaceOnUse" x="${x - 55}" y="${y - 55}" width="${width + 110}" height="${height + 110}"><feGaussianBlur stdDeviation="16"/></filter></defs><g id="d05-overlay" clip-path="url(#d05-region)">${translation(state, dark)}</g>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="810" viewBox="0 0 1440 810" role="img" aria-labelledby="label note"><title id="label">${esc(id + ' ' + group[1] + ' · ' + name)}</title><desc id="note">${esc((dark ? '深色' : '亮色') + '静态设计稿。' + notes)}</desc><g font-family="${sans}">${desktop(dark)}${overlay}</g></svg>`;
}

// The capture, annotation and pin boards use the same English page as sample material.
export function fieldAtlasDesktop(dark, showCoordinates=true) {
  return desktop(dark, showCoordinates);
}
