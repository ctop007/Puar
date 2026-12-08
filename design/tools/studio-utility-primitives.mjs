// Vector primitives for the three native utility surfaces. Coordinates are on the 1440 × 810 review board.
export const esc = value => String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
export const rect = (x,y,w,h,fill,r=0,stroke='none',sw=1) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`;
export const line = (x1,y1,x2,y2,color,width=1,dash='') => `<path d="M${x1} ${y1}L${x2} ${y2}" fill="none" stroke="${color}" stroke-width="${width}"${dash?' stroke-dasharray="'+dash+'"':''}/>`;
const sans = 'Arial, PingFang SC, Hiragino Sans GB, sans-serif';
const mono = 'SF Mono, Menlo, monospace';
export const text = (x,y,label,size,fill,weight=400,align='start',font=sans) => `<text x="${x}" y="${y}" text-anchor="${align}" font-family="${font}" font-size="${size}" font-weight="${weight}" fill="${fill}">${esc(label)}</text>`;
export const code = (x,y,label,size,fill,weight=500,align='start') => text(x,y,label,size,fill,weight,align,mono);
export const circle=(x,y,r,fill,stroke='none',sw=1)=>`<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`;
const art={
  search:'<circle cx="10" cy="10" r="6.5"/><path d="m15 15 5 5"/>',
  crop:'<path d="M5 2v15a2 2 0 0 0 2 2h15M2 5h15a2 2 0 0 1 2 2v15"/>',
  pen:'<path d="m4 15 11-11 4 4L8 19l-5 2zM13 6l4 4"/>',
  pin:'<path d="m8 4 9 0-2 6 4 4H5l4-4zM12 14v7"/>',
  translate:'<path d="M2 5h12m-7-3v3m-2 3 6 7m1-9c-2 4-4 7-9 10m11 4 4-11 4 11m-7-3h6"/>',
  clip:'<rect x="5" y="5" width="14" height="16" rx="2"/><rect x="8" y="2" width="8" height="5" rx="1.7"/>',
  clipTranslate:'<path d="M14 5h2a2 2 0 0 1 2 2v3m-6 11H5a2 2 0 0 1-2-2V7q0-2 2-2h2"/><rect x="7" y="2" width="7" height="5" rx="1.6"/><path d="m13 21 4-11 4 11m-6.5-4h5"/>',
  cross:'<path d="m6 6 12 12m0-12L6 18"/>',
  check:'<path d="m4 12 5 5 11-11"/>',task:'<rect x="3" y="3" width="18" height="18" rx="4"/><path d="m7 12 3 3 7-7"/>',
  record:'<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="4" fill="currentColor" stroke="none"/>',
  network:'<rect x="8" y="2" width="8" height="6" rx="1.4"/><rect x="2" y="16" width="7" height="5" rx="1"/><rect x="15" y="16" width="7" height="5" rx="1"/><path d="M12 8v4H5.5v4m6.5-4h6.5v4"/>',
  gear:'<path d="m10 3 4 0 1 3 3 0 2 3-2 3 2 2-2 4-3 0-1 3h-4l-1-3-3 0-2-4 2-2-2-3 2-3h3z"/><circle cx="12" cy="12" r="2.5"/>',
  exit:'<path d="M9 4H4v16h5m6-13 5 5-5 5m-6-5h11"/>',
  clock:'<circle cx="12" cy="12" r="9"/><path d="M12 6v6l4 2"/>',
  down:'<path d="m5 9 7 7 7-7"/>',right:'<path d="m9 5 7 7-7 7"/>',back:'<path d="m15 5-7 7 7 7"/>',
  mic:'<rect x="9" y="2" width="6" height="13" rx="3"/><path d="M5 10v2a7 7 0 0 0 14 0v-2m-7 9v3m-4 0h8"/>',
  sound:'<path d="M3 9h4l5-4v14l-5-4H3zM15 8q5 4 0 8m3-11q8 7 0 14"/>',
  screen:'<rect x="2" y="3" width="20" height="15" rx="2"/><path d="M8 21h8m-4-3v3"/>',
  window:'<rect x="2" y="4" width="20" height="16" rx="2.5"/><path d="M2 9h20m-17-2.5h.1m2.7 0h.1"/>',
  scope:'<path d="M3 8V3h5m8 0h5v5m0 8v5h-5m-8 0H3v-5"/>',
  movie:'<rect x="2" y="4" width="15" height="16" rx="2"/><path d="m17 9 5-3v12l-5-3z"/>',
  stop:'<rect x="5" y="5" width="14" height="14" rx="2" fill="currentColor" stroke="none"/>',
  pause:'<path d="M8 5v14m8-14v14" stroke-width="3.5"/>',play:'<path d="m6 4 13 8-13 8z" fill="currentColor" stroke="none"/>',
  folder:'<path d="M2 6h7l2 3h11v10H2z"/>',doc:'<path d="M5 2h9l5 5v15H5zM14 2v6h5M8 12h8m-8 4h8"/>',
  wifi:'<path d="M2 8a16 16 0 0 1 20 0M5 11a11 11 0 0 1 14 0m-11 3a7 7 0 0 1 8 0m-6 3a3 3 0 0 1 4 0"/><circle cx="12" cy="20" r="1" fill="currentColor"/>',
  battery:'<rect x="1.5" y="6.5" width="19" height="11" rx="2.5"/><path d="M23 10v4M4.5 9h12v6h-12z" fill="currentColor" stroke="none"/>',
  tune:'<path d="M3 7h8m5 0h5M3 17h2m5 0h11"/><circle cx="13" cy="7" r="2"/><circle cx="7" cy="17" r="2"/>',
  dot:'<circle cx="5" cy="12" r="1" fill="currentColor"/><circle cx="12" cy="12" r="1" fill="currentColor"/><circle cx="19" cy="12" r="1" fill="currentColor"/>',
  warn:'<path d="m12 3 10 17H2zM12 9v5m0 2v1"/>',lock:'<rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3m-4 5v2"/>',
  refresh:'<path d="M20 11a8 8 0 1 0-2 7m2-14v6h-6"/>',disk:'<path d="M5 5h14l3 12v3H2v-3zM3 16h18m-4 2h2"/>',
  globe:'<circle cx="12" cy="12" r="9"/><ellipse cx="12" cy="12" rx="4" ry="9"/><path d="M3 12h18"/>',
  route:'<circle cx="5" cy="5" r="2"/><circle cx="19" cy="19" r="2"/><path d="M7 5h8a4 4 0 0 1 0 8H9a3 3 0 0 0 0 6h8"/>',
  list:'<path d="M8 5h13M8 12h13M8 19h13m-18-14h1m-1 7h1m-1 7h1"/>',
  cpu:'<rect x="5" y="5" width="14" height="14" rx="2"/><rect x="8.5" y="8.5" width="7" height="7" rx="1"/><path d="M9 2v3m6-3v3m-6 14v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3"/>',
  file:'<path d="M5 2h9l5 5v15H5zM14 2v6h5M8 13h8m-8 4h4"/>',
  wave:'<path d="M2 10v4m4-8v12m4-15v18m4-14v10m4-12v14m4-9v4"/>',
  empty:'<path d="M3 7h6l2 2h10v11H3z"/>',
};
export const icon=(name,x,y,size,color) => `<g style="color:${color}" transform="translate(${x} ${y}) scale(${size/24})" stroke="${color}" fill="none" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">${art[name]||art.dot}</g>`;
export function palette(dark) {
  return dark ? {win:'#282b30',side:'#212429',panel:'#31353a',surface:'#393d42',soft:'#34383d',line:'#505359',text:'#f3f3f5',sub:'#c3c6cb',muted:'#a2a7b0',blue:'#a2c3ff',action:'#2d65bd',tint:'#354b69',green:'#81cdb0',red:'#ffaaa3',orange:'#ffd294',sidebar:'#23272d',white:'#fff'}:
    {win:'#fbfbfc',side:'#eeeff2',panel:'#ffffff',surface:'#fff',soft:'#eef0f4',line:'#d7d9de',text:'#23262c',sub:'#525a64',muted:'#676f79',blue:'#28589f',action:'#275ba9',tint:'#e0ebfb',green:'#207350',red:'#af3a30',orange:'#8c570e',sidebar:'#eff0f3',white:'#fff'};
}
export function shadow(x,y,w,h,r,p) {
  return [9,6,3].map((spread,i)=>rect(x-spread,y+spread*.25,w+spread*2,h+spread*1.4,'#101725'+['08','0c','18'][i],r+spread)).join('')+rect(x,y,w,h,p.win,r,p.line);
}
export function lamps(x,y) {
  return ['#ff645c','#ffc34a','#60c353'].map((c,i)=>circle(x+i*18,y,5.5,c,'#00000024')).join('');
}
export function button(x,y,label,p,kind='normal',width=0){
  const w=width||Math.max(64,[...label].reduce((t,c)=>t+(c.charCodeAt(0)>255?16:8),0)+28);
  return rect(x,y,w,34,kind==='primary'?p.action:kind==='danger'?'#a63b35':p.surface,8,kind==='normal'?p.line:'none')+text(x+w/2,y+23,label,15,kind==='normal'?p.text:'#fff',550,'middle');
}
export function actions(right,y,labels,p,destructive=false) {
  let x=right;
  return [...labels].reverse().map((label,i)=>{
    const w=Math.max(78,[...label].reduce((a,c)=>a+(c.charCodeAt(0)>255?16:8),0)+30);
    x-=w;
    const s=button(x,y,label,p,i===0?(destructive?'danger':'primary'):'normal',w);
    x-=9;return s;
  }).join('');
}
export function toggle(x,y,on,p) {
  return rect(x,y,35,20,on?p.action:p.line,10,on?'none':p.muted)+circle(x+(on?25:10),y+10,7.4,'#fff');
}
export function listRow(x,y,w,title,value,p,iconName='') {
  return (iconName?icon(iconName,x,y-16,19,p.muted):'')+text(x+(iconName?30:0),y,title,16,p.text,500)+text(x+w,y,value,15,p.sub,450,'end');
}
export function brand(x,y,size,color) {
  return `<g transform="translate(${x} ${y}) scale(${size/26})" fill="none" stroke="${color}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="20" height="18" rx="4"/><path d="M10.5 4v18"/></g>`;
}
const path=(d,fill)=>`<path d="${d}" fill="${fill}"/>`;
export function wallpaper(dark) {
  const a=dark?['#2f425b','#61798a','#a2a7a3','#506c72','#3f6268','#344e59','#273e49','#263a45']:['#a5c3d8','#bdd4d9','#ede1c9','#aac6c4','#89afae','#6b9295','#56777f','#46616d'];
  const grad=(id,c,e)=>`<linearGradient id="${id}" x1="0%" x2="100%" y1="0%" y2="85%"><stop stop-color="${c}"/><stop offset="1" stop-color="${e}"/></linearGradient>`;
  return '<defs>'+grad('utilSky',a[0],a[2])+grad('utilWater',a[3],a[1])+grad('utilRidge',a[4],a[5])+grad('utilHead',a[6],a[7])+'</defs>'+
    rect(0,0,1440,810,'url(#utilSky)')+rect(0,402,1440,408,'url(#utilWater)')+
    path('M0 441c83-29 142-21 216-12s139 21 201 1c55-18 117-21 170-15s112 8 178-9 103-37 169-35c53 1 92-26 147-33s116-7 171-21 118-41 188-57v550H0z','url(#utilRidge)')+
    path('M0 460c134 30 197 63 296 64 137 1 217-33 334-32 116 0 180 45 270 40 120-7 176-79 319-98 74-10 142-16 221-41v417H0z',a[3])+
    path('M0 510c190-32 266-7 354 49 73 45 152 68 237 75 87 6 198-5 298-41 151-54 257-110 383-95 68 8 109 3 168-22v334H0z',a[5])+
    path('M0 588c141-6 245 39 331 55 73 14 137 13 224 31 98 21 172 6 290-17 87-17 196-53 291-74 129-28 207-19 304-12v239H0z','url(#utilHead)');
}
export function desktop(dark,p,app='访达',status='idle',compact=false,activeMenu=false) {
  const brandX=compact?1356:1058;
  const fg=dark?'#f2f3f4':'#28323f', fgBg=dark?'#303841':'#e7edf0';
  return wallpaper(dark)+rect(0,0,1440,38,fgBg)+
    '<g transform="translate(20 8)" fill="'+fg+'"><path d="M16 6c-2-1-4-1-6 0-2-1-4-1-6 1-3 3-2 7 0 11 1 2 3 4 5 3 2-1 3-1 5 0 2 0 4-2 6-6-4-2-4-6-1-8l-3-1zM10 5c0-3 2-5 5-5 0 2-1 5-5 5z"/></g>'+
    text(64,25,app,16,fg,650)+text(133,25,app==='访达'?'文件　 编辑　 显示　 前往　 窗口　 帮助':'文件　 编辑　 显示　 窗口　 帮助',15,fg)+
    (compact ? icon('wifi',1150,8,21,fg)+icon('battery',1187,7,24,fg)+text(1291,25,'14:26',15,fg,500,'end') :
      icon('wifi',1151,8,21,fg)+icon('battery',1187,7,24,fg)+text(1416,25,'11月28日 周六　14:26',15,fg,500,'end'))+
    (activeMenu?rect(brandX-7,3,39,31,dark?'#606976':'#c8d3db',7):'')+
    (status==='record' || status==='pause'?circle(brandX-100,19,5,status==='record'?'#d54d46':'#cf981e')+code(brandX-88,24,'01:26',15,fg)+icon('stop',brandX-40,9,19,fg):'')+
    brand(brandX,7,24,fg);
}
export function finder(p) {
  const x=110,y=184,w=738,h=425;
  let s=shadow(x,y,w,h,14,p)+rect(x+1,y+1,172,h-2,p.side,13)+rect(x+150,y+1,22,h-2,p.side)+line(x+172,y,x+172,y+h,p.line);
  s+=lamps(x+22,y+24)+text(x+19,y+76,'个人收藏',13,p.muted,600);
  ['最近使用','桌面','文稿','下载'].forEach((label,i)=>{
    const cy=y+114+i*38;if(i===2)s+=rect(x+9,cy-23,155,33,p.tint,7);
    s+=icon(['clock','screen','doc','folder'][i],x+18,cy-16,18,i===2?p.blue:p.sub)+text(x+47,cy,label,15,p.text);
  });
  s+=icon('back',x+192,y+15,20,p.muted)+text(x+231,y+32,'工作室文稿',20,p.text,650)+icon('search',x+w-42,y+16,19,p.sub)+line(x+172,y+55,x+w,y+55,p.line);
  s+=text(x+198,y+88,'名称',13,p.muted,500)+text(x+511,y+88,'修改日期',13,p.muted,500)+line(x+187,y+100,x+w-13,y+100,p.line);
  [['项目简报','今天 11:42'],['拍摄排期','今天 09:16'],['桌面端发布说明.pdf','昨天 18:27'],['评审纪要.txt','昨天 16:08']].forEach(([name,date],i)=>{
    const yy=y+129+i*41;s+=icon(i<2?'folder':'file',x+198,yy-16,21,i<2?p.blue:p.muted)+text(x+230,yy,name,15,p.text)+text(x+511,yy,date,14,p.sub);
  });
  return s+line(x+172,y+h-36,x+w,y+h-36,p.line)+text(x+195,y+h-13,'4 个项目',13,p.muted);
}
