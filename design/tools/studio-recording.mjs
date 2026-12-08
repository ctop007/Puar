import {rect, line, text, code, circle, icon, shadow, lamps, button, actions, toggle, desktop, finder} from './studio-utility-primitives.mjs';

const fileName = '工作室演示.mp4';
const inputDevice = 'MacBook 麦克风';
const selected = {x:100, y:183, w:640, h:360};
const hot = '#ad392e';
const signal = '#ff726a';
const control = {win:'#282a2f', line:'#62666d', text:'#fff', sub:'#d3d5da'};

function outlineSelection(adjustable=false) {
  const {x,y,w,h} = selected;
  const edges = rect(x,y,w,h,'none',0,'#fcfdff',2)
    + '<rect x="'+(x+1)+'" y="'+(y+1)+'" width="'+(w-2)+'" height="'+(h-2)+'" stroke="#25303b" fill="none" stroke-dasharray="4 4"/>';
  if(!adjustable)return edges;
  const shade='<path d="M0 38h1440v772H0Z M'+x+' '+y+'h'+w+'v'+h+'h-'+w+'Z" fill="#14232d" opacity=".26" fill-rule="evenodd"/>';
  return shade+edges+[[x,y],[x+w,y],[x,y+h],[x+w,y+h]].map(([cx,cy])=>rect(cx-3,cy-3,6,6,'#fff',1,'#44505e')).join('');
}

function meter(x,y,count,on,lit,quiet,cell=5,gap=3) {
  return Array.from({length:count},(_,i)=>rect(x+i*(cell+gap),y,cell,13,i<on?lit:quiet,1.6)).join('');
}
function recordAction(x,y,w,label) {
  return rect(x,y,w,42,hot,9)+circle(x+22,y+21,6,'#fff')+text(x+40,y+28,label,18,'#fff',600);
}
function transport(x,y,w,symbol,label,p,primary=false) {
  const fg=primary?'#fff':p.text;
  return rect(x,y,w,42,primary?p.action:p.surface,9,primary?'none':p.line)
    +icon(symbol,x+14,y+11,20,fg)+text(x+44,y+28,label,17,fg,600);
}
function choice(x,y,w,label,p,primary=false) {
  return rect(x,y,w,40,primary?p.action:p.surface,8,primary?'none':p.line)
    +text(x+w/2,y+27,label,17,primary?'#fff':p.text,550,'middle');
}

function prepareCapture(p) {
  const x=160,y=644,width=1120;
  let s=shadow(x,y,width,101,17,p);
  ['全屏','窗口','选区','仅录音'].forEach((value,i)=>{
    const xx=x+20+i*81;
    if(i===2)s+=rect(xx,y+10,74,80,p.tint,9);
    s+=icon(['screen','window','scope','mic'][i],xx+24,y+22,26,i===2?p.blue:p.sub)+text(xx+37,y+73,value,17,i===2?p.blue:p.text,550,'middle');
  });
  s+=line(x+354,y+17,x+354,y+84,p.line)+icon('sound',x+378,y+25,20,p.sub)
    +text(x+406,y+42,'系统声音',17,p.text,550)+toggle(x+491,y+23,true,p)
    +icon('mic',x+378,y+61,19,p.sub)+text(x+406,y+77,'麦克风',17,p.text,550)+toggle(x+491,y+59,false,p);
  s+=line(x+551,y+17,x+551,y+84,p.line)+text(x+580,y+42,'选区大小',15,p.sub)
    +code(x+580,y+72,'1280 × 720 px',20,p.text,550)+button(x+795,y+35,'取消',p,'normal',88)
    +recordAction(x+906,y+30,191,'开始录制');
  return outlineSelection(true)+s;
}

