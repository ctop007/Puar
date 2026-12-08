import {fieldAtlasCapture as source, fieldAtlasDesktop} from './d05-desktop.mjs';
import {rect, circle, line, text, icon, palette, desktop, finder, brand, actions, lamps, shadow, button, code} from './studio-utility-primitives.mjs';

const [sx, sy, sw, sh] = source;
const map = [901, 220, 365, 349];
const hiddenSource = (dark,showCoordinates=true) => '<defs>' + fieldAtlasDesktop(dark,showCoordinates) + '</defs>';
function crop(x, y, w, h, bounds = source) {
  return `<svg x="${x}" y="${y}" width="${w}" height="${h}" viewBox="${bounds.join(' ')}" preserveAspectRatio="xMidYMid meet"><use href="#d05-desktop"/></svg>`;
}
const stroke = (d, color, width = 1.6) =>
  `<path d="${d}" fill="none" stroke="${color}" stroke-linecap="round" stroke-linejoin="round" stroke-width="${width}"/>`;
const moved = (x,y,inside) => `<g transform="translate(${x} ${y})">${inside}</g>`;

function cross(x,y) {
  const glyph = 'M-12 0H-3m6 0h9M0-12v9m0 6v9';
  return moved(x,y,stroke(glyph,'#26313c',3.8)+stroke(glyph,'#fff',1.6)+circle(0,0,1.4,'#141722'));
}
function sizeTag(x,y,label, extra='') {
  const textWidth = [...label].reduce((sum,c)=>sum+(c.codePointAt(0)>255?15:9),0);
  const width = extra ? Math.max(152,textWidth+36+[...extra].length*14) : Math.max(105, textWidth+25);
  return rect(x,y,width,31,'#20262b',7,'#a8b9c0',.8)+code(x+12,y+21,label,14,'#fff',600)+
    (extra?text(x+width-11,y+21,extra,13,'#dae5eb',450,'end'):'');
}
function selection(bounds, handles=true) {
  const [x,y,w,h]=bounds;
  const outside = `M0 0h1440v810H0z M${x} ${y}v${h}h${w}v-${h}z`;
  const corners = [[x,y],[x+w,y],[x,y+h],[x+w,y+h]];
  return `<path d="${outside}" fill="#101920" fill-opacity=".46" fill-rule="evenodd"/>`+
    rect(x,y,w,h,'none',0,'#fff',2)+
    (handles?corners.map(([hx,hy])=>rect(hx-3.5,hy-3.5,7,7,'#fff',1,'#397ac0',1.2)).join(''):'');
}
function captureActions() {
  const p = palette(true);
  const items = [['pen','标注'],['pin','贴图'],['translate','翻译'],['clip','复制'],['cross','取消']];
  const x=sx+sw-451, y=sy+sh+13;
  return rect(x,y,451,48,'#24292d',12,'#899295',1)+items.map(([key,label],i)=>{
    const xx=x+6+i*89;
    const primary=key==='clip';
    return (primary ? rect(xx,y+6,84,36,'#3a65a0',7) : '')+
      (key==='cross' ? line(xx+1,y+12,xx+1,y+36,'#60676b') : '')+
      icon(key,xx+12,y+14,20,p.text)+text(xx+38,y+30,label,16,p.text,primary?650:500);
  }).join('');
}
function notice(x,y,w,p,title,body,labels,kind='normal') {
  const h=labels.length?170:100;
  return shadow(x,y,w,h,13,p)+brand(x+21,y+18,24,p.blue)+text(x+58,y+40,title,21,p.text,650)+
    body.map((row,i)=>text(x+24,y+75+i*26,row,16,p.sub)).join('')+
    (kind==='closePins'? button(x+w-219,y+h-52,labels[0],p,'danger',107)+button(x+w-102,y+h-52,labels[1],p,'primary',78) : labels.length?actions(x+w-23,y+h-52,labels,p):'');
}
// RGB samples from the 2× source render centered at display point (1046, 431).
const retinaSamples = [
  [
    '808f7dd3d9b9d3d9b9d3d9b9d3d9b99eaa933f554e435850ced5b5d3d9b9d3d9b9d0d5b4c2cba9',
    'a2ad95d3d9b9d3d9b9d3d9b9d3d9b97c8b7a3f554e51655bc2caa8b4bf9ba8b48fa0ac87a1ad87',
    'c3ccaed3d9b9d3d9b9ced6b5c3cbaa687a693f554e41564f7d8d738f9e80a0ac8fc6ceacd1d7b8',
    'c5cdabb8c29eaab590a0ac86a1ad888b997d4358513f554e4358506f8070b9c2a6d3d9b9d3d9b9',
    'a1ad88acb691b8c09ec5ccabd0d7b7d3d9b9c8d0b2b9c2a6ced4b5d3d9b9d3d9b9d3d9b9d3d9b9',
    'd1d6b6d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9',
    'd3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9',
    'd3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9',
    'd3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d1d8b8c7ceadbbc5a3b1bb96',
    'd3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d1d6b6c5ccabb8c29facb792a1ae88a0ac87a0ac87a0ac87',
    'd3d9b9cfd6b5c3cbaab7c19dabb692a1ad88a0ac87a0ac87a0ac87a0ac87a0ac87a5b18cb0ba96',
    'aab590a0ac86a0ac87a0ac87a0ac87a0ac87a0ac87a7b28eb3be9ac1c8a6cdd3b2d3d9b9d3d9b9',
    'a0ac87a0ac87a0ac87a9b490b4bf9bc2c9a7ced5b4d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9d3d9b9',
  ],
  [
    'a4b0906979596979596979596979598f9c7cd2dbbccfd9ba6d7c5c6979596979596d7c5c778564',
    '8c9a7a697959697959697959697959a7b394d2dbbcc6d0b076866482906d8c997694a07a929f7a',
    '7383636979596979596c7b5b778564b7c0a0d2dbbcd1dabaa9b5929ca985919e7c7483626a7b5b',
    '758462808d6c8b987594a07a929f7ba0ac8acfd8b9d2dbbcd0d9bab0bc9d7b8b6a697959697959',
    '929f7b8a97737f8d6a7483636b7b5a697959717f607b8b6a6c7d5d697959697959697959697959',
    '6b7b5a697959697959697959697959697959697959697959697959697959697959697959697959',
    '697959697959697959697959697959697959697959697959697959697959697959697959697959',
    '697959697959697959697959697959697959697959697959697959697959697959697959697959',
    '6979596979596979596979596979596979596979596979596979596b7a5a7383617c8b6886946f',
    '6979596979596979596979596979596b7b5a7483637f8d6b899772929f7a93a07b93a07b93a07b',
    '6979596b7b5b758564808f6b8b9874929f7b93a07b93a07b93a07b93a07b93a07b909c78869370',
    '8c987494a07a93a07b93a07b93a07b93a07b93a07b8d9b7682906e7888656f7e5d697959697959',
    '93a07b93a07b94a07a8c9a7682906d7786646e7c5c697959697959697959697959697959697959',
  ],
];

