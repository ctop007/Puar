import {releaseTitle, releaseLines, releaseText} from './studio-clipboard-content.mjs';

const xml = value => String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');

const palette = dark => dark ? {
  ink:'#f3f4f5', sub:'#c8cbd0', quiet:'#a5aab0', line:'#4a4d53', hair:'#393c42',
  win:'#282b30', side:'#25282d', well:'#202328', inset:'#31353b', row:'#2e3237',
  accent:'#91bdff', blue:'#376cca', blueInk:'#ffffff', tint:'#34435a', danger:'#ffb0a5',
  redBg:'#533c3c', good:'#8ed2ac', goodBg:'#283e34', shadow:'#080a0f',
} : {
  ink:'#21252c', sub:'#424952', quiet:'#626b75', line:'#c7cbd0', hair:'#dde0e3',
  win:'#fafaf9', side:'#eeeef0', well:'#ffffff', inset:'#eeeef1', row:'#f4f4f5',
  accent:'#205cac', blue:'#2366c3', blueInk:'#ffffff', tint:'#dfeafb', danger:'#ad382d',
  redBg:'#f8e7e4', good:'#27694c', goodBg:'#dfefe5', shadow:'#132331',
};

const rect = (x,y,w,h,fill,r=0,stroke='none',sw=1) =>
  `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`;
const line = (x1,y1,x2,y2,color,width=1,extra='') =>
  `<path d="M${x1} ${y1}L${x2} ${y2}" stroke="${color}" stroke-width="${width}" ${extra}/>`;
const circle = (x,y,r,color,stroke='none') =>
  `<circle cx="${x}" cy="${y}" r="${r}" fill="${color}" stroke="${stroke}"/>`;
