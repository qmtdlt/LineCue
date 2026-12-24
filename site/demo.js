const $=q=>document.querySelector(q)
const shape={
  play:'<path fill="currentColor" stroke="none" d="M5 4.1Q5 1.7 7.2 3L21 11Q22.5 12 21 13L7.2 21Q5 22.3 5 20Z"/>',
  pause:'<g fill="currentColor" stroke="none"><rect x="5" y="3" width="5.2" height="18" rx="1.6"/><rect x="14" y="3" width="5.2" height="18" rx="1.6"/></g>',
  git:'<path stroke="none" fill="currentColor" d="M12 .7a11.5 11.5 0 0 0-3.64 22.4c.58.1.79-.25.79-.56v-2.2c-3.21.7-3.89-1.37-3.89-1.37-.52-1.33-1.28-1.68-1.28-1.68-1.04-.7.08-.7.08-.7 1.15.08 1.76 1.18 1.76 1.18 1.03 1.75 2.69 1.24 3.35.95.1-.75.4-1.25.73-1.54-2.56-.29-5.25-1.28-5.25-5.7 0-1.25.44-2.28 1.18-3.08-.12-.29-.5-1.46.11-3.04 0 0 .97-.31 3.17 1.18a11 11 0 0 1 5.77 0c2.2-1.49 3.17-1.18 3.17-1.18.61 1.58.23 2.75.11 3.04.74.8 1.18 1.83 1.18 3.08 0 4.43-2.7 5.4-5.27 5.69.42.36.78 1.06.78 2.14v3.23c0 .31.21.67.79.56A11.5 11.5 0 0 0 12 .7Z"/>',
  arrow:'M5 19 18 6M6 6h12v12',down:'M5 9l7 7 7-7',close:'M6 6l12 12M6 18 18 6',
  sync:'M20 10A8 8 0 0 0 6 6L4 9m0-5v5h5m-5 5a8 8 0 0 0 14 4l2-3m0 5v-5h-5',
  gear:'<circle cx="12" cy="12" r="3"/><path d="M10 2h4l.6 2.4 2 .9 2.1-1.2 2.3 2.8-1.2 2 .6 1.4 2.1.7v3l-2.3.6-.8 1.8 1.1 2-2.6 2.5-2.1-1.1-1.7.6-.6 2h-3l-.7-2.1-2-.9-2 1.1-2.5-2.7 1.1-2-.7-1.8-2-.7v-3l2.2-.6.8-1.9-1-2.2L6 3.5l2.1 1 1.4-.6Z"/>',
  more:'<g fill="currentColor" stroke="none"><circle cx="4" cy="12" r="2"/><circle cx="12" cy="12" r="2"/><circle cx="20" cy="12" r="2"/></g>',
  cloud:'M7 19h11A4.6 4.6 0 0 0 18 9.8 6.6 6.6 0 0 0 5 9a5 5 0 0 0 2 10Z',
  computer:'<rect x="2" y="3" width="20" height="14" rx="2" stroke-width="1.1"/><path stroke-width="1.1" d="M8 21h8m-4 0v-4"/>',
  mobile:'<rect x="6" y="2" width="12" height="20" rx="2.3" stroke-width="1.1"/><path stroke-width="1.1" d="M11 4h2m-2 16h2"/>',
  check:'M4 12l5 5L20 6',eq:'M2 9v6M7 5v14M12 2v20M17 7v10M22 9v6',
  list:'M8 5h13M8 12h13M8 19h13M3 5h.3M3 12h.3M3 19h.3',
  back:'M12 5A8.6 8.6 0 1 1 5 9M12 1 8 5l4 3',
  forward:'M12 5A8.6 8.6 0 1 0 19 9M12 1l4 4-4 3',
  moon:'M10 3a9 9 0 1 0 11 11A8 8 0 0 1 10 3Z',
  text:'M5 4h14q3 0 3 3v9q0 3-3 3H9l-5 3v-3q-2 0-2-3V7q0-3 3-3ZM7 9h10M7 14h6',
  book:'M18 18V3H7Q4 3 4 6v13Q4 21 7 21h12M4 19q0-2 3-2h11M8 7h7',
  download:'<circle cx="12" cy="12" r="9.5"/><path d="M12 6v11m-4-4 4 4 4-4"/>',
  replay:'M4 10a8.5 8.5 0 1 1 0 5M4 4v6h6',next:'M4 5v14l11-7Z M19 5v14',
  volume:'M3 9h4l5-4v14l-5-4H3ZM16 8q4 4 0 8M19 5q7 7 0 14',mute:'M3 9h4l5-4v14l-5-4H3Zm13 0 6 6m0-6-6 6',
  expand:'M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6',shrink:'M4 10h6V4m4 0v6h6m0 4h-6v6m-4 0v-6H4',
}
const icon=n=>'<svg class="glyph" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+(shape[n][0]==='<'?shape[n]:'<path d="'+shape[n]+'"/>')+'</svg>'
document.querySelectorAll('[data-icon]').forEach(el=>el.innerHTML=icon(el.dataset.icon))
for(let i=0;i<36;i++){
 const a=i/35
 $('#waves').innerHTML+='<path fill="none" stroke="#368880" opacity=".22" stroke-width=".8" d="M0 '+(230+a*100)+' C 360 '+(140+220*a)+' 520 '+(20+520*a)+' 810 '+(245-134*a)+' S 1175 '+(90+550*a)+' 1500 '+(280-250*a)+'"/>'
}
const chapter={"id": "ch01", "title": "第一章 末班船", "durationSec": 46.003083333333336, "subsections": [{"id": "ch01-s01", "title": "旧码头", "startSec": 4.811583333333333}, {"id": "ch01-s02", "title": "海面上的灯", "startSec": 26.835166666666666}], "cues": [{"id": "ch01-c00001", "text": "那年夏天，我第一次一个人坐船回岛上。", "subsectionId": null, "startSec": 0.0, "endSec": 3.974625}, {"id": "ch01-c00002", "text": "我赶到码头时，离开船还有2分钟。", "subsectionId": "ch01-s01", "startSec": 4.811583333333333, "endSec": 8.414833333333334}, {"id": "ch01-c00003", "text": "卖票的阿姨探出头来，朝我招了招手。", "subsectionId": "ch01-s01", "startSec": 8.800375, "endSec": 11.840375000000002}, {"id": "ch01-c00004", "text": "她说，别跑啦，船长还在买西瓜呢。", "subsectionId": "ch01-s01", "startSec": 12.205375, "endSec": 15.840375000000002}, {"id": "ch01-c00005", "text": "我沿着她指的方向望过去。", "subsectionId": "ch01-s01", "startSec": 16.763375, "endSec": 18.710375}, {"id": "ch01-c00006", "text": "一顶白帽子在瓜摊前弯下去，又直起来。", "subsectionId": "ch01-s01", "startSec": 19.140375, "endSec": 23.383583333333334}, {"id": "ch01-c00007", "text": "他把每只瓜都敲了一遍。", "subsectionId": "ch01-s01", "startSec": 23.74416666666667, "endSec": 25.990708333333334}, {"id": "ch01-c00008", "text": "太阳落进海里的时候，船终于开了。", "subsectionId": "ch01-s02", "startSec": 26.835166666666666, "endSec": 30.116791666666668}, {"id": "ch01-c00009", "text": "船长切了西瓜，给每人分了一大块。", "subsectionId": "ch01-s02", "startSec": 30.474625, "endSec": 33.99520833333334}, {"id": "ch01-c00010", "text": "我坐在船尾，看着岸上的灯一盏接一盏亮起来。", "subsectionId": "ch01-s02", "startSec": 34.363125, "endSec": 38.92120833333334}, {"id": "ch01-c00011", "text": "其中有一盏，忽明忽暗，像在眨眼睛。", "subsectionId": "ch01-s02", "startSec": 39.28075, "endSec": 43.265125}, {"id": "ch01-c00012", "text": "我认出了外婆家的窗户。", "subsectionId": "ch01-s02", "startSec": 43.653958333333335, "endSec": 45.82875}]}
const cues=chapter.cues
const books=[['山间来信',.24,'没有邮戳的信',1,'#b96b48'],['南方植物志',.52,'滨海的树',2,'#175955'],['岛上',0,'末班船',0,'#248888'],['时间的形状',.32,'时间的尺度',3,'#344883'],['深空',.76,'寂静的星球',4,'#5c658a'],['漫游者',.12,'出发之前',5,'#cb4a32']]
const islandImg='<img src="book0.jpg" alt="">'
const hardware='<div class="status between"><span>9:41</span><svg width="78" height="16" viewBox="0 0 78 16" fill="currentColor"><rect x="0" y="9" width="3.3" height="5" rx=".9"/><rect x="5" y="7" width="3.3" height="7" rx=".9"/><rect x="10" y="4" width="3.3" height="10" rx=".9"/><rect x="15" y="1.5" width="3.3" height="12.5" rx=".9"/><path d="M24 5q9-8 18 0l-2 2q-7-6-14 0zm3 4q6-6 12 0l-2 2q-4-4-8 0zm3 3q3-3 6 0l-3 3z"/><rect x="48" y="2" width="25" height="12" rx="3" fill="none" stroke="currentColor" opacity=".5"/><rect x="50" y="4" width="21" height="8" rx="1.7"/><rect x="74.3" y="6" width="1.7" height="4" rx="1"/></svg></div><div class="pill"></div><div class="home"></div>'
const frame=inside=>'<div class="device"><b class="key" style="top:168px;height:35px"></b><b class="key" style="top:242px"></b><b class="key" style="top:325px"></b><b class="key" style="left:418px;top:253px;height:97px;transform:scaleX(-1)"></b><div class="screen">'+inside+hardware+'<div class="tap"></div></div></div>'
const shelf=`
<div class="shelf"><div class="shelfhead between"><div><strong>书架</strong><small>电子书 · 6 本书</small></div><div class="row"><i>${icon('sync')}</i><i>${icon('gear')}</i></div></div>
<div class="window"><div class="books">${books.map(([t,p,name,id,color])=>`<div class="tile b${id}">
 <div class="jacket"><img src="book${id}.jpg" alt=""><span class="badge">${icon(id===1?'check':'cloud')}${id===1?'离线':'云端'}</span></div>
 <div class="played"><b style="width:${p*100}%;background:${color}"></b></div>
 <div class="desc between"><div>${t}<small>${p?name+' · '+Math.round(p*100)+'%':'未开始 · 2 章'}</small></div>${icon('more')}</div></div>`).join('')}
</div></div><div class="mini">${islandImg}<div><strong>岛上</strong><small>第一章 末班船</small></div>${icon('pause')}<b></b></div></div>`
const playerPage=`<div class="playing">
<div class="pheader between"><i>${icon('down')}</i><div class="column"><b>岛上</b><small>第一章 末班船<span class="sub"></span></small></div><i>${icon('more')}</i></div>
<div class="face"><img class="art" src="book0.jpg" alt=""><div class="bookname"><span class="partname">${icon('list')}<span>旧码头</span></span>
<strong>第一章 末班船</strong><div class="extract"></div></div></div>
<div class="transcript"><div class="title">${islandImg}<div><b>第一章 末班船</b><small><span class="section"></span> · 点任意一句跳播</small></div></div>
<div class="textzone">${cues.map(c=>'<div class="sentence">'+c.text+'</div>').join('')}</div><div class="back">◎　回到当前句</div></div>
<div class="controls"><div class="line"><b></b></div><div class="times between"><span></span><span></span></div>
<div class="transport between"><b>1.0×</b><i>${icon('back')}<small>15</small></i><i class="pause">${icon('pause')}</i><i>${icon('forward')}<small>30</small></i><i>${icon('moon')}</i></div>
<div class="actions between"><span class="mode">${icon('text')}原文</span><span class="cache">${icon('download')}离线缓存</span><span>${icon('list')}目录</span></div></div>
<div class="dim"></div><div class="sheet">
<div class="between"><div><strong>《岛上》目录</strong><small>2 章 · 点按章节或小节开始收听</small></div><i>${icon('close')}</i></div>
<div class="group"><div class="between"><div><b>第一章 末班船</b><small>00:46</small></div><span>当前</span></div>
<div class="between active"><div class="row">${icon('play')}旧码头</div><em>00:04</em></div>
<div class="between nextsec"><div>海面上的灯</div><span>00:27</span></div></div>
<div class="group"><div class="between"><div><b>第二章 窗边</b><small>00:10</small></div></div></div>
</div></div>`
$('#camera').innerHTML=frame(shelf+playerPage)
$('#mock').innerHTML=frame(playerPage)

