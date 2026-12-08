// Usage: SHARP_MODULE=/path/to/sharp node design/tools/verify-raster.mjs [report.json]
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
import {readFile,writeFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {verifyClipboardPixels} from './verify-clipboard-raster.mjs';
const require = createRequire(import.meta.url);
const sharp = require(process.env.SHARP_MODULE || 'sharp');
sharp.concurrency(2);
const root = new URL('../',import.meta.url);
const audit = JSON.parse(await readFile(new URL('tools/revision-audit.json',root),'utf8'));
const raw = async file => {
  const {info,data} = await sharp(fileURLToPath(file),{failOn:'error'}).ensureAlpha().raw().toBuffer({resolveWithObject:true});
  assert.deepEqual([info.width,info.height,info.channels],[1440,810,4],file.href);
  const colors = new Set();
  for(let y=3;y<810;y+=17) for(let x=3;x<1440;x+=17) {
    const off=(1440*y+x)*4;
    assert.equal(data[off+3],255,file.href);
    colors.add(data.readUInt32BE(off));
  }
  assert.ok(colors.size>10,file.href);
  return data;
};
const maskResults = {};
const closed = {};
for(const suffix of ['', '-alt']) closed[suffix] = await raw(new URL('boards/spec/D05-08'+suffix+'.svg',root));
async function validateSelection(file, suffix, data) {
  const source=await readFile(file,'utf8');
  const opening=source.match(/<clipPath id="d05-region">\s*<rect\b([^>]+)/);
  assert.ok(opening,file.href);
  const [x,y,w,h]=['x','y','width','height'].map(key=>Number(opening[1].match(new RegExp('\\b'+key+'="([^"]+)"'))[1]));
  const original=closed[suffix];
  let changed=0, outside=0;
  for(let row=0;row<810;row++) for(let col=0;col<1440;col++) {
    const off=(row*1440+col)*4;
    if (data.readUInt32BE(off)===original.readUInt32BE(off)) continue;
    changed++;
    if(col<x || col>=x+w || row<y || row>=y+h) outside++;
  }
  assert.ok(changed>0,file.href);
  assert.equal(outside,0,file.href);
  maskResults[file.pathname.split('/').at(-1)]={box:[x,y,w,h],changedPixels:changed,outsidePixels:outside};
}
const changes = Array(Math.max(...audit.map(e=>e.revisions.length))-1).fill(0), finals = new Map();
const queue = [...audit];
async function worker() {
  for (let entry; (entry=queue.shift()); ) {
    const pairing=[];
    for(const suffix of ['', '-alt']) {
      let previous;
      for(let round=1;round<=entry.revisions.length;round++) {
        const name=entry.id+suffix+'.svg';
        const file=new URL((round===entry.revisions.length?'boards/spec/':'review/passes/R'+round+'/')+name,root);
        const pixels=await raw(file);
        const hash=createHash('sha256').update(pixels).digest('hex');
        if(previous && hash!==previous) changes[round-2]++;
        pairing[round] ??= [];
        pairing[round].push(hash);
        previous=hash;
        if(round===entry.revisions.length) {
          const identical=finals.get(hash)||[];
          identical.push(name); finals.set(hash,identical);
          if(entry.id.startsWith('D05-')&&entry.id!=='D05-08') await validateSelection(file,suffix,pixels);
        }
      }
    }
    for(const pair of pairing.slice(1)) assert.notEqual(pair[0],pair[1],entry.id);
  }
}
await Promise.all(Array.from({length:4},worker));
const [preview, chooser] = await Promise.all(['review/clipboard-at-caret.png','boards/spec/D07-01.svg']
  .map(path => raw(new URL(path,root))));
assert.ok(preview.equals(chooser),'剪贴板 PNG 预览与当前规范稿不一致');
const {clipboardAnchors,contextRegions}=await verifyClipboardPixels(sharp,(id,suffix)=>
  readFile(new URL('boards/spec/'+id+suffix+'.svg',root),'utf8'));
for (const suffix of ['', '-alt']) {
  const boardFile=(id,dir)=>new URL(dir+id+suffix+'.svg',root);
  // R6 is the retained pre-popover release for these three boards. Preserve its
  // original unobscured mail-area comparison as well as the current recording check.
  for (const [from,to,[x,y,w,h],dir] of [
    ['D07-11','D07-12',[0,0,1440,408],'review/passes/R6/'],
    ['D07-11','D07-13',[0,0,1440,408],'review/passes/R6/'],
    ['D09-02','D09-03',[101,184,638,358],'boards/spec/'],
  ]) {
    const [a,b]=await Promise.all([from,to].map(id=>raw(boardFile(id,dir))));
    for(let row=y;row<y+h;row++) {
      const start=(row*1440+x)*4,end=start+w*4;
      assert.ok(a.subarray(start,end).equals(b.subarray(start,end)),from+' / '+to+suffix+' changed original context at row '+row);
    }
    contextRegions.push({from:from+suffix,to:to+suffix,directory:dir,box:[x,y,w,h],differencePixels:0});
  }
}
const report={renderer:'librsvg '+sharp.versions.rsvg+' / sharp '+sharp.versions.sharp,canvas:[1440,810],
  decoded:audit.reduce((n,e)=>n+e.revisions.length*2,0),finalBoards:audit.length*2,pairsChecked:audit.reduce((n,e)=>n+e.revisions.length,0),
  changedBoardImagesByPass:changes,identicalFinalImages:[...finals.values()].filter(group=>group.length>1),
  d05AgainstClosedDesktop:maskResults,contextRegions,clipboardAnchors};
if(process.argv[2]) await writeFile(process.argv[2],JSON.stringify(report,null,2)+'\n');
console.log(JSON.stringify({...report,d05AgainstClosedDesktop:Object.keys(maskResults).length},null,2));