function text(x,y,value,size,color,weight=450,anchor='start',family="system-ui,-apple-system,PingFang SC,sans-serif") {
  return `<text x="${x}" y="${y}" font-family="${family}" font-size="${size}" font-weight="${weight}" fill="${color}" text-anchor="${anchor}">${xml(value)}</text>`;
}
const lines = (x,y,values,size,leading,color,weight=450) => values.map((v,i)=>text(x,y+leading*i,v,size,color,weight)).join('');
const paths = {
  clipboard:'M7 5H4v15h16V5h-3 M9 5V3h6v3H9z',
  note:'M5 3h14v18H5z M8 8h8 M8 12h8 M8 16h5',
  list:'M4 7h2 M9 7h11 M4 12h2 M9 12h11 M4 17h2 M9 17h11',
  clock:'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18 M12 7v5l4 2',
  folder:'M3 8V5h6l2 3h10v11H3z',
  chevron:'m8 10 4 4 4-4',
  arrow:'M5 12h14m-6-6 6 6-6 6',
  swap:'M3 8h16l-4-4M21 16H5l4 4',
  keyboard:'M2 5h20v14H2z M6 9h1m3 0h1m3 0h1m3 0h1M8 15h8',
  done:'m5 12 4 4 10-10',
  search:'M10 4a6 6 0 1 0 0 12 6 6 0 1 0 0-12m5 11 5 5',
  lock:'M5 10h14v10H5z M8 10V7a4 4 0 0 1 8 0v3 M12 14v3',
  mic:'M9 4a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0z M5 11a7 7 0 0 0 14 0M12 18v4m-4 0h8',
  screen:'M3 4h18v13H3z M12 17v4m-5 0h10',
  sliders:'M3 6h9m4 0h5M3 12h3m5 0h10M3 18h11m4 0h3 M13 4v4M8 10v4M16 16v4',
  globe:'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18 M3 12h18M12 3c-5 6-5 12 0 18 5-6 5-12 0-18',
  grid:'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z',
  info:'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18 M12 11v6m0-10v.2',
  bookmark:'M6 3h12v18l-6-4-6 4z',
  settings:'M4 7h16 M4 16h16 M8 4v6 M16 13v6',
  export:'M4 12v8h16v-8 M12 15V3m-5 5 5-5 5 5',
  download:'M12 3v12m-5-5 5 5 5-5 M4 17v4h16v-4',
  warning:'M12 3 2 20h20z M12 9v5m0 2v1',
  plus:'M12 4v16 M4 12h16',
  send:'M3 10L21 3l-7 18-3-8-8-3Z M11 13l10-10',
  trash:'M5 6h14M9 6V3h6v3 M7 8l1 13h8l1-13 M10 11v6m4-6v6',
  link:'M9 15l6-6 M7 11l-2 2a4 4 0 0 0 6 6l3-3 M10 8l3-3a4 4 0 0 1 6 6l-2 2',
  mail:'M3 5h18v14H3z M3 6l9 7 9-7',
  compass:'M12 2.5a9.5 9.5 0 1 0 0 19 9.5 9.5 0 1 0 0-19 M16.5 7.5l-3 6-6 3 3-6z',
  paper:'M5 3h9l5 5v13H5z M14 3v6h5 M8 13h8m-8 3h6',
  mark:'M4 5h16v14H4z M12 5v14 M6 8h4m-4 3h4',
  translate:'M3 6h10 M8 3v3m-3 3c1 3 4 6 8 8 M12 6c-1 5-4 9-9 12 M13 21l4-11 4 11m-7-3h6',
};
function icon(key,x,y,color,size=20) {
  return `<g transform="translate(${x} ${y}) scale(${size/24})" fill="none" stroke="${color}" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[key]}"/></g>`;
}
function button(t,x,y,w,label,kind='normal') {
  const bg=kind==='primary'?t.blue:kind==='disabled'?t.inset:t.well;
  const fg=kind==='primary'?t.blueInk:kind==='danger'?t.danger:kind==='disabled'?t.quiet:t.ink;
  return rect(x,y,w,34,bg,8,kind==='primary'?'none':t.line)+text(x+w/2,y+23,label,15,fg,550,'middle');
}
function buttons(t,right,y,items) {
  let x=right;
  return [...items].reverse().map(([label,kind])=>{
    const w=Math.max(68,Array.from(label).length*16+26);
    x-=w;const b=button(t,x,y,w,label,kind);x-=8;return b;
  }).join('');
}
function toggle(t,x,y,on) {
  return rect(x,y,41,23,on?t.blue:t.line,12)+circle(x+(on?29:12),y+11.5,9.2,'#fff');
}
function select(t,x,y,w,label) {
  return rect(x,y,w,32,t.well,7,t.line)+text(x+12,y+21,label,15,t.ink,540)+icon('chevron',x+w-26,y+7,t.quiet,17);
}
function search(t,x,y,w,value,placeholder='搜索') {
  return rect(x,y,w,34,t.well,8,t.line)+icon('search',x+10,y+8,t.quiet,17)+text(x+36,y+23,value||placeholder,15,value?t.ink:t.quiet)
    +(value?circle(x+w-16,y+17,8,t.inset)+line(x+w-19,y+14,x+w-13,y+20,t.sub,1.3)+line(x+w-13,y+14,x+w-19,y+20,t.sub,1.3):'');
}
function tableRow(t,x,y,w,label,detail,control,height=61) {
  return line(x,y+height,x+w,y+height,t.hair)
    +text(x,y+(detail?25:height/2+5),label,18,t.ink,570)
    +(detail?text(x,y+47,detail,15,t.quiet):'')+control;
}
function section(t,x,y,title) {return text(x,y,title,16,t.sub,650);}
function shell(t,x,y,w,h,title,body,tail='') {
  return `<defs><clipPath id="workwin"><rect x="${x}" y="${y}" width="${w}" height="${h}" rx="17"/></clipPath></defs>`
   +`<g filter="url(#workshadow)">${rect(x,y,w,h,t.win,17)}</g><g clip-path="url(#workwin)">`
   +rect(x,y,w,h,t.win)+body+rect(x,y,w,54,t.row)+line(x,y+54,x+w,y+54,t.line)
   +['#f17065','#f6bd54','#65bd74'].map((c,i)=>circle(x+24+i*21,y+27,6.2,c)).join('')
   +line(x+90,y+16,x+90,y+38,t.line)
   +icon({'剪贴板翻译':'translate','剪贴板':'clipboard','待办与笔记':'note','手作设置':'sliders'}[title],x+108,y+16,t.accent,22)
   +text(x+140,y+34,title,18,t.ink,650)+tail+'</g>'+rect(x,y,w,h,'none',17,t.line);
}
function side(t,x,y,w,h,items,active,nativeIcons=false) {
  return rect(x,y,w,h,t.side)+line(x+w,y,x+w,y+h,t.line)+items.map(([glyph,label],i)=>{
    const ry=y+20+i*46;
    return (i===active?rect(x+12,ry,w-24,38,t.tint,8):'')+(nativeIcons?rect(x+19,ry+6,26,26,['#778292','#697588','#53938a','#597b9b','#5677ac','#5d86a3','#8674a5'][i],6)
      +icon(glyph,x+23,ry+10,'#fff',18):icon(glyph,x+22,ry+9,i===active?t.accent:t.quiet,20))
      +text(x+55,ry+25,label,16,i===active?t.accent:t.sub,i===active?640:480);
  }).join('');
}
function panelTitle(t,x,y,title) {return text(x,y,title,31,t.ink,680);}
function form(t,x,y,w,h) {return rect(x,y,w,h,t.well,11,t.line);}
function notice(t,x,y,w,heading,copy,kind='error') {
  const color=kind==='error'?t.danger:t.accent;
  return rect(x,y,w,67,kind==='error'?t.redBg:t.tint,8)+icon(kind==='error'?'warning':'info',x+12,y+13,color,21)
    +text(x+42,y+25,heading,16,color,640)+text(x+42,y+49,copy,14,t.sub);
}
function foot(t,x,y,w,items,left='') {
  return line(x,y,x+w,y,t.hair)+(left?text(x+24,y+33,left,14,t.quiet):'')+buttons(t,x+w-20,y+10,items);
}
function translate(t,state) {
  const x=188,y=134,w=1064,h=520,bodyY=y+54,split=x+w/2,inner=38;
  const empty=state===2||state===5,sourceX=x+inner,targetX=split+inner;
  let body=rect(x,bodyY,w,h-54,t.well)+line(split,bodyY,split,y+h-56,t.hair);
  const pairY=bodyY+24;
  body+=section(t,sourceX,pairY+23,'原文')+select(t,sourceX+57,pairY,162,empty?'检测语言':'英语')
    +circle(split,pairY+16,14,t.well,t.hair)+icon('arrow',split-8,pairY+8,t.quiet,16)
    +section(t,targetX,pairY+23,'译文')+select(t,targetX+57,pairY,170,'简体中文');
  body+=line(sourceX,bodyY+79,split-30,bodyY+79,t.hair)+line(targetX,bodyY+79,x+w-30,bodyY+79,t.hair);
  const input=['The next review is on Friday.','Please send the release checklist','to the team before the meeting.'];
  const second=['Include the installation steps and','the recovery plan for macOS.'];
  const contentLength=[input.join(' '),second.join(' ')].join('\n\n').length;
  if(empty) {
    body+=rect(sourceX-12,bodyY+105,split-sourceX-20,state===5?123:190,'none',9,t.accent)+text(sourceX+3,bodyY+144,'在此粘贴或输入原文',22,t.quiet)+line(sourceX-3,bodyY+121,sourceX-3,bodyY+147,t.accent,2);
  } else {
    body+=state===6?lines(sourceX,bodyY+126,['Release checklist · Section 1','Before distributing a new build,','verify the package, confirm signing,','and run the local recovery checks.','Keep the previous release available.'],19,25,t.ink)
      +rect(split-24,bodyY+119,4,55,t.line,2):lines(sourceX,bodyY+135,input,25,34,t.ink)+lines(sourceX,bodyY+272,second,25,34,t.ink);
  }
  if(state===1) {
    body+=lines(targetX,bodyY+135,['下一次评审在周五。','请在会前把发布清单发给团队。'],26,40,t.ink,520)+lines(targetX,bodyY+272,['请一并提供 macOS 安装步骤','以及恢复方案。'],26,40,t.ink,520);
  } else if(state===3) {
    body+=`<path d="M${targetX+9} ${bodyY+145}a8 8 0 1 1-7.2 4.5" fill="none" stroke="${t.accent}" stroke-width="2.8" stroke-linecap="round"/>`+text(targetX+31,bodyY+160,'正在翻译…',21,t.sub);
  } else if(state===4||state===7) {
    body+=rect(targetX,bodyY+111,46,46,t.tint,10)+icon('globe',targetX+10,bodyY+121,t.accent,26)+text(targetX,bodyY+188,state===4?'首次使用简体中文':'正在下载简体中文语言包',22,t.ink,630)
     +text(targetX,bodyY+222,state===4?'下载语言包后即可在本机翻译。':'下载完成后，将继续翻译这段原文。',16,t.sub);
    if(state===7)body+=rect(targetX,bodyY+251,335,6,t.inset,3)+rect(targetX+95,bodyY+251,92,6,t.accent,3);
  } else if(state===8) {
    body+=notice(t,targetX,bodyY+140,442,'翻译暂不可用','本机翻译未能完成。可重试或更换目标语言。');
  } else {
    body+=text(targetX,bodyY+143,state===6?'等待修改原文':'译文将在这里显示',19,t.quiet);
  }
  if(state===5) body+=notice(t,sourceX,bodyY+260,448,'剪贴板中没有纯文本','可以直接在上方输入文字。','info');
  if(state===6) body+=notice(t,sourceX,bodyY+270,448,'输入超过 10,000 字符','请编辑原文或分段翻译。全文仍保留。');
  const actions={
    1:[['清空文本'],['复制译文','primary']],2:[['翻译','disabled']],3:[['取消翻译']],
    4:[['稍后'],['下载语言包','primary']],5:[['翻译','disabled']],6:[['返回编辑','primary'],['翻译','disabled']],
    7:[['取消下载']],8:[['更换语言'],['重试','primary']],
  };
  body+=foot(t,x,y+h-56,w,actions[state],state===6?'12,820 / 10,000 字符':empty?'0 字符':contentLength+' 字符');
  return shell(t,x,y,w,h,'剪贴板翻译',body);
}
function selectedTranslation(t) {
  const x=170,y=103,w=1100,h=612,split=x+w/2,source=x+40,target=split+40;
  const top=y+54, floor=y+h-68;
  let b=rect(x,top,w,floor-top,t.well)+line(split,top,split,floor,t.hair)
    +text(source,top+53,'原文',17,t.sub,600)+select(t,source+64,top+30,153,'简体中文')
    +text(target,top+53,'译文',17,t.sub,600)+select(t,target+64,top+30,153,'英语')
    +line(x+32,top+83,split-30,top+83,t.hair)+line(split+32,top+83,x+w-32,top+83,t.hair);
  b+=text(source,top+137,releaseTitle,27,t.ink,660)+lines(source,top+184,releaseLines.slice(0,2),20,31,t.ink)+lines(source,top+273,releaseLines.slice(2),19,32,t.ink);
  b+=text(target,top+137,'Desktop release notes',26,t.ink,660);
  const lead=['This update improves export and recovery.','Review each item before release.'];
  const steps=['Verify the installer, signature and version number.','Keep the last working setup. Check the recovery steps.','File the integration log and the acceptance results.','After signing, prepare an internal test build.','If interrupted, restart from the verified build.','Return to the release checklist to complete the log.'];
  b+=lines(target,top+184,lead,20,31,t.ink)+lines(target,top+273,steps,17.5,32,t.ink);
  b+=foot(t,x,floor,w,[['复制译文','primary']],releaseText.length+' 字符');
  const back=button(t,x+w-141,y+10,118,'返回剪贴板');
  return shell(t,x,y,w,h,'剪贴板翻译',b,back);
}
function selectedTask(t) {
  const x=393,y=146,w=654,h=516;
  let b=rect(x,y,w,h,t.win,17,t.line)+rect(x+31,y+20,40,40,t.tint,10)+icon('list',x+39,y+28,t.accent,24)+text(x+85,y+51,'新建待办',27,t.ink,660)+line(x,y+79,x+w,y+79,t.hair);
  b+=text(x+34,y+125,'标题',17,t.sub)+rect(x+108,y+95,w-143,44,t.well,8,t.accent,1.8)+text(x+124,y+125,releaseTitle,20,t.ink,570)+line(x+124+releaseTitle.length*20+2,y+106,x+124+releaseTitle.length*20+2,y+128,t.accent,1.8);
  b+=text(x+34,y+187,'备注',17,t.sub)+rect(x+108,y+155,w-143,208,t.well,8,t.line);
  b+='<defs><clipPath id="taskMemo">'+rect(x+121,y+166,w-181,185,'white')+'</clipPath></defs><g clip-path="url(#taskMemo)">'+lines(x+124,y+193,releaseLines,17,30,t.ink)+'</g>';
  b+=text(x+34,y+408,'日期',17,t.sub)+select(t,x+108,y+383,145,'未设置');
  b+=rect(x+w-47,y+167,4,181,t.inset,2)+rect(x+w-47,y+167,4,131,t.quiet,2);
  b+=line(x,y+h-75,x+w,y+h-75,t.hair)+buttons(t,x+w-29,y+h-54,[['取消'],['添加待办 ↵','primary']]);
  return '<g filter="url(#workshadow)">'+rect(x,y,w,h,t.win,17)+'</g>'+b;
}
const clipHistory = [
  {source:'Safari', glyph:'link', time:'刚刚', tint:'blue', title:'周五产品评审', body:['https://meet.example/review/friday']},
  {source:'备忘录', glyph:'note', time:'14:12', tint:'amber', title:releaseTitle, body:releaseLines.slice(0,2),plainText:releaseText},
  {source:'文本编辑', glyph:'paper', time:'昨天', tint:'slate', title:'收尾核对事项', body:['核对安装包与版本号，','归档本轮验收记录。']},
  {source:'邮件', glyph:'mail', time:'周四', tint:'purple', title:'会前准备', body:['请带上发布清单与验收记录。','我们周五见。']},
];
const clipFavorites = [
  {source:'工作', glyph:'bookmark', time:'', tint:'purple', title:'评审邀约', body:['周五下午三点开评审。','请带上发布清单。']},
  {source:'工作', glyph:'bookmark', time:'', tint:'blue', title:'验收反馈', preview:'请附上复现步骤、预期表现以及实际结果。', body:['请附上复现步骤、预期表现','以及实际结果。']},
  {source:'常用', glyph:'bookmark', time:'', tint:'amber', title:'邮件签名', body:['林舟','产品设计']},
];