const clamp=x=>Math.max(0,Math.min(1,x))
const smooth=x=>{x=clamp(x);return x*x*(3-2*x)}
const ramp=(t,a,b)=>smooth((t-a)/(b-a))
const wave=(t,a,b,c,d)=>ramp(t,a,b)-ramp(t,c,d)
const fmt=t=>String(Math.floor(t/60)).padStart(2,'0')+':'+String(Math.floor(Math.max(0,t))%60).padStart(2,'0')
const put=(node,value)=>{if(node.textContent!==value)node.textContent=value}
const trans=(node,x,y,s=1)=>{node.style.transform='translate3d('+x+'px,'+y+'px,0) scale('+s+')'}
const opacity=(node,v)=>{node.style.opacity=v}
const reduced=matchMedia('(prefers-reduced-motion: reduce)')
const screen=$('#camera .screen')
const select=(root)=>{const memo={};return key=>memo[key]||=root.querySelector(key)}
const q=select(screen),poster=select($('#mock'))
const lines=Array.from(screen.querySelectorAll('.sentence'))
const viewer=$('#viewer'),stage=$('#stage'),camera=$('#camera'),audio=$('#sound')
let heights=[],cameraScale=1,zoomMax=1
function measure(){
 const rect=$('#poster').getBoundingClientRect()
 trans($('#mock'),0,0,Math.min(rect.height/872,(rect.width-10)/418))
 if(!viewer.open)return
 cameraScale=Math.min((stage.clientHeight-34)/872,(stage.clientWidth-26)/418,1.31)
 zoomMax=Math.min(1.37,(stage.clientWidth-12)/(cameraScale*418))
 fitScene(); heights=lines.map(l=>l.offsetHeight+29)
}
function track(el,pos){
 const i=Math.max(0,cues.findLastIndex(c=>c.startSec<=pos))
 const name=pos>=chapter.subsections[1].startSec?'海面上的灯':pos>=4.811?'旧码头':''
 put(el('.sub'),name?' · '+name:'')
 put(el('.section'),name||'岛上')
 put(el('.partname span'),name)
 el('.partname').style.visibility=name?'visible':'hidden'
 put(el('.extract'),'“'+cues[i].text+'”')
 el('.line b').style.width=pos/chapter.durationSec*100+'%'
 put(el('.times span:first-child'),fmt(pos))
 put(el('.times span:last-child'),'−'+fmt(chapter.durationSec-pos))
 return i
}
function showPoster(){
 for(const s of ['.transcript','.sheet','.dim','.tap'])poster(s).style.display='none'
 poster('.status').style.color=poster('.home').style.color='white'
 track(poster,cues[3].startSec+.3)
}
showPoster()
function turn(t,index,pos){
 const readBack=wave(t,replay-1.75,replay-.93,replay,replay+.36)
 const moving=!reduced.matches
 const progress=moving?ramp(pos,cues[index].startSec,cues[index].startSec+.49):1
 const natural=index>2&&!(t>=replay&&index===3)
 let top=45-heights.slice(0,index).reduce((a,b)=>a+b,0)
 const revisit=heights[3]+heights[4]*.88
 for(let i=0;i<lines.length;i++){
  const d=i-index,line=lines[i]
  let y=top
  if(natural&&progress<1)y+=heights[index-1]*(1-Math.pow(progress,1+Math.min(Math.max(d+1,0),4)*.62))
  if(t<replay)y+=revisit*readBack
  else if(t<replay+.46)y-=heights[4]*.12*readBack
  trans(line,0,y)
  const distance=d+(natural?1-progress:0)
  const depth=Math.min(4,Math.abs(distance))*(1-readBack)
  const val=Math.max(.20,1-.54*Math.min(1,depth)-.077*Math.max(0,depth-1))
  opacity(line,val*(1-readBack)+readBack*(d===0?1:.75))
  line.style.filter=depth<.01?'none':'blur('+Math.min(3.9,depth*1.12)+'px)'
  top+=heights[i]
 }
 opacity(q('.back'),readBack)
}