function audioWave(x,y,w,h,stroke,overview) {
  const level=overview||[.09,.13,.20,.11,.07,.14,.28,.38,.22,.12,.08,.22,.51,.77,.56,.30,.12,.10,.16,.40,.59,.74,.43,.22,.13,.09,.15,.22,.17,.12,.08,.11,.22,.40,.48,.61,.37,.20,.14,.06,.09,.14,.26,.53,.83,.60,.42,.22,.11,.19,.38,.49,.29,.16,.11,.20,.44,.60,.71,.48,.27,.18,.08,.10];
  const step=w/level.length;
  return level.map((a,i)=>rect(x+i*step,y-h*a/2,Math.min(3.6,step*.55),Math.max(2,h*a),stroke,2)).join('');
}
function runHUD(state,p) {
  const run=state!==3;
  const x=580,y=74,w=727,h=78;
  let s=rect(x-3,y+6,w+6,h+4,'#10172036',21)+rect(x,y,w,h,control.win,20,control.line);
  s+=circle(x+26,y+30,6,run?signal:'#f2be71')+text(x+43,y+35,run?'录屏中':'已暂停',16,control.text,600)
    +code(x+17,y+61,'00:01:26',20,control.text,600)+line(x+146,y+17,x+146,y+61,control.line)
    +icon('sound',x+164,y+20,19,control.sub)+text(x+190,y+35,'系统声音',15,control.sub)
    +meter(x+166,y+46,16,run?10:0,'#a8dabe','#5e636b')+line(x+320,y+17,x+320,y+61,control.line)
    +icon('mic',x+337,y+28,20,control.sub)+text(x+364,y+46,'麦克风关闭',16,control.sub)
    +line(x+473,y+17,x+473,y+61,control.line)+icon(run?'pause':'play',x+493,y+28,20,control.text)
    +text(x+521,y+46,run?'暂停':'继续',17,control.text)
    +rect(x+580,y+17,131,44,'#45494f',9)+icon('stop',x+591,y+30,18,control.text)+text(x+614,y+46,'停止并保存',16,control.text,600);
  return outlineSelection()+'<g transform="translate(1307 74) scale(1.10) translate(-1307 -74)">'+s+'</g>';
}
function panel(x,y,w,h,heading,p) {
  return shadow(x,y,w,h,17,p)+lamps(x+23,y+25)+text(x+w/2,y+32,heading,18,p.text,600,'middle')+line(x,y+51,x+w,y+51,p.line);
}
function footer(x,y,w,labels,p) {
  return line(x+1,y,x+w-1,y,p.line)+actions(x+w-23,y+17,labels,p);
}
function sourceRow(x,y,w,p,symbol,label,status,on) {
  const col=on?p.green:p.orange;
  return icon(symbol,x,y+9,24,p.sub)+text(x+42,y+29,label,18,p.text,550)
    +icon(on?'check':'lock',x+w-88,y+10,18,col)+text(x+w-12,y+28,status,16,col,600,'end');
}
function permission(p,screenDenied) {
  const x=340,y=160,w=760,h=449, l=x+33, inner=w-66;
  const label=screenDenied?'需要屏幕录制权限':'需要麦克风权限';
  let s=shadow(x,y,w,h,17,p);
  s+=rect(l,y+36,41,41,p.tint,10)+icon('lock',l+8,y+43,25,p.blue)+text(l+57,y+67,label,30,p.text,650);
  s+=text(l,y+113,screenDenied?'麦克风已允许，可以转为仅录音。':'关闭麦克风后，仍可录制选区和系统声音。',19,p.sub);
  const rows=[['screen','屏幕画面',screenDenied?'未允许':'可采集',!screenDenied],['sound','系统声音',screenDenied?'未允许':'可采集',!screenDenied],
    ['mic','麦克风',screenDenied?'可采集':'未允许',screenDenied]];
  rows.forEach(([sym,name,status,on],i)=>{
    const yy=y+143+i*64;
    if(i===0)s+=line(l,yy,l+inner,yy,p.line);
    s+=sourceRow(l+4,yy+10,inner-8,p,sym,name,status,on)+line(l,yy+64,l+inner,yy+64,p.line);
  });
  const bottom=y+h-67;
  return s+line(x+1,bottom,x+w-1,bottom,p.line)+choice(l,bottom+13,80,'取消',p)
    +choice(x+w-352,bottom+13,162,'打开系统设置…',p)
    +choice(x+w-175,bottom+13,142,screenDenied?'改为仅录音':'关闭麦克风',p,true);
}
function audioView(p,recording) {
  const x=374,y=201,w=692,h=372,l=x+30;
  let s=panel(x,y,w,h,recording?'正在录音':'录音准备',p);
  if(recording){
    s+=circle(l+6,y+100,6,p.red)+code(l+27,y+118,'00:01:26',46,p.text,600);
    s+=icon('mic',x+w-237,y+85,24,p.sub)+text(x+w-201,y+106,inputDevice,20,p.sub,550);
    const ink=p.red;
    const left=l+16,right=x+w-48;
    s+=rect(l,y+145,w-60,121,p.soft,9)+audioWave(left,y+194,right-left,85,ink);
    for(let tick=0;tick<=8;tick++){
      const xx=left+(right-left)*tick/8;
      s+=line(xx,y+243,xx,y+(tick%2?247:252),p.muted);
    }
    s+=code(left,y+283,'01:22',14,p.sub)+code((left+right)/2,y+283,'01:24',14,p.sub,500,'middle')
      +code(right,y+283,'01:26',14,p.sub,500,'end')+line(right,y+153,right,y+238,ink,2);
    return s+line(x+1,y+h-66,x+w-1,y+h-66,p.line)+transport(x+w-297,y+h-54,91,'pause','暂停',p)
      +transport(x+w-190,y+h-54,160,'stop','停止并保存',p,true);
  }
  s+=text(l,y+104,'输入设备',17,p.sub)+rect(l+123,y+76,w-186,41,p.surface,8,p.line)+icon('mic',l+136,y+87,20,p.sub)
    +text(l+167,y+104,inputDevice,18,p.text,580)+icon('down',x+w-65,y+88,16,p.muted)
    +text(l,y+175,'输入电平',17,p.sub)+meter(l+125,y+162,38,23,p.green,p.line,8,3)
    +code(l+125,y+201,'−60',14,p.sub)+code(l+332,y+201,'−30',14,p.sub,500,'middle')+code(l+540,y+201,'0 dBFS',14,p.sub,500,'end')
    +text(l,y+251,'保存格式',17,p.sub)+code(l+124,y+251,'M4A',19,p.text,600);
  return s+line(x+1,y+h-76,x+w-1,y+h-76,p.line)+button(x+w-288,y+h-56,'取消',p,'normal',81)+recordAction(x+w-190,y+h-60,160,'开始录音');
}