function composeWindow(t, markCaret=false) {
  const x=252,y=82,w=936,h=525;
  const clip='<defs><clipPath id="clipMail"><rect x="252" y="82" width="936" height="525" rx="15"/></clipPath></defs>';
  let window=rect(x,y,w,h,t.well,15)+rect(x,y,w,49,t.row)+line(x,y+49,x+w,y+49,t.line);
  for(const [i,color] of ['#e9877d','#e7bf6f','#82bc8a'].entries())window+=circle(x+24+i*21,y+25,6,color);
  window+=text(x+w/2,y+32,'新邮件',18,t.sub,600,'middle')
    +icon('send',x+w-48,y+13,t.quiet,22);
  const header=(yy,label,value)=>text(x+34,yy,label,16,t.quiet)+text(x+128,yy,value,17,t.ink,530)+line(x+32,yy+15,x+w-32,yy+15,t.hair);
  window+=header(177,'收件人','产品设计组')+header(225,'主题','周五产品评审')
    +text(x+38,292,'大家好，',22,t.ink,510)
    +text(x+38,342,'周五下午三点开评审，请大家提前更新发布清单。',21,t.ink)
    +text(x+38,396,'会议链接：',21,t.ink)
    +line(x+148,375,x+148,401,t.accent,2,markCaret?'id="input-caret"':'')
    +text(x+38,464,'林舟',20,t.sub);
  return clip+'<g id="clipboard-target"><g filter="url(#workshadow)">'+rect(x,y,w,h,t.well,15)+'</g>'
    +'<g clip-path="url(#clipMail)">'+window+'</g>'+rect(x,y,w,h,'none',15,t.line)+'</g>';
}

const preferencesBox={x:375,y:85,w:690,h:624};
function clipboardPreferences(t) {
  const {x,y,w,h}=preferencesBox;
  const left=x+29,right=x+w-29,cw=right-left;
  let b=frame(t,x,y,w,h);
  for(const [i,c] of ['#e9877d','#e7bf6f','#82bc8a'].entries())b+=circle(x+21+i*19,y+24,5.5,c);
  b+=text(x+w/2,y+31,'剪贴板设置',19,t.ink,640,'middle')+line(x,y+49,x+w,y+49,t.hair);
  b+=text(left,y+83,'快捷呼出',16,t.sub,650)+form(t,left,y+96,cw,150);
  b+=text(left+16,y+126,'跟随文字插入点',18,t.ink,600)+text(left+16,y+151,'未授权辅助功能或读不到输入点时，在鼠标旁展开。',15,t.sub)
    +button(t,right-143,y+115,126,'打开系统设置')
    +line(left+16,y+170,right-16,y+170,t.hair)+text(left+16,y+200,'按回车时',17,t.ink,570)
    +text(left+16,y+225,'直接粘贴需另行开启并允许辅助功能。',15,t.sub)+select(t,right-153,y+188,137,'复制并返回');
  b+=text(left,y+278,'记录范围',16,t.sub,650)+form(t,left,y+291,cw,138)
    +text(left+16,y+324,'密码管理器',17,t.ink,570)+text(right-48,y+324,'始终排除',15,t.sub,450,'end')+icon('lock',right-34,y+308,t.quiet,17)
    +line(left+16,y+341,right-16,y+341,t.hair)+text(left+16,y+375,'可识别的私密窗口',17,t.ink,570)+toggle(t,right-58,y+357,true)
    +line(left+16,y+389,right-16,y+389,t.hair)+text(left+16,y+414,'排除其他应用…',16,t.accent,570);
  b+=text(left,y+462,'自动清理',16,t.sub,650)+form(t,left,y+476,cw,71)
    +text(left+16,y+505,'历史保留时长',17,t.ink,570)+text(left+16,y+529,'已保存的片段会长期保留。',15,t.sub)
    +select(t,right-111,y+495,95,'7 天')+line(x+1,y+h-59,x+w-1,y+h-59,t.hair)
    +button(t,left,y+h-46,114,'清空历史…','danger')+buttons(t,right,y+h-46,[['恢复默认'],['完成','primary']]);
  return '<g id="clipboard-preferences">'+b+'</g>';
}

