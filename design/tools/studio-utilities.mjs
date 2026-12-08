import {recordPage} from './studio-recording.mjs';
import {proxyPage} from './studio-proxy.mjs';
import {rect,line,text,code,circle,icon,palette,shadow,lamps,button,actions,toggle,listRow,brand,desktop,finder} from './studio-utility-primitives.mjs';
function field(x,y,w,label,p,active=false){
  return rect(x,y,w,39,p.soft,8,active?p.blue:p.line)+icon('search',x+10,y+9,21,p.muted)+text(x+42,y+26,label,17,active?p.text:p.muted)+
    (active?line(x+42+([...label].length*17)+2,y+10,x+42+([...label].length*17)+2,y+30,p.blue,2)+circle(x+w-19,y+20,7,p.sub)+icon('cross',x+w-24,y+15,10,p.win):'');
}
function menuItem(x,y,w,label,value,p,name,mark=false){
  const fg=mark?'#ffffff':p.text;
  return (mark?rect(x,y,w,35,p.action,6):'')+icon(name,x+9,y+7,20,mark?fg:p.sub)+text(x+43,y+25,label,17,fg,500)+
    (value?text(x+w-11,y+25,value,15,mark?fg:p.sub,450,'end'):'');
}
function desktopFiles(dark) {
  let body='';
  for(const [i,name] of ['工作室文稿','发布素材'].entries()){
    const x=79,y=105+i*112;
    body+=`<g transform="translate(${x} ${y})"><path d="M1 9V5q0-4 5-4h18l5 6h31q5 0 5 5v32H1z" fill="#368fc9"/><rect x="1" y="10" width="64" height="37" rx="5" fill="#66b5e4" stroke="#3d91bd"/><path d="M5 13h55" stroke="#b4e4fd" stroke-linecap="round"/></g>`;
    body+=text(x+32,y+70,name,15,dark?'#f1f2f3':'#283945',600,'middle');
  }
  return body;
}
function menuPage(state,scene,dark,p){
  const compact=state===6, anchor=compact?1368:1070, x=compact?1024:866,w=compact?394:408,y=49;
  const height={1:508,2:252,3:266,4:508,5:258,6:307,7:321,8:317,9:187}[state];
  const base=desktop(dark,p,'访达',state===3?'record':'idle',compact,true)+desktopFiles(dark);
  let out='';
  out+=shadow(x,y,w,height,14,p)+`<path d="M${anchor-11} ${y+1}l11-10 11 10" fill="${p.win}" stroke="${p.line}" stroke-linejoin="round"/>`+line(anchor-10,y+1,anchor+10,y+1,p.win,2);
  const l=x+15,ww=w-30;
  if([1,4,6].includes(state)){
    out+=field(l,y+14,ww,'搜索工具或命令…',p);
    const list=state===6?[['区域截图','crop'],['截图原位翻译','translate'],['待办与笔记','task'],['其他工具','dot']]:
      [['区域截图','crop','⇧⌃4'],['截图标注','pen'],['屏幕贴图','pin'],['截图原位翻译','translate'],['剪贴板翻译','clipTranslate'],['快捷剪贴板','clip','⌃⌥V'],['待办与笔记','task'],['录屏与录音…','record'],['网络代理…','network']];
    let yy=y+64;
    list.forEach(([label,name,v],i)=>{
      if((state===6&&i===3)||(state!==6&&[3,5,7].includes(i))){out+=line(l+5,yy,l+ww-5,yy,p.line);yy+=6;}
      out+=menuItem(l,yy,ww,label,v||(label==='其他工具'?'6 项　›':''),p,name);yy+=36;
    });
    out+=line(l+5,yy+6,l+ww-5,yy+6,p.line)+menuItem(l,yy+13,ww,'设置…','⌘,',p,'gear')+menuItem(l,yy+49,ww,'退出手作','',p,'exit');
  }else if(state===2 || state===9){
    const found=state===2;
    out+=field(l,y+15,ww,found?'截图':'后台同步',p,true);
    if(found){
      ['区域截图','截图标注','截图原位翻译'].forEach((label,i)=>{out+=menuItem(l,y+72+i*39,ww,label,i===0?'⇧⌃4':'',p,['crop','pen','translate'][i],i===0);});
      out+=line(l,y+207,l+ww,y+207,p.line)+text(l+9,y+235,'↑ ↓ 选择　　　 ↩ 打开',14,p.sub);
    }else out+=text(l+8,y+104,'没有找到“后台同步”',20,p.text,600)+actions(x+w-15,y+134,['关闭','清空搜索'],p);
  }else if(state===3){
    out+=circle(l+10,y+32,6,p.red)+text(l+30,y+40,'正在录屏',22,p.text,650)+code(x+w-22,y+41,'00:01:26',22,p.text,600,'end')
      +icon('scope',l+2,y+58,18,p.sub)+text(l+30,y+73,'选区',16,p.sub)+code(x+w-22,y+73,'1280 × 720 px',15,p.sub,450,'end')+line(l,y+91,l+ww,y+91,p.line);
    out+=listRow(l+4,y+126,ww-8,'系统声音','开启',p,'sound')+meter(l+121,y+119,p,true,11)
      +listRow(l+4,y+165,ww-8,'麦克风','关闭',p,'mic')+line(l,y+186,l+ww,y+186,p.line)+actions(x+w-17,y+208,scene[3],p);
  }else if(state===5){
    out+=icon('task',l+1,y+22,23,p.blue)+text(l+34,y+42,'快速添加待办',22,p.text,600);
    out+=rect(l,y+67,ww,49,p.surface,8,p.blue,1.5)+text(l+13,y+99,'确认桌面端发版清单',18,p.text)+line(l+176,y+81,l+176,y+103,p.blue,2);
    out+=icon('clock',l+2,y+141,20,p.sub)+text(l+32,y+158,'日期',17,p.text)
      +rect(l+ww-85,y+134,85,34,p.surface,7,p.line)+text(l+ww-71,y+157,'今天',16,p.text)+icon('down',l+ww-29,y+145,13,p.sub)
      +actions(x+w-17,y+198,['取消','添加待办 ↩'],p);
  }else if(state===7){
    out+=text(l+3,y+38,'模块与入口',22,p.text,600)+line(l,y+56,l+ww,y+56,p.line);
    ['截图工具','翻译','剪贴板历史','录屏与录音'].forEach((label,i)=>{
      const row=y+69+i*43;out+=icon(['crop','translate','clip','record'][i],l+3,row+3,20,p.sub)+text(l+38,row+20,label,17,p.text);
      if(i<3)out+=toggle(x+w-53,row+2,i<2,p);else out+=text(x+w-20,row+20,'已启用 · 折叠　⌄',15,p.sub,500,'end');
    });
    out+=line(l,y+252,l+ww,y+252,p.line)+actions(x+w-17,y+269,scene[3],p);
  }else{
    out+=field(l,y+14,ww,'搜索工具或命令…',p)+menuItem(l,y+64,ww,'区域截图','⇧⌃4',p,'crop');
    out+=line(l+18,y+108,l+18,y+169,p.red,3)+text(l+32,y+127,'未能复制截图',17,p.text,620)+text(l+32,y+154,'剪贴板写入失败，原图已保留。',15,p.sub)+button(l+ww-102,y+117,'重试复制',p,'normal',98)
      +line(l,y+184,l+ww,y+184,p.line)+menuItem(l,y+195,ww,'快捷剪贴板','⌃⌥V',p,'clip')+menuItem(l,y+235,ww,'待办与笔记','',p,'task')
      +line(l,y+278,l+ww,y+278,p.line)+text(l+8,y+301,'Esc 关闭菜单',14,p.sub);

  }
  return base+`<g transform="translate(${anchor} 39) scale(1.16) translate(${-anchor} -39)">`+out+'</g>';
}

function meter(x,y,p,live,n=16){
  return Array.from({length:n},(_,i)=>rect(x+i*7,y-(4+i*.7),4,6+i*.7,live&&i<n-4?(i>n-7?p.orange:p.green):p.line,2)).join('');
}

export function utilityScene({group:groupNumber,state,scene,dark}) {
  const p=palette(dark);
  if(groupNumber===1)return menuPage(state,scene,dark,p);
  if(groupNumber===9)return recordPage(state,dark,p);
  if(groupNumber===10)return proxyPage(state,scene,dark,p);
  throw new RangeError('Unsupported utility module '+groupNumber);
}
