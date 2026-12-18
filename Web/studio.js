'use strict'
const $ = (selector, root = document) => root.querySelector(selector)
const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector))
const send = (action, args={}) => window.webkit.messageHandlers.studio.postMessage({action,...args})
const ratios = [1,2,4,8,10,16]
const paths = {
  plus:'M12 4v16M4 12h16',close:'M6 6l12 12M18 6L6 18',
  folder:'M3 7V5a1 1 0 0 1 1-1h5l2 3h9a1 1 0 0 1 1 1v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Zm0 3h18',
  export:'M12 3v12M7 8l5-5 5 5M5 11H4a1 1 0 0 0-1 1v7a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7a1 1 0 0 0-1-1h-1',
  download:'M12 3v12m-5-5 5 5 5-5M4 15v4a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-4',
  lock:'M6 10h12a1.5 1.5 0 0 1 1.5 1.5v8A1.5 1.5 0 0 1 18 21H6a1.5 1.5 0 0 1-1.5-1.5v-8A1.5 1.5 0 0 1 6 10ZM8 10V7a4 4 0 0 1 8 0v3m-4 4v3',
  help:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM9 9a3 3 0 1 1 4.6 2.55Q12 12.5 12 14m0 3h.01',
  left:'M15 5l-7 7 7 7',right:'M9 5l7 7-7 7',
  expand:'M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6',
  reset:'M3 5v6h6M3 11a9 9 0 1 1 1 6',
  face:'M3 8V5a2 2 0 0 1 2-2h3m8 0h3a2 2 0 0 1 2 2v3m0 8v3a2 2 0 0 1-2 2h-3m-8 0H5a2 2 0 0 1-2-2v-3m6-7v1m6-1v1m-6 5q3 3 6 0',
  spot:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0ZM12 1v5m0 12v5M1 12h5m12 0h5M12 12h.01',
  photo:'M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM3 17l6-6 5 5 2-2 5 5M15 8h.1',
  trash:'M3 6h18M6 6l1 14h10l1-14M9 6V3h6v3m-5 4v6m4 0v6',
  broken:'M12 4v10m0 4v.1M3 20h18L12 3Z'
}
const icon = name => '<i><svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="'+paths[name]+'"/></svg></i>'
$$('[data-icon]').forEach(i => i.outerHTML=icon(i.dataset.icon))
const caption = n => '<div class="caption"><strong>'+n+' : 1</strong><small>'+Math.log2(n).toFixed(2)+' EV</small></div>'
const clamp = (n,min,max) => Math.max(min,Math.min(max,n))
const formatRatio = n => n ? (n<100?n.toFixed(2):n.toFixed(1))+' : 1' : '—'
const imagePath = (d,i) => 'studio-photo://'+d.id+'/'+d.rev+'/'+i
const mode = (name,current) => '<div class="segments"><button data-act="'+name+'" data-mode="focus" class="'+(current?'active':'')+'">局部</button><button data-act="'+name+'" data-mode="full" class="'+(current?'':'active')+'">全图</button></div>'
const photos = new Map()
const home=$('#home'),results=$('#results'),files=$('#files'),viewer=$('#viewer')
let activeID, exporting=false, selection=null, detail=null, noticeTimer, scrolling=false
let canExample=false
function drawDemo(){
  // Render a matte ball over a soft contact shadow, with a fixed key and variable fill.
  for (const n of ratios){
    const fig = document.createElement('figure')
    fig.innerHTML='<canvas width="468" height="354" aria-label="'+n+' 比 1 光比示意"></canvas>'+caption(n)
    const c=$('canvas',fig),ctx=c.getContext('2d'),w=c.width,h=c.height
    const pixels=ctx.createImageData(w,h),out=pixels.data
    let seed=1579
    const random=() => ((seed=(Math.imul(1664525,seed)+1013904223)>>>0)/4294967296-.5)
    const r=.363*h,fill=1/n
    for(let y=0;y<h;y++)for(let x=0;x<w;x++){
      const u=(x-w*.474)/r,v=(y-h*.475)/r,q=1-u*u-v*v
      const shadowY=(v-.985),s=(x+y*w)*4
      let light,warm
      if(q>=0){
        const z=Math.sqrt(q)
        const soft=clamp(.5+(-.84*u-.32*v+.145*z)*.99,0,1)
        const key=soft*soft*(3-2*soft)
        const base=(.78-.35*v-.13*v*v+.085*z)*(.68+.32*Math.sqrt(z))
        const bounce=.045*(1-fill)*Math.max(0,v+.1)*(1-z)
        const occlusion=1-.62*Math.pow(Math.max(0,v),8)
        light=246*Math.pow(Math.max(.001,base*(key+(1-key)*fill)*occlusion+bounce),.455)
        warm=light*.031
      }else{
        const floor=1/(1+Math.exp(-(v-.17)*12))
        const shadow=.51*Math.exp(-((u-.58)**2/1.62+shadowY**2/.047))
        const contact=.86*Math.exp(-(u*u/.42+shadowY**2/.012))
        const wall=36+21*Math.exp(-((u+.84)**2/2+(.7+v)**2/2))
        light=(wall*(1-floor)+(69-u*7-v*5)*floor)*(1-shadow)*(1-contact)
        warm=-1
      }
      const noise=(random()+random()+random())*(q>=0?3.6:2.5)
      out[s]=light+warm+noise; out[s+1]=light+noise; out[s+2]=light-warm*1.6+noise; out[s+3]=255
    }
    ctx.putImageData(pixels,0,0)
    $('#spheres').append(fig)
  }
}
function update(){
  const data=Array.from(photos.values()),count=data.length
  const valid=data.filter(d=>d.ready&&!d.error&&!d.busy).length,busy=data.some(d=>d.busy)
  home.hidden=!!count
  $('#workspace').hidden=!count
  $('#more').hidden=$('#all').hidden=!count
  $('#all').disabled=exporting||busy||!valid
  $('#all').innerHTML=exporting?'<span class="spinner"></span>正在导出':icon('export')+'导出全部'
  $('#count').textContent=count
  $('#progress').textContent=busy?'测算中　'+valid+' / '+count:valid===count?'已完成 '+count+' 张':valid+' 张已完成，'+(count-valid)+' 张待检查'
  $('#demo').hidden=!canExample
}
function selectFile(id,go=false){
  if(!photos.has(id))return
  if(activeID!==id){
    photos.get(activeID)?.entry.classList.remove('selected')
    activeID=id
    const entry=photos.get(id).entry
    entry.classList.add('selected')
    const bottom=entry.offsetTop+entry.offsetHeight
    if(entry.offsetTop<files.scrollTop+files.offsetTop||bottom>files.scrollTop+files.offsetTop+files.clientHeight){
      files.scrollTop=entry.offsetTop-files.offsetTop-(files.clientHeight-entry.offsetHeight)/2
    }
  }
  if(go)results.scrollTo({top:photos.get(id).article.offsetTop-results.offsetTop,behavior:'instant'})
}
function detectActive(){
  const top=results.getBoundingClientRect().top
  if(results.scrollTop>0 && results.scrollHeight-results.scrollTop-results.clientHeight<3){
    selectFile(Array.from(photos.keys()).pop());return
  }
  for(const d of photos.values()){
    if(d.article.getBoundingClientRect().bottom>top+Math.min(140,results.clientHeight*.25)){selectFile(d.id);break}
  }
}
results.addEventListener('scroll',()=>{
  if(!scrolling) requestAnimationFrame(()=>{detectActive();scrolling=false})
  scrolling=true
})
function createRow(row){
  const d={...row,article:document.createElement('article'),entry:document.createElement('button'),busy:true,stage:'等待测算',rev:0}
  photos.set(d.id,d)
  const f=d.entry,a=d.article
  f.dataset.id=a.dataset.id=d.id
  f.dataset.act='select'
  f.className='entry'
  f.innerHTML='<div class="thumb">'+icon('photo')+'</div><div class="summary"><b></b><small>等待测算</small></div><span class="remove" data-act="remove" title="从列表移除">'+icon('close')+'</span>'
  $('b',f).textContent=d.name
  f.title=d.name
  files.append(f)
  results.append(a)
  pending(d)
}
function header(d){
  const a=d.article
  a.innerHTML='<div class="title"><div class="info"><div class="name-row"><h2 class="name"></h2>'+
    (d.w?'<span class="badge">'+(d.raw?'RAW':'普通照片')+'</span>':'')+
    (d.example?'<span class="badge demo">示例</span>':'')+
    '</div><div class="meta"></div></div><button class="quiet" data-act="export" title="导出这张照片的六档参考、总览和数据">'+icon('export')+'导出本张</button><button class="icon" title="从列表移除" data-act="remove">'+icon('trash')+'</button></div>'
  $('.name',a).textContent=d.name
  $('.name',a).title=d.name
  if(d.w) $('.meta',a).textContent=[d.camera,d.exif,d.ow+' × '+d.oh].filter(Boolean).join('　·　')
  else $('.meta',a).hidden=true
  $('[data-act=export]',a).hidden=!d.ready||!!d.error
}
function pending(d){
  if(d.w&&!d.error){
    $('small',d.entry).textContent='重新测算…'
    $$('[data-act="export"],[data-act="enlarge"]',d.article).forEach(b=>b.disabled=true)
    return
  }
  header(d)
  $('small',d.entry).textContent=d.error?'读取失败':d.stage
  const row=document.createElement('div')
  row.className='alert-row'
  row.innerHTML=(d.error?icon('photo'):'<span class="spinner"></span>')+'<span></span>'
  $('span:last-child',row).textContent=d.error||d.stage
  if(d.error)row.insertAdjacentHTML('beforeend','<button class="secondary" data-act="reset">重试</button>')
  d.article.append(row)
}
function ruler(ratio){
  const stops = ratio ? Math.log2(ratio):0
  const every = stops>8 ? 4 : stops>4 ? 2 : 1
  const tick = Array.from({length:41},(_,i)=>'<i class="'+(i%10===0?'major':i%5===0?'mid':'')+'"></i>').join('')
  return '<div class="ruler"><div class="marks">'+tick+'</div>'+
    Array.from({length:5},(_,i)=>'<label style="left:'+i*25+'%">'+(every>2?i*every+' EV':Math.pow(2,i*every)+':1')+'</label>').join('')+
    (ratio?'<div class="pointer" style="left:'+clamp(100*stops/(every*4),0,100)+'%"></div>':'')+'</div>'
}
function pointBtn(key,name,v){
  const s=v>=.001||!v?v.toFixed(4):v.toPrecision(3)
  return '<button class="point '+key+'" data-act="choose" data-key="'+key+'" title="点击后在原片上指定'+name+'位置"><span class="letter">'+key.toUpperCase()+'</span><span><strong>'+name+'亮度</strong><em>'+s+'</em></span></button>'
}
function overlay(d,show){
  return '<img class="zones" alt="橙色为受光区，蓝色为阴影区" '+(show?'':'hidden ')+'src="'+imagePath(d,7)+'">'
}
function regional(d){
  function read(name,k,value,count){
    return '<div class="point region '+k+'" title="参与计算的皮肤像素数 '+count+'"><span class="swatch"></span><span><strong>'+name+'均值</strong><em>'+value.toFixed(5)+'</em></span></div>'
  }
  return '<div class="point-controls">'+read('受光区','a',d.high,d.litCount)+read('阴影区','b',d.low,d.shadeCount)+'</div>'+
    '<div class="cheek-read">脸颊两点　'+formatRatio(d.cheekRatio)+'<span>圆形选区 · 去除极值</span></div>'+
    '<div class="zone-actions"><button class="secondary" data-act="mask">'+(d.showMask?'隐藏':'显示')+'测光区域</button><button class="quiet" data-act="manual">'+icon('spot')+'脸颊两点</button></div>'+
    '<div class="hint"><span class="'+(d.warning?'warning':'')+'">'+(d.warning||'橙色为受光区，蓝色为阴影区。未标色处不参与计算。')+'</span></div>'
}
function rowContent(d){
  const a=d.article
  clearTimeout(d.grade?.timer)
  if(d.local===undefined)d.local=d.refLocal=d.face
  if(d.manual&&d.local){
    const [x,y,side]=d.focus
    if([d.a,d.b].some(([u,v])=>u<x||v<y||u>x+side||v>y+side))d.local=false
  }
  header(d)
  if(d.showMask===undefined)d.showMask=true
  const warning=d.warning, method=d.zones?'分区均值':d.manual?'手动两点':d.face?'脸颊两点估算':'画面两点估算'
  const stage='<div class="stage"><div class="picture '+(d.zones?'face-stage':'')+'" data-act="sample"><img draggable="false" alt="原片预览">'+(d.zones?overlay(d,d.showMask):
      ['a','b'].map(k=>'<button class="pin '+k+'" data-key="'+k+'" aria-label="拖动调整取样点 '+k.toUpperCase()+'" data-letter="'+k.toUpperCase()+'"></button>').join(''))+'</div>'+
      '<div class="tools"><span class="tag">原片</span></div><div class="stage-foot">'+mode('stage',d.local)+'<button class="icon" data-act="enlarge" data-index="0" title="放大原片">'+icon('expand')+'</button></div></div>'
  const meter='<section class="meter"><div><div class="meter-title"><b>'+(d.zones?'面部光比':'两点光比')+'</b><span class="method text-icon">'+icon(d.manual||!d.face?'spot':'face')+method+'</span></div>'+
    '<div class="measure"><strong class="value '+(d.ratio>=100?'long':'')+'">'+formatRatio(d.ratio)+'</strong><span class="ev">'+(d.ratio?Math.log2(d.ratio).toFixed(2)+' EV':'无法测算')+'</span></div>'+
    ruler(d.ratio)+'</div>'+(d.zones?regional(d):'<div class="point-controls">'+pointBtn('a','亮侧',d.high)+pointBtn('b','暗侧',d.low)+'</div>'+
    '<label class="radius">取样半径<input type="range" min="1" max="'+Math.max(1,Math.round(Math.min(d.w,d.h)*.06),Math.ceil(d.radius))+'" step="1" value="'+Math.round(d.radius)+'"><span>'+Math.round(d.radius)+' px</span></label>'+
    '<div class="hint"><span class="'+(warning?'warning':'')+'">'+(warning||'拖动 A、B 调整取样位置')+'</span><button data-act="reset" class="quiet" title="恢复自动取样">'+icon('reset')+(d.autoFace?'面部测光':'自动取样')+'</button></div>')+'</section>'
  a.insertAdjacentHTML('beforeend','<div class="analysis">'+stage+meter+'</div><div class="ref-title"><h2>光比参考</h2><span>'+(d.busy?'正在生成…':'点击图片放大对比')+'</span>'+mode('refs',d.refLocal)+'</div><div class="grid"></div>')
  const original=imagePath(d,0)
  $('.stage img',a).src=original
  $('.thumb',d.entry).innerHTML='<img alt="" src="'+original+'">'
  $('small',d.entry).textContent=d.ratio?formatRatio(d.ratio):'请调整取样'
  if(!d.ratio){
    $('.ref-title',a).hidden=true
    $('.grid',a).outerHTML=''
  }else{
    $('.grid',a).innerHTML=ratios.map((n,i)=>
      '<button class="reference" data-act="enlarge" data-index="'+(i+1)+'" '+(d.ready?'':'disabled')+'><div class="picture">'+
      (d.ready?'<img loading="lazy" alt="'+n+' 比 1 模拟" src="'+imagePath(d,i+1)+'">':'')+
      '</div>'+caption(n)+'<span class="actual">'+(d.ready?'JPG 复测 '+formatRatio(d.actual[i]):'')+'</span>'+
      (largeShift(d,n)?'<span class="caution">大幅模拟，仅供参考</span>':'')+
      (d.ready&&Math.abs(d.actual[i]/n-1)>.15?'<span class="caution">复测偏差超过 15%</span>':'')+'</button>').join('')
  }
  if(!d.busy)gradePanel(d)
  layout(d)
}
function largeShift(d,n){return d.ratio&&Math.abs(Math.log2(d.ratio/n))>2.5}
function place(box,d,focus,isStage=false){
  if(!box)return
  const im=$('img',box)
  if(!im)return
  const w=box.clientWidth,h=box.clientHeight
  const [left,top,side]=d.focus
  let scale=Math.min(w/d.w,h/d.h), x=(w-d.w*scale)/2, y=(h-d.h*scale)/2
  if(focus){
    const factor=isStage ? 1.03 : 1
    scale=Math.min(w,h)/(side*factor)
    x=clamp(w/2-(left+side/2)*scale,Math.min(0,w-d.w*scale),0)
    y=clamp(h/2-(top+side/2)*scale,Math.min(0,h-d.h*scale),0)
    if(d.w*scale<w)x=(w-d.w*scale)/2
    if(d.h*scale<h)y=(h-d.h*scale)/2
  }
  Object.assign(im.style,{width:d.w*scale+'px',height:d.h*scale+'px',left:x+'px',top:y+'px'})
  const mask=$('.zones',box)
  if(mask){
    const [mx,my,mw,mh]=d.zoneBox
    Object.assign(mask.style,{left:x+mx*scale+'px',top:y+my*scale+'px',width:mw*scale+'px',height:mh*scale+'px'})
  }
  if(isStage){
    d.placement={scale,x,y}
    if(!d.zones)movePins(d)
  }
}
function movePins(d){
  const {scale,x,y}=d.placement
  for(const k of ['a','b']){
    const el=$('.pin.'+k,d.article)
    const top=y+d[k][1]*scale
    el.style.setProperty('--size',Math.max(9,d.radius*scale*2)+'px')
    el.style.left=x+d[k][0]*scale+'px'
    el.style.top=top+'px'
    el.classList.toggle('lower',top<d.radius*scale+28)
  }
}
function layout(d){
  if(!d.w||d.error)return
  place($('.stage .picture',d.article),d,d.local,true)
  $$('.grid .picture',d.article).forEach(box=>place(box,d,d.refLocal))
}
function toggleMode(d,type,local){
  d[type==='stage'?'local':'refLocal']=local
  $$('[data-act="'+type+'"]',d.article).forEach(btn=>btn.classList.toggle('active',(btn.dataset.mode==='focus')===local))
  layout(d)
}
function cancelChoose(){
  if(!selection)return
  const d=selection.d
  $$('.point,.pin',d.article).forEach(el=>el.classList.remove('active'))
  const hint=$('.hint span',d.article)
  if(hint)hint.textContent=d.warning||'拖动 A、B 调整取样位置'
  selection=null
}
function updatePoints(d){
  cancelChoose()
  d.busy=true
  update()
  send('meter',{id:d.id,a:d.a,b:d.b,radius:d.radius})
}
document.addEventListener('pointerdown',e=>{
  const box=e.target.closest('.stage .picture')
  if(!box||e.button!==0)return
  const d=photos.get(box.closest('article').dataset.id)
  if(d.zones)return
  const pin=e.target.closest('.pin')
  const rect=box.getBoundingClientRect()
  const {scale,x,y}=d.placement
  const point=ev=>[(ev.clientX-rect.left-x)/scale,(ev.clientY-rect.top-y)/scale]
  const start=point(e)
  if(!pin&&(start[0]<0||start[1]<0||start[0]>d.w||start[1]>d.h))return
  const distance=k=>Math.hypot(d[k][0]-start[0],d[k][1]-start[1])
  const key=selection?.d===d?selection.key:pin?.dataset.key||(distance('a')<distance('b')?'a':'b')
  const offset=pin&&pin.dataset.key===key?[d[key][0]-start[0],d[key][1]-start[1]]:[0,0]
  const original=d[key]
  function move(ev){
    const p=point(ev)
    d[key]=[clamp(p[0]+offset[0],.5,d.w-.5),clamp(p[1]+offset[1],.5,d.h-.5)]
    movePins(d)
  }
  function finish(ev){
    box.onpointermove=box.onpointerup=box.onpointercancel=null
    if(ev.type==='pointercancel'||Math.hypot(d.a[0]-d.b[0],d.a[1]-d.b[1])<3){
      d[key]=original;movePins(d);cancelChoose()
      if(ev.type!=='pointercancel')notice('请将两个取样点分开')
    }else updatePoints(d)
  }
  e.preventDefault()
  if(e.isTrusted)box.setPointerCapture(e.pointerId)
  box.onpointermove=move
  box.onpointerup=box.onpointercancel=finish
  move(e)
})
document.addEventListener('input',e=>{
  if(!e.target.matches('.radius input'))return
  const d=photos.get(e.target.closest('article').dataset.id)
  d.radius=Number(e.target.value)
  $('.radius span',d.article).textContent=d.radius+' px'
  movePins(d)
})
document.addEventListener('change',e=>{
  if(e.target.matches('.radius input'))updatePoints(photos.get(e.target.closest('article').dataset.id))
})
function notice(text,reveal=false){
  clearTimeout(noticeTimer)
  const toast=$('#toast')
  if(toast.parentNode!==document.body)document.body.append(toast)
  const modal=$('dialog[open]')
  if(modal)modal.append(toast)
  $('span',toast).textContent=text
  $('button',toast).hidden=!reveal
  toast.hidden=false
  noticeTimer=setTimeout(()=>{toast.hidden=true},reveal?6500:3600)
}
function showImage(index){
  const d=detail.d,available=d.ready?[0,...ratios]:[0]
  index=(index+available.length)%available.length
  detail.index=index
  $('#v-name').textContent=d.name
  $('#v-tag').textContent=index===0?'原片预览':ratios[index-1]+' : 1　·　'+Math.log2(ratios[index-1]).toFixed(2)+' EV'
  if(d.zones||index>0){
    const ratio=d.actual[index-1]
    $('#v-tag').textContent=index===0?'原片分区均值　'+formatRatio(d.ratio):'目标 '+ratios[index-1]+' : 1　·　JPG 复测 '+(ratio?formatRatio(ratio):'不可用')
  }
  if(index>0&&largeShift(d,ratios[index-1]))$('#v-tag').textContent+=' · 大幅模拟，仅供参考'
  $('#v-mask').hidden=!d.zones
  $('#v-buttons').innerHTML=available.map((n,i)=>'<button data-act="switch" data-index="'+i+'" class="'+(i===index?'active':'')+'">'+(i===0?'原片':n+' : 1')+'</button>').join('')
  $('#v-zoom').innerHTML=icon('expand')+(detail.zoom?'查看全图':'查看局部')
  $$('.arrow').forEach(el=>el.hidden=!d.ready)
  $('#hold').disabled=!index
  displayViewer(index)
}
function displayViewer(index){
  const box=$('#v-image')
  box.innerHTML='<img draggable="false" alt="预览" src="'+imagePath(detail.d,index)+'">'
  if(detail.d.zones){
    box.insertAdjacentHTML('beforeend',overlay(detail.d,detail.mask))
    $('#v-mask').textContent=detail.mask?'隐藏测光区域':'查看测光区域'
  }
  box.classList.toggle('zoom',detail.zoom)
  place(box,detail.d,detail.zoom)
}
function compare(down){
  if(!detail||!detail.index)return
  $('#hold').textContent=down?'原片':'按住看原片'
  displayViewer(down?0:detail.index)
}
$('#hold').onpointerdown=e=>{
  if(e.button!==0)return
  $('#hold').setPointerCapture(e.pointerId)
  compare(true)
}
$('#hold').onpointerup=$('#hold').onpointercancel=()=>compare(false)
$('#v-image').onclick=()=>{detail.zoom=!detail.zoom;showImage(detail.index)}
viewer.onclose=()=>{detail=null;$('#v-image').replaceChildren();$('#hold').textContent='按住看原片'}
function dialog(id){
  const el=$(id)
  if(el&&!el.open)el.showModal()
}
document.addEventListener('click',e=>{
  const btn=e.target.closest('[data-act]')
  if(!btn||btn.disabled)return
  const act=btn.dataset.act
  const id=btn.closest('[data-id]')?.dataset.id
  const d=photos.get(id)
  if(act!=='choose'&&act!=='sample')cancelChoose()
  switch(act){
    case 'pick':case 'example':case 'remove':case 'export':send(act,id?{id}:{});break
    case 'help':dialog('#guide');break
    case 'close':btn.closest('dialog').close();break
    case 'clear':dialog('#confirm');break
    case 'confirm':$('#confirm').close();send('clear');break
    case 'mask':
      d.showMask=!d.showMask
      $('.stage .zones',d.article).hidden=!d.showMask
      btn.textContent=(d.showMask?'隐藏':'显示')+'测光区域'
      break
    case 'viewMask':detail.mask=!detail.mask;displayViewer(detail.index);break
    case 'manual':if(!d.busy)updatePoints(d);break
    case 'reset':
      d.showMask=true
      if(d.error)d.w=0;d.busy=true;d.error=null;d.stage='重新测算…';pending(d);update();send('reset',{id});break
    case 'select':selectFile(id,true);break
    case 'showExport':send('showExport');$('#toast').hidden=true;break
    case 'stage':case 'refs':toggleMode(d,act,btn.dataset.mode==='focus');break
    case 'choose':{
      const key=btn.dataset.key
      const same=selection?.d===d&&selection.key===key
      cancelChoose()
      if(!same){
        selection={d,key}
        btn.classList.add('active')
        $('.pin.'+key,d.article).classList.add('active')
        $('.hint span',d.article).textContent='点击原片放置 '+key.toUpperCase()+' 点'
      }
      break
    }
    case 'enlarge':
      detail={d,mask:btn.dataset.index==='0'&&d.showMask,index:Number(btn.dataset.index),zoom:Number(btn.dataset.index)===0?d.local:d.refLocal}
      dialog('#viewer');showImage(detail.index);break
    case 'switch':showImage(Number(btn.dataset.index));break
    case 'prev':showImage(detail.index-1);break
    case 'next':showImage(detail.index+1);break
    case 'changeZoom':detail.zoom=!detail.zoom;showImage(detail.index);break
    case 'save':send('save',{id:detail.d.id,index:detail.index});break
  }
})
document.addEventListener('keydown',e=>{
  if(e.metaKey||e.altKey||e.ctrlKey)return
  if(e.key==='Escape')cancelChoose()
  if(!viewer.open||$('#guide').open)return
  if(e.key==='ArrowLeft'||e.key==='ArrowRight')showImage(detail.index+(e.key==='ArrowLeft'?-1:1))
  else if(/^[0-6]$/.test(e.key))showImage(Number(e.key))
  else if(e.code==='Space'){if(!e.repeat)compare(true)}
  else return
  e.preventDefault()
})
document.addEventListener('keyup',e=>{if(e.code==='Space'&&viewer.open)compare(false)})
window.addEventListener('blur',()=>{if(viewer.open)compare(false)})
window.addEventListener('resize',()=>{
  for(const d of photos.values()){layout(d);paintGrade(d)}
  if(viewer.open)showImage(detail.index)
})
window.addEventListener('dragover',e=>e.preventDefault())
window.addEventListener('drop',e=>e.preventDefault())