const caretMenuWidth = 418;
const normalInsertion = {x:400, top:375, bottom:401};
const cornerInsertion = {x:1327, top:704, bottom:729};
const canvasPointer = {x:912, top:314, bottom:314};

function floatingBounds(anchor, height) {
  const margin=16, gap=12;
  const start=anchor===canvasPointer?anchor.x+20:anchor.x-18;
  const x=Math.max(margin,Math.min(start,1440-margin-caretMenuWidth));
  const lower=anchor.bottom+gap;
  const y=lower+height<=810-margin?lower:Math.max(46,anchor.top-gap-height);
  return {x,y,w:caretMenuWidth,h:height,above:y<anchor.top};
}
function taggedRect(id,x,y,w,h,fill,radius,stroke='none',sw=1) {
  return rect(x,y,w,h,fill,radius,stroke,sw).replace('<rect','<rect id="'+id+'"');
}
function frame(t,x,y,w,h,id='',shade='workshadow') {
  return '<g filter="url(#'+shade+')">'+rect(x,y,w,h,t.win,13)+'</g>'
    +(id?taggedRect(id,x,y,w,h,t.win,13,t.line):rect(x,y,w,h,t.win,13,t.line));
}
function popoverFrame(t,b,anchor,atPointer) {
  const {x,y,w,h,above}=b;
  const base=above?y+h:y;
  const aim=Math.max(x+15,Math.min(anchor.x,x+w-15));
  const direction=above?1:-1;
  const lip=atPointer?'':'<path d="M'+(aim-7)+' '+base+'q3 0 5 '+(direction*3)+'q2 '+(direction*3)+' 4 0q2 '+(-direction*3)+' 5 '+(-direction*3)+'" fill="'+t.win+'" stroke="'+t.line+'" stroke-linejoin="round"/>';
  const seam=atPointer?'':line(aim-6,base,aim+6,base,t.win,2);
  const shade='<defs><filter id="clip-float-shadow" x="-20%" y="-20%" width="140%" height="150%"><feDropShadow dx="0" dy="7" stdDeviation="10" flood-color="'+t.shadow+'" flood-opacity=".25"/></filter></defs>';
  return shade+frame(t,x,y,w,h,'clipboard-frame','clip-float-shadow')+lip+seam;
}
function dots(t,x,y,ink=t.sub) {
  return [0,1,2].map(i=>circle(x+5*i,y,1.5,ink)).join('');
}
function cornerMail(t) {
  const x=528,y=155,w=862,h=607;
  const a=cornerInsertion;
  let s=frame(t,x,y,w,h)+rect(x+1,y+1,w-2,46,t.row,12)
    +text(x+w/2,y+30,'新邮件',18,t.sub,600,'middle')+icon('send',x+w-46,y+12,t.quiet,22);
  for(const [i,c] of ['#e9877d','#e7bf6f','#82bc8a'].entries())s+=circle(x+24+i*21,y+23,6,c);
  s+=line(x,y+48,x+w,y+48,t.hair);
  for(const [i,[label,value]] of [['收件人','产品设计组'],['主题','周五产品评审']].entries()){
    const yy=y+84+49*i;
    s+=text(x+32,yy,label,16,t.quiet)+text(x+115,yy,value,18,t.ink,550)+line(x+31,yy+17,x+w-31,yy+17,t.hair);
  }
  const l=x+33;
  s+=text(l,y+205,'大家好，',20,t.ink)+text(l,y+255,'请大家提前更新发布清单，周五一起确认。',20,t.ink);
  s+=text(l,y+328,'周五下午三点',24,t.ink,640)+line(l,y+344,x+w-49,y+344,t.hair)
    +text(l,y+395,'议题一　最近的界面调整和试用反馈',19,t.sub)+text(l,y+439,'议题二　导出与恢复流程的验收',19,t.sub)
    +text(l,y+483,'议题三　确认下一轮内测名单',19,t.sub)
    +text(a.x-3,a.bottom-4,'如果有新的问题请直接补充，周五下午三点我们线上见。产品评审会议链接：',19,t.ink,450,'end')
    +line(a.x,a.top,a.x,a.bottom,t.accent,2,'id="input-caret"');
  return '<g id="clipboard-target">'+s+'</g>';
}
function canvasEditor(t,dark) {
  const x=184,y=76,w=1072,h=609;
  let s=frame(t,x,y,w,h)+rect(x+1,y+1,w-2,54,t.row,12);
  for(const [i,c] of ['#e9877d','#e7bf6f','#82bc8a'].entries())s+=circle(x+24+i*21,y+27,6,c);
  s+=rect(x+251,y+11,570,33,t.well,8,t.hair)+icon('lock',x+385,y+18,t.quiet,16)+text(x+407,y+33,'studio.example / boards / review',15,t.sub)
    +line(x,y+55,x+w,y+55,t.line)+icon('grid',x+29,y+79,t.accent,21)+text(x+64,y+97,'工作室画布',18,t.ink,630)+line(x,y+116,x+w,y+116,t.hair);
  const paper=dark?'#35352f':'#fffaf1', rule=dark?'#555247':'#e8dfc9';
  s+=rect(x+103,y+150,852,382,paper,12,rule)+text(x+145,y+211,'周五评审',33,t.ink,660)
    +text(x+145,y+257,'会前备忘',17,t.sub,550)
    +line(x+145,y+280,x+908,y+280,rule)+text(x+145,y+329,'一同核对桌面端的发布与恢复流程。',21,t.ink)
    +text(x+145,y+383,'会议链接：',21,t.ink)+line(x+261,y+362,x+261,y+388,t.accent,2,'id="canvas-insertion"');
  return '<g id="clipboard-target">'+s+'</g>';
}
function listHeader(t,b,state,favorites,total,index) {
  const {x,y,w}=b, query=state===3?'后端会议':'';
  let s=icon('search',x+17,y+13,t.quiet,20)+text(x+46,y+30,query|| (favorites?'搜索片段':'搜索历史'),18,query?t.ink:t.quiet,460);
  if(query)s+=line(x+47+query.length*18,y+13,x+47+query.length*18,y+33,t.accent,1.6);
  s+='<g id="clipboard-settings-icon" role="img" aria-labelledby="clipboard-settings-title"><title id="clipboard-settings-title">剪贴板设置</title>'
    +rect(x+w-44,y+6,32,34,'transparent')+icon('sliders',x+w-38,y+13,t.sub,21)+'</g>'
    +line(x+1,y+47,x+w-1,y+47,t.hair);
  const sy=y+58;
  s+=rect(x+13,sy,110,27,t.inset,7)+rect(x+(favorites?68:15),sy+2,53,23,t.well,5,t.hair)
    +text(x+41,sy+19,'历史',14,favorites?t.quiet:t.ink,favorites?450:650,'middle')
    +text(x+95,sy+19,'片段',14,favorites?t.ink:t.quiet,favorites?650:450,'middle');
  if(state===5)s+=line(x+w-167,sy+9,x+w-167,sy+18,t.quiet,2)+line(x+w-163,sy+9,x+w-163,sy+18,t.quiet,2)
    +text(x+w-155,sy+19,'已暂停',14,t.sub,500)+rect(x+w-92,sy,77,26,t.well,6,t.hair)+text(x+w-53,sy+18,'恢复记录',14,t.accent,550,'middle');
  else if(state===13)s+=icon('done',x+w-150,sy+4,t.good,18)+text(x+w-16,sy+19,'已收藏到「常用」',14,t.good,600,'end');
  else if(total)s+=text(x+w-17,sy+19,(index+1)+' / '+total,14,t.quiet,500,'end');
  return s;
}
const clipTone = {
  blue:['#e3f0fe','#326da4','#2c4257','#abd3f7'], amber:['#f4ebd6','#8b642a','#453d30','#eacc94'],
  slate:['#e9edf0','#546679','#38424d','#c1d1df'], purple:['#eee9f4','#785d8c','#43384d','#d5bce4'],
};
function clipRow(t,dark,b,item,i,selected,favorite) {
  const {x,y,w}=b, top=y+94+i*48;
  const colors=clipTone[item.tint], bg=colors[dark?2:0], ink=colors[dark?3:1];
  const symbol=item.glyph==='link'?'compass':item.glyph;
  const isSaved=favorite && item.plainText;
  const titleInk=selected?t.accent:t.ink;
  let row=(selected?taggedRect('selected-row',x+7,top,w-14,46,t.tint,7):'')
    +rect(x+17,top+8,29,29,bg,7)+icon(symbol,x+22,top+13,ink,19)
    +text(x+58,top+19,item.title,17,titleInk,selected?650:560);
  const excerpt=item.preview||(/[，、]$/u.test(item.body[0])?item.body.join(''):item.body[0]);
  row+=text(x+58,top+38,excerpt,14,t.sub);
  const meta=isSaved?'9 行':item.time?item.source+' · '+item.time:item.source;
  row+=text(x+w-17,top+20,meta,13,t.quiet,500,'end');
  if(selected)row+='<g id="selected-record-actions-icon" role="img" aria-labelledby="selected-record-actions-title"><title id="selected-record-actions-title">所选记录的更多操作</title>'
    +rect(x+w-40,top+24,27,19,t.well,5)+dots(t,x+w-32,top+34,t.accent)+'</g>';
  if(isSaved)row='<g id="saved-release-snippet"><desc>'+xml(releaseText)+'</desc>'+row+'</g>';
  return '<g data-clip-row="'+i+'" data-selected="'+selected+'">'+row+'</g>';
}
function listFooter(t,b,action,more=false) {
  const {x,y,w,h}=b,base=y+h-14;
  return line(x+1,y+h-40,x+w-1,y+h-40,t.hair)
    +text(x+16,base,more?'↑ ↓  选择操作':'↑ ↓  选择',13,t.sub,490)
    +text(x+(more?121:88),base,more?'esc  返回':'空格  预览',13,t.sub,490)
    +(more?'':text(x+166,base,'esc  关闭',13,t.sub,490))
    +text(x+w-15,base,more?'↵　打开翻译':'↵　'+action,14,t.accent,600,'end');
}
function pageHead(t,b,glyph,title,backLabel) {
  const {x,y,w}=b;
  return icon(glyph,x+18,y+14,t.accent,20)+text(x+49,y+31,title,19,t.ink,640)
    +(backLabel?text(x+w-16,y+29,backLabel,14,t.quiet,500,'end'):'')
    +line(x+1,y+49,x+w-1,y+49,t.hair);
}
function clipActions(t,b,selected) {
  const {x,y,w}=b, ww=200, hh=122;
  const right=x+w-5;
  const xx=Math.max(16,Math.min(1440-16-ww,right+ww<=1440-16?right:x-ww+5));
  const yy=Math.max(46,Math.min(810-16-hh,y+92+48*selected));
  let s=frame(t,xx,yy,ww,hh,'','clip-float-shadow')+rect(xx+5,yy+5,ww-10,34,t.blue,6);
  for(const [i,[glyph,label]] of [['translate','翻译所选文本'],['list','新建待办…'],['bookmark','收藏为片段']].entries()){
    const baseline=yy+28+i*38, ink=i?t.ink:t.blueInk;
    s+=icon(glyph,xx+13,baseline-16,ink,18)+text(xx+43,baseline,label,17,ink,550);
  }
  return '<g id="selected-text-actions"><desc>'+xml(releaseText)+'</desc>'+s+'</g>';
}
function readingPage(t,b) {
  const {x,y,w,h}=b;
  let s=pageHead(t,b,'note','全文预览','2 / 24')+text(x+20,y+86,releaseTitle,24,t.ink,650);
  s+='<defs><clipPath id="clipLongText">'+rect(x+18,y+100,w-40,164,'white')+'</clipPath></defs>'
    +'<g clip-path="url(#clipLongText)">'+lines(x+20,y+121,releaseLines,17,27,t.ink)+'</g>'
    +rect(x+w-10,y+101,3,163,t.inset,2)+rect(x+w-10,y+101,3,121,t.quiet,2)
    +line(x+1,y+h-49,x+w-1,y+h-49,t.hair)+text(x+17,y+h-19,'空格  收起',14,t.quiet)
    +text(x+191,y+h-19,'更多操作…',14,t.sub,500,'middle')+text(x+w-16,y+h-19,'↵　复制并返回邮件',14,t.accent,600,'end');
  return s;
}
function compactEditor(t,b) {
  const {x,y,w,h}=b;
  return pageHead(t,b,'bookmark','编辑片段')
    +text(x+18,y+81,'名称',14,t.quiet)+rect(x+66,y+58,w-85,33,t.well,6,t.line)+text(x+77,y+81,'评审邀约',16,t.ink)
    +text(x+18,y+125,'分组',14,t.quiet)+select(t,x+66,y+102,113,'工作')
    +text(x+18,y+166,'内容',14,t.quiet)+rect(x+66,y+144,w-85,85,t.well,6,t.accent,1.6)
    +lines(x+77,y+173,['周五下午三点开评审。','请带上发布清单与验收记录。'],17,27,t.ink)
    +line(x+1,y+h-54,x+w-1,y+h-54,t.hair)+buttons(t,x+w-14,y+h-44,[['取消'],['保存片段','primary']]);
}
function confirmation(t,b,history) {
  const {x,y,w,h}=b;
  return rect(x+19,y+20,34,34,t.redBg,9)+icon('trash',x+26,y+27,t.danger,20)
    +text(x+67,y+45,history?'清空 24 条历史记录？':'删除「评审邀约」？',22,t.ink,650)
    +lines(x+20,y+82,history?['保存的片段、待办和笔记会保留。','清空后无法撤销。']:['只移除「工作」里的这条片段。','历史记录和其他片段会保留。'],16,25,t.sub)
    +line(x+1,y+h-55,x+w-1,y+h-55,t.hair)
    +button(t,x+w-207,y+h-44,85,history?'清空历史':'删除片段','danger')
    +'<g id="cancel-action">'+button(t,x+w-108,y+h-44,93,'取消')+'</g>'+taggedRect('cancel-focus',x+w-110,y+h-46,97,38,'none',10,t.accent,2);
}
function emptyPage(t,b,state) {
  const {x,y,w,h}=b,first=state===4,miss=state===3;
  if(first)return rect(x+19,y+20,34,34,t.tint,9)+icon('clock',x+26,y+27,t.accent,20)
    +text(x+67,y+45,'启用历史记录？',22,t.ink,650)
    +lines(x+20,y+82,['只在本机保存纯文本，默认保留 7 天。','跳过密码管理器及可识别的私密窗口。'],16,26,t.sub)
    +line(x+1,y+h-55,x+w-1,y+h-55,t.hair)+buttons(t,x+w-15,y+h-45,[['暂不启用'],['启用历史','primary']]);
  return listHeader(t,b,state,false,0,0)+icon(miss?'search':'clock',x+20,y+112,t.quiet,24)
    +text(x+58,y+133,miss?'没有匹配的记录':'还没有历史记录',20,t.ink,630)
    +text(x+58,y+161,miss?'可以试试更短的关键词。':'下次复制纯文本时，会出现在这里。',16,t.sub)
    +line(x+1,y+h-51,x+w-1,y+h-51,t.hair)+button(t,x+w-117,y+h-42,102,miss?'清除搜索':'查看片段');
}
function clipboard(t,state,dark) {
  if(state===7)return clipboardPreferences(t);
  if(state===8){
    const {x,y,w,h}=preferencesBox;
    const sheet={x:x+(w-caretMenuWidth)/2,y:y+49,w:caretMenuWidth,h:181};
    return clipboardPreferences(t)+'<g id="clipboard-clear-sheet"><g opacity=".17">'+rect(x,y,w,h,'#101821',13)+'</g>'
      +frame(t,sheet.x,sheet.y,sheet.w,sheet.h)+confirmation(t,sheet,true)+'</g>';
  }
  const sizes={2:300,3:240,4:181,6:341,9:240,10:181};
  const anchor=state===14?cornerInsertion:state===15?canvasPointer:normalInsertion;
  const b=floatingBounds(anchor,sizes[state]||331);
  const shell=popoverFrame(t,b,anchor,state===15);
  let body='';
  const favorites=state===13;
  const primary=state===5?'粘贴到邮件':state===15?'复制并返回网页':'复制并返回邮件';
  if(state===2)body=compactEditor(t,b);
  else if([3,4,9].includes(state))body=emptyPage(t,b,state);
  else if(state===6)body=readingPage(t,b);
  else if(state===10)body=confirmation(t,b,false);
  else {
    const saved={...clipHistory[1],glyph:'bookmark',source:'常用',time:''};
    const rows=favorites?[saved,...clipFavorites]:clipHistory;
    const selected=state===11||state===12?1:0;
    body=listHeader(t,b,state,favorites,favorites?rows.length:24,selected)
      +rows.map((item,i)=>clipRow(t,dark,b,item,i,i===selected,favorites)).join('')
      +listFooter(t,b,primary,state===11)+(state===11?clipActions(t,b,selected):'');
  }
  let target=state===14?cornerMail(t):state===15?canvasEditor(t,dark):composeWindow(t,true);
  if(state===15)target+='<path id="pointer-tip" d="M'+anchor.x+' '+anchor.top+'l1 22 5-7 5 8 3-2-5-8 8-1z" fill="#21242b" stroke="#fff" stroke-width="1.6" stroke-linejoin="round"/>';
  return target+'<g id="clipboard-popover">'+shell+body+'</g>';
}