function pixelLoupe(x,y,p,dark) {
  const scale=8, n=13, pad=9, side=n*scale, outer=side+2*pad;
  let s=rect(x,y,outer,outer+33,p.win,9,p.line);
  retinaSamples[dark?1:0].forEach((row,dy)=>{
    row.match(/.{6}/g).forEach((hex,dx)=>{ s+=rect(x+pad+dx*scale,y+pad+dy*scale,scale,scale,'#'+hex); });
  });
  for(let i=0;i<=n;i++) {
    s+=line(x+pad+i*scale,y+pad,x+pad+i*scale,y+pad+side,'#768283',.55)+line(x+pad,y+pad+i*scale,x+pad+side,y+pad+i*scale,'#768283',.55);
  }
  return s+rect(x+pad+6*scale,y+pad+6*scale,scale,scale,'none',0,'#fff',2)+
    text(x+outer/2,y+outer+19,'Retina · 2×',15,p.text,550,'middle');
}
function capture(state,dark,p) {
  let s=fieldAtlasDesktop(dark);
  if(state===3) return s;
  if(state===4) return s+notice(471,275,498,p,'需要屏幕录制权限',
    ['只截取你选择的屏幕区域，不录制音频。','授权后回到此处，再次发起截图。'],['取消','打开系统设置']);
  if(state===5) {
    // Actual adjacent display canvases, each with independent logical coordinates.
    s=rect(0,0,1440,810,'#20252a')+hiddenSource(dark);
    s+='<svg x="0" y="110" width="574" height="323" viewBox="0 0 1440 810">'+desktop(dark,p)+finder(p)+'</svg>'+
       crop(582,110,858,483,[0,0,1440,810]);
    const b=[683,225,623,239];
    return s+'<defs><clipPath id="capture-display">'+rect(582,110,858,483,'#fff')+'</clipPath></defs><g clip-path="url(#capture-display)">'+selection(b)+'</g>'+
      sizeTag(683,185,'1046 × 401 px','1×')+cross(1304,461)+
      text(14,463,'内建显示器 · 2×',17,'#cbd4d7')+text(600,623,'外接显示器 · 1×',17,'#fff');
  }
  if(state===7) {
    return s+selection([867,498,12,8])+cross(868,498)+sizeTag(886,462,'12 × 8 px')+
      rect(886,508,287,50,p.win,9,p.line)+button(894,516,'取消',p,'normal',62)+button(965,516,'重新框选',p,'primary',92)+
      '<g opacity=".40">'+button(1067,516,'完成',p,'normal',91)+'</g>';
  }
  if(state===8) return s+'<g opacity=".22">'+rect(0,0,1440,810,'#101920')+'</g>'+cross(525,385)+sizeTag(546,396,'拖动以重新框选');
  s+=selection(source);
  if(state===2) return s+captureActions()+sizeTag(sx,sy-39,sw+' × '+sh+' px');
  if(state===6) return s+sizeTag(sx,sy-39,sw*2+' × '+sh*2+' px','2×')+cross(1046,431)+pixelLoupe(1070,449,p,dark);
  return s+sizeTag(sx,sy-39,sw+' × '+sh+' px')+cross(sx+sw,sy+sh);
}

