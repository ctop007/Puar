// Save an actual review version and render every board in both appearances.
// Usage: node studio-pass.mjs 02,03,04 1 /path/to/review (requires sharp)
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { createRequire } from 'node:module';
import { buildBoard, catalog, escapeXML } from './studio-board.mjs';

const [selection, pass, destination] = process.argv.slice(2);
if (!selection || !/^[1-6]$/.test(pass)) throw new Error('Specify group numbers and a round (1–6).');
const output = path.resolve(destination || path.join(os.tmpdir(), 'shoubian-studio-passes'));
const out = path.join(output, 'R' + pass);
await mkdir(out, {recursive:true});
const require = createRequire(path.join(output, 'review.cjs'));
const sharp = require(process.env.SHARP_MODULE || 'sharp');
sharp.concurrency(2);

for (const group of selection.split(',').map(Number)) {
  const meta = catalog[group - 1];
  const rows = meta[5];
  for (const alternate of [false, true]) {
    const tiles = [];
    for (const [i, [name]] of rows.entries()) {
      const code = 'D' + meta[0] + '-' + String(i + 1).padStart(2, '0');
      const stem = code + (alternate ? '-alt' : '');
      const source = await buildBoard(group, i + 1, alternate);
      const target = path.join(out, stem + '.svg');
      try {
        await writeFile(target, source, {flag:'wx'});
      } catch (error) {
        if (error.code !== 'EEXIST' || await readFile(target, 'utf8') !== source) throw new Error('Saved review version differs: ' + target);
      }
      const tile = await sharp(Buffer.from(source)).resize(480,270).png().toBuffer();
      const left = (i % 2) * 484, top = Math.floor(i / 2) * 298;
      const label = '<svg width="480" height="26"><text x="5" y="19" font-family="PingFang SC,Arial Unicode MS,sans-serif" font-size="15" fill="#ffffff">'+escapeXML(code+'   '+name)+'</text></svg>';
      tiles.push({input:tile,left,top},{input:Buffer.from(label),left,top:top+270});
    }
    const file = 'D' + meta[0] + (alternate ? '-alt' : '') + '-sheet.png';
    await sharp({create:{width:964,height:Math.ceil(rows.length/2)*298,channels:3,background:'#26323c'}}).composite(tiles).png().toFile(path.join(out,file));
  }
  console.log('R' + pass + ' · D' + meta[0] + ' · ' + (2*rows.length) + ' boards at ' + out);
}
