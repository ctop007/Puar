'use strict';
const $=id=>document.getElementById(id);
const entries=window.SH;
const flat=entries.flatMap((g,gi)=>g[5].map((_,si)=>[gi,si]));
const id=(gi,si)=>'D'+entries[gi][0]+'-'+String(si+1).padStart(2,'0');
const paths=(gi,si)=>'../boards/spec/'+id(gi,si)+(alternate?'-alt':'')+'.svg';
let n=0,ref=false,alternate=false;
function anchor(text,hash,selected){const a=document.createElement('a');a.textContent=text;a.href='#'+hash;if(selected)a.setAttribute('aria-current','page');return a;}

const menuLinks = [
 ['区域截图','D02-01'], ['截图标注','D03-01'], ['屏幕贴图','D04-01'],
 ['截图原位翻译','D05-01'], ['剪贴板翻译','D06-01'], ['快捷剪贴板','D07-01'],
 ['待办与笔记','D08-01'], ['录屏与录音','D09-01'], ['网络代理','D10-14'], ['设置','D11-01']
];
// Each destination is another review board. Conditional labels identify automatic events.
const reviewRoutes = {
 'D01-01': menuLinks,
 'D01-02': [['打开区域截图','D02-01'],['打开截图标注','D03-01'],['打开截图原位翻译','D05-01']],
 'D01-03': [['查看录屏控制条','D09-02'],['暂停','D09-03'],['停止并保存','D09-10']],
 'D01-04': menuLinks,
 'D01-05': [['查看今日待办','D08-01']],
 'D01-06': [['区域截图','D02-01'],['截图原位翻译','D05-01'],['待办与笔记','D08-01'],['查看全部工具','D01-01']],
 'D01-07': [['查看模块设置','D11-05']],
 'D01-08': [['打开快捷剪贴板','D07-01'],['打开待办','D08-01']],
 'D01-09': [['清空搜索','D01-01']],
 'D02-01': [['完成框选','D02-02'],['取消','D02-03']],
 'D02-02': [['标注选区','D03-01'],['将选区贴到桌面','D04-01'],['翻译选区','D05-11'],['取消','D02-03']],
 'D02-03': [['重新开始截图','D02-01']],
 'D02-04': [['授权后重新框选','D02-01']],
 'D02-05': [['完成框选','D02-02']],
 'D02-06': [['确定选区','D02-02']],
 'D02-07': [['重新框选','D02-08']],
 'D02-08': [['开始框选','D02-01']],
 'D03-01': [['添加标注','D03-02'],['复制图片','D03-04'],['选择保存位置','D03-08']],
 'D03-02': [['添加文字或马赛克','D03-03'],['撤销与重做','D03-05'],['选择保存位置','D03-08']],
 'D03-03': [['复制图片','D03-04'],['若关闭未保存的标注','D03-06']],
 'D03-06': [['继续编辑','D03-03'],['选择保存位置','D03-08']],
 'D03-07': [['更换保存位置','D03-08']],
 'D04-01': [['打开贴图菜单','D04-04'],['查看贴图管理','D04-05']],
 'D04-02': [['还原不透明度','D04-01']],
 'D04-03': [['展开贴图','D04-01']],
 'D04-04': [['降低不透明度','D04-02']],
 'D04-05': [['定位外接屏上的贴图','D04-06'],['关闭全部贴图…','D04-08']],
 'D04-06': [['若外接屏断开','D04-07']],
 'D04-08': [['取消并保留贴图','D04-05']],
 'D05-01': [['松手识别','D05-02']],
 'D05-02': [['识别完成，查看译文','D05-03'],['若未识别到文字','D05-04'],['取消','D05-08']],
 'D05-03': [['查看双列示例','D05-05'],['查看长文示例','D05-06'],['关闭蒙层','D05-08']],
 'D05-04': [['重新框选','D05-01'],['关闭','D05-08']],
 'D05-05': [['关闭蒙层','D05-08']],
 'D05-06': [['关闭蒙层','D05-08']],
 'D05-07': [['查看语言包设置','D11-06'],['关闭','D05-08']],
 'D05-08': [['再次框选','D05-01']],
 'D05-09': [['关闭蒙层','D05-08']],
 'D05-10': [['关闭蒙层','D05-08']],
 'D05-11': [['关闭蒙层','D05-08']],
 'D06-01': [['清空原文','D06-02']],
 'D06-02': [['输入原文后翻译','D06-03']],
 'D06-03': [['完成翻译','D06-01'],['若翻译失败','D06-08']],
 'D06-04': [['下载语言包','D06-07']],
 'D06-05': [['手动输入原文','D06-02']],
 'D06-06': [['清空原文','D06-02']],
 'D06-07': [['下载完成后翻译','D06-03']],
 'D06-08': [['重试翻译','D06-03']],
 'D06-09': [['返回所选记录','D07-12']],
 'D07-01': [['预览发布说明','D07-06'],['打开发布说明的更多操作','D07-11'],['查看屏幕边缘定位','D07-14'],['查看指针定位','D07-15'],['打开剪贴板设置','D07-07']],
 'D07-03': [['清除搜索','D07-01']],
 'D07-04': [['启用后查看空历史','D07-09']],
 'D07-06': [['打开所选文本的更多操作','D07-11'],['收起预览','D07-12']],
 'D07-07': [['清空历史…','D07-08'],['完成设置','D07-01']],
 'D07-08': [['取消并返回设置','D07-07'],['确认后查看空历史','D07-09']],
 'D07-11': [['翻译所选文本','D06-09'],['新建待办','D08-09'],['收藏为片段','D07-13'],['收起操作菜单','D07-12']],
 'D07-12': [['预览原文','D07-06'],['打开更多操作','D07-11']],
 'D07-13': [['返回历史中的原记录','D07-12']],
 'D07-14': [['查看常规输入点','D07-01']],
 'D07-15': [['查看有插入点的情形','D07-01']],
 'D08-01': [['查看完成历史','D08-02'],['切换到笔记','D08-03']],
 'D08-02': [['返回今日待办','D08-01']],
 'D08-03': [['若离开未保存的笔记','D08-06']],
 'D08-04': [['查看完成历史','D08-02']],
 'D08-05': [['清除搜索条件','D08-01']],
 'D08-06': [['继续编辑笔记','D08-03']],
 'D08-09': [['添加或取消，返回原记录','D07-12']],
 'D09-01': [['开始录屏','D09-02'],['改为仅录音','D09-05'],['若麦克风未授权','D09-06'],['若屏幕录制未授权','D09-12']],
 'D09-02': [['暂停','D09-03'],['停止并保存','D09-10'],['查看菜单栏控制','D01-03']],
 'D09-03': [['继续录制','D09-02'],['停止并保存','D09-10']],
 'D09-05': [['开始录音','D09-11'],['返回录屏准备','D09-01']],
 'D09-06': [['关闭麦克风，返回准备','D09-01']],
 'D09-07': [['若临时文件可恢复','D09-08']],
 'D09-08': [['选择其他保存位置','D09-09']],
 'D09-09': [['存储录屏','D09-10'],['取消并保留临时文件','D09-08']],
 'D09-10': [['写入完成，查看成片','D09-04'],['若保存位置不可写','D09-08']],
 'D09-11': [['停止并保存录音','D09-13']],
 'D09-12': [['改为仅录音','D09-05'],['授权后返回录屏准备','D09-01']],
 'D10-01': [['导入自己的订阅','D10-13'],['管理节点队列','D10-03'],['连接','D10-06']],
 'D10-02': [['查看节点队列','D10-03'],['若首选节点超时','D10-16'],['断开连接','D10-05']],
 'D10-03': [['查看连接概览','D10-01'],['查看订阅节点','D10-14'],['查看首选故障示例','D10-16']],
 'D10-04': [['查看配置校验','D10-09'],['返回连接概览','D10-01']],
 'D10-05': [['重新连接','D10-06']],
 'D10-06': [['连接成功','D10-02'],['若核心不可用','D10-04'],['若端口被占用','D10-07'],['取消连接','D10-01']],
 'D10-07': [['改端口后重试','D10-06']],
 'D10-08': [['查看连接日志','D10-10'],['重新连接','D10-06']],
 'D10-09': [['返回连接概览','D10-01']],
 'D10-10': [['查看自动接替','D10-16'],['查看首选恢复','D10-18']],
 'D10-11': [['若连接恢复','D10-02'],['若连接中断','D10-08']],
 'D10-12': [['查看连接日志','D10-10']],
 'D10-13': [['导入订阅，查看节点','D10-14']],
 'D10-14': [['添加订阅','D10-13'],['管理队列','D10-03'],['若订阅同步失败','D10-15']],
 'D10-15': [['重试成功，查看节点','D10-14'],['查看保留的队列','D10-03']],
 'D10-16': [['若首选恢复','D10-18'],['若备用也不可用','D10-17'],['查看连接日志','D10-10']],
 'D10-17': [['重新检测，首选恢复','D10-18'],['断开并恢复设置','D10-05']],
 'D10-18': [['查看节点队列','D10-03'],['查看连接日志','D10-10']],
 'D11-01': [['快捷键设置','D11-02'],['系统权限','D11-03'],['模块管理','D11-05']],
 'D11-03': [['查看录屏的麦克风权限示例','D09-06']],
 'D11-04': [['调整剪贴板记录范围','D07-07']],
 'D11-05': [['查看系统权限','D11-03']]
};