const marks = {
  rect:'M2 3h18v15H2z',arrow:'M2 17 19 2m-7 0h7v7',
  text:'M2 3h18m-9 0v16m-4 0h8', mosaic:'M2 3h7v6H2zm8 6h7v6h-7zM3 15h6v5H3zm13-12h5v6h-5z',
  undo:'M3 10l5-5m-5 5 5 5M4 10h9a6 6 0 0 1 6 6', redo:'m18 10-5-5m5 5-5 5m4-5H9a6 6 0 0 0-6 6',
};
function tool(x,y,key,label,active,p,disabled=false) {
  const drawing=(active?rect(x,y,79,36,p.tint,7):'')+moved(x+7,y+8,stroke(marks[key],active?p.blue:p.sub))+
    text(x+34,y+24,label,15,active?p.blue:p.text,active?650:500);
  return disabled?'<g opacity=".38">'+drawing+'</g>':drawing;
}
function editor(state,dark,p) {
  const x=125,y=78,w=1190,h=638, top=y+56, trayY=top+55, shot=[203,247,1034,405];
  let s=desktop(dark,p,'手作')+hiddenSource(dark,state!==3)+shadow(x,y,w,h,15,p)+lamps(x+23,y+27)+text(x+93,y+34,'截图标注',19,p.text,650);
  s+=button(x+w-237,y+12,'保存 PNG',p,'normal',104);
  s+=state===4 ? rect(x+w-124,y+12,105,34,p.tint,8)+icon('check',x+w-113,y+19,19,p.blue)+text(x+w-85,y+35,'已复制',15,p.text,550)
    : button(x+w-124,y+12,'复制图片',p,'primary',105);
  s+=line(x,top,x+w,top,p.line);
  [['rect','矩形'],['arrow','箭头'],['text','文字'],['mosaic','马赛克']].forEach(([key,label],i)=>{
    s+=tool(x+21+i*85,top+9,key,label,(state===2&&i===0)||(state===3&&i===3),p);
  });
  s+=line(x+374,top+15,x+374,top+39,p.line)+tool(x+393,top+9,'undo','撤销',false,p,state===1)+tool(x+478,top+9,'redo','重做',false,p,state!==5);
  if(state===2 || state===3) {
    const styleX=x+w-201;
    s+=line(styleX-16,top+13,styleX-16,top+42,p.line);
    if(state===2) s+=rect(styleX,top+10,65,34,p.surface,7,p.line)+circle(styleX+19,top+27,8,'#bf5144')+
      icon('down',styleX+39,top+20,13,p.sub)+rect(styleX+74,top+10,101,34,p.surface,7,p.line)+
      line(styleX+85,top+27,styleX+103,top+27,p.sub,3)+text(styleX+112,top+32,'3 pt',15,p.text)+icon('down',styleX+151,top+20,13,p.sub);
    else s+=text(styleX+3,top+33,'色块大小',16,p.sub)+rect(styleX+80,top+10,95,34,p.surface,7,p.line)+
      text(styleX+94,top+32,'6 px',16,p.text,550)+icon('down',styleX+150,top+20,13,p.sub);
  }
  s+=rect(x+1,trayY,w-2,487,dark?'#1c1f22':'#d8dadd')+line(x,trayY,x+w,trayY,p.line)+
    rect(shot[0]-2,shot[1]-1,shot[2]+4,shot[3]+4,'#17232a26',1)+crop(...shot);
  if([2,4,5,6,7,8].includes(state)) {
    const bx=219,by=276,bw=470,bh=90;
    s+=rect(bx,by,bw,bh,'none',0,'#bf5144',3);
    if(state===2) s+=[[bx,by],[bx+bw,by],[bx,by+bh],[bx+bw,by+bh]].map(([xx,yy])=>rect(xx-4,yy-4,8,8,'#fff',0,'#3c73c0',1.5)).join('')+
      stroke('M786 396 701 350m8 16-8-16 18-2','#bf5144',3);
  }
  if(state===3) {
    const mosaicColors=['#788e86','#98aaa1','#aab6a2','#647c75','#c4cbb6','#7a9286'];
    s+='<g id="flattened-redaction">'+Array.from({length:80},(_,i)=>rect(899+i%20*6,629+Math.floor(i/20)*5,6,5,mosaicColors[(i*7+Math.floor(i/20)*3)%6])).join('')+'</g>'+
      rect(855,429,104,30,'#f4c6a0',3)+text(866,450,'核对路线',17,'#503524',640)+stroke('M961 445l59-23m-10-1 10 1-6 8','#b55a33',2);
  }
  const status=state===5?'已撤销一个标注':sw+' × '+sh+' px';
  s+=text(x+23,y+h-16,status,15,p.sub,520)+text(x+w-23,y+h-16,'94%',15,p.sub,500,'end');
  if(state<6) return s;
  s+=rect(x+1,y+1,w-2,h-2,dark?'#111317':'#1f282c',14).replace('/>',' fill-opacity=".22"/>');
  if(state===6) return s+notice(485,242,470,p,'保存更改吗？',['尚未保存的标注将被舍弃。'],['取消','不保存','保存']);
  if(state===7) return s+notice(461,249,518,p,'未能保存图片',['当前位置不可写。截图和标注仍可继续编辑。'],['继续编辑','选择其他位置']);
  const bx=457,by=185,bw=526,bh=311;
  return s+shadow(bx,by,bw,bh,13,p)+text(bx+26,by+42,'保存截图',23,p.text,650)+
    [['存储为','截图-2026-11-28.png'],['位置','桌面'],['格式','PNG 图像']].map(([label,value],i)=>
      text(bx+83,by+97+i*52,label,16,p.sub,470,'end')+rect(bx+99,by+73+i*52,bw-127,34,p.surface,6,i===0?p.blue:p.line,i===0?2:1)+text(bx+109,by+96+i*52,value,16,p.text)+
      (i===1?icon('down',bx+bw-57,by+82+i*52,16,p.sub):'')).join('')+
    line(bx,by+241,bx+bw,by+241,p.line)+actions(bx+bw-24,by+257,['取消','保存'],p);
}

