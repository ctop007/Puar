import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { buildBoard, catalog } from './studio-board.mjs';

const check = process.argv.includes('--check');
const directory = new URL('../boards/spec/', import.meta.url);
let count = 0;
for (const [groupIndex, group] of catalog.entries()) {
  for (const [stateIndex] of group[5].entries()) {
    const id = 'D' + group[0] + '-' + String(stateIndex + 1).padStart(2, '0');
    for (const alternate of [false, true]) {
      const file = new URL(id + (alternate ? '-alt.svg' : '.svg'), directory);
      const svg = await buildBoard(groupIndex + 1, stateIndex + 1, alternate);
      if (check) {
        assert.equal(await readFile(file, 'utf8'), svg, id + ' 与当前出图源码不一致');
      } else {
        await writeFile(file, svg);
      }
      count++;
    }
  }
}
console.log(count + (check ? ' 张终稿与源码一致。' : ' 张终稿已写入图册。'));