let followedRoute;
function showReviewRoutes(code, dark) {
 const routes = reviewRoutes[code] || [];
 $('reviewPath').hidden = !routes.length;
 $('pathLinks').replaceChildren(...routes.map(([label, target]) => {
   const link = anchor(label,target,false);
   link.onclick = event => {
     if (event.defaultPrevented || event.button > 0 || event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
     followedRoute = {target,dark};
   };
   return link;
 }));
}
function displayImage(image, file, alt, surface, retry) {
  function showFailure(failed) {
    surface.hidden = failed;
    retry.hidden = !failed;
  }
  function load() {
    showFailure(false);
    image.src = file;
  }
  image.alt = alt;
  image.onload = () => showFailure(false);
  image.onerror = () => {
    retry.textContent = file.split('/').pop() + ' 加载失败，点此重试';
    showFailure(true);
  };
  retry.onclick = load;
  load();
}
function render(){
 let requested=location.hash.slice(1);try{requested=decodeURIComponent(requested);}catch{}
 const found=flat.findIndex(([gi,si])=>id(gi,si)===requested);
 if(found!==-1)n=found;
 const [gi,si]=flat[n],g=entries[gi],s=g[5][si],code=id(gi,si);
 const darkByDefault=gi===0&&si===3;
 const followed=followedRoute?.target===code;
 if(followed)alternate=darkByDefault!==followedRoute.dark;
 followedRoute=undefined;
 document.title=g[1]+' · 手作设计图册';
 $('review').href = '../review/index.html#' + code;
 $('category').textContent='D'+g[0]+' / '+g[3]+' / '+g[2];$('title').textContent=g[1];$('intro').textContent=g[4];
 $('navigation').replaceChildren(...entries.map((x,i)=>{
   const entryPoint = ({'05':'D05-03','10':'D10-14'})[x[0]] || id(i,0);
   return anchor(x[0]+'　'+x[1],entryPoint,i===gi);
 }));
 $('states').replaceChildren(...g[5].map((x,i)=>anchor(x[0],id(gi,i),i===si)));
 displayImage($('art'), paths(gi,si), g[1]+'：'+s[0]+'，规范静态图', $('preview'), $('artRetry'));
 const dark=darkByDefault!==alternate;
 $('appearance').textContent=dark?'切换亮色':'切换深色';
 $('index').textContent=code+' · '+s[1];$('stateName').textContent=s[0];$('caption').textContent=s[2];
 showReviewRoutes(code,dark);
 $('counter').textContent=(n+1)+' / '+flat.length;$('prev').disabled=n===0;$('next').disabled=n===flat.length-1;
 if($('refs').dataset.module!==g[0]){
  $('refs').dataset.module=g[0];$('refs').replaceChildren();
  const historicalRefs = ['05','07'].includes(g[0]);
  $('refSummary').textContent = historicalRefs ? '查看修订前的 ImageGen 探索原稿' : '查看 ImageGen 生图原稿';
  ['','b'].forEach((suffix,j)=>{
    const file = '../boards/imagegen/D'+g[0]+suffix+'.png';
    const frame = document.createElement('div');
    frame.className = 'referenceFrame';
    const preview = document.createElement('button');
    preview.type = 'button';
    preview.className = 'referenceImage';
    const retry = document.createElement('button');
    retry.type = 'button';
    retry.className = 'imageRetry';
    const image = new Image();
    image.loading = 'lazy';
    preview.append(image);
    frame.append(preview, retry);
    $('refs').append(frame);
    const referenceName = g[1]+(historicalRefs ? '修订前' : '')+(j?'补充状态':'主要状态')+'生图原稿';
    displayImage(image, file, referenceName, preview, retry);
    preview.onclick = () => openViewer(file, image.alt, true);
  });
 }
 if(followed){
   $('plate').focus({preventScroll:true});
   $('plate').scrollIntoView({block:'start'});
 }
}
function go(delta){const x=flat[n+delta];if(x)location.hash=id(...x);}
function openViewer(file, alt, isRef=false) {
  ref = isRef;
  const enlarged = $('enlarged');
  displayImage(enlarged, file, alt, enlarged, $('viewerRetry'));
  $('viewerTitle').textContent = alt;
  $('viewerBody').classList.remove('original');
  $('scale').textContent = ref?'放大检查':'原始尺寸';
  $('viewer').showModal();
}
function openState(){openViewer($('art').getAttribute('src'),$('art').alt);}
$('prev').onclick=()=>go(-1);$('next').onclick=()=>go(1);
$('preview').onclick=$('zoom').onclick=openState;
$('appearance').onclick=()=>{alternate=!alternate;render();};
$('close').onclick=()=>$('viewer').close();
$('scale').onclick=()=>{const zoom=$('viewerBody').classList.toggle('original');$('scale').textContent=zoom?'适应窗口':(ref?'放大检查':'原始尺寸');};
$('viewer').addEventListener('click',e=>{if(e.target===$('viewer'))$('viewer').close();});
window.addEventListener('hashchange',render);
window.addEventListener('keydown',e=>{if(!$('viewer').open && e.altKey&&!e.shiftKey){if(e.key==='ArrowRight'){e.preventDefault();go(1);}if(e.key==='ArrowLeft'){e.preventDefault();go(-1);}}});
render();