function pin(x,y,w,dark,p,{opacity=1,controls=true}={}) {
  const h=w*sh/sw;
  const art=rect(x-3,y+5,w+6,h+2,'#101d2339',3)+rect(x-1,y-1,w+2,h+2,p.line,2)+crop(x,y,w,h);
  const toolbar=rect(x+w-143,y+9,134,36,dark?'#343b3e':'#f9faf6',8,p.line)+icon('pin',x+w-131,y+17,19,p.blue)+
    line(x+w-102,y+16,x+w-102,y+38,p.line)+icon('clip',x+w-91,y+17,19,p.sub)+line(x+w-61,y+16,x+w-61,y+38,p.line)+
    moved(x+w-43,y+20,stroke('M2 2l12 12M14 2 2 14',p.sub,1.8));
  const grip=moved(x+w-16,y+h-15,stroke('M1 12 12 1m-5 11 5-5',p.muted,1.5));
  return `<g opacity="${opacity}">${art}</g>`+(controls?toolbar+grip:'');
}
function contextMenu(x,y,p) {
  const rows=[['复制图片','⌘C'],['不透明度','100%  ›'],['还原大小',''],['始终置顶','✓'],['关闭贴图','⌘W']];
  return shadow(x,y,237,211,9,p)+rows.map(([name,value],i)=>text(x+15,y+30+i*37,name,16,i===4?p.red:p.text,480)+
    text(x+218,y+30+i*37,value,15,p.sub,480,'end')).join('')+line(x+10,y+155,x+227,y+155,p.line);
}
function pinManager(p) {
  const x=300,y=146,w=485,h=299;
  let s=shadow(x,y,w,h,13,p)+text(x+22,y+39,'贴图管理',23,p.text,650);
  [[source,'潮汐指南','内建显示器'],[map,'海岸图','外接显示器']].forEach(([bounds,label,display],i)=>{
    const yy=y+58+i*79;
    s+=rect(x+12,yy,w-24,72,i?p.win:p.tint,7)+crop(x+24,yy+10,110,52,bounds)+text(x+149,yy+29,label,17,p.text,600)+text(x+149,yy+53,display,15,p.sub,470)+text(x+w-27,yy+40,i?'已收起':'可见',15,p.sub,480,'end');
  });
  return s+line(x,y+225,x+w,y+225,p.line)+actions(x+w-18,y+242,['关闭所选','定位所选'],p);
}
function pins(state,dark,p) {
  let s=desktop(dark,p,'访达')+finder(p)+hiddenSource(dark);
  if(state===3) return s+rect(1384,279,69,112,p.surface,12,p.line)+icon('pin',1400,296,23,p.blue)+text(1412,350,'2',22,p.text,600,'middle')+
    icon('back',1404,363,16,p.sub);
  const x=state===6?623:state===7?373:505,y=state===6?149:204,w=state===6?755:716;
  s+=pin(x,y,w,dark,p,{opacity:state===2?.50:1,controls:state!==4});
  if(state===2) {
    return s+rect(x+w-228,y+49,218,112,p.surface,9,p.line)+text(x+w-212,y+76,'不透明度',16,p.text,550)+text(x+w-26,y+76,'50%',16,p.sub,500,'end')+
      line(x+w-208,y+104,x+w-32,y+104,p.line,4)+line(x+w-208,y+104,x+w-120,y+104,p.blue,4)+circle(x+w-120,y+104,7,p.surface,p.line)+
      text(x+w-25,y+145,'还原 100%',15,p.blue,600,'end');
  }
  if(state===4) return s+contextMenu(914,354,p);
  if(state===5) return s+pinManager(p);
  if(state===6) return s+rect(1084,sy-110,294,43,p.surface,8,p.line)+icon('screen',1095,sy-97,18,p.sub)+
    text(1120,sy-83,'外接显示器 · 1×',15,p.text)+text(1365,sy-83,'移回主屏',15,p.blue,550,'end');
  if(state===7) return s+rect(486,524,479,40,p.surface,9,p.line)+icon('screen',501,534,19,p.blue)+text(535,550,'外接显示器已断开，贴图已移回主屏。',16,p.text)+
    text(950,550,'定位贴图',15,p.blue,550,'end');
  if(state===8) return s+rect(300,395,210,201,p.line,1)+crop(301,396,208,199,map)+
    notice(475,299,487,p,'关闭全部贴图？',['将关闭两张贴图，磁盘上的源图片会保留。'],['关闭全部','取消'],'closePins');
  return s;
}

export function captureScene({group,state,dark}) {
  const p=palette(dark);
  if(group===2) return capture(state,dark,p);
  if(group===3) return editor(state,dark,p);
  return pins(state,dark,p);
}
