// D10 captures a single Mac network window. All endpoints, checks and times are examples.
import {rect, line, text, code, circle, icon, shadow, lamps, button, actions, desktop} from './studio-utility-primitives.mjs';

const left=199, right=1240, width=right-left;
const nodes=[
  {name:'新加坡 01', location:'新加坡', type:'Trojan', delay:'42 ms'},
  {name:'东京 01', location:'日本', type:'Shadowsocks', delay:'66 ms'},
  {name:'法兰克福 01', location:'德国', type:'VLESS', delay:'128 ms'},
  {name:'东京 02', location:'日本', type:'Trojan', delay:'81 ms'},
];
const pages=['连接','节点队列','订阅','日志'];
function section(x,y,title,p){return text(x,y,title,18,p.text,630);}
function divider(y,p){return line(left,y,right,y,p.line);}
function caption(x,y,content,p){return text(x,y,content,16,p.sub);}
function title(y,heading,explanation,p){
  return text(left,y,heading,32,p.text,660)+caption(left,y+35,explanation,p);
}
function tabFor(n){
  if([3,16,17,18].includes(n))return 1;
  if([9,13,14,15].includes(n))return 2;
  return n===10?3:0;
}
function chrome(index,p,dark,state){
  const times={10:'14:29',17:'14:27',18:'14:29'};
  let backdrop=desktop(dark,p,'手作');
  if(times[state])backdrop=backdrop.replace('周六　14:26','周六　'+times[state]);
  let out=backdrop+shadow(142,76,1156,655,16,p)+lamps(169,104);
  out+=text(238,111,'网络代理',20,p.text,650);
  const tabsX=496,tabsW=448;
  out+=rect(tabsX,91,tabsW,37,p.soft,9,p.line);
  pages.forEach((name,i)=>{
    const x=tabsX+i*tabsW/4, on=i===index;
    if(on)out+=rect(x+2,93,tabsW/4-4,33,p.panel,7,p.line);
    out+=icon(['route','list','globe','clock'][i],x+15,101,17,on?p.blue:p.sub)+text(x+43,116,name,15,on?p.text:p.sub,on?650:500);
  });
  return out+line(143,145,1297,145,p.line);
}
function footer(labels,p,detail=''){
  return line(143,658,1297,658,p.line)+caption(left,704,detail,p)+actions(right,679,labels,p);
}
function tag(x,y,value,color,p){
  return circle(x+5,y-5,4,color)+text(x+17,y,value,16,color,600);
}
function notice(x,y,w,heading,detail,kind,p) {
  const c={ok:p.green,error:p.red,info:p.blue}[kind];
  let out=rect(x,y,w,57,p.soft,8)+icon({ok:'check',error:'warn',info:'route'}[kind],x+14,y+17,24,c);
  out+=text(x+51,y+35,heading,18,p.text,630)+text(x+w-16,y+35,detail,16,p.sub,500,'end');
  return out;
}
function transition(state,p){
  if(state===17)return notice(left,264,width,'正在重试 3 个节点','规则允许的直连仍可用','error',p);
  const failover=state===16;
  const first=failover?'新加坡 01':'东京 01', last=failover?'东京 01':'新加坡 01';
  let out=rect(left,258,width,67,p.soft,10)+circle(left+27,291,5,failover?p.red:p.sub);
  out+=text(left+45,286,first,18,p.text,610)+text(left+45,309,failover?'第 1 位 · 超时':'第 2 位 · 原有连接继续',15,p.sub);
  out+=line(left+250,291,left+396,291,p.muted,1.5)+icon('right',left+380,280,22,p.muted);
  out+=circle(left+427,291,5,p.green)+text(left+445,286,last,18,p.text,620)+text(left+445,309,failover?'第 2 位 · 承接新连接':'第 1 位 · 承接新连接',15,p.sub);
  out+=text(right-20,298,failover?'第 2 位可用':'连续 2 次探测成功',17,failover?p.blue:p.green,570,'end');
  return out;
}
function queueRows(state,p){
  const bad=state===17, on=state===16?1:0;
  let out='';
  nodes.slice(0,3).forEach((n,i)=>{
    const y=399+i*68;
    const failed=bad || (state===16&&i===0);
    const selected=!failed && i===on;
    const title=failed?'不可达':(state===3?(i===0?'首选':'备用'):(selected?'承接新连接':'可用'));
    if(selected && state!==3) out+=rect(left,y-5,width,60,p.tint,8);
    if(state===3 && i===1)out+=rect(left,y-5,width,60,p.soft,8,p.blue,1.5);
    if(state===3){
      for(let r=0;r<3;r++)for(let c=0;c<2;c++)out+=circle(left+10+c*6,y+18+r*6,1.65,p.muted);
    }
    out+=code(left+(state===3?33:20),y+31,String(i+1).padStart(2,'0'),19,failed?p.muted:p.text,600);
    out+=icon('globe',left+94,y+10,26,selected?p.blue:p.muted)+text(left+133,y+31,n.name,22,p.text,600);
    out+=text(left+495,y+30,n.type,16,p.sub);
    out+=tag(left+716,y+30,title,failed?p.red:state===3?p.sub:selected?p.green:p.sub,p);
    out+=code(right-17,y+31,failed?'超时':n.delay,16,failed?p.red:p.text,500,'end');
    if (i<2)out+=line(left,y+60,right,y+60,p.line);
  });
  return out;
}
function queue(state,p){
  const data={
    3:['节点队列','从上到下使用第一个可用节点。','更改在保存后生效。'],
    16:['备用节点已接替','首选节点探测超时，已按顺序切换。','14:26:08 自动接替','检测节点'],
    17:['队列全部不可用','3 个节点均未通过探测。需代理的新连接暂时无法建立。','14:27:18 最后检测','重新检测'],
    18:['首选节点已恢复','首选重新可用，队列顺序保持不变。','14:29:08 恢复首选','检测节点'],
  }[state];
  let out=title(206,data[0],data[1],p);
  if(state===3)out+=text(left,298,'路由策略',18,p.text,640)+segmented(left+110,271,['规则','全局','直连'],0,p,325)+text(right,298,'匹配代理规则的请求使用此队列',16,p.sub,450,'end');
  else out+=transition(state,p);
  out+=section(left,352,'优先顺序',p)+text(right,352,'工作室订阅 · 3 个节点',16,p.sub,500,'end');
  out+=rect(left,363,width,30,p.soft,6)+text(left+19,383,'顺序',14,p.sub,570)+text(left+133,383,'节点',14,p.sub,570)+text(left+495,383,'协议',14,p.sub,570)+text(left+716,383,'状态',14,p.sub,570)+text(right-16,383,'延迟',14,p.sub,570,'end');
  out+=queueRows(state,p);
  if(state===16)out+=caption(left,626,'已中断的连接可由原应用重新发起。',p);
  
  
  if(state===3)out+=caption(left,626,'拖动手柄，或按 Option + ↑ / ↓ 移动选中的节点。',p);
  const labels=state===3?['取消','保存顺序']:state===17?['断开并恢复设置','重新检测']:['连接日志','检测节点'];
  return out+footer(labels,p,state===3?'更改在保存后生效。':data[2]);
}
function catalogTable(state,p){
  const y=367;
  let out=section(left,y,'订阅中的节点',p)+text(right,y,'4 个节点',16,p.sub,500,'end');
  out+=rect(left,y+17,width,34,p.soft,6);
  const cols=[left+22,left+408,left+641,right-20];
  ['名称','地区','协议','节点队列'].forEach((v,i)=>{out+=text(cols[i],y+40,v,14,p.sub,550,i===3?'end':'start');});
  nodes.forEach((n,i)=>{
    const by=y+86+i*52;
    out+=icon('globe',cols[0],by-18,20,p.sub)+text(cols[0]+36,by,n.name,20,p.text,570)+text(cols[1],by,n.location,16,p.sub)+text(cols[2],by,n.type,16,p.sub);
    if(i===3 && state===14)out+=text(cols[0]+168,by,'新增',16,p.green,570);
    if(i<3)out+=text(cols[3],by,'第 '+(i+1)+' 位',17,p.text,530,'end');
    else out+=button(right-129,by-23,'＋ 加入队列',p,'normal',114);
    out+=line(left,by+16,right,by+16,p.line);
  });
  return out;
}
function subscription(state,p){
  if(state===13){
    let out=title(206,'导入订阅','粘贴自己的订阅地址，确认节点后导入。',p)+divider(256,p);
    out+=section(left,297,'订阅地址',p)+rect(left,311,width-161,45,p.surface,8,p.blue,2);
    out+=icon('lock',left+15,323,20,p.sub)+text(left+47,340,'https://studio.example/••••••••',20,p.text)+button(right-143,317,'重新预览',p,'normal',143);
    out+=section(left,401,'订阅名称',p)+rect(left+128,374,396,39,p.surface,7,p.line)+text(left+144,400,'工作室订阅',19,p.text)+icon('pen',left+482,383,18,p.muted);
    out+=section(left,460,'节点预览',p)+text(right,460,'4 个可导入',17,p.green,550,'end');
    nodes.forEach((n,i)=>{
      const col=i%2, row=Math.floor(i/2), x=left+col*540, y=483+row*65;
      out+=line(x,y,x+498,y,p.line)+icon('globe',x+3,y+18,23,p.blue)+text(x+44,y+39,n.name,20,p.text,600)+text(x+494,y+39,n.type,16,p.sub,450,'end');
    });
    return out+footer(['取消','导入订阅'],p,'导入只保存订阅，可稍后选择节点并连接。');
  }
  const failed=state===15;
  let out=rect(left,175,50,50,p.tint,12)+icon('globe',left+10,185,30,p.blue)+text(left+65,204,'工作室订阅',31,p.text,650)+caption(left+66,233,'studio.example',p)+button(right-123,180,'添加订阅…',p,'normal',123);
  const v=failed?['同步失败 · 请求超时','使用上次有效版本 · 今天 14:20','error']:['同步完成 · 4 个节点','1 个新增 · 今天 14:20','ok'];
  out+=notice(left,259,width,...v,p);
  out+=catalogTable(state,p);
  return out+footer(failed?['编辑订阅','重新同步']:['管理队列','立即同步'],p,failed?'已有 3 个队列节点可继续使用。':'自动同步　每 6 小时');
}
function segmented(x,y,labels,chosen,p,w=266){
  const cell=w/labels.length;
  let out=rect(x,y,w,36,p.soft,8,p.line);
  labels.forEach((label,i)=>{
    if(chosen===i)out+=rect(x+i*cell+2,y+2,cell-4,32,p.surface,6,p.line);
    out+=text(x+(i+.5)*cell,y+25,label,16,chosen===i?p.blue:p.sub,550,'middle');
  });
  return out;
}
function connection(state,p){
  const active=state===2, external=state===12;
  const statusColor=active?p.green:p.muted;
  let out=rect(left,179,54,54,active?p.tint:p.soft,14)+icon('route',left+12,191,30,active?p.blue:p.sub);
  out+=text(left+75,203,external?'接管已暂停':active?'已连接':'未连接',31,p.text,650)+circle(left+81,228,4,statusColor)+text(left+96,234,external?'系统代理已由其他应用修改':active?'新加坡 01　·　42 ms':'工作室订阅已就绪，核心未启动',16,p.sub);
  out+=button(right-138,188,active?'断开连接':'连接',p,active?'normal':'primary',138)+divider(267,p);
  out+=section(left,319,'流量接入',p)+section(left+534,319,'路由策略',p);
  out+=segmented(left,340,['系统代理','仅本地端口'],0,p,340)+segmented(left+534,340,['规则','全局','直连'],0,p,340);
  out+=caption(left,414,'接入遵循 macOS 代理设置的应用。',p)+caption(left+534,414,'按规则决定代理、直连或阻止。',p);
  out+=divider(462,p)+section(left,513,'节点队列',p)+text(right,513,'工作室订阅',16,p.sub,500,'end');
  ['新加坡 01','东京 01','法兰克福 01'].forEach((name,i)=>{
    let x=left+i*345; out+=circle(x+17,559,17,i===0?p.tint:p.soft)+code(x+17,565,String(i+1),17,i===0?p.blue:p.sub,600,'middle')+text(x+48,567,name,22,p.text,600)+text(x+48,598,i===0?(active?'承接新连接':'首选'):'备用',16,active&&i===0?p.green:p.sub);
    if(i<2)out+=icon('right',x+266,549,21,p.muted);
  });
  return out+line(143,658,1297,658,p.line)+caption(left,704,external?'已停止写入系统设置。':active?'系统代理已启用。':'系统代理保持原设置。',p)+button(right-226,679,'管理订阅',p,'normal',107)+button(right-107,679,'编辑队列',p,'normal',107);
}
function recoverySheet(state,p){
  const spec={
    4:['cpu','选择本地核心','连接前先选择兼容的本地核心。',[['本地核心','尚未选择'],['系统代理','保持原设置']],['取消','查看要求','选择本地核心…']],
    7:['network','本地端口已被占用','选择可用端口后重新连接。',[['占用端口','7890'],['其他应用','保持运行'],['系统代理','保持原设置']],['取消','更改端口…']],
    12:['lock','其他应用已接管系统代理','保留它的设置，或恢复连接前的快照。',[['当前设置','来自其他应用'],['手作','已停止写入'],['可恢复的快照','本次连接前']],['恢复原设置…','保留当前设置']],
  }[state];
  let out=connection(state===12?12:1,p);
  out+=rect(143,146,1153,582,'#17233332')+shadow(384,146,672,423,11,p);
  out+=rect(426,183,52,52,p.soft,13)+icon(spec[0],438,195,28,state===12?p.blue:p.orange);
  out+=text(426,282,spec[1],31,p.text,650)+text(426,315,spec[2],18,p.sub);
  spec[3].forEach(([label,value],i)=>{
    const y=371+i*43;
    out+=text(427,y,label,17,p.sub)+text(1013,y,value,18,p.text,550,'end')+line(427,y+13,1013,y+13,p.line);
  });
  return out+line(385,500,1056,500,p.line)+actions(1013,518,spec[4],p);
}
function diagnosis(state,scene,p){
  const [name,description,,buttons]=scene;
  const action=buttons;
  const summary={5:'系统代理已恢复到连接前的快照。',8:'连接中断后，已恢复本次连接前的系统代理。',10:'仅保留在此设备。复制时会隐去敏感信息。'}[state]||description;
  let out=title(206,name,summary,p)+divider(264,p);
  if(state===10){
    out+=section(left,316,'最近事件',p);
    const events=[['14:29:08','首选恢复','新连接使用新加坡 01'],['14:26:08','自动接替','新加坡 01 → 东京 01'],['14:23:01','连接建立','系统代理已启用'],['14:20:00','订阅已同步','工作室订阅 · 4 个节点']];
    events.forEach(([time,label,detail],i)=>{const by=376+i*61; out+=code(left,by,time,17,p.sub)+icon(['refresh','route','network','globe'][i],left+187,by-18,20,p.blue)+text(left+224,by,label,20,p.text,620)+text(left+461,by,detail,18,p.sub)+line(left,by+22,right,by+22,p.line);});
    return out+footer(['关闭','复制脱敏日志'],p);
  }
  if(state===9){
    out+=icon('file',left,294,27,p.blue)+section(left+39,316,'工作.yaml',p)+text(right,315,'本地配置',16,p.sub,500,'end');
    out+=rect(left,338,width,173,p.soft,9)+line(left+70,339,left+70,510,p.line);
    const snippet=[[27,'# 代理节点'],[28,'proxies: []'],[29,'# 路由规则']];
    snippet.forEach(([no,source],i)=>{
      const y=379+i*48;
      if(no===28)out+=rect(left+1,y-29,width-2,44,p.tint,0)+rect(left+1,y-29,4,44,p.red);
      out+=code(left+51,y,String(no),17,p.sub,500,'end')+text(left+93,y,source,18,no===28?p.text:p.sub,500);
    });
    out+=notice(left,543,width,'第 28 行没有可用节点','原有配置继续生效','error',p);
    return out+footer(action,p);
  }
  if(state===6||state===11){
    const steps=state===6?['校验配置','启动本地核心','启用系统代理']:['唤醒网络接口','检测本地核心','检查设置归属'];
    out+=section(left,322,state===6?'连接进度':'唤醒检查',p);
    steps.forEach((label,i)=>{
      const y=380+i*79;
      if(i<2)out+=line(left+16,y+14,left+16,y+63,p.line,2);
      out+=circle(left+16,y,15,i===0?p.tint:p.soft,i===1?p.blue:p.line,1.6);
      if(i===0)out+=icon('check',left+7,y-9,18,p.green);
      else if(i===1)out+=circle(left+16,y,5,p.blue);
      out+=text(left+55,y+7,label,20,i===2?p.sub:p.text,580)+text(right,y+7,['已完成','进行中','等待'][i],17,i===0?p.green:i===1?p.blue:p.sub,550,'end');
    });
    return out+line(143,658,1297,658,p.line)+caption(left,704,state===6?'完成检查后才写入系统设置。':'检查期间暂停自动切换。',p)+(state===6?button(right-119,679,'取消连接',p,'normal',119):button(right-239,679,'查看日志',p,'normal',111)+button(right-118,679,'断开连接',p,'normal',118));
  }
  const ended=state===5;
  const steps=ended?
    [['exit','停止代理接入','已完成'],['cpu','停止本地核心','已完成'],['check','恢复系统代理','已恢复']]:
    [['warn','本地核心中断','14:26:01'],['lock','确认系统设置仍属手作','14:26:02'],['check','恢复连接前快照','14:26:02']];
  out+=section(left,317,ended?'断开结果':'恢复记录',p);
  steps.forEach(([glyph,label,value],i)=>{
    const y=379+i*72;
    out+=circle(left+20,y-5,16,p.soft)+icon(glyph,left+10,y-15,20,ended||i===2?p.green:i===0?p.red:p.sub);
    out+=text(left+59,y+1,label,20,p.text,570)+text(right-6,y+1,value,17,p.sub,500,'end')+line(left,y+24,right,y+24,p.line);
  });
  return out+footer(action,p);
}
export function proxyPage(state,scene,dark,p){
  let content;
  if(state===1||state===2)content=connection(state,p);
  else if([3,16,17,18].includes(state))content=queue(state,p);
  else if([13,14,15].includes(state))content=subscription(state,p);
  else if([4,7,12].includes(state))content=recoverySheet(state,p);
  else content=diagnosis(state,scene,p);
  return chrome(tabFor(state),p,dark,state)+content;
}