// Events arrive on the main thread. Each result owns its crop, marker positions,
// revision and DOM nodes, even for two files with the same name.
window.receive=(event,p)=>{
  const d=photos.get(p.id)
  switch(event){
    case 'init':canExample=p.example;break
    case 'add':
      if(viewer.open)viewer.close()
      for(const row of p.rows)createRow(row)
      update()
      selectFile(p.rows[0].id,true)
      break
    case 'graded':case 'gradeError':graded(d,p);return
    case 'working':
      if(!d)return
      d.busy=true;d.stage=p.stage;pending(d);break
    case 'preview':case 'done':
      if(!d||p.rev<d.rev)return
      if(selection?.d===d)cancelChoose()
      Object.assign(d,p,{busy:event==='preview',error:null})
      rowContent(d)
      break
    case 'failure':
      if(!d)return
      d.busy=false;d.error=p.error;pending(d);break
    case 'remove':
      if(!d)return
      if(detail?.d===d)viewer.close()
      if(selection?.d===d)cancelChoose()
      clearTimeout(d.grade?.timer);d.article.remove();d.entry.remove();photos.delete(d.id);detectActive();break
    case 'drag':$('#drag').hidden=!p.show;return
    case 'help':dialog('#guide');return
    case 'notice':notice(p.text,p.reveal);return
    case 'exporting':exporting=p.busy;break
    default:return
  }
  update()
}
drawDemo()
send('ready')
