// Append staged observations and their paired SVG files to an existing review.
// Run with a staging directory and, for an update, the previous release's design directory.
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdir, readdir, readFile, writeFile} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {buildBoard, catalog} from './studio-board.mjs';

const [stage, previous] = process.argv.slice(2);
if (!stage) throw Error('Provide the directory with notes-*.json and R1, R2, …');
const design = fileURLToPath(new URL('../', import.meta.url));
const old = previous ? JSON.parse(await readFile(path.join(previous,'tools/revision-audit.json'),'utf8')) : [];
const history = new Map(old.map(entry => [entry.id,entry]));
const notes = new Map();
for (const name of (await readdir(stage)).filter(name => /^notes-.*\.json$/.test(name))) {
  for (const [id, observations] of Object.entries(JSON.parse(await readFile(path.join(stage,name),'utf8')))) {
    assert.ok(!notes.has(id),id+' duplicate notes');
    assert.ok(Array.isArray(observations) && observations.length,id);
    notes.set(id,observations);
  }
}
const digest = svg => createHash('sha256').update(svg).digest('hex');
const audit = [], pending = [];
function metadataIn(svg,id,dark) {
  const decode = value => value.replaceAll('&lt;','<').replaceAll('&gt;','>').replaceAll('&quot;','"').replaceAll('&amp;','&');
  const title=decode(svg.match(/<title[^>]*>([^<]+)<\/title>/)[1]);
  assert.ok(title.startsWith(id+' '),title);
  const [page,state] = title.slice(id.length+1).split(' · ');
  const description=decode(svg.match(/<desc[^>]*>([^<]+)<\/desc>/)[1]);
  const prefix=(dark?'深色':'亮色')+'静态设计稿。';
  assert.ok(description.startsWith(prefix),id);
  return {page,state,notes:description.slice(prefix.length)};
}
const appearances = [['sha256','.svg'],['alternateSha256','-alt.svg']];
const current = 'boards/spec';
for (const [gi,group] of catalog.entries()) {
  for (const [si,[state,,description]] of group[5].entries()) {
    const id = 'D'+group[0]+'-'+String(si+1).padStart(2,'0');
    const prior = history.get(id);
    if (prior && !notes.has(id)) {
      assert.deepEqual([prior.page,prior.state,prior.notes],[group[1],state,description],id+' needs a reviewed update');
      for (const [key,suffix] of appearances) {
        const svg = await readFile(path.join(design,current,id+suffix),'utf8');
        assert.equal(digest(svg),prior.revisions.at(-1)[key],id+' changed outside the reviewed set');
        assert.equal(svg,await buildBoard(gi+1,si+1,key==='alternateSha256'),id+' source needs a reviewed update');
      }
      audit.push(prior);
      continue;
    }
    const revisions = prior?.revisions.map(r => ({...r})) || [];
    if (prior) {
      // A renamed state can have historical SVG titles and descriptions from an older catalog.
      if (prior.page !== group[1] || prior.state !== state || prior.notes !== description) {
        for (const r of revisions) r.metadata ??= {page:prior.page,state:prior.state,notes:prior.notes};
      }
      for (const [index,r] of revisions.entries()) {
        const dir = 'review/passes/'+r.label;
        for (const [key,suffix] of appearances) {
          const filename = id+suffix;
          const last = index === revisions.length-1;
          const bytes = await readFile(last ? path.join(previous,current,filename) : path.join(design,dir,filename));
          assert.equal(digest(bytes),r[key],id+' '+r.label);
          if (last) pending.push([dir,filename,bytes]);
        }
      }
    }
    const observations = notes.get(id);
    assert.ok(observations,id+' lacks review observations');
    for (const [index,change] of observations.entries()) {
      assert.ok(typeof change === 'string' && change.trim().length >= 8,id+' empty review');
      const revision = {label:'R'+(revisions.length+1),change};
      let stagedMeta;
      for (const [key,suffix] of appearances) {
        const filename = id+suffix;
        const svg = await readFile(path.join(stage,'R'+(index+1),filename),'utf8');
        const meta = metadataIn(svg,id,(id==='D01-04')!==(key==='alternateSha256'));
        if (stagedMeta) assert.deepEqual(meta,stagedMeta,id+' inconsistent titles in pair');
        stagedMeta=meta;
        if (meta.page !== group[1] || meta.state !== state || meta.notes !== description) revision.metadata=meta;
        revision[key] = digest(svg);
        const last = index === observations.length-1;
        if (last) assert.equal(svg,await buildBoard(gi+1,si+1,key==='alternateSha256'),filename+' differs from generator');
        pending.push([last ? current : 'review/passes/'+revision.label, filename, svg]);
      }
      revisions.push(revision);
    }
    assert.ok(revisions.length>=6,id+' needs an initial board and five reviews');
    audit.push({id,page:group[1],state,notes:description,revisions});
  }
}
const assembled = new Set(audit.map(entry=>entry.id));
assert.ok([...notes.keys()].every(id=>assembled.has(id)),'Unknown reviewed state');
assert.ok(old.every(entry=>assembled.has(entry.id)),'Missing an existing state');
for (const [dir,name,bytes] of pending) {
  await mkdir(path.join(design,dir),{recursive:true});
  await writeFile(path.join(design,dir,name),bytes);
}
await writeFile(path.join(design,'tools/revision-audit.json'),JSON.stringify(audit,null,2)+'\n');
const summary = audit.map(({id,page,state,revisions})=>({id,page,state,rounds:revisions.map(r=>r.change)}));
await writeFile(path.join(design,'review/review-data.js'),'window.SH_REVIEW = '+JSON.stringify(summary)+';\n');
console.log(audit.length+' states, '+audit.reduce((n,e)=>n+e.revisions.length*2,0)+' paired-appearance SVG files.');