function taskList(t,x,y,w,rows,selected=-1) {
  return rows.map(([title,note,done,detail],i)=>{
    const yy=y+i*67;
    return (selected===i?rect(x-7,yy-3,w+14,53,t.tint,8):'')+line(x,yy+57,x+w,yy+57,t.hair)+circle(x+12,yy+24,10,done?t.blue:t.well,done?t.blue:t.line)
     +(done?icon('done',x+5,yy+16,t.blueInk,15):'')+text(x+37,yy+(detail?21:29),title,20,done?t.quiet:t.ink,580)+(detail?text(x+37,yy+45,detail,15,t.quiet):'')
     +text(x+w-8,yy+29,note,15,t.sub,450,'end');
  }).join('');
}
const noteTitles=['发布前复盘','原位覆盖的布局验收','以后再做的功能'];
function tasks(t,state) {
  const x=156,y=109,w=1128,h=592,by=y+54,sw=206,xx=x+sw+40,mw=w-sw-80,ry=by+60;
  let active=state===2?1:state===3||state===6?2:0;
  let b=side(t,x,by,sw,h-54,[['list','今日待办'],['clock','完成历史'],['note','笔记']],active);
  if(state===1||state===4||state===5) {
    b+=panelTitle(t,xx,ry,state===5?'搜索待办':'今日待办');
    if(state===5) {
      b+=search(t,xx,ry+32,365,'评审')+section(t,xx,ry+123,'本周 · 待完成')
       +taskList(t,xx,ry+138,mw,[['评审安排','今天',false]])+icon('chevron',xx,ry+246,t.sub,18)+section(t,xx+25,ry+260,'完成历史')
       +taskList(t,xx,ry+274,mw,[['核对评审文档','昨天',true,'发布与配置清单'],['设计评审','上周',true,'准备测试用例']],0)+rect(xx+mw+11,ry+136,4,126,t.line,2);
    } else if(state===4) {
      b+=icon('done',xx+mw/2-24,ry+80,t.good,48)
       +text(xx+mw/2,ry+180,'今日待办已完成',25,t.ink,650,'middle')
       +button(t,xx+mw/2-60,ry+218,120,'新增待办','primary')
       +line(xx,ry+328,xx+mw,ry+328,t.hair)+text(xx,ry+368,'已完成“核对整理”',16,t.sub)+button(t,xx+189,ry+344,94,'撤销完成');
    } else {
      b+=rect(xx,ry+29,mw,42,t.well,8,t.line)+icon('plus',xx+12,ry+40,t.accent,20)+text(xx+44,ry+56,'添加待办…',17,t.quiet)+text(xx+mw-14,ry+57,'↵',18,t.quiet,600,'end')
       +section(t,xx,ry+117,'待完成')+taskList(t,xx,ry+136,mw,[['核对桌面端发布清单','今天',false,'签名、安装与回退步骤'],['把周五评审放进日历','今天',false,'15:00 · 产品评审']])
       +section(t,xx,ry+318,'已完成')+taskList(t,xx,ry+335,mw,[['确认测试账号','15:01',true,'已验证登录与权限']]);
    }
  } else if(state===2) {
    b+=panelTitle(t,xx,ry,'完成历史')+search(t,xx+mw-216,ry-28,216,'','搜索完成记录')+section(t,xx,ry+71,'今天')
      +taskList(t,xx,ry+84,mw,[['确认测试账号','15:01',true,'已验证登录与权限']],0)
      +section(t,xx,ry+211,'昨天')+taskList(t,xx,ry+225,mw,[['提交翻译稿','17:40',true],['归档录屏','11:28',true]])
      +buttons(t,xx+mw,ry+387,[['恢复所选','primary']]);
  } else if(state===3||state===6) {
    const listW=239,ed=x+sw+listW+37,ew=x+w-35-ed;
    b+=rect(x+sw,by,listW,h-54,t.well)+line(x+sw+listW,by,x+sw+listW,y+h,t.line);
    b+=section(t,x+sw+18,by+40,'笔记')+noteTitles.map((v,i)=>{
      const yy=by+60+i*77;return (i===0?rect(x+sw+9,yy,listW-18,65,t.tint,8):'')+text(x+sw+20,yy+27,v,17,t.ink,600)
        +text(x+sw+20,yy+51,['刚刚编辑','昨天','上周'][i],13,t.quiet);
    }).join('');
    b+=panelTitle(t,ed,ry+8,'发布前复盘')+text(ed,ry+43,state===6?'有未保存的更改':'编辑中',15,t.quiet,500)
      +text(ed,ry+115,'这次做得好的地方',21,t.ink,650)+lines(ed,ry+151,['把交互和系统权限分开核对。','复测时能直接定位到具体环节。'],18,30,t.sub)
      +text(ed,ry+234,'下次调整',21,t.ink,650)+text(ed,ry+268,'提前整理多屏与缩放的测试清单。',18,t.sub);
    if(state===3)b+=line(ed+254,ry+251,ed+254,ry+271,t.accent,2);
    if(state===6) b+=form(t,ed,ry+299,ew,139)+text(ed+18,ry+332,'要保留尚未保存的修改吗？',18,t.ink,650)
      +text(ed+18,ry+364,'这次编辑只影响“发布前复盘”。',15,t.sub)+buttons(t,ed+ew-14,ry+386,[['不保存','danger'],['继续编辑'],['保存','primary']]);
    else b+=buttons(t,ed+ew,ry+386,[['删除笔记','danger'],['保存笔记','primary']]);
  } else if(state===7) {
    b+=panelTitle(t,xx,ry,'导入时发现重复项')+text(xx,ry+50,'2 条记录名称相同。请先选择导入方式。',17,t.sub)
      +section(t,xx,ry+113,'已有记录')+section(t,xx+390,ry+113,'导入文件')
      +tableRow(t,xx,ry+129,mw,'发布前复盘','本机 · 待核对两台显示器',lines(xx+390,ry+154,['发布前复盘','文件中 · 增加 Retina 缩放检查'],16,24,t.sub))
      +tableRow(t,xx,ry+194,mw,'本周评审计划','本机 · 周五 15:00',lines(xx+390,ry+219,['本周评审计划','文件中 · 周五 15:30'],16,24,t.sub))
      +text(xx,ry+320,'处理方式',16,t.sub)
      +['跳过重复','合并','保留两份'].map((label,i)=>circle(xx+128+i*144,ry+314,8,i===0?t.blue:t.well,i===0?t.blue:t.line)+(i===0?circle(xx+128,ry+314,3,t.blueInk):'')+text(xx+145+i*144,ry+320,label,16,t.sub)).join('')
      +buttons(t,xx+mw,ry+386,[['取消'],['确认导入','primary']]);
  } else {
    b+=panelTitle(t,xx,ry,'导出待办与笔记')+section(t,xx,ry+82,'导出内容')
      +tableRow(t,xx,ry+95,mw,'待办、完成历史和笔记','保留全部本机记录',icon('export',xx+mw-35,ry+111,t.quiet,24))
      +section(t,xx,ry+195,'目标位置')+text(xx,ry+228,'外置磁盘 / 共享归档',19,t.ink,550)+notice(t,xx,ry+260,mw,'导出失败','“共享归档”文件夹不可写。请选择其它位置后重试。')
      +buttons(t,xx+mw,ry+386,[['关闭'],['更改导出位置','primary']]);
  }
  return shell(t,x,y,w,h,'待办与笔记',b);
}
const prefs=[
 ['settings','通用'],['keyboard','快捷键'],['lock','系统权限'],['folder','隐私与存储'],
 ['grid','模块'],['globe','翻译语言'],['info','关于手作'],
];
function appearanceChoice(t,x,y) {
  const labels=['跟随系统','亮色','深色'],widths=[96,72,72];
  let out=rect(x,y,252,34,t.inset,8,t.line),offset=5;
  labels.forEach((label,i)=>{
    out+=(i===0?rect(x+offset,y+3,widths[i],28,t.well,6,t.line):'')
      +text(x+offset+widths[i]/2,y+23,label,15,i===0?t.ink:t.quiet,i===0?630:450,'middle'); offset+=widths[i]+3;
  });
  return out;
}
function settings(t,state) {
 const x=216,y=114,w=1008,h=584,by=y+54,sw=226,xx=x+sw+38,mw=w-sw-76,ry=by+59;
 const active=[0,1,2,3,4,5,3,6][state-1];
 let b=side(t,x,by,sw,h-54,prefs,active,true)+panelTitle(t,xx,ry,state===7?'恢复默认设置':prefs[active][1]);
 const block=(label,top,height)=>section(t,xx,ry+top,label)+form(t,xx,ry+top+13,mw,height);
 const keycaps=(top,keys,filled=false)=>{
   const end=xx+mw-16,start=end-(keys.length*34+(keys.length-1)*4);
   return keys.map((k,i)=>rect(start+i*38,ry+top,34,29,filled?t.redBg:t.row,6,filled?t.danger:t.line)+text(start+i*38+17,ry+top+21,k,17,filled?t.danger:t.sub,600,'middle')).join('');
 };
 const row=(top,label,detail,control,height=62)=>tableRow(t,xx+16,ry+top,mw-32,label,detail,control,height);
 const choice=(top,value,wide=131)=>select(t,xx+mw-wide-16,ry+top,wide,value);
 const on=(top,v)=>toggle(t,xx+mw-58,ry+top,v);
 const status=(top,v,color)=>text(xx+mw-18,ry+top,v,15,color,570,'end');
 if(state===1) {
   b+=block('启动与外观',55,190)+row(68,'随系统登录启动','',on(87,false))
     +row(130,'外观','',appearanceChoice(t,xx+mw-277,ry+146))
     +row(192,'菜单栏显示','',choice(208,'仅图标'));
 } else if(state===2) {
   b+=block('全局快捷键',43,247)+row(56,'区域截图','',keycaps(72,['⇧','⌃','4']))
     +row(118,'快捷剪贴板','',keycaps(134,['⌃','⌥','V']))
     +row(180,'贴图','',button(t,xx+mw-123,ry+194,106,'录入组合键'))
     +row(242,'截图原位翻译','现有绑定将保留',button(t,xx+mw-218,ry+256,68,'清除')+keycaps(258,['⇧','⌃','T'],true))
     +notice(t,xx,ry+319,mw,'组合键已被占用','换一个组合键后再保存。')
     +buttons(t,xx+mw,ry+400,[['恢复默认'],['更改组合键','primary']]);
 } else if(state===3) {
   b+=block('当前授权',55,211)
     +row(68,'屏幕录制','区域截图、原位翻译或录屏时使用',status(105,'已授权',t.good),68)
     +row(136,'麦克风','仅在录入麦克风声音时使用',text(xx+mw-174,ry+176,'未授权',15,t.danger,600,'end')+button(t,xx+mw-157,ry+150,141,'打开系统设置'),68)
     +row(204,'辅助功能','仅剪贴板的直接粘贴需要授权',status(244,'直接粘贴已关闭',t.quiet),68)
     +buttons(t,xx+mw,ry+330,[['了解用途']]);
 } else if(state===4) {
   b+=block('剪贴板',39,241)+row(52,'记录历史','仅保存符合规则的纯文本',on(69,false),60)
     +row(112,'保留时长','最多 200 条，已存片段单独保留',choice(125,'7 天'),60)
     +row(172,'排除应用','密码管理器',status(207,'1 个应用',t.sub),60)
     +row(232,'回车直接粘贴','开启时需要辅助功能权限',on(250,false),60)
     +buttons(t,xx+mw,ry+303,[['清空历史…','danger']])+block('本机数据',370,60)+row(383,'待办与笔记','',button(t,xx+mw-115,ry+396,100,'导出数据'),58);
 } else if(state===5) {
   b+=block('按需启用',55,273)+[
    ['截图与标注','截取、标记或贴到桌面',true],['截图原位翻译','在框选位置阅读译文',true],
    ['录屏录音','开始前选择画面和音源',false],['网络代理','订阅、节点队列与系统代理',false],
   ].map(([l,d,v],i)=>row(68+i*68,l,d,on(89+i*68,v),68)).join('')
     +buttons(t,xx+mw,ry+382,[['取消'],['应用更改','primary']]);
 } else if(state===6) {
   b+=block('离线语言包',55,239)
    +row(68,'英语','用于本机翻译',text(xx+mw-124,ry+106,'已安装',15,t.good,600,'end')+button(t,xx+mw-106,ry+86,90,'移除…'),76)
    +row(144,'简体中文','正在下载…',button(t,xx+mw-115,ry+166,100,'取消下载'),76)
    +row(220,'日语','尚未安装',button(t,xx+mw-115,ry+243,100,'下载'),76)
    +rect(xx+205,ry+184,170,5,t.inset,2.5)+rect(xx+260,ry+184,49,5,t.accent,2.5);
 } else if(state===7) {
   b+=block('将恢复默认值',55,129)+row(68,'窗口外观','',status(104,'跟随系统',t.sub))
     +row(130,'全局快捷键','',status(166,'恢复初始设置',t.sub))
     +block('保留在设备上',245,73)+row(258,'已存片段、待办和笔记','可以在隐私与存储中先行导出',button(t,xx+mw-121,ry+273,105,'导出数据…'))
     +buttons(t,xx+mw,ry+377,[['取消'],['恢复默认','danger']]);
 } else {
   const cy=ry+78;
   b+=rect(xx,cy,64,64,t.blue,16)+icon('mark',xx+11,cy+11,t.blueInk,42)+text(xx+83,cy+32,'手作',27,t.ink,680)
     +text(xx+83,cy+59,'原生 macOS 工具箱',16,t.quiet)
     +form(t,xx,ry+179,mw,193)+row(181,'版本','',status(218,'0.1（设计示例）',t.sub))
     +row(244,'最低系统','',status(281,'macOS 15（计划）',t.sub))
     +row(307,'数据处理','',status(344,'默认在本机',t.sub))
     +buttons(t,xx+mw,ry+395,[['隐私说明'],['第三方许可']]);
 }
 return shell(t,x,y,w,h,'手作设置',b);
}