function savedView(p) {
  const x=353,y=195,w=734,h=349,l=x+29;
  const crop= '<defs><clipPath id="d09-thumb"><rect x="'+l+'" y="'+(y+90)+'" width="279" height="157" rx="8"/></clipPath></defs>'
    +'<g clip-path="url(#d09-thumb)"><g transform="translate('+l+' '+(y+90)+') scale('+(279/selected.w)+') translate(-'+selected.x+' -'+selected.y+')"><use href="#record-desktop"/>'+finder(p)+'</g></g>'
    +rect(l,y+90,279,157,'none',8,p.line);
  let s=panel(x,y,w,h,'录制完成',p)+crop;
  s+=icon('check',l+310,y+96,22,p.green)+text(l+342,y+114,'已保存',19,p.green,550)
    +text(l+310,y+162,fileName,29,p.text,650)+code(l+310,y+198,'01:26   ·   1280 × 720',17,p.sub)
    +icon('folder',l+310,y+220,18,p.sub)+text(l+340,y+236,'桌面',17,p.sub);
  return s+footer(x,y+h-70,w,['完成','在访达中显示'],p);
}
function savedAudio(p) {
  const x=355,y=193,w=730,h=405,l=x+30;
  let s=panel(x,y,w,h,'录音已保存',p)+icon('check',x+w/2-72,y+14,21,p.green);
  s+=rect(l,y+78,66,66,p.tint,14)+icon('wave',l+14,y+92,38,p.blue)
    +text(l+85,y+107,'工作室录音.m4a',30,p.text,650)
    +icon('folder',l+85,y+125,20,p.sub)+text(l+114,y+142,'桌面',18,p.sub)
    +line(l+170,y+125,l+170,y+143,p.line)+icon('mic',l+184,y+124,19,p.sub)+text(l+212,y+142,inputDevice,18,p.sub);
  const waveLeft=l+108,waveRight=x+w-52;
  const overview=[.05,.09,.19,.47,.67,.35,.58,.78,.50,.31,.29,.19,.09,.25,.49,.59,.38,.64,.46,.49,.42,.19,.10,.12,.13,.07,.05,.20,.40,.56,.67,.42,.58,.72,.37,.44,.53,.31,.19,.12,.10,.35,.54,.68,.53,.26,.14,.09,.06,.19,.47,.59,.31,.45,.54,.43,.33,.29,.15,.12,.06,.18,.32,.59,.69,.56,.34,.24,.53,.57,.39,.15,.12,.23,.64,.53,.71,.48,.19,.11];
  s+=rect(l,y+179,w-60,140,p.soft,11)
    +circle(l+44,y+236,22,p.action)+icon('play',l+34,y+224,24,'#fff')+text(l+44,y+291,'试听',17,p.text,550,'middle')
    +line(l+86,y+203,l+86,y+295,p.line)+audioWave(waveLeft+4,y+236,waveRight-waveLeft-4,72,p.sub,overview)
    +line(waveLeft,y+200,waveLeft,y+270,p.blue,2)+circle(waveLeft,y+199,3.5,p.blue)
    +code(waveLeft,y+292,'00:00',19,p.text)+code(waveRight,y+292,'01:26',19,p.sub,500,'end');
  const bottom=y+h-68;
  return s+line(x+1,bottom,x+w-1,bottom,p.line)
    +choice(x+w-290,bottom+14,160,'在访达中显示',p)+choice(x+w-114,bottom+14,84,'完成',p,true);
}
function recovery(p,state) {
  const full=state===7,x=382,y=182,w=676,h=380,l=x+30;
  let s=panel(x,y,w,h,full?'录制已停止':'恢复录制',p);
  s+=icon(full?'disk':'movie',l,y+83,33,p.orange)+text(l+51,y+111,full?'磁盘空间不足':'发现未完成的录屏',27,p.text,650);
  s+=text(l,y+160,full?'采集已停止，正在检查可保存的片段。':'上次保存的位置不可写，可以选择另一个位置。',18,p.sub);
  s+=rect(l,y+190,w-60,92,p.soft,9)+icon(full?'clock':'file',l+18,y+218,29,p.sub)
    +text(l+66,y+229,full?'临时录制文件':'工作室演示',19,p.text,580)
    +text(l+66,y+258,full?'检查完成后可以选择其他磁盘。':'临时文件已保留',16,p.sub);
  return s+footer(x,y+h-68,w,full?['后台检查']:['稍后处理','丢弃…','选择保存位置…'],p);
}
function savePanel(p) {
  const x=372,y=156,w=696,h=465,l=x+33;
  let s=panel(x,y,w,h,'存储录屏',p)+text(l,y+105,'存储为',18,p.sub)
    +rect(l+110,y+76,w-187,43,p.surface,8,p.blue,2)+rect(l+124,y+84,99,26,p.tint,2)+text(l+126,y+105,fileName,19,p.text,550)
    +text(l,y+167,'位置',18,p.sub)+rect(l+110,y+137,w-187,43,p.soft,8,p.line)
    +icon('folder',l+126,y+148,21,p.blue)+text(l+160,y+167,'桌面',18,p.text)+icon('down',x+w-71,y+150,17,p.sub);
  s+=line(l,y+207,x+w-33,y+207,p.line)+icon('folder',l+8,y+231,21,p.blue)+text(l+47,y+249,'工作室文稿',18,p.text)
    +icon('folder',l+8,y+278,21,p.blue)+text(l+47,y+296,'发布素材',18,p.text)+text(l,y+355,'取消后仍保留临时录制。',16,p.sub);
  return s+footer(x,y+h-66,w,['取消','存储'],p);
}
function finalize(p) {
  const x=398,y=192,w=644,h=382,l=x+30;
  let s=panel(x,y,w,h,'正在保存录屏',p)+text(l,y+106,fileName,26,p.text,650);
  s+=line(l+15,y+159,l+15,y+234,p.line,2);
  [['check','已结束采集',p.green],['clock','正在封装 MP4',p.blue],['folder','写入桌面',p.muted]].forEach(([sym,title,col],i)=>{
    const yy=y+136+i*51;
    s+=circle(l+15,yy+11,15,p.win)+icon(sym,l+4,yy,22,col)+text(l+45,yy+18,title,18,i===2?p.sub:p.text,i===1?640:480);
  });
  return s+footer(x,y+h-67,w,['在后台继续'],p);
}
export function recordPage(state,dark,p) {
  const live=state===2||state===11, paused=state===3;
  const base='<g id="record-desktop">'+desktop(dark,p,state<=3?'访达':'手作',live?'record':paused?'pause':'idle')+'</g>'+(state<=3?finder(p):'');
  switch(state){
    case 1:return base+prepareCapture(p);
    case 2:case 3:return base+runHUD(state,p);
    case 4:return base+savedView(p);
    case 5:case 11:return base+audioView(p,state===11);
    case 6:case 12:return base+permission(p,state===12);
    case 7:case 8:return base+recovery(p,state);
    case 9:return base+savePanel(p);
    case 10:return base+finalize(p);
    case 13:return base+savedAudio(p);
    default:throw new RangeError('Unknown capture state '+state);
  }
}