const film={"book": {"voice": "Sulafat", "spans": [[0.0, 3.04], [3.405, 7.04], [7.963, 9.91]], "options": ["Sulafat", "Algenib", "Aoede"], "replay": 11.28, "tail": 7.33}, "duration": 65, "marks": [0, 4.98, 20.505000000000003, 23.805, 32.025, 40.185, 45.195, 54.855000000000004], "subtitles": [[20.635, "它叫随句，免费，开源。"], [23.895000000000003, "如果你订阅了 ChatGPT Pro 或者 Google AI Pro，"], [27.635, "每个月赠送的 API 额度，正好可以用来制作有声书。"], [32.175, "把你手里的 EPUB 电子书发给 Agent，"], [35.555, "选择 OpenAI 或者 Gemini，"], [37.985, "再挑一个自己喜欢的声音。"], [40.305, "电脑端的 Skill 会负责制作有声书，"], [43.015, "并自动同步到你的 Google Drive。"], [45.325, "手机上的随句直接连接 Google Drive，"], [48.095000000000006, "读取制作好的有声书。"], [50.455000000000005, "不需要自己搭建服务器，"], [52.475, "也不需要额外订阅听书平台。"], [54.975, "利用自己已有的电子书、电脑、云盘"], [58.075, "和 AI 会员赠送的额度，"], [60.755, "就可以拥有一个属于自己的有声书库。"], [63.645, ""]], "voice": "Achird"};
const {duration,marks,subtitles}=film
const [intro,show,brand,credit,agent,produce,pickup,ending]=marks
const replay=film.book.replay
const art=i=>i===0?islandImg:''
const drive='<svg viewBox="0 0 100 90" class="drive" aria-hidden="true"><path fill="#ffcf44" d="M34 2H66L99 60H67Z"/><path fill="#34a66a" d="M34 2 50 30 17 88 1 60Z"/><path fill="#4186ee" d="M17 88 33 60H99L83 88Z"/><path fill="#156e45" d="M34 2 50 30 66 2Z"/><path fill="#1762c2" d="M17 88 33 60H1Z"/><path fill="#e04b3f" d="M99 60 83 88 67 60Z"/></svg>'
const voiceWave=Array.from({length:35},(_,i)=>'<b style="height:'+(5+Math.abs(23*Math.sin(i*.54)*Math.cos(i*.267)))+'px"></b>').join('')
const titlebar=t=>'<div class="titlebar"><b></b><b></b><b></b><strong>'+t+'</strong></div>'
const disk='<img class="appLogo" src="data:image/png;base64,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" alt="">'
const providers=['<svg fill="currentColor" fill-rule="evenodd" height="1em" style="flex:none;line-height:1" viewBox="0 0 24 24" width="1em" xmlns="http://www.w3.org/2000/svg"><title>OpenAI</title><path d="M9.205 8.658v-2.26c0-.19.072-.333.238-.428l4.543-2.616c.619-.357 1.356-.523 2.117-.523 2.854 0 4.662 2.212 4.662 4.566 0 .167 0 .357-.024.547l-4.71-2.759a.797.797 0 00-.856 0l-5.97 3.473zm10.609 8.8V12.06c0-.333-.143-.57-.429-.737l-5.97-3.473 1.95-1.118a.433.433 0 01.476 0l4.543 2.617c1.309.76 2.189 2.378 2.189 3.948 0 1.808-1.07 3.473-2.76 4.163zM7.802 12.703l-1.95-1.142c-.167-.095-.239-.238-.239-.428V5.899c0-2.545 1.95-4.472 4.591-4.472 1 0 1.927.333 2.712.928L8.23 5.067c-.285.166-.428.404-.428.737v6.898zM12 15.128l-2.795-1.57v-3.33L12 8.658l2.795 1.57v3.33L12 15.128zm1.796 7.23c-1 0-1.927-.332-2.712-.927l4.686-2.712c.285-.166.428-.404.428-.737v-6.898l1.974 1.142c.167.095.238.238.238.428v5.233c0 2.545-1.974 4.472-4.614 4.472zm-5.637-5.303l-4.544-2.617c-1.308-.761-2.188-2.378-2.188-3.948A4.482 4.482 0 014.21 6.327v5.423c0 .333.143.571.428.738l5.947 3.449-1.95 1.118a.432.432 0 01-.476 0zm-.262 3.9c-2.688 0-4.662-2.021-4.662-4.519 0-.19.024-.38.047-.57l4.686 2.71c.286.167.571.167.856 0l5.97-3.448v2.26c0 .19-.07.333-.237.428l-4.543 2.616c-.619.357-1.356.523-2.117.523zm5.899 2.83a5.947 5.947 0 005.827-4.756C22.287 18.339 24 15.84 24 13.296c0-1.665-.713-3.282-1.998-4.448.119-.5.19-.999.19-1.498 0-3.401-2.759-5.947-5.946-5.947-.642 0-1.26.095-1.88.31A5.962 5.962 0 0010.205 0a5.947 5.947 0 00-5.827 4.757C1.713 5.447 0 7.945 0 10.49c0 1.666.713 3.283 1.998 4.448-.119.5-.19 1-.19 1.499 0 3.401 2.759 5.946 5.946 5.946.642 0 1.26-.095 1.88-.309a5.96 5.96 0 004.162 1.713z"></path></svg>','<svg height="1em" style="flex:none;line-height:1" viewBox="0 0 24 24" width="1em" xmlns="http://www.w3.org/2000/svg"><title>Gemini</title><path d="M20.616 10.835a14.147 14.147 0 01-4.45-3.001 14.111 14.111 0 01-3.678-6.452.503.503 0 00-.975 0 14.134 14.134 0 01-3.679 6.452 14.155 14.155 0 01-4.45 3.001c-.65.28-1.318.505-2.002.678a.502.502 0 000 .975c.684.172 1.35.397 2.002.677a14.147 14.147 0 014.45 3.001 14.112 14.112 0 013.679 6.453.502.502 0 00.975 0c.172-.685.397-1.351.677-2.003a14.145 14.145 0 013.001-4.45 14.113 14.113 0 016.453-3.678.503.503 0 000-.975 13.245 13.245 0 01-2.003-.678z" fill="#3186FF"></path><path d="M20.616 10.835a14.147 14.147 0 01-4.45-3.001 14.111 14.111 0 01-3.678-6.452.503.503 0 00-.975 0 14.134 14.134 0 01-3.679 6.452 14.155 14.155 0 01-4.45 3.001c-.65.28-1.318.505-2.002.678a.502.502 0 000 .975c.684.172 1.35.397 2.002.677a14.147 14.147 0 014.45 3.001 14.112 14.112 0 013.679 6.453.502.502 0 00.975 0c.172-.685.397-1.351.677-2.003a14.145 14.145 0 013.001-4.45 14.113 14.113 0 016.453-3.678.503.503 0 000-.975 13.245 13.245 0 01-2.003-.678z" fill="url(#lobe-icons-gemini-0-_R_0_)"></path><path d="M20.616 10.835a14.147 14.147 0 01-4.45-3.001 14.111 14.111 0 01-3.678-6.452.503.503 0 00-.975 0 14.134 14.134 0 01-3.679 6.452 14.155 14.155 0 01-4.45 3.001c-.65.28-1.318.505-2.002.678a.502.502 0 000 .975c.684.172 1.35.397 2.002.677a14.147 14.147 0 014.45 3.001 14.112 14.112 0 013.679 6.453.502.502 0 00.975 0c.172-.685.397-1.351.677-2.003a14.145 14.145 0 013.001-4.45 14.113 14.113 0 016.453-3.678.503.503 0 000-.975 13.245 13.245 0 01-2.003-.678z" fill="url(#lobe-icons-gemini-1-_R_0_)"></path><path d="M20.616 10.835a14.147 14.147 0 01-4.45-3.001 14.111 14.111 0 01-3.678-6.452.503.503 0 00-.975 0 14.134 14.134 0 01-3.679 6.452 14.155 14.155 0 01-4.45 3.001c-.65.28-1.318.505-2.002.678a.502.502 0 000 .975c.684.172 1.35.397 2.002.677a14.147 14.147 0 014.45 3.001 14.112 14.112 0 013.679 6.453.502.502 0 00.975 0c.172-.685.397-1.351.677-2.003a14.145 14.145 0 013.001-4.45 14.113 14.113 0 016.453-3.678.503.503 0 000-.975 13.245 13.245 0 01-2.003-.678z" fill="url(#lobe-icons-gemini-2-_R_0_)"></path><defs><linearGradient gradientUnits="userSpaceOnUse" id="lobe-icons-gemini-0-_R_0_" x1="7" x2="11" y1="15.5" y2="12"><stop stop-color="#08B962"></stop><stop offset="1" stop-color="#08B962" stop-opacity="0"></stop></linearGradient><linearGradient gradientUnits="userSpaceOnUse" id="lobe-icons-gemini-1-_R_0_" x1="8" x2="11.5" y1="5.5" y2="11"><stop stop-color="#F94543"></stop><stop offset="1" stop-color="#F94543" stop-opacity="0"></stop></linearGradient><linearGradient gradientUnits="userSpaceOnUse" id="lobe-icons-gemini-2-_R_0_" x1="3.5" x2="17.5" y1="13.5" y2="12"><stop stop-color="#FABC12"></stop><stop offset=".46" stop-color="#FABC12" stop-opacity="0"></stop></linearGradient></defs></svg>']
const scenes=[
 `<div class="lead"><div>不知道你有没有想过，</div><div>能有一个像 <em>Apple Music</em></div><div>那样精致的听书 App。</div></div>`,
 '',
 `<div class="ident">${disk}<div>随句 <span>LineCue</span></div><div><em>免费，开源。</em></div></div>`,
 `<div class="passes">${['ChatGPT Pro','Google AI Pro'].map((name,i)=>`<div class="pass p${i}"><div>${providers[i]}${name}</div><strong>API 赠送额度</strong><span>${i?'Gemini':'OpenAI'}</span></div>`).join('')}</div><div class="synthesis">${icon('eq')} 语音合成 <span>·</span> TTS</div><div class="fine">赠额领取和抵扣条件以各自账号为准</div>`,
 `<div class="windowbox" id="chat">${titlebar('Agent')}<div id="attach">${art(0)}<div>岛上.epub<small>EPUB</small></div></div><div id="upload">把这本书做成有声书</div><div id="ask"><strong>《岛上》 · 中文 · 2 章</strong><div>你想用哪家服务朗读？</div><div class="providers"><span>${providers[0]} OpenAI</span><span>${providers[1]} Gemini</span></div></div><div id="listen"><div>试听同一段正文，选一个喜欢的声音</div><div class="tracks">${film.book.options.map(v=>'<div>'+icon('play')+v+'<div class="bars">'+voiceWave+'</div></div>').join('')}</div></div><span id="pointer"><svg viewBox="0 0 28 32"><path d="M2 1L25 18L15 19L21 29L15 31L9 20L2 27Z" fill="#102624" stroke="white" stroke-width="2"/></svg></span></div>`,
 `<div class="windowbox" id="creator">${titlebar('linecue-producer')}<div class="bookfile">${art(0)}<div>岛上<small>林舟 · 2 章</small></div></div><div class="jobs">${[['volume','合成音频','01.m4a'],['text','原文与逐句时间轴','01.json'],['book','生成书籍清单','book.json']].map(([ico,msg,name])=>'<div>'+icon(ico)+msg+'<small>'+name+'</small><span>'+icon('check')+'</span></div>').join('')}</div><div id="uploadLine"><b></b></div><div class="synced">${drive}<span>Google Drive</span>${icon('check')}</div></div>`,
 `<div id="cloud">${drive}<b>Google Drive</b><div>电子书 / 岛上</div></div><div id="rail"><b></b></div><div id="traveller">${art(0)}</div><div id="syncDone">已同步到书架</div>`,
 `<div id="finale">${disk}<strong>随句 <span>LineCue</span></strong><div class="endlink">${icon('git')} github.com/qmtdlt/LineCue</div></div>`
]
stage.insertAdjacentHTML('afterbegin','<div id="film">'+scenes.map((html,i)=>'<div id="scene'+i+'" class="scene">'+html+'</div>').join('')+'</div>')
const board=$('#film')
const sceneNodes=[...board.children]
const caption=$('#caption')
const act=select(board)
let portrait=false,ratio=1,cc=true
function fitScene(){
 const w=stage.clientWidth,h=stage.clientHeight
 portrait=w/h<.97
 const sw=portrait?600:1100,sh=portrait?920:610
 const reserved=portrait?72:Math.min(h*.24,128)
 ratio=Math.min((w-18)/sw,(h-reserved)/sh,1.5)
 board.classList.toggle('vertical',portrait)
 board.style.width=sw+'px';board.style.height=sh+'px'
 board.style.transform='translate(-50%,-50%) translateY('+(-reserved*.1)+'px) scale('+ratio+')'
}
function move(node,x,y,s=1,rotation=0){
 if(reduced.matches){x=0;y=0;rotation=0;s=1}
 node.style.transform='translate3d('+x+'px,'+y+'px,0) scale('+s+') rotate('+rotation+'deg)'
}
function appear(node,v,x=0,y=26,s=.98){
 opacity(node,v);move(node,(1-v)*x,(1-v)*y,s+(1-s)*v)
}
function choose(n,v){n.style.setProperty('--on',v);n.classList.toggle('chosen',v>.45)}
function renderScene(k,f,t){
 let u=v=>ramp(f,v,Math.min(1,v+.115))
 if(k===0){
  const lead=act('.lead')
  for(let i=0;i<3;i++)appear(lead.children[i],u([-.12,.26,.55][i]),0,22)
 }else if(k===2){
  const el=act('.ident')
  appear(el.children[0],u(0),0,20,.78)
  appear(el.children[1],u(.105))
  appear(el.children[2],u(.36))
 }else if(k===3){
  for(const [i,el] of [...board.querySelectorAll('.pass')].entries()){
   const v=u(.025+i*.197)
   opacity(el,v)
   move(el,(i?1:-1)*(1-v)*170,(1-v)*60,.9+.1*v,(i?1:-1)*(3+6*(1-v)))
   appear(el.children[1],u(.37))
   appear(el.children[2],u(.37))
  }
  appear(act('.synthesis'),u(.635))
  appear(act('.fine'),u(.35))
 }else if(k===4){
  const vertical=portrait
  const v=ramp(f,.055,.26)
  const item=act('#attach')
  move(item,(v-1)*(vertical?244:470),(1-v)*(vertical?290:242),1+.42*(1-v),-9*(1-v))
  appear(act('#upload'),u(.19))
  appear(act('#ask'),u(.275))
  const pick=ramp(f,.545,.58)
  choose(act('.providers span:last-child'),pick)
  appear(act('#listen'),u(.59))
  const rows=act('.tracks').children
  for(const [i,row] of [...rows].entries()){
   const playing=wave(f,.66+i*.085,.69+i*.085,.74+i*.085,.765+i*.085)
   choose(row,Math.max(playing,film.book.options[i]===film.book.voice?u(.885):0))
   row.lastElementChild.style.setProperty('--pct',clamp((f-.65-i*.085)/.089)*100+'%')
  }
  const cursor=act('#pointer')
  const startX=vertical?390:630
  const dstX=vertical?291:320
  const x=startX+(v-1)*(vertical?244:470)+ramp(f,.32,.53)*(dstX-startX)+ramp(f,.58,.68)*(60-dstX)
  const y=104+(vertical?34*ramp(f,.32,.53):0)+(1-v)*(vertical?290:242)+ramp(f,.32,.53)*173+ramp(f,.58,.68)*112+ramp(f,.71,.765)*53+ramp(f,.79,.83)*53-ramp(f,.875,.933)*106
  move(cursor,x,y,1-.22*(wave(f,.52,.55,.56,.59)+wave(f,.919,.94,.95,.97)))
  opacity(cursor,1-u(.957))
 }else if(k===5){
  for(const [i,row] of [...act('.jobs').children].entries()){
   let v=u(.07+i*.155)
   appear(row,v,22,0);appear(row.lastElementChild,u(.19+i*.15),0,0,.5)
  }
  const sync=ramp(f,.57,.877)
  act('#uploadLine b').style.width=100*sync+'%'
  appear(act('.synced'),u(.53))
  appear(act('.synced').lastElementChild,u(.84),0,0,.5)
 }else if(k===6){
  const p=ramp(f,.135,.46)
  appear(act('#cloud'),u(-.09))
  opacity(act('#rail'),wave(f,.056,.16,.475,.595))
  act('#rail b').style.width=p*100+'%'
  const small=act('#traveller')
  opacity(small,wave(f,.083,.155,.37,.47))
  move(small,portrait?0:-250+450*p,portrait?-251+175*p:0,.82+p*.18)
  appear(act('#syncDone'),u(.44))
  const vanish=1-ramp(f,.67,.82)
  opacity(act('#cloud'),vanish);opacity(act('#syncDone'),Math.min(vanish,u(.44)))
 }else if(k===7){
  const finale=act('#finale')
  appear(finale.children[0],u(.01))
  appear(finale.children[1],u(.096))
  appear(finale.children[2],u(.37))
 }
}