function desktop(t,dark,app='手作') {
 const a=dark?['#192431','#263c4a','#425459','#776660','#475663','#243748']:['#b6cbd8','#d6dad6','#e9d2b8','#e1b8a0','#91aaab','#648187'];
 return `<defs><linearGradient id="worksky" x2=".85" y2="1"><stop stop-color="${a[0]}"/><stop offset=".55" stop-color="${a[1]}"/><stop offset="1" stop-color="${a[2]}"/></linearGradient><linearGradient id="workshore" x1="0" y1="1" x2=".9" y2="0"><stop stop-color="${a[5]}"/><stop offset="1" stop-color="${a[4]}"/></linearGradient><filter id="workshadow" x="-18%" y="-18%" width="136%" height="150%"><feDropShadow dx="0" dy="16" stdDeviation="18" flood-color="${t.shadow}" flood-opacity=".32"/></filter></defs>`
 +rect(0,0,1440,810,'url(#worksky)')
 +`<path d="M0 538C171 491 253 512 396 492S634 402 805 410s354 145 635 104v296H0Z" fill="${a[3]}" opacity=".64"/><path d="M0 501c210 31 251 102 438 119 123 11 247-14 376-1 292 29 370 122 626 113v78H0Z" fill="url(#workshore)"/><path d="M0 684c225-35 340 13 511 38 355 53 522 49 929 2v86H0Z" fill="${a[5]}" opacity=".72"/>`
 +rect(0,0,1440,32,dark?'#263642':'#d6e1e4')
 +`<g transform="translate(23 5) scale(.8)" fill="${t.ink}"><path d="M14 6c1-3 3-4 5-5 0 3-2 5-5 6M13 8c-3-2-7-2-9 1-4 6 1 15 5 16 2 1 3-1 5-1s3 2 5 1c2-1 4-4 5-7-4-1-5-6-1-9-2-2-5-3-8-1z"/></g>`
 +`<g fill="none" stroke="${t.ink}" stroke-width="1.6" stroke-linecap="round"><path d="M1197 13q10-8 20 0m-16 4q6-5 12 0m-8 4q2-2 4 0"/><rect x="1231" y="10" width="23" height="12" rx="3"/><path d="M1256 14v4"/></g>`
 +rect(1234,13,15,6,t.ink,1)
 +text(61,23,app,15,t.ink,650)+text(126,23,'文件　 编辑　 窗口　 帮助',14,t.sub,520)
 +text(1416,23,'11月28日 周六　14:26',14,t.ink,570,'end');
}
export function workspaceScene({group,state,dark}) {
 const t=palette(dark);
 if(group===6&&state===9) return desktop(t,dark)+composeWindow(t)+selectedTranslation(t);
 if(group===8&&state===9) return desktop(t,dark)+composeWindow(t)+selectedTask(t);
 if(group===7) return desktop(t,dark,(state===7||state===8)?'手作':state===15?'Safari':'邮件')+'<g id="clipboard-scene">'+clipboard(t,state,dark)+'</g>';
 const scene={6:translate,8:tasks,11:settings}[group];
 if(!scene) throw Error('Unsupported workspace group '+group);
 const scale={6:1.13,8:1.105,11:1.12}[group];
 return desktop(t,dark)+`<g transform="translate(720 405) scale(${scale}) translate(-720 -405)">${scene(t,state)}</g>`;
}
