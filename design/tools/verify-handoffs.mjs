import assert from 'node:assert/strict';
import { buildBoard } from './studio-board.mjs';
import { releaseTitle, releaseLines, releaseText } from './studio-clipboard-content.mjs';

// Exclude SVG descriptions and definitions when comparing the labels drawn on the board.
function labels(svg) {
  const art = svg.replace(/<(defs|desc|title)\b[^>]*>[\s\S]*?<\/\1>/gu, '');
  return Array.from(art.matchAll(/<text\b[^>]*>([^<]*)<\/text>/gu), match => match[1]);
}

function attributes(tag) {
  return Object.fromEntries(Array.from(tag.matchAll(/([\w-]+)="([^"]*)"/gu), match => match.slice(1)));
}

function positionedLabels(svg) {
  return Array.from(svg.matchAll(/<text\b([^>]*)>([^<]+)<\/text>/gu), match => {
    const coordinates = attributes(match[1]);
    return {x:Number(coordinates.x), y:Number(coordinates.y), text:match[2]};
  });
}

function hasAnchor({x,y,w,h},t) {
  return t.x>=x && t.x<x+w && t.y>y && t.y<=y+h;
}

function checkCancelFocus(svg, destructiveLabel) {
  const labels = positionedLabels(svg);
  const cancel = labels.find(t => t.text==='取消');
  const destructive = labels.findLast(t => t.text===destructiveLabel);
  assert.ok(cancel && destructive && cancel.y===destructive.y, '需要取消与删除操作');
  const rectangles = Array.from(svg.matchAll(/<rect\b[^>]*>/gu), match => attributes(match[0]));
  const focus = rectangles.filter(r => r.fill==='none' && r.stroke && r.stroke!=='none' && +r['stroke-width']>=1.5)
    .map(r => ({x:+r.x,y:+r.y,w:+r.width,h:+r.height}))
    .filter(r => r.h<60 && hasAnchor(r,cancel));
  assert.equal(focus.length,1, '取消按钮应有唯一的键盘焦点环');
  assert.ok(!hasAnchor(focus[0],destructive), '破坏性操作不应获得默认焦点');
}

function selectedRecord(svg, expectedTitle) {
  const box = paintedRect(svg,'selected-row');
  const texts = positionedLabels(svg).filter(t => hasAnchor(box,t));
  const title = texts.filter(t => t.text === expectedTitle);
  assert.equal(title.length,1, '选中背景必须实际覆盖「'+expectedTitle+'」');
  return texts.map(t => t.text);
}

function element(svg, name, id) {
  const matches = Array.from(svg.matchAll(new RegExp('<'+name+'\\b[^>]*\\bid="'+id+'"[^>]*>', 'gu')));
  assert.equal(matches.length,1,'需要唯一的 '+id+' 绘图节点');
  return attributes(matches[0][0]);
}

function paintedRect(svg,id) {
  const box = element(svg,'rect',id);
  const {x,y,width,height} = box;
  const dimensions = [x,y,width,height].map(Number);
  assert.ok(dimensions.every(Number.isFinite) && +width>0 && +height>0 && box.fill!=='none',id+' 缺少可见矩形');
  return {x:+x,y:+y,w:+width,h:+height};
}

function paintedCaret(svg, id) {
  const caret = element(svg,'path',id);
  const stroke = /^M\s*([\d.]+)[ ,]+([\d.]+)\s*L\s*([\d.]+)[ ,]+([\d.]+)$/u.exec(caret.d);
  assert.ok(stroke,'无法读取实际插入竖线的两个端点');
  const [x1,y1,x2,y2] = stroke.slice(1).map(Number);
  assert.ok(x1===x2 && Math.abs(y2-y1)>=10 && caret.stroke && caret.stroke!=='none','插入线必须可见并垂直');
  return [x1,Math.min(y1,y2),Math.max(y1,y2)];
}

export function verifyClipboardPosition(svg, state) {
  const frame = paintedRect(svg,'clipboard-frame');
  const {x,y,w,h} = frame;
  assert.ok(w < 1440/2 && x>=0 && y>=26 && x+w<=1440 && y+h<=810,'菜单必须在桌面可用区内保持紧凑');
  let anchorX, anchorTop, anchorBottom;
  const fallback = state === 15;
  if (fallback) {
    const pointer = element(svg,'path','pointer-tip');
    const tip = /^M\s*([\d.]+)[ ,]+([\d.]+)/u.exec(pointer.d);
    assert.ok(tip,'缺少可见箭头的真实起点');
    [anchorX,anchorTop] = tip.slice(1).map(Number);
    anchorBottom = anchorTop;
    const [inputX,inputTop,inputBottom] = paintedCaret(svg,'canvas-insertion');
    assert.ok(inputX<x || inputX>x+w || inputBottom<y || inputTop>y+h,
      '鼠标回退示例仍然覆盖了远处的画布输入点');
    assert.ok(Math.hypot(anchorX-inputX,anchorTop-inputTop)>100, '回退示例必须能区分鼠标与输入点');
  } else {
    [anchorX,anchorTop,anchorBottom] = paintedCaret(svg,'input-caret');
  }
  const above = y+h<=anchorTop, below = y>=anchorBottom;
  assert.ok(above||below,'菜单遮盖输入行或指针热点');
  const verticalGap = above ? anchorTop-(y+h) : y-anchorBottom;
  assert.ok(verticalGap<=24 && x<=anchorX+24 && anchorX<=x+w+24,'菜单远离触发位置');
  if (state===1) assert.ok(below && Math.abs(x-anchorX)<=30,'常规菜单应贴近插入点下方');
  if (state===14) {
    assert.ok(anchorBottom>810*.72 && anchorX>1440*.72 && above && anchorX>x+w*.65,
      '右下输入行应向上展开，菜单主体应在插入线左侧');
  }
  return {frame, anchor:[anchorX,anchorTop,anchorBottom], side:above?'above':'below'};
}

function returnAction(tokens) {
  const actions = tokens.filter(label => /^↵\s*\S/u.test(label));
  assert.equal(actions.length, 1, '应有唯一的回车主操作');
  return actions[0];
}

async function clipboard(board) {
  for (const state of [1,2,3,4,5,6,9,10,11,12,13,14,15]) {
    verifyClipboardPosition(await board(7, state), state);
  }
  const settings = labels(await board(7, 7));
  const placement = settings.indexOf('跟随文字插入点');
  const returnKey = settings.indexOf('按回车时');
  assert.ok(placement>=0 && returnKey>placement, '插入点定位与回车动作需要独立设置');
  const locationControls = settings.slice(placement,returnKey);
  assert.ok(locationControls.some(label => /鼠标/u.test(label)) && locationControls.includes('打开系统设置'),
    '定位不可用时须有鼠标回退说明和系统设置入口');
  assert.ok(settings.slice(returnKey).includes('复制并返回'), '开启插入点定位不应同时开启自动粘贴');
  const clear = await board(7, 8), confirmation = labels(clear);
  assert.ok(!clear.includes('id="input-caret"') && confirmation.includes('剪贴板设置') &&
    confirmation.includes('跟随文字插入点'), '清空确认应附着在原剪贴板设置窗');
  assert.ok(confirmation.some(label => /清空.*24.*历史/u.test(label)) &&
    confirmation.some(label => /片段.*保留/u.test(label)) && confirmation.includes('取消'),
    '清空确认应显示影响的历史数量、保留范围与取消入口');
  checkCancelFocus(clear,'清空历史');
  checkCancelFocus(await board(7,10),'删除片段');
  const menu = await board(7, 11), returned = await board(7, 12);
  const defaultMenu = await board(7, 1);
  const {frame:normalFrame, anchor:normalAnchor} = verifyClipboardPosition(defaultMenu, 1);
  const nav = labels(defaultMenu).join(' ');
  assert.match(nav,/↑\s*↓/u,'纵向列表应使用上下键');
  assert.doesNotMatch(nav,/←\s*→/u,'快捷键提示仍指向左右选卡');
  const first = selectedRecord(defaultMenu,'周五产品评审');
  assert.ok(first.some(label => label.includes('meet.example/')), '默认选中项应保留链接文本');
  for (const svg of [menu, returned]) {
    const tokens = labels(svg);
    const {frame,anchor} = verifyClipboardPosition(svg, 12);
    assert.deepEqual(anchor,normalAnchor,'返回时改变了输入位置');
    assert.deepEqual(frame,normalFrame,'原记录列表移动或改变大小');
    assert.ok(tokens.some(label => /^2\s*\/\s*24$/u.test(label)), '原选中记录应恢复到第二条');
    const row = selectedRecord(svg,releaseTitle);
    assert.ok(row.some(label => label.includes(releaseLines[0].slice(0,6))), '所选行缺少原文摘录');
  }
  const choices = labels(menu), closed = labels(returned);
  for (const choice of [/^翻译.*文本$/u, /^新建待办/u, /^收藏为片段$/u]) {
    assert.ok(choices.some(label => choice.test(label)), '动作菜单缺少 ' + choice);
    assert.ok(!closed.some(label => choice.test(label)), '返回记录后仍显示 ' + choice);
  }
  // The menu includes the full selected record alongside its short visual excerpt.
  const payload = /<g id="selected-text-actions">\s*<desc>([\s\S]*?)<\/desc>/u.exec(menu)?.[1];
  assert.equal(payload, releaseText, '动作菜单关联的记录与长预览不一致');
  const favorite = await board(7, 13), saved = labels(favorite);
  selectedRecord(favorite, releaseTitle);
  assert.equal(/<g id="saved-release-snippet">\s*<desc>([\s\S]*?)<\/desc>/u.exec(favorite)?.[1],
    payload, '片段未保存所选全文');
  assert.ok(saved.includes('搜索片段') && saved.some(label => /已收藏.*常用/u.test(label)), '收藏后应能在片段中找到记录');
  assert.match(returnAction(saved), /复制.*邮件/u);
  assert.match(returnAction(closed), /复制/u);
  const preview = labels(await board(7, 6));
  // The scrolling preview may wrap or join adjacent lines. The receiving fields preserve line breaks.
  const previewTitle = preview.lastIndexOf(releaseTitle);
  assert.ok(previewTitle >= 0 && preview.slice(previewTitle + 1).join('').startsWith(releaseLines.join('')), '长预览未包含所选全文');
  const expected = releaseText.split('\n');
  assert.equal(expected.length, 9, '跨工具样本应含九行');
  const translation = labels(await board(6, 9)), source = translation.indexOf(releaseTitle);
  assert.deepEqual(translation.slice(source, source + expected.length), expected, '翻译收到的原文缺行或次序错误');
  const task = labels(await board(8, 9));
  const field = task.indexOf('标题'), memo = task.indexOf('备注'), end = task.indexOf('日期', memo);
  assert.ok(field >= 0 && memo > field && end > memo, '无法定位待办标题和备注');
  assert.deepEqual(task.slice(field + 1, memo), [releaseTitle], '待办标题应取所选记录首行');
  assert.deepEqual(task.slice(memo + 1, end), releaseLines, '待办备注应完整保留其余八行');
  const copy = returnAction(labels(defaultMenu)), paste = returnAction(labels(await board(7, 5)));
  assert.match(copy, /复制/u);
  assert.doesNotMatch(copy, /粘贴/u);
  assert.match(paste, /粘贴/u);
  assert.doesNotMatch(paste, /复制/u);
}

async function recording(board) {
  const active = labels(await board(9, 11)), output = labels(await board(9, 13));
  const timer = active.find(label => /^00:\d\d:\d\d$/u.test(label));
  assert.ok(timer && output.includes(timer.slice(3)), '已保存录音的时长与录制中不一致');
  assert.ok(output.some(label => /\.m4a$/iu.test(label)) && !output.some(label => /\.mp4$/iu.test(label)), '仅录音应保存为 M4A');
  for (const label of ['试听','00:00','在访达中显示']) assert.ok(output.includes(label), '录音结果缺少 '+label);
  for (const [state, expected, action] of [
    [6, ['可采集', '可采集', '未允许'], /关闭麦克风/u],
    [12, ['未允许', '未允许', '可采集'], /仅录音/u],
  ]) {
    const tokens = labels(await board(9, state));
    ['屏幕画面', '系统声音', '麦克风'].forEach((source, i) => {
      const at = tokens.indexOf(source);
      assert.ok(at >= 0, '缺少录制来源 ' + source);
      assert.equal(tokens[at + 1], expected[i], 'D09-' + state + ' 的' + source + '权限有误');
    });
    const actions = tokens.slice(tokens.indexOf('麦克风') + 2);
    assert.ok(actions.some(label => action.test(label)), '录制权限恢复操作不符');
    assert.ok(actions.some(label => /系统设置/u.test(label)), '缺少权限设置入口');
  }
}

function subscription(tokens) {
  const starts = tokens.flatMap((label, index) => /^\S+\s+\d{2}$/u.test(label) ? [index] : []);
  assert.equal(starts.length, 4, '同步清单应有四个实际节点');
  const rows = starts.map((start, i) => {
    const cells = tokens.slice(start, starts[i + 1]);
    const slots = cells.filter(label => /^第\s*\d+\s*位$/u.test(label) || /加入队列/u.test(label));
    assert.equal(slots.length, 1, cells[0] + ' 应有唯一队列位置或入队操作');
    const position = /\d+/u.exec(slots[0]);
    return { name: cells[0], region: cells[1], protocol: cells[2], position: position ? Number(position[0]) : null };
  });
  assert.equal(new Set(rows.map(row => row.name)).size, 4, '节点重复');
  assert.deepEqual(rows.map(row => row.position), [1, 2, 3, null], '新节点应等待手动入队');
  return rows;
}

async function proxy(board) {
  const synced = labels(await board(10, 14)), cached = labels(await board(10, 15));
  const catalog = subscription(synced);
  assert.deepEqual(subscription(cached), catalog, '同步失败后须保留上次清单、协议与队列顺序');
  assert.ok(synced.some(label => /同步(完成|成功)/u.test(label)) && cached.some(label => /同步失败/u.test(label)));
  assert.ok(cached.some(label => /重新同步|重试/u.test(label)), '同步失败后应能重试');
  const versionTime = tokens => tokens.find(label => /(?:新增|有效版本).*?\d+:\d+/u.test(label))?.match(/\d+:\d+/u)[0];
  assert.ok(versionTime(synced) && versionTime(cached) === versionTime(synced), '失败时上次有效版本的时间应保留');

  for (const [state, statuses] of [
    [16, ['不可达', '承接新连接', '可用']],
    [17, ['不可达', '不可达', '不可达']],
    [18, ['承接新连接', '可用', '可用']],
  ]) {
    const tokens = labels(await board(10, state));
    const starts = tokens.flatMap((value, i) => /^\d{2}$/u.test(value) ? [i] : []);
    assert.equal(starts.length, 3, '队列表应有三行实际节点');
    starts.forEach((at, i) => {
      const [position, name, protocol, status, latency] = tokens.slice(at, at + 5);
      assert.deepEqual([Number(position), name, protocol, status], [i + 1, catalog[i].name, catalog[i].protocol, statuses[i]], 'D10-' + state + ' 的第 ' + (i + 1) + ' 行有误');
      assert.match(latency, status === '不可达' ? /超时/u : /^\d+\s*ms$/u);
    });
    const transition = tokens.slice(0, starts[0]);
    if (state === 17) {
      assert.ok(tokens.some(label => /重新检测|重新探测/u.test(label)), '队列耗尽后应能复查');
    } else {
      const names = transition.filter(label => catalog.some(node => node.name === label));
      assert.deepEqual(names, (state === 16 ? [0, 1] : [1, 0]).map(i => catalog[i].name), '新连接转移方向有误');
    }
  }
}

export async function verifyHandoffs(render = buildBoard) {
  for (const alternate of [false, true]) {
    const board = (group, state) => render(group, state, alternate);
    await clipboard(board);
    await recording(board);
    await proxy(board);
  }
}
