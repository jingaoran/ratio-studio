'use strict'
// Per-row editing. Only the native renderer sees the linear pixels. Canvas
// displays its JPEG; the saved bytes are the same ones used for re-metering.
const controls=[
  ['exposure','曝光',3,.05],['contrast','对比度'],['highlights','高光'],['shadows','阴影'],
  ['temp','色温'],['tint','色调'],['saturation','饱和度'],['vibrance','鲜艳度'],
  ['face','面部提亮',2,.01],['fill','暗面补光',7,.01],['cool','暗面去黄',100,1,0]
]
const signed=(n,places=0)=>(n>0?'+':'')+n.toFixed(places)
function skinInfo(d){
  if(!d.autoFace)return {text:'未获得可靠的面部分区，可使用全局调色。'}
  const [r,g,b]=d.litRGB.map(v=>Math.max(1e-6,v))
  const [R,G,B]=d.shadeRGB.map(v=>Math.max(1e-6,v))
  const blue=B/R/(b/r), green=G/R/(g/r)
  const collapse=blue<.72
  const yellow=blue/green<.82||b/g<.53
  const red=green<.78||r/g>2.35
  const cyan=green>1.24&&blue>1.17||r/g<1.03&&b/g>1
  const cool=Math.round(clamp((1-blue)*95+Math.max(0,.62-b/g)*90,0,65))
  const notes=[]
  if(collapse)notes.push('暗面蓝红比较亮侧低 '+Math.round(100*(1-blue))+'%，试加暗面去黄 +'+cool)
  else if(yellow)notes.push('肤色偏黄，试将色温调低 '+Math.max(4,Math.round(25*(1-b/g))))
  if(red)notes.push('肤色偏红，试降低色调或红色饱和度')
  if(cyan)notes.push('肤色偏青，试提高色温和色调')
  if(!notes.length)notes.push('两区肤色接近，建议保留白平衡，优先调整明暗')
  return {text:notes.join('。')+'。',blue,green,cool,red,cyan,yellow,brightness:yRGB(d.litRGB)}
}
function yRGB([r,g,b]){return .2126*r+.7152*g+.0722*b}
function lightroom(d){
  const a=skinInfo(d), st=d.grade.settings
  const target=d.grade.target||4
  const delta=Math.log2(d.zoneRatio/target)
  const key=clamp(Math.log2(.20/Math.max(.005,a.brightness))*.13,-.3,.4)
  const shadows=Math.round(clamp(delta*10,-35,45))
  const warmth=Math.round(clamp((a.blue-1)*22-(a.yellow?5:0),-22,16))
  const tone=Math.round(clamp((a.green-1)*20+(a.cyan?6:a.red?-6:0),-18,18))
  return [
    'Lightroom 蒙版建议 · 原片分区均值 '+formatRatio(d.zoneRatio)+'，参考目标 '+target+':1',
    '主体蒙版　曝光 '+signed(key+(st.subject||0),2)+' EV，阴影 '+signed(shadows)+'，高光 '+signed(Math.round(-Math.max(0,-key)*60)),
    '面部皮肤蒙版　曝光 '+signed(clamp(.4*key+.05*delta+(st.face||0),-.6,.8),2)+' EV，色温 '+signed(Math.round(warmth*.45))+'，色调 '+signed(tone),
    '暗面局部蒙版　曝光 '+signed(clamp(delta*.8,-3,3),2)+' EV，阴影 '+signed(Math.round(shadows*.8))+'，色温 '+signed(warmth)+'，色调 '+signed(Math.round(tone*.6))+'，饱和度 '+signed(Math.round(clamp(-a.cool*.16-delta*2,-15,12))),
    '先核对面部皮肤范围，再用亮度范围选中暗面。参数为起点，请按实际预览微调。'
  ].join('\n')
}
function gradePanel(d){
  const g=d.grade??={settings:{},seq:0,open:false,local:d.autoFace}
  g.inflight=false
  g.pending=false
  g.displayed=0
  clearTimeout(g.timer)
  const skin=skinInfo(d)
  const block=document.createElement('section')
  block.className='grading'
  const disabled=d.autoFace?'':' disabled'
  const slider=([key,label,max=100,step=1,min=-max])=>
    '<div class="knob"><label for="'+key+d.id+'">'+label+'</label><input type="range" id="'+key+d.id+'" data-param="'+key+'" min="'+min+'" max="'+max+'" step="'+step+'"><button data-grade="zero" title="点击重置'+label+'" aria-label="重置'+label+'"></button></div>'
  block.innerHTML='<div class="grade-bar"><button class="grade-toggle" data-grade="toggle">'+icon('right')+'调色</button>'+
    '<span class="diagnosis"><b>原片肤色</b>'+skin.text+'</span><button class="quiet copy-lr" data-grade="copy"'+disabled+'>复制 Lightroom 建议</button></div>'+
    '<div class="edit-body" hidden><div class="looks"><b>预设</b><button data-grade="portrait"'+disabled+'>通透人像</button><button data-grade="compress"'+disabled+'>压光比到 4:1</button><button data-grade="mono">黑白低调</button>'+
    '<span class="spacer"></span><button class="quiet" data-grade="clear">'+icon('reset')+'全部重置</button></div>'+
    '<div class="edit-grid"><div class="edit-left"><div class="edit-frame"><canvas aria-label="调色预览"></canvas><span class="tag">调色预览</span></div>'+
    '<div class="edit-actions"><button class="quiet" data-grade="zoom">'+(g.local?'查看全图':'查看局部')+'</button><button class="secondary" data-grade="hold">按住看原片</button>'+
    '<button class="primary" data-grade="save" disabled>'+icon('download')+'导出 JPG</button></div></div>'+
    '<div class="edit-right"><div class="adjust-title">全局<span>点击数值重置单项</span></div>'+controls.slice(0,8).map(slider).join('')+
    '<fieldset'+disabled+'><div class="adjust-title">面部局部<span>'+(d.autoFace?'使用原片面部分区':'需识别面部分区')+'</span></div>'+
    controls.slice(8).map(slider).join('')+'<div class="targets">目标光比<span class="spacer"></span>'+[2,4,8].map(t=>'<button data-grade="target" data-t="'+t+'">'+t+' : 1</button>').join('')+'</div></fieldset>'+
    '<div class="grade-result" role="status"></div></div></div></div>'
  $('.analysis',d.article).after(block)
  const original=$('.stage img',d.article)
  original.addEventListener('load',()=>{if(g.open)paintGrade(d)})
  g.image=null
  g.hold=false
  if(g.open)openGrade(d,true,false)
}
function openGrade(d,open,scroll=true){
  const g=d.grade,block=$('.grading',d.article)
  g.open=open
  $('.edit-body',block).hidden=!open
  $('.grade-toggle',block).setAttribute('aria-expanded',String(open))
  if(open){
    if(scroll)block.scrollIntoView({block:'start'})
    syncGrade(d)
    paintGrade(d)
    if(!g.displayed)requestGrade(d,false,g.target)
  }else{
    g.image=null
    g.displayed=0
    $('.edit-frame canvas',block).width=1
  }
}
function syncGrade(d){
  const g=d.grade
  for(const input of $$('[data-param]',d.article)){
    const k=input.dataset.param,n=g.settings[k]||0
    input.title=input.step<1?'单位 EV':'范围 '+input.min+' 至 '+input.max
    input.value=n
    input.nextElementSibling.textContent=signed(n,input.step<1?2:0)
    input.nextElementSibling.classList.toggle('changed',!!n)
  }
  $$('[data-t]',d.article).forEach(b=>b.classList.toggle('current',+b.dataset.t===g.target))
  $$('.looks button',d.article).forEach(b=>b.classList.toggle('current',b.dataset.grade===g.preset))
}
function paintGrade(d){
  const g=d.grade
  if(!g?.open)return
  const canvas=$('.edit-frame canvas',d.article)
  const im=g.hold||!g.image?$('.stage img',d.article):g.image
  if(!canvas||!im?.naturalWidth)return
  const box=canvas.parentElement,scale=Math.min(2,devicePixelRatio)
  const w=Math.round(box.clientWidth*scale),h=Math.round(box.clientHeight*scale)
  if(!w||!h)return
  if(canvas.width!==w||canvas.height!==h){canvas.width=w;canvas.height=h}
  const ctx=canvas.getContext('2d')
  ctx.clearRect(0,0,w,h)
  const [left,top,side]=d.focus
  const factor=g.local?Math.min(w,h)/side:Math.min(w/d.w,h/d.h)
  let x=(w-d.w*factor)/2,y=(h-d.h*factor)/2
  if(g.local){
    if(d.w*factor>w)x=clamp(w/2-(left+side/2)*factor,w-d.w*factor,0)
    if(d.h*factor>h)y=clamp(h/2-(top+side/2)*factor,h-d.h*factor,0)
  }
  ctx.drawImage(im,x,y,d.w*factor,d.h*factor)
  $('.tag',box).textContent=g.hold?'原片':'调色预览'
}
function requestGrade(d,quick=false,target=0){
  const g=d.grade
  clearTimeout(g.timer)
  const save=$('[data-grade=save]',d.article)
  save.disabled=true
  if(quick){
    g.timer=setTimeout(()=>requestGrade(d),125)
    if(g.inflight){g.pending=true;return}
  }
  g.pending=false
  g.inflight=true
  $('.grade-result',d.article).textContent=quick?'实时预览中…':'正在复测…'
  send('grade',{id:d.id,rev:d.rev,seq:++g.seq,settings:g.settings,quick,target:target||0})
}
function graded(d,p){
  const g=d?.grade
  if(!g||p.rev!==d.rev||p.seq!==g.seq)return
  g.inflight=false
  if(!g.open)return
  if(g.pending){requestGrade(d,true);return}
  const status=$('.grade-result',d.article)
  const fail=()=>{if(p.seq===g.seq)status.textContent=p.text||'预览失败，请重试'}
  if(p.text){fail();return}
  const image=new Image()
  image.onerror=fail
  image.onload=()=>{
    if(!g.open||p.seq!==g.seq||p.rev!==d.rev)return
    g.image=image
    paintGrade(d)
    if(p.quick)return
    g.displayed=p.seq
    if(g.target)g.settings.fill=p.fill
    syncGrade(d)
    $('[data-grade=save]',d.article).disabled=false
    const warning=g.target&&Math.abs(p.actual/g.target-1)>.15?' · 未达目标':g.target&&Math.abs(Math.log2(d.zoneRatio/g.target))>2.5?' · 大幅模拟，仅供参考':''
    status.textContent=d.autoFace?'JPG 分区均值 '+formatRatio(p.actual)+warning:'已更新全局调色'
    if(p.missed)notice('未获得主体蒙版，已仅应用面部调整')
  }
  image.src='studio-photo://'+d.id+'/'+p.seq+'/8'
}
document.addEventListener('input',e=>{
  if(!e.target.dataset.param)return
  const d=photos.get(e.target.closest('article').dataset.id),g=d.grade
  g.settings[e.target.dataset.param]=+e.target.value
  g.target=0
  g.preset=null
  syncGrade(d)
  requestGrade(d,true)
})
document.addEventListener('pointerdown',e=>{
  const b=e.target.closest('[data-grade=hold]')
  if(!b||e.button!==0)return
  const d=photos.get(b.closest('article').dataset.id)
  if(e.isTrusted)b.setPointerCapture(e.pointerId)
  d.grade.hold=true
  paintGrade(d)
  b.onpointerup=b.onpointercancel=b.onlostpointercapture=()=>{d.grade.hold=false;paintGrade(d)}
})
document.addEventListener('click',e=>{
  const btn=e.target.closest('[data-grade]')
  if(!btn||btn.matches(':disabled'))return
  const d=photos.get(btn.closest('article').dataset.id),g=d.grade
  const action=btn.dataset.grade
  if(action==='toggle'){openGrade(d,!g.open);return}
  if(action==='copy'){send('copyAdvice',{text:lightroom(d)});return}
  if(action==='zoom'){g.local=!g.local;btn.textContent=g.local?'查看全图':'查看局部';paintGrade(d);return}
  if(action==='save'){send('saveGrade',{id:d.id,seq:g.displayed});return}
  if(action==='hold')return
  g.target=0
  g.preset=null
  if(action==='zero')g.settings[btn.previousElementSibling.dataset.param]=0
  if(action==='target')g.target=+btn.dataset.t
  if(action==='clear')g.settings={}
  if(action==='mono'){g.preset=action;g.settings={exposure:-.55,contrast:25,shadows:-24,highlights:-10,saturation:-100}}
  if(action==='portrait'){g.preset=action;g.settings={subject:.22,face:.17,fill:clamp(Math.log2(d.zoneRatio/4)*.45,0,.75)}}
  if(action==='compress'){g.preset=action;g.settings={};g.target=4}
  syncGrade(d)
  requestGrade(d,false,g.target)
})