const nodes=sceneNodes
const timeInput=$('#scrub input')
timeInput.max=duration
put($('.length'),fmt(Math.ceil(duration)))
put($('#watch span'),fmt(Math.ceil(duration)))
$('#marks').innerHTML=marks.slice(1).map(t=>'<b style="left:'+t/duration*100+'%"></b>').join('')
const book0=q('.b0')
const badge=book0.querySelector('.badge')
let stageIndex=-1
const frames=['开场','随句 · 书架与原文','随句 LineCue','API 赠送额度','选择朗读服务和音色','制作与同步','连接 Google Drive','随句 LineCue']
function draw(t){
 if(!heights.length)return
 const k=Math.max(0,marks.findLastIndex(m=>t>=m))
 const a=marks[k],b=marks[k+1]??duration
 const r=t-a,f=clamp(r/(b-a))
 const dissolve=reduced.matches?1:Math.min(ramp(t,a,a+.28),k===7?1:1-ramp(t,b-.23,b))
 if(stageIndex!==k){
  nodes.forEach((el,i)=>el.hidden=k!==i)
  put($('.legend span'),frames[k])
  put($('.legend small'),k===1?'《岛上》朗读 · Gemini / '+film.book.voice:(k>=4&&k<=6?'流程演示 · 示例数据':film.voice?'AI 配音 · Gemini / '+film.voice:'旁白待选 · 字幕预览'))
  stageIndex=k
 }
 opacity(board,dissolve)
 renderScene(k,f,t)
 const phone=k===1||k===0||k>=6
 opacity(camera,phone?dissolve:0)
 if(phone){
  let scale=cameraScale,x=0,y=0
  const narrow=portrait
  let shelf=false,portion=1,mode=0,position=13.08
  let touch=[0,0,0],oldT=0
  const staticView=reduced.matches
  if(k===1){
   // The source and replay are cut from the same Gemini take.
   position=r<replay?cues[2].startSec+Math.max(0,r-1.1):Math.min(cues[4].startSec-.01,cues[3].startSec+r-replay)
   const openText=1.1+film.book.spans[1][0]-.86
   mode=ramp(r,openText,openText+.44)
   portion=ramp(r,.92,1.42)
   shelf=true
   if(!staticView){
    const zoom=.16*wave(r,1.35,2.12,openText-.76,openText-.07)+.31*wave(r,openText+.46,openText+1.51,replay-2.4,replay-1.37)+.12*wave(r,replay+.32,replay+1.13,b-a-1.4,b-a-.21)
    if(!portrait){scale*=1+zoom;y=cameraScale*zoom*270}
   }
   if(r<1.5)touch=[107,290,wave(r,.54,.85,.94,1.21)]
   else if(r<openText+.54)touch=[64,782,wave(r,openText-.32,openText-.08,openText-.02,openText+.26)]
   else if(r<replay-.65)touch=[228,263+144*ramp(r,replay-1.75,replay-.93),wave(r,replay-1.86,replay-1.75,replay-1.03,replay-.8)]
   else touch=[135,326,wave(r,replay-.42,replay-.18,replay-.05,replay+.26)]
   oldT=r
  }else if(k===6){
   const v=ramp(f,.65,.85)
   x=narrow?0:294*(1-v)*ratio
   y=(narrow?81:0)*(1-v)*ratio
   scale=ratio*((narrow?.74:.625)*(1-v)+v*.698)
   shelf=true
   portion=ramp(f,.745,.825)
   position=Math.max(0,(f-.77)*(b-a))
   touch=[110,285,wave(f,.665,.72,.755,.79)]
  }else{
   const up=k===0?1:0
   scale=ratio*(narrow?.721:.653)*(1+(staticView?0:.042*f))
   x=(narrow?0:up?339:324)*ratio
   y=(narrow?120:0)*ratio
   position=k===0?10.3+r:chapter.subsections[1].startSec+r*.98
   if(k===7)mode=ramp(f,.33,.44)
   oldT=16
  }
  trans(camera,x,y,scale)
  opacity(camera,dissolve)
  const color=portion>.92?'white':'#111'
  q('.status').style.color=q('.home').style.color=color
  trans(q('.playing'),0,846*(1-portion))
  q('.shelf').style.visibility=shelf?'visible':'hidden'
  trans(q('.books'),0,-315)
  q('.mini').hidden=true
  opacity(q('.sheet'),0);opacity(q('.dim'),0)
  if(k===6){
   const arrived=ramp(f,.335,.49)
   opacity(book0,arrived)
   book0.style.setProperty('--ring',wave(f,.435,.48,.62,.68))
   trans(book0,0,(1-arrived)*17,.86+.14*arrived)
   const active=f<.405
   put(q('.shelfhead small'),active?'正在刷新…':'电子书 · 6 本书')
   q('.shelfhead i').style.transform='rotate('+(active&&!staticView?r*240:0)+'deg)'
  }else{
   opacity(book0,1);trans(book0,0,0);book0.style.setProperty('--ring',0)
   put(q('.shelfhead small'),'电子书 · 6 本书')
   q('.shelfhead i').style.transform='none'
  }
  const idx=track(q,position)
  opacity(q('.transcript'),mode);opacity(q('.face'),1-mode)
  if(mode>0)turn(oldT,idx,position)
  const btn=q('.mode')
  if(btn.classList.contains('selected')!==(mode>.5)){
   btn.classList.toggle('selected',mode>.5)
   btn.innerHTML=mode>.5?icon('book')+'封面':icon('text')+'原文'
  }
  trans(q('.tap'),touch[0],touch[1],1.35-.57*touch[2]);opacity(q('.tap'),touch[2])
 }
 const sub=subtitles.findLast(([time])=>time<=t)
 put(caption,cc&&k>2&&sub?sub[1]:'')
 timeInput.value=t
 $('#marks').style.setProperty('--pct',t/duration*100+'%')
 put($('#time'),fmt(t))
}
$('#cc').onclick=()=>{
 cc=!cc;$('#cc').setAttribute('aria-pressed',cc);$('#cc').setAttribute('aria-label',cc?'隐藏字幕':'显示字幕');draw(clock.currentTime)
}

