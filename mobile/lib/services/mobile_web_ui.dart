/// Compact, offline, responsive Web UI served by LanBeam Mobile Host Mode
/// so any iPhone, Android phone, or PC browser can join via QR without installing an app.
const String mobileHostWebUiHtml = r'''<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>LanBeam — Mobile AirDrop</title>
<style>
:root{--bg:#F5F6F3;--card:#FFF;--sub:#EFEFEB;--bd:#E4E5DF;--ink:#16181D;--mut:#606570;--ac:#2353C4;--ac-s:#EAF0FC;--ok:#15803D;--err:#C92A2A}
@media(prefers-color-scheme:dark){:root{--bg:#101216;--card:#171A20;--sub:#20242C;--bd:#282C36;--ink:#EEF1F6;--mut:#9198A8;--ac:#6090F0;--ac-s:rgba(96,144,240,.14);--ok:#34D399;--err:#E05252}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;font-size:15px;line-height:1.45}
.wrap{max-width:720px;margin:0 auto;padding:14px 14px 44px}
.hdr{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:12px 16px;background:var(--card);border:1px solid var(--bd);border-radius:14px;margin-bottom:14px}
.brand{display:flex;align-items:center;gap:10px}.logo{width:34px;height:34px;border-radius:9px;background:linear-gradient(155deg,#275AD0,#173A8C);color:#fff;display:flex;align-items:center;justify-content:center;flex-shrink:0}
.title{margin:0;font-size:16px;font-weight:700;letter-spacing:-.02em}.sub{margin:0;font-size:12px;color:var(--mut)}
.dot{display:inline-block;width:8px;height:8px;border-radius:50%;background:var(--mut);margin-right:5px}.dot.on{background:var(--ok)}
.card{background:var(--card);border:1px solid var(--bd);border-radius:14px;padding:14px;margin-bottom:14px}
.sec-h{display:flex;align-items:center;justify-content:space-between;margin-bottom:10px;font-weight:700;font-size:15px}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;height:40px;padding:0 16px;border-radius:10px;border:1px solid var(--bd);background:var(--sub);color:var(--ink);font:600 14px inherit;cursor:pointer;text-decoration:none}
.btn.pri{background:var(--ac);border-color:var(--ac);color:#fff}.btn.sm{height:32px;padding:0 11px;font-size:13px}.btn.err{color:var(--err)}
.drop{border:1.5px dashed var(--bd);border-radius:12px;background:var(--sub);padding:18px;text-align:center;cursor:pointer}
.drop.over{border-color:var(--ac);background:var(--ac-s)}
.q-item{margin-top:10px;padding:9px 11px;border-radius:10px;background:var(--sub);border:1px solid var(--bd);font-size:13px}
.q-top{display:flex;justify-content:space-between;gap:8px;margin-bottom:6px}
.bar{height:5px;background:var(--bd);border-radius:99px;overflow:hidden}.fill{height:100%;width:0;background:var(--ac);transition:width .1s linear}
.row{display:flex;align-items:center;gap:11px;padding:10px 0;border-bottom:1px solid var(--bd)}.row:last-child{border-bottom:0}
.thumb{width:44px;height:44px;border-radius:9px;object-fit:cover;background:var(--sub);border:1px solid var(--bd);flex-shrink:0}
.badge{width:44px;height:44px;border-radius:9px;background:var(--ac-s);color:var(--ac);display:flex;align-items:center;justify-content:center;font-weight:700;font-size:12px;flex-shrink:0}
.info{flex:1;min-width:0}.name{font-weight:600;font-size:14px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.meta{font-size:12px;color:var(--mut)}
.acts{display:flex;gap:6px;flex-shrink:0}
textarea,input{width:100%;padding:10px 12px;border-radius:10px;border:1px solid var(--bd);background:var(--sub);color:var(--ink);font:14px inherit}
.txt-card{padding:11px;border-radius:10px;border:1px solid var(--bd);background:var(--sub);margin-top:9px}
.txt-body{margin:0 0 8px;white-space:pre-wrap;word-break:break-word;font-size:14px}
.txt-body a{color:var(--ac)}
.txt-ft{display:flex;justify-content:space-between;align-items:center;font-size:12px;color:var(--mut)}
.hidden{display:none!important}
.pin-box{max-width:340px;margin:60px auto;text-align:center}
.toast{position:fixed;left:50%;bottom:18px;transform:translateX(-50%);background:var(--ink);color:var(--card);padding:9px 16px;border-radius:99px;font-size:13px;font-weight:600;z-index:99}
.toast.err{background:var(--err);color:#fff}
</style>
</head>
<body>
<div class="wrap">
  <section id="pin-gate" class="card pin-box hidden">
    <h2 style="margin:0 0 6px">LanBeam PIN</h2>
    <p id="pin-sub" class="sub" style="margin-bottom:14px">Nhập mã PIN hiển thị trên điện thoại phát Wi-Fi.</p>
    <form id="pin-form">
      <input id="pin-in" type="password" inputmode="numeric" placeholder="••••" required style="text-align:center;font-size:20px;letter-spacing:4px;margin-bottom:10px">
      <button class="btn pri" style="width:100%" type="submit">Mở khóa / Unlock</button>
    </form>
    <p id="pin-err" style="color:var(--err);font-size:13px;margin:8px 0 0"></p>
  </section>

  <div id="app" class="hidden">
    <header class="hdr">
      <div class="brand">
        <div class="logo" aria-hidden="true"><svg viewBox="0 0 32 32" width="24" height="24" fill="none" stroke="#fff" stroke-linecap="round" stroke-linejoin="round"><g transform="rotate(-45 16 16)"><path d="M7.5 11.2a9.8 9.8 0 0 1 17 0" stroke-opacity=".4" stroke-width="1.8"/><path d="M24.5 20.8a9.8 9.8 0 0 1-17 0" stroke-opacity=".4" stroke-width="1.8"/><path d="M10.2 13.2h11.2m-3-2.6 3.2 2.6-3.2 2.6" stroke-width="2.2"/><path d="M21.8 18.8H10.6m3-2.6-3.2 2.6 3.2 2.6" stroke-width="2.2"/></g></svg></div>
        <div>
          <h1 class="title">LanBeam</h1>
          <p class="sub"><span id="dot" class="dot"></span><span id="host">Mobile Host</span></p>
        </div>
      </div>
      <button id="lang-btn" class="btn sm" type="button">VI</button>
    </header>

    <section id="ro-bar" class="card hidden" style="color:#B45309;font-size:13px;font-weight:600">Chế độ chỉ đọc / Read-only mode</section>

    <section id="up-card" class="card">
      <div id="drop" class="drop">
        <input id="fi" type="file" multiple class="hidden">
        <div style="font-weight:600;margin-bottom:4px" id="drop-t">Chọn ảnh, video hoặc tệp để gửi sang điện thoại này</div>
        <div class="sub" style="margin-bottom:12px" id="drop-s">Truyền trực tiếp qua Wi-Fi nội bộ — không giảm chất lượng</div>
        <button id="pick-btn" class="btn pri" type="button">Chọn tệp</button>
      </div>
      <div id="q"></div>
    </section>

    <section class="card">
      <div class="sec-h"><span id="f-title">Tệp đã chia sẻ</span><span id="f-cnt" class="sub">0</span></div>
      <div id="f-list"></div>
      <div id="f-empty" class="sub" style="text-align:center;padding:18px 0">Chưa có tệp nào.</div>
    </section>

    <section class="card">
      <div class="sec-h"><span id="t-title">Văn bản & Liên kết</span><span id="t-cnt" class="sub">0</span></div>
      <form id="t-form" style="margin-bottom:8px">
        <textarea id="t-in" rows="2" placeholder="Dán link, ghi chú hoặc mã OTP..."></textarea>
        <div style="display:flex;justify-content:flex-end;margin-top:8px">
          <button class="btn pri sm" type="submit" id="t-send">Gửi ngay</button>
        </div>
      </form>
      <div id="t-list"></div>
    </section>
  </div>
</div>
<div id="toast" class="toast hidden"></div>
<script>
(()=>{
const $=id=>document.getElementById(id);
let lang=localStorage.getItem('lb_lang')||(navigator.language?.toLowerCase().startsWith('vi')?'vi':'en');
let info=null,files=[],texts=[],es=null,activeUp=0,upQueue=[];
const T={
  vi:{dropT:'Chọn ảnh, video hoặc tệp để gửi sang điện thoại này',dropS:'Truyền trực tiếp qua Wi-Fi nội bộ — không giảm chất lượng',pick:'Chọn tệp',fTitle:'Tệp đã chia sẻ',fEmpty:'Chưa có tệp nào.',tTitle:'Văn bản & Liên kết',tPh:'Dán link, ghi chú hoặc mã OTP...',tSend:'Gửi ngay',dl:'Tải',del:'Xóa',cp:'Chép',cpd:'Đã chép!',delOk:'Xóa tệp này khỏi phiên chia sẻ?',pinKick:'Mã PIN vừa thay đổi. Vui lòng nhập lại.',upDone:'Đã gửi xong',upFail:'Gửi thất bại',upQ:'Đang chờ...'},
  en:{dropT:'Select photos, videos, or files to send to this phone',dropS:'Direct local Wi-Fi transfer — full original quality',pick:'Choose Files',fTitle:'Shared Files',fEmpty:'No shared files yet.',tTitle:'Quick Text & Links',tPh:'Paste a URL, note, or OTP...',tSend:'Send',dl:'Save',del:'Delete',cp:'Copy',cpd:'Copied!',delOk:'Remove this file from the session?',pinKick:'Host PIN changed. Please re-enter PIN.',upDone:'Sent',upFail:'Upload failed',upQ:'Queued...'}
};
const t=k=>(T[lang]||T.vi)[k]||k;
function applyLang(){$('lang-btn').textContent=lang.toUpperCase();$('drop-t').textContent=t('dropT');$('drop-s').textContent=t('dropS');$('pick-btn').textContent=t('pick');$('f-title').textContent=t('fTitle');$('f-empty').textContent=t('fEmpty');$('t-title').textContent=t('tTitle');$('t-in').placeholder=t('tPh');$('t-send').textContent=t('tSend');renderFiles();renderTexts();}
let toastTimer=null;
function toast(m,err){const el=$('toast');el.textContent=m;el.className='toast'+(err?' err':'');clearTimeout(toastTimer);toastTimer=setTimeout(()=>el.classList.add('hidden'),2600);}
function fmtB(b){const u=['B','KB','MB','GB'];let v=b||0,i=0;while(v>=1024&&i<u.length-1){v/=1024;i++}return i?v.toFixed(1)+' '+u[i]:v+' B';}
async function api(u,opt={}){const r=await fetch(u,{credentials:'same-origin',...opt,headers:{...(opt.body&&typeof opt.body==='string'?{'Content-Type':'application/json'}:{}),...(opt.headers||{})}});const d=await r.json().catch(()=>({}));if(!r.ok){const e=new Error(d.error||'HTTP '+r.status);e.status=r.status;throw e;}return d;}
function applyRO(ro){$('ro-bar').classList.toggle('hidden',!ro);$('up-card').classList.toggle('hidden',ro);$('t-form').classList.toggle('hidden',ro);}
function renderFiles(){
  $('f-cnt').textContent=String(files.length);
  const el=$('f-list');el.innerHTML='';$('f-empty').classList.toggle('hidden',files.length>0);
  const ro=Boolean(info&&info.read_only);
  files.forEach(f=>{
    const row=document.createElement('div');row.className='row';
    let vis;
    if(f.category==='image'){vis=document.createElement('img');vis.className='thumb';vis.src='/api/files/'+encodeURIComponent(f.id)+'/preview';vis.loading='lazy';}
    else{vis=document.createElement('div');vis.className='badge';vis.textContent=(f.category||'FILE').slice(0,4).toUpperCase();}
    const inf=document.createElement('div');inf.className='info';
    const nm=document.createElement('div');nm.className='name';nm.textContent=f.name;
    const mt=document.createElement('div');mt.className='meta';mt.textContent=fmtB(f.size)+' · '+(f.sender||'');
    inf.append(nm,mt);
    const acts=document.createElement('div');acts.className='acts';
    const dl=document.createElement('a');dl.className='btn sm pri';dl.href='/api/files/'+encodeURIComponent(f.id)+'/download';dl.download=f.name;dl.textContent=t('dl');acts.appendChild(dl);
    if(!ro){const del=document.createElement('button');del.className='btn sm err';del.type='button';del.textContent=t('del');del.onclick=async()=>{if(!confirm(t('delOk')))return;try{await api('/api/files/'+encodeURIComponent(f.id),{method:'DELETE'});files=files.filter(x=>x.id!==f.id);renderFiles();}catch(e){toast(e.message,1)}};acts.appendChild(del);}
    row.append(vis,inf,acts);el.appendChild(row);
  });
}
function renderTexts(){
  $('t-cnt').textContent=String(texts.length);
  const el=$('t-list');el.innerHTML='';
  texts.forEach(item=>{
    const c=document.createElement('div');c.className='txt-card';
    const p=document.createElement('p');p.className='txt-body';
    const re=/(https?:\/\/[^\s<]+)/g;let li=0,m;
    while((m=re.exec(item.content))!==null){if(m.index>li)p.appendChild(document.createTextNode(item.content.slice(li,m.index)));const a=document.createElement('a');a.href=m[0];a.target='_blank';a.rel='noopener noreferrer';a.textContent=m[0];p.appendChild(a);li=m.index+m[0].length;}
    if(li<item.content.length)p.appendChild(document.createTextNode(item.content.slice(li)));
    const ft=document.createElement('div');ft.className='txt-ft';
    const sp=document.createElement('span');sp.textContent=item.sender||'';
    const cp=document.createElement('button');cp.className='btn sm';cp.type='button';cp.textContent=t('cp');
    cp.onclick=async()=>{try{if(navigator.clipboard&&window.isSecureContext){await navigator.clipboard.writeText(item.content);}else{const ta=document.createElement('textarea');ta.value=item.content;ta.style.position='fixed';ta.style.top='-9999px';document.body.appendChild(ta);ta.select();document.execCommand('copy');ta.remove();}toast(t('cpd'));}catch{}};
    ft.append(sp,cp);c.append(p,ft);el.appendChild(c);
  });
}
function drain(){while(activeUp<3&&upQueue.length){const tk=upQueue.shift();if(tk&&!tk.c){activeUp++;tk.go();}}}
function uploadFiles(list){
  if(!list||!list.length||(info&&info.read_only))return;
  Array.from(list).forEach(file=>{
    const box=document.createElement('div');box.className='q-item';
    box.innerHTML='<div class="q-top"><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:600"></span><span class="sub"></span></div><div class="bar"><div class="fill"></div></div>';
    box.querySelector('span').textContent=file.name;
    const st=box.querySelector('.sub'),fl=box.querySelector('.fill');st.textContent=t('upQ');
    $('q').prepend(box);
    const tk={c:false,go(){
      const t0=performance.now(),x=new XMLHttpRequest();
      x.open('POST','/api/upload');x.withCredentials=true;
      x.setRequestHeader('Content-Type',file.type||'application/octet-stream');
      x.setRequestHeader('X-Filename',encodeURIComponent(file.name));
      x.upload.onprogress=e=>{if(!e.lengthComputable)return;const pct=Math.min(100,Math.round(e.loaded*100/e.total));fl.style.width=pct+'%';const sp=e.loaded/Math.max(.1,(performance.now()-t0)/1000);st.textContent=pct+'% · '+fmtB(sp)+'/s';};
      const done=()=>{activeUp=Math.max(0,activeUp-1);drain();};
      x.onload=()=>{done();if(x.status>=200&&x.status<300){fl.style.width='100%';fl.style.background='var(--ok)';st.textContent=t('upDone');try{const r=JSON.parse(x.responseText);if(r.file&&!files.some(f=>f.id===r.file.id)){files.unshift(r.file);renderFiles();}}catch{}setTimeout(()=>box.remove(),2000);}else{fl.style.background='var(--err)';st.textContent=t('upFail');}};
      x.onerror=()=>{done();fl.style.background='var(--err)';st.textContent=t('upFail');};
      x.send(file);
    }};
    upQueue.push(tk);
  });
  drain();
}
function connectSSE(){
  if(es)es.close();
  es=new EventSource('/api/events');
  es.addEventListener('connected',()=>$('dot').classList.add('on'));
  es.addEventListener('auth_changed',()=>{es.close();$('app').classList.add('hidden');$('pin-gate').classList.remove('hidden');$('pin-err').textContent=t('pinKick');});
  es.addEventListener('settings_updated',e=>{try{const d=JSON.parse(e.data);if(info&&typeof d.read_only==='boolean'){info.read_only=d.read_only;applyRO(d.read_only);renderFiles();}}catch{}});
  es.addEventListener('file_added',e=>{try{const f=JSON.parse(e.data);if(!files.some(x=>x.id===f.id)){files.unshift(f);renderFiles();}}catch{}});
  es.addEventListener('file_deleted',e=>{try{const {id}=JSON.parse(e.data);files=files.filter(x=>x.id!==id);renderFiles();}catch{}});
  es.addEventListener('text_added',e=>{try{const x=JSON.parse(e.data);if(!texts.some(i=>i.id===x.id)){texts.unshift(x);renderTexts();}}catch{}});
  es.addEventListener('text_deleted',e=>{try{const {id}=JSON.parse(e.data);texts=texts.filter(x=>x.id!==id);renderTexts();}catch{}});
  es.addEventListener('texts_cleared',()=>{texts=[];renderTexts();});
  es.onerror=()=>$('dot').classList.remove('on');
}
async function boot(){
  applyLang();
  info=await api('/api/info');
  $('host').textContent=info.host_name||'LanBeam Phone';
  if(info.pin_required&&!info.authenticated){$('app').classList.add('hidden');$('pin-gate').classList.remove('hidden');$('pin-in').focus();return;}
  $('pin-gate').classList.add('hidden');$('app').classList.remove('hidden');
  applyRO(Boolean(info.read_only));
  const [fr,tr]=await Promise.all([api('/api/files'),api('/api/texts')]);
  files=fr.files||[];texts=tr.texts||[];renderFiles();renderTexts();connectSSE();
}
$('lang-btn').onclick=()=>{lang=lang==='vi'?'en':'vi';localStorage.setItem('lb_lang',lang);applyLang();};
$('pick-btn').onclick=e=>{e.stopPropagation();$('fi').click();};
$('drop').onclick=()=>$('fi').click();
$('fi').onchange=()=>{if($('fi').files.length){uploadFiles($('fi').files);$('fi').value='';}};
$('drop').ondragover=e=>{e.preventDefault();$('drop').classList.add('over');};
$('drop').ondragleave=()=>$('drop').classList.remove('over');
$('drop').ondrop=e=>{e.preventDefault();$('drop').classList.remove('over');if(e.dataTransfer.files.length)uploadFiles(e.dataTransfer.files);};
$('pin-form').onsubmit=async e=>{e.preventDefault();$('pin-err').textContent='';try{await api('/api/auth',{method:'POST',body:JSON.stringify({pin:$('pin-in').value})});$('pin-in').value='';await boot();}catch(err){$('pin-err').textContent=err.message;}};
$('t-form').onsubmit=async e=>{e.preventDefault();const v=$('t-in').value.trim();if(!v)return;try{const r=await api('/api/texts',{method:'POST',body:JSON.stringify({content:v})});$('t-in').value='';if(r.text&&!texts.some(x=>x.id===r.text.id)){texts.unshift(r.text);renderTexts();}}catch(err){toast(err.message,1);}};
boot().catch(e=>toast(e.message,1));
})();
</script>
</body>
</html>''';
