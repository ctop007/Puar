import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import {fileURLToPath} from 'node:url';
import {verifyHandoffs} from './verify-handoffs.mjs';
import {verifyGallery, verifyReview} from './verify-gallery.mjs';

const galleryURL = new URL('../gallery/index.html', import.meta.url);
const audit = JSON.parse(fs.readFileSync(new URL('revision-audit.json', import.meta.url), 'utf8'));
assert.equal(new Set(audit.map(e=>e.id)).size,audit.length);

const boards = new Map();
const originals = new Map();

function record(map, src, expected, metadata) {
  assert.equal(src, expected, '图册引用与状态编号不符');
  assert.ok(!map.has(src), '重复展示资源 ' + src);
  const file = fileURLToPath(new URL(src, galleryURL));
  map.set(src, {file, ...metadata});
}

const navigation = verifyGallery({
  checkSpec({src, id, alternate, position, page, state, notes}) {
    const entry = audit[position];
    assert.equal(entry.id, id);
    assert.equal(entry.page, page);
    assert.equal(entry.state, state);
    assert.equal(entry.notes, notes);
    const dark = (id === 'D01-04') !== alternate;
    const key = alternate ? 'alternateSha256' : 'sha256';
    assert.deepEqual(entry.revisions.map(revision => revision.label), entry.revisions.map((_,i)=>'R'+(i+1)));
    record(boards, src, '../boards/spec/' + id + (alternate ? '-alt' : '') + '.svg', {
      sha256: entry.revisions.at(-1)[key],
      title: id + ' ' + page + ' · ' + state,
      description: (dark ? '深色' : '亮色') + '静态设计稿。' + notes,
    });
  },
  checkRef({src, group, suffix}) {
    record(originals, src, '../boards/imagegen/D' + group + suffix + '.png', {});
  },
});

assert.equal(boards.size, audit.length * 2);
assert.equal(originals.size, 22);
const priorVersions = verifyReview(audit, boards);
for (const group of ['D03-01','D04-01']) {
  for (const suffix of ['.svg','-alt.svg']) {
    boards.get('../boards/spec/'+group+suffix).captureFile = boards.get('../boards/spec/D02-02'+suffix).file;
  }
}
// These new boards use the current capture-release desktop even in their earliest review rounds.
for (const entry of [...boards.values(), ...priorVersions]) {
  if (/D05-11(?:-alt)?\.svg$/.test(entry.file)) {
    const suffix = entry.file.endsWith('-alt.svg') ? '-alt.svg' : '.svg';
    entry.desktopFile = boards.get('../boards/spec/D05-08'+suffix).file;
    entry.captureFile = boards.get('../boards/spec/D02-02'+suffix).file;
  }
}
await verifyHandoffs(async (group,state,alternate) => {
  const id='D'+String(group).padStart(2,'0')+'-'+String(state).padStart(2,'0');
  return fs.readFileSync(boards.get('../boards/spec/'+id+(alternate?'-alt':'')+'.svg').file,'utf8');
});
const concepts = ['native-study.png', 'overlay-study.png', 'clipboard-shelf-study.png', 'clipboard-caret-study.png'].map(name => ({
  file: fileURLToPath(new URL('../review/' + name, galleryURL)),
}));
// Parse the actual files before comparing hashes. A generator can hash malformed XML.
execFileSync('python3', [fileURLToPath(new URL('verify-images.py', import.meta.url))], {
  input: JSON.stringify([...boards.values(), ...priorVersions, ...originals.values(), ...concepts]),
  stdio: ['pipe', 'inherit', 'inherit'],
});
for (const {file, sha256} of [...boards.values(), ...priorVersions]) {
  assert.equal(createHash('sha256').update(fs.readFileSync(file)).digest('hex'), sha256, file);
}
console.log(`通过文件校验和交互模拟。共 ${audit.length} 个状态、${boards.size} 张终稿、${priorVersions.length} 张早期版本、${originals.size} 张原稿和 ${concepts.length} 张探索图。`);
console.log(`评审导航覆盖 ${navigation.linkedStates} 个起点、${navigation.links} 条有向链接。`);
