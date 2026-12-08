import assert from 'node:assert/strict';
import {verifyClipboardPosition} from './verify-handoffs.mjs';

// Render the same scene with one painted element hidden, so invisible carets,
// misplaced highlights and unexpected overlays fail even if their IDs survive.
function hideElement(svg, id) {
  const needle='id="'+id+'"';
  assert.ok(svg.includes(needle), '缺少绘图层 '+id);
  return svg.replace(needle,needle+' display="none"');
}
function difference(a,b) {
  let left=1440,top=810,right=-1,bottom=-1,count=0;
  for (let y=0;y<810;y++) {
    for (let x=0;x<1440;x++) {
      const offset=(y*1440+x)*4;
      if (a.readUInt32BE(offset) === b.readUInt32BE(offset)) continue;
      count++;
      left=Math.min(left,x); right=Math.max(right,x);
      top=Math.min(top,y); bottom=Math.max(bottom,y);
    }
  }
  return {left,top,right,bottom,count};
}

export async function verifyClipboardPixels(sharp,readBoard) {
  const clipboardAnchors=[], contextRegions=[];
  const raster=svg=>sharp(Buffer.from(svg),{failOn:'error'}).ensureAlpha().raw().toBuffer();
  for (const suffix of ['', '-alt']) {
    for (const state of [1,14,15]) {
      const id='D07-'+String(state).padStart(2,'0');
      const svg=await readBoard(id,suffix);
      const {anchor,frame,side}=verifyClipboardPosition(svg,state);
      const image=await raster(svg);
      const changed=async layer=>difference(image,await raster(hideElement(svg,layer)));
      const popup=await changed('clipboard-popover');
      const {x,y,w,h}=frame;
      // The outline and its shadow may extend past the filled frame. Their measured
      // bounds must surround the expected frame without touching unrelated desktop.
      assert.ok(popup.count>w*h*.25 && popup.left<=x+2 && popup.right>=x+w-3 &&
        popup.top<=y+2 && popup.bottom>=y+h-3,id+' 缺少完整可见的浮窗');
      assert.ok(popup.left>=x-64 && popup.right<=x+w+64 && popup.top>=y-64 && popup.bottom<=y+h+64,
        id+' 弹窗图层在菜单外绘制了内容');
      const locatorId=state===15?'pointer-tip':'input-caret';
      const locator=await changed(locatorId);
      const [ax,ay,by]=anchor;
      assert.ok(locator.count>8 && locator.left<=ax+2 && locator.right>=ax-2 &&
        locator.top<=ay+2 && locator.bottom>=by-2 && locator.right-locator.left<40 &&
        locator.bottom-locator.top<60,id+' 输入点或指针在最终画面中未完整露出');
      if (state===15) {
        const plain=hideElement(svg,'clipboard-popover');
        const unoccluded=difference(await raster(plain),await raster(hideElement(plain,locatorId)));
        for (const edge of ['left','right','top','bottom'])
          assert.ok(Math.abs(unoccluded[edge]-locator[edge])<=1,'鼠标箭头被浮窗遮挡 '+edge);
      }
      const highlight=await changed('selected-row');
      assert.ok(highlight.count>120 && highlight.left>=x && highlight.top>=y &&
        highlight.right<=x+w && highlight.bottom<=y+h && highlight.right-highlight.left>w*.55,
        id+' 所选条目缺少可见的行高亮');
      clipboardAnchors.push({board:id+suffix,anchor,frame,side,paintedMenuPixels:popup.count,
        paintedLocatorPixels:locator.count,paintedSelectionPixels:highlight.count});
    }

    // Remove only the chooser and its attached submenu. Compare the resulting full
    // desktop, including the source field, its caret, the mail message and app chrome.
    const base=async id=>raster(hideElement(await readBoard(id,suffix),'clipboard-popover'));
    const preferences=await raster(await readBoard('D07-07',suffix));
    const clear=await readBoard('D07-08',suffix);
    assert.ok(preferences.equals(await raster(hideElement(clear,'clipboard-clear-sheet'))),
      '清空确认改变了来源设置窗 '+suffix);
    contextRegions.push({from:'D07-07'+suffix,to:'D07-08'+suffix,box:[0,0,1440,810],
      hidden:'clipboard-clear-sheet',differencePixels:0});

    const before=await base('D07-11');
    for (const id of ['D07-12','D07-13']) {
      assert.ok(before.equals(await base(id)),'返回或收藏时更改了原邮件或插入位置 '+id+suffix);
      contextRegions.push({from:'D07-11'+suffix,to:id+suffix,box:[0,0,1440,810],hidden:'clipboard-popover',differencePixels:0});
    }

  }
  return {clipboardAnchors,contextRegions};
}
