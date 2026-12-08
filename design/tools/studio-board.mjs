import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import scenes from './scenes.mjs';
import { renderD05 } from './d05-desktop.mjs';

const data = { window: {} };
vm.runInNewContext(readFileSync(new URL('../gallery/states.js', import.meta.url), 'utf8'), data);
export const catalog = data.window.SH;
export const escapeXML = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

export async function buildBoard(group, state, alternate = false) {
  const entry = catalog[group - 1];
  const [name, , description] = entry[5][state - 1];
  const dark = (group === 1 && state === 4) !== alternate;
  if (group === 5) return renderD05(entry, state - 1, dark);
  let render;
  if ([1, 9, 10].includes(group)) {
    ({utilityScene: render} = await import('./studio-utilities.mjs'));
  } else if ([2, 3, 4].includes(group)) {
    ({captureScene: render} = await import('./studio-capture.mjs'));
  } else {
    ({workspaceScene: render} = await import('./studio-workspace.mjs'));
  }
  const scene = scenes[group - 1][state - 1];
  const inner = render({group, state, scene, dark});
  const id = 'D' + entry[0] + '-' + String(state).padStart(2, '0');
  return '<svg xmlns="http://www.w3.org/2000/svg" width="1440" height="810" viewBox="0 0 1440 810" role="img" aria-labelledby="label note">'
    + '<title id="label">' + escapeXML(id + ' ' + entry[1] + ' · ' + name) + '</title>'
    + '<desc id="note">' + escapeXML((dark ? '深色' : '亮色') + '静态设计稿。' + description) + '</desc>'
    + '<g font-family="Helvetica Neue,PingFang SC,Arial Unicode MS,sans-serif">' + inner + '</g></svg>';
}