function button(name,glyph,label){
 const b=$(name)
 b.innerHTML=icon(glyph);b.title=label;b.setAttribute('aria-label',label)
}
button('#skip','next','下一镜')
button('#volume','volume','静音')
button('#expand','expand','全屏')
button('#toggle','play','播放')
const clock=createStoryClock({duration:duration,audio,render:draw,onState(state){
 const live=state==='playing'||state==='starting'
 if(state==='ended'){
  button('#toggle','replay','重播')
  if(audio.currentTime>=duration-.02 && viewer.open)finishDemo()
 }
 else button('#toggle',live?'pause':'play',live?'暂停':'播放')
 if(state==='error')$('#alert').textContent='音频加载失败，请重新打开预览。'
}})
function play(){
 $('#alert').textContent=''
 clock.play().catch(()=>$('#alert').textContent='请点播放重新开始')
}
function openDemo(){
 viewer.showModal()
 if(!reduced.matches)viewer.animate([{opacity:0},{opacity:1}],{duration:300})

 measure()
 clock.seek(0)
 play()
}
async function finishDemo(){
 const fade=viewer.animate([{opacity:1},{opacity:0}],{duration:reduced.matches?0:420})
 await fade.finished
 if(clock.state!=='ended'||!viewer.open)return
 closeDemo()
 $('#about').scrollIntoView({behavior:'instant'})
}
function closeDemo(){
 clock.pause()
 if(document.fullscreenElement)document.exitFullscreen().catch(()=>{})
 viewer.close()
}
function toggle(){if(['playing','starting'].includes(clock.state))clock.pause();else play()}
$('#again').onclick=$('#watch').onclick=$('#poster').onclick=openDemo
$('#close').onclick=closeDemo
viewer.oncancel=e=>{e.preventDefault();closeDemo()}
$('#toggle').onclick=stage.onclick=toggle
$('#volume').onclick=()=>{
 audio.muted=!audio.muted
 button('#volume',audio.muted?'mute':'volume',audio.muted?'开启声音':'静音')
}
$('#scrub input').oninput=e=>clock.seek(+e.target.value)
$('#skip').onclick=()=>clock.seek(marks.find(t=>t>clock.currentTime+.05)??duration)
if(!document.fullscreenEnabled)$('#expand').hidden=true
$('#expand').onclick=async()=>{
 try{
  if(document.fullscreenElement)await document.exitFullscreen()
  else await document.documentElement.requestFullscreen()
 }catch{$('#expand').style.display='none'}
}
document.addEventListener('fullscreenchange',()=>button('#expand',document.fullscreenElement?'shrink':'expand',document.fullscreenElement?'退出全屏':'全屏'))
document.addEventListener('keydown',e=>{
 if(!viewer.open||e.metaKey||e.altKey||e.ctrlKey)return
 let t=clock.currentTime
 switch(e.code){
  case 'Space':toggle();break
  case 'ArrowRight':clock.seek(t+5);break
  case 'ArrowLeft':clock.seek(t-5);break
  case 'KeyM':$('#volume').click();break
  case 'KeyF':$('#expand').click();break
  case 'Home':clock.seek(0);break
  case 'End':clock.seek(duration);break
  default:return
 }
 e.preventDefault()
})
function resized(){measure();if(viewer.open)draw(clock.currentTime)}
new ResizeObserver(resized).observe(stage)
new ResizeObserver(resized).observe($('#poster'))
document.addEventListener('visibilitychange',()=>{if(document.hidden)clock.pause()})
window.addEventListener('pagehide',e=>{if(e.persisted)clock.pause();else clock.destroy()})
measure()

/* Logo attribution
MIT License

Copyright (c) 2023 LobeHub

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

*/
