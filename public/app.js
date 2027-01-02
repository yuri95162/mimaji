'use strict';
const root = $('#shell'),
  sheet = $('#sheet'),
  mobile = matchMedia(
    '(max-width:760px), (max-width:1024px) and (max-height:560px) and (pointer:coarse)',
  ),
  preview = location.protocol === 'file:';
let db = null,
  key = null,
  salt = '',
  etag = '',
  demo = false,
  mode = 'all',
  selected = '',
  q = '',
  ordering = 'new',
  opened = false,
  sync = '已同步',
  busy = false,
  epoch = 0,
  last = now(), lastTick = performance.now(),
  dirty = false,
  modalFn,
  failed = null,
  toastTimer,
  refreshing = false;
// Include sleep even on browsers that suspend performance.now().
const idleFor = () => Math.max(now()-last, performance.now()-lastTick);
function noteActivity(){last=now();lastTick=performance.now()}
let eventLog = [];
try {
  const saved = JSON.parse(localStorage.getItem('mimaji-event-log') || '[]');
  if (Array.isArray(saved)) eventLog=saved.filter(x=>x && typeof x.type==='string').slice(0,300);
} catch {}
function logEvent(type, result = '成功') {
  eventLog.unshift({ time: new Date().toISOString(), type, result });
  eventLog = eventLog.slice(0, 300);
  try { localStorage.setItem('mimaji-event-log', JSON.stringify(eventLog)); } catch {}
}
async function showEventLog() {
  const device=eventLog.map(x=>info(new Date(x.time).toLocaleString('zh-CN')+' · '+x.type+' · '+x.result)).join('');
  modal('活动日志','<h3>NAS 收件 · 北京时间</h3><div id="archiveLog">正在加载…</div><h3>本机操作及登录</h3>'+
    (device||info('暂无记录')),action('close','关闭','secondary')+action('clearLog','清空本机日志','danger'));
  const list=$('#archiveLog');
  if(demo){list.textContent='演示库不连接收件服务';return;}
  try{
    const lines=await (await request('inbox/log')).json();
    if(list.isConnected)list.innerHTML=lines.map(x=>info(String(x))).join('')||info('暂无收件日志');
  }catch{list.textContent='暂时无法读取，请检查连接及 NAS 版本';}
}
const I = (name, size = 19) =>
  `<svg class="ico" aria-hidden="true" viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${icons[name] || icons.KeyRound}</svg>`;
const btn = (a, icon, title, style = 'ib', v = '', txt = '') =>
  `<button type="button" data-a="${a}" data-v="${esc(v)}" title="${esc(title)}" aria-label="${esc(title)}" class="${style}">${icon ? I(icon) : ''}${txt ? '<span>' + esc(txt) + '</span>' : ''}</button>`;
const action = (a, t, cls = 'primary', icon = '', v = '') => btn(a, icon, t, cls, v, t);
let maskOverride=null;
const isHidden=()=>maskOverride ?? db.privacy;
const privacyButton = () =>
  btn('togglePrivacy', isHidden() ? 'Eye' : 'EyeOff', isHidden() ? '显示全部' : '隐藏全部', 'ib privacy-toggle');
const recent = new Map();
const mark = `<img class="mark" src="logo.svg" alt="">`;
const label = (r) => r.platform || r.name || '未命名';
const recordTitle = r => isHidden() ? (r.platform && r.platform!==r.user && !r.platform.includes('@') ? r.platform : r.kind || '账号') :
  [...new Set([r.platform,r.name].filter(Boolean))].join(' · ') || '未命名';
const sub = r => r.user || r.group || r.kind;
const date = (t) =>
  t ? new Date(t).toLocaleDateString('zh-CN', { year: 'numeric', month: 'long', day: 'numeric' }) : '';
const cur = () => db?.rows.find((r) => r.uid === selected);
const legacyInfoCount = () =>
  db?.rows.filter(
    (r) =>
      String(r.legacyRaw ?? '').trim() ||
      r.refs?.some((x) => String(x?.value ?? '').trim()),
  ).length ?? 0;
const palette = {
  github: '#20232c',
  apple: '#16181f',
  notion: '#20232c',
  figma: '#202124',
  netflix: '#141414',
  spotify: '#15bb67',
  vercel: '#141414',
  discord: '#5865f2',
  docker: '#1389f6',
  cloudflare: '#ff902b',
  openai: '#13a584',
  steam: '#254579',
  icloud: '#2089ff',
  telegram: '#289de3',
  instagram: '#eb4f7d',
  wechat: '#18bf60',
  youtube: '#fb1924',
  gmail: '#e94235',
  facebook: '#1877f2',
  bilibili: '#f57499',
  x: '#101010',
};
function tile(r) {
  const k = identify(r);
  const meta = catalog[k];
  let bg =
    palette[k] ||
    meta?.[1] ||
    ['#5580fa', '#8e68ec', '#1cb1a5', '#f88a57', '#4995e7'][label(r).codePointAt(0) % 5] ||
    '#4091fb';
  let js = meta
    ? '<svg viewBox="0 0 24 24">' +
      (Array.isArray(meta[2])
        ? meta[2]
            .map(([fill, d]) => '<path fill="' + fill + '" fill-rule="evenodd" d="' + d + '"/>')
            .join('')
        : '<path fill="currentColor" d="' + meta[2] + '"/>') +
      '</svg>'
    : esc(Array.from(label(r))[0].toUpperCase());
  if (meta?.[3])
    js =
      '<svg viewBox="0 0 24 24" aria-hidden="true"><text x="12" y="19" text-anchor="middle" fill="white" font-family="sans-serif" font-size="' +
      (meta[3].length === 3 ? 12 : meta[3].length === 2 ? 15 : 20) +
      '" font-weight="700">' +
      esc(meta[3]) +
      '</text></svg>';
  if (Object.hasOwn(bankIcons,k)||Object.hasOwn(serviceIcons,k)) {
    bg='white';
    js='<img alt="" width="100%" height="100%" src="data:image/png;base64,'+(bankIcons[k]||serviceIcons[k])+'">';
  }
  if (!meta && r.kind === '生成的密码') {
    bg = '#8152ec';
    js = I('Dices', 24);
  }
  if (k === 'google') {
    bg = 'white';
    js =
      '<svg viewBox="0 0 24 24"><path fill="#4285f4" d="M22.6 12.25q0-1.1-.21-2.25H12v4.26h5.94a5.1 5.1 0 0 1-2.2 3.34v2.76h3.56q3.3-3 3.3-8.11"/><path fill="#34a853" d="M12 23q4.4 0 7.3-2.64l-3.56-2.76q-1.49 1.02-3.74 1.02a6.6 6.6 0 0 1-6.16-4.56H2.16v2.84A11 11 0 0 0 12 23"/><path fill="#fbbc05" d="M5.84 14.06a6.6 6.6 0 0 1 0-4.12V7.1H2.16a11 11 0 0 0 0 9.8z"/><path fill="#ea4335" d="M12 5.38q2.6 0 4.21 1.64l3.15-3.15A10.6 10.6 0 0 0 12 1a11 11 0 0 0-9.84 6.1l3.68 2.84A6.6 6.6 0 0 1 12 5.38"/></svg>';
  }
  if (k === 'figma')
    js =
      '<svg viewBox="0 0 24 24"><path fill="#f24e1e" d="M12 0H8a4 4 0 000 8h4z"/><path fill="#ff7262" d="M12 0h4a4 4 0 010 8h-4z"/><path fill="#a259ff" d="M12 8H8a4 4 0 000 8h4z"/><circle fill="#1abcfe" cx="16" cy="12" r="4"/><path fill="#0acf83" d="M12 16H8a4 4 0 104 4z"/></svg>';
  if (k === 'notion') bg = 'white';
  if (!k && label(r).toLowerCase().includes('nas')) js = I('HardDrive', 26);
  return `<span class="tile" style="--bg:${bg};color:${k === 'netflix' ? '#ed1023' : bg === 'white' ? '#17181b' : 'white'}">${js}</span>`;
}
function toast(msg) {
  let t = $('#notice');
  (sheet.open ? sheet : document.body).append(t);
  t.textContent = msg;
  t.className = 'show';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    t.className = '';
    t.textContent = '';
  }, 2700);
}
function dismiss(force = false) {
  if (!force && dirty && !confirm('放弃尚未保存的编辑？')) return false;
  stopMail();
  dirty = false;
  resetDrag();
  editorSource = null;
  document.body.append($('#notice'));
  if (!force && layers.length) {
    const prev = layers.pop();
    sheet.replaceChildren(...prev.nodes);
    modalFn = prev.fn;
    sheet.querySelector('.formbody').scrollTop = prev.y;
    sheet.querySelector('header button')?.focus({ preventScroll: true });
    return true;
  }
  layers.length = 0;
  sheet.close();
  sheet.replaceChildren();
  modalFn = null;
  queueMicrotask(syncBack);
  queueMicrotask(resumeMail);
  return true;
}
function modal(title, body, footer = '', fn = null) {
  stopMail();
  const nested = mobile.matches && sheet.open && !failed && !dirty;
  if (nested) {
    resetDrag();
    document.body.append($('#notice'));
    layers.push({
      nodes: [...sheet.childNodes],
      fn: modalFn,
      y: sheet.querySelector('.formbody').scrollTop,
    });
  } else dismiss(true);
  modalFn = fn;
  const back = nested ? btn('close', 'ChevronLeft', '返回上一步', 'ib sheetUp') : '';
  sheet.innerHTML =
    '<header>' +
    back +
    '<h2>' +
    esc(title) +
    '</h2>' +
    btn(nested ? 'dismissAll' : 'close', 'X', '关闭') +
    '</header><div class="formbody">' +
    body +
    '</div><div class="error" role="alert"></div>' +
    (footer ? '<footer>' + footer + '</footer>' : '');
  if (!sheet.open) sheet.showModal();
  else sheet.querySelector('header button')?.focus({ preventScroll: true });
  sheet.querySelector('.formbody').scrollTop = 0;
  syncBack();
}
sheet.oncancel = (e) => {
  e.preventDefault();
  if (!busy) dismiss();
};
const info = (s) => `<p class="hint">${esc(s)}</p>`;
const input = (id, title, value = '', placeholder = '', type = 'text', extra = '') =>
  `<label class="input"><span>${esc(title)}</span><div><input autocomplete="off" autocorrect="off" autocapitalize="off" type="${type}" id="${id}" value="${esc(value)}" placeholder="${esc(placeholder)}">${type === 'password' ? btn('see', 'Eye', '显示或隐藏', 'ib', id) : ''}${extra}</div></label>`;
const val = (k) => $('#' + k).value;
const select = (k, title, arr, v) =>
  `<label class="input"><span>${esc(title)}</span><div><select id="${k}">${arr.map(([id, t]) => `<option value="${esc(id)}" ${id == v ? 'selected' : ''}>${esc(t)}</option>`).join('')}</select></div></label>`;
async function vaultVersion(body) {
  const digest = await crypto.subtle.digest('SHA-256',new TextEncoder().encode(body));
  return '"' + Array.from(new Uint8Array(digest), b=>b.toString(16).padStart(2,'0')).join('') + '"';
}
async function request(path = 'vault', method = 'GET', body, headers = {}, signal) {
  let res;
  if(/^(inbox|mailcode|mail-grant)(?:[/?]|$)/.test(path)){
    need(db&&key&&!demo,'请先解锁密码库');
    if(/^[0-9a-f]{64}$/.test(db.mailGrant))headers={...headers,'X-Mimaji-Mail':db.mailGrant};
  }
  try {
    const binding=localStorage.getItem('mimaji.web.v1');
    if(binding)headers={...headers,'X-Mimaji-Web':binding};
    res = await fetch('/api/' + path, {
      method,
      body,
      headers: { 'X-Mimaji': '1', ...headers },
      cache: 'no-store', redirect: 'error',
      signal: signal || AbortSignal.timeout(path==='nutstore'?37000:18000),
    });
  } catch {
    throw Error('无法连接 NAS，请检查网络后重试');
  }
  if (path==='vault' && method==='PUT' && (res.ok || res.status===304)) {
    if (res.status!==204 || res.headers.get('ETag')!==await vaultVersion(body))
      throw Error('未能确认保存结果，请核查密码库');
  }
  if (!res.ok && res.status !== 304)
    throw Object.assign(
      Error(
        {
          401: '设备未连接或授权已过期',
          403: /^(inbox|mailcode)/.test(path) ? '邮件授权未配置或已变更，请在设置中核对邮件访问保护并同步密码库' : '连接被拒绝，请刷新页面再试',
          409: '邮件已绑定其他授权，请同步密码库或检查 NAS 配置',
          503: path==='mail-grant'?'无法读写邮件授权，请检查 NAS 数据卷及手动配置':'服务暂不可用',
          412: '另一台设备已修改密码库',
          413: '密码库超出服务器上传限制，请检查 NAS 和反向代理配置',
          429: '尝试次数过多，请一分钟后重试',
          500: '无法读取或保存，请检查数据目录与备份',
        }[res.status] || '请求失败，请稍后重试',
      ),
      { status: res.status, davCode:res.headers.get('X-Backup-Status'),davStage:res.headers.get('X-Backup-Stage') },
    );
  return res;
}
function gate(stage = 'connect', error = '') {
  const create = stage === 'create',
    connect = stage === 'connect',
    retry = stage === 'retry',
    blocked = stage === 'blocked';
  root.className = 'gate';
  root.innerHTML = `<main class="gatecard">${mark}<h1>密码集</h1><p>${blocked ? '请通过 HTTPS 访问你的私人密码库' : retry ? '暂时无法连接密码库' : connect ? '连接你的私人密码库' : create ? '为你的密码库设置主密码' : '输入主密码以解锁'}</p>
 ${blocked ? info('当前连接不支持安全加密。请在 NAS 上配置受信任的 HTTPS 反向代理。') : retry ? '' : input('master', connect ? '设备访问码' : '主密码', '', create ? '至少 12 个字符' : connect ? '数据目录中的 access.txt' : '输入主密码', 'password')}
 ${create ? input('repeat', '确认主密码', '', '再次输入主密码', 'password') + info('主密码只在本机使用，遗忘后无法找回。创建后可导入钥集旧版。') : ''}
 <div class="error">${esc(error)}</div>${blocked ? '' : action(retry ? 'retry' : 'submit', retry ? '重新连接' : connect ? '连接 NAS' : create ? '创建密码库' : '解锁', 'primary wide', retry ? 'RefreshCw' : connect ? 'ArrowRight' : 'LockKeyhole', stage)}
 ${action('demo', '浏览演示库', 'quiet wide', 'LayoutGrid')}<small>密码集 1.3.0</small></main>`;
  if (!mobile.matches) $('#master')?.focus();
}
async function boot() {
  if (preview) return startDemo();
  if (!window.isSecureContext || !crypto.subtle) return gate('blocked');
  let token = epoch;
  try {
    const r = await request();
    if (epoch === token) gate(r.status === 204 ? 'create' : 'unlock');
  } catch (e) {
    if (epoch === token) gate(e.status === 401 ? 'connect' : 'retry', e.status === 401 ? '' : e.message);
  }
}
async function submit(stage) {
  const pass = val('master'),
    token = epoch;
    const event = { connect: '设备认证', create: '创建主密码', unlock: '解锁密码库' }[stage];
  if (stage === 'connect') {
    try {
      try {
        const name='mimaji.web.v1';
        if(!/^[0-9a-f]{32}$/.test(localStorage.getItem(name)||''))localStorage.setItem(name,uid());
      } catch { throw Error('请允许此站点保存本地数据后重新验证设备'); }
      await request('connect', 'POST', pass.trim());
    } catch (e) {
      if (e.status === 401) throw Error('设备访问码不正确');
      throw e;
    }
      logEvent(event); return boot();
  }
  if (stage === 'create') {
    need(pass.length >= 12 && pass === val('repeat'), '主密码至少 12 个字符，两次输入须一致');
    let s = b64(random(16)),
      k = await derive(pass, s),
      d = normalize({ rows: [] });
    let r = await request('vault', 'PUT', JSON.stringify(await seal(d, k, s)), { 'If-None-Match': '*' });
      if (token === epoch) { logEvent(event); start(d, k, s, r.headers.get('ETag')); }
    return;
  }
  let r = await request(),
    box = await r.json(),
    k = await derive(pass, box.salt),
    d = normalize(await unseal(box, k));
  if (token === epoch) {
      logEvent(event);
    let pending = failed,
      held = draftBox;
    start(d, k, box.salt, r.headers.get('ETag'));
    if (pending) {
      failed = pending;
      sync = '未保存';
      statusBar();
      run('settings');
    } else if (held) {
      await resumeEditor(held, k, etag);
    }
  }
}
function startDemo() {
  start(demoData(), null, '', '', true);
}
function start(data, k, s, t, example = false) {
  epoch++;
  maskOverride=null;
  demo = example;
  db = data;
  key = k;
  salt = s;
  etag = t;
  noteActivity();
  mode = 'all';
  q = selected = '';
  opened = false;
  ordering = 'new';
  failed = null;
  sync = demo ? '演示模式' : '已同步';
  draw();
  const sessionEpoch=epoch;
  if(!demo)request('backups').then(res=>res.json()).then(status=>{
    if(epoch===sessionEpoch&&(status.failed||status.warning))toast('自动备份异常 · '+status.summary);
  }).catch(()=>{});
}
function lock() {
  matchingIds=[];recordPage=0;pageKey='';
  stopMail();
  requestedMailbox='';recent.clear();
  genState = null;
  resetPhone();
  clearTimeout(pressTimer);
  touch = null;
  const isDemo = demo;
  if (!demo && dirty && editorSource && $('#platform')) {
    try { holdEditor(); } catch { draftBox=null; }
  }
  epoch++;
  dismiss(true);
  db = key = null;
  opened = false;
  syncBack();
  salt = etag = q = selected = '';
  mode = 'all';
  demo = false;
  $('#notice').replaceChildren();
  root.replaceChildren();
  if (isDemo && preview) {
    root.className = 'gate';
    root.innerHTML = `<main class="gatecard">${mark}<h1>密码集</h1><p>演示已结束，未保存任何修改</p>${action('demo', '重新体验', 'primary wide')}</main>`;
  } else if (isDemo) boot();
  else gate('unlock');
}
async function upload(box, expected, token) {
  try {
    const res = await request('vault', 'PUT', JSON.stringify(box), { 'If-Match': expected });
    if (!res.headers.get('ETag')) throw Error('服务器未返回版本号');
    return res;
  } catch (error) {
    if (token !== epoch || (error.status && error.status < 500)) throw error;
    // A timeout does not tell us whether the server committed the write.
    try {
      const check = await request('vault');
      const body = JSON.stringify(box);
      if (check.status===200 && check.headers.get('ETag')===await vaultVersion(body) &&
          await check.text()===body) return check;
    } catch {}
    throw error;
  }
}
async function commit(d, msg, after = () => {}, newKey = key, newSalt = salt) {
  let token = epoch,
    t = etag;
  if (!demo) {
    const box = await seal(d, newKey, newSalt);
    if (epoch !== token) return;
    try {
      const r = await upload(box, t, token);
      if (epoch !== token) return;
      etag = r.headers.get('ETag');
      key = newKey;
      salt = newSalt;
      sync = '已同步';
    } catch (e) {
      if (epoch !== token) return;
      if(e.status===401){failed=box;lock();gate('connect','设备授权已失效，请重新验证后处理未同步副本');return}
      const uncertain = !e.status || e.status >= 500;
      failed = box;
      sync = uncertain?'待确认':'未保存';
      statusBar();
      modal(
        uncertain?'保存结果待确认':e.status===412?'其他设备已更新密码库':'修改未写入 NAS',
        info(e.message) +
          info(
            '请先下载本次修改的加密副本，再重新加载密码库。副本使用本次设置的主密码。',
          ) +
          action('rescue', '下载未保存的加密副本', 'secondary wide', 'Download'),
        action('reload', '重新加载', 'primary'),
      );
      return;
    }
  }
  if(msg==='设置已保存')maskOverride=null;
  db = d;
  failed = null;
  if (!demo && msg !== '设置已保存') logEvent(msg);
  dismiss(true);
  after();
  draw();
  syncBack();
  toast(demo ? '演示模式 · 仅本次有效' : msg);
}
async function refresh(manual = false) {
  if (!db || demo || busy || sheet.open || selectedBatch || refreshing || failed) return;
  let token = epoch,
    prev = etag;
  refreshing = true;
  try {
    const r = await request('vault', 'GET', undefined, { 'If-None-Match': prev });
    if (token !== epoch || busy || selectedBatch || sheet.open || prev !== etag) return;
    if (r.status !== 304) {
      if (r.status === 204) {
        lock();
        return;
      }
      let box = await r.json();
      if (box.salt !== salt) {
        lock();
        return;
      }
      let data = normalize(await unseal(box, key));
      if (token !== epoch || busy || selectedBatch || sheet.open || prev !== etag) return;
      db = data;
      etag = r.headers.get('ETag');
      draw();
      toast('已同步其他设备的修改');
    } else if (manual) toast('已是最新版本');
    sync = '已同步';
  } catch (e) {
    if (epoch === token && prev === etag && !busy && !sheet.open && !failed) {
      sync = '连接中断';
      if (e.status === 401) {
        lock();
        gate('connect');
      } else if (manual) toast(e.message);
    }
  } finally {
    refreshing = false;
    statusBar();
  }
}
function statusBar() {
  const b = $('#sync');
  const pill = $('.profilehero [data-a=sync]');
  if (pill)
    pill.innerHTML =
      I(demo ? 'LayoutGrid' : sync === '已同步' ? 'CloudCheck' : 'CloudOff', 16) +
      '<span>' +
      sync +
      '</span>';
  if (b)
    b.innerHTML =
      I(demo ? 'LayoutGrid' : sync === '已同步' ? 'CloudCheck' : 'CloudOff', 17) +
      '<span>' +
      sync +
      '</span>';
}
function download(box, kind = '备份') {
  let a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([JSON.stringify(box)], { type: 'application/json' }));
  a.download = '密码集-' + kind + '-' + new Date().toISOString().replace(/[:.]/g, '-') + '.json';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 10000);
}

function mailBox(d) {
  return d?.fields?.find(f => f.name === '取码邮箱')?.value?.trim() || '';
}
let currentMail,requestedMailbox='';
const mailboxViews=new WeakMap();
function resumeMail(){
  const view=$('#inboxPage');
  if(db&&!demo&&mode==='mail'&&view&&!document.hidden&&!sheet.open&&!currentMail)queryMail(...(mailboxViews.get(view)||[]));
}
function stopMail() {
  if (!currentMail) return;
  currentMail.controller.abort();
  clearTimeout(currentMail.timer);
  clearTimeout(currentMail.deadline);
  currentMail = null;
}
function verificationSwitch(){
  return '<div class="verifySwitch" role="group" aria-label="验证方式">'+
    [['otp','2FA 动态口令','Timer'],['mail','邮箱收件','Envelope']].map(([id,label,icon])=>
      '<button data-a="mode" data-v="'+id+'" aria-pressed="'+(id===mode)+'">'+I(icon,17)+label+'</button>').join('')+'</div>';
}
function emptyInbox(waiting=false){
  return '<div class="inboxEmpty"><div>'+I('Inbox',34)+'</div><strong>'+
    (waiting?'暂无邮件':'查看邮件验证码')+'</strong><p>'+
    (waiting?'收到新邮件后会显示在这里':'输入收件地址，无需添加密码记录')+'</p></div>';
}
function drawInbox(){
  const mobileView=mobile.matches;
  const old=$('#inboxPage');
  const reusable=old && old.dataset.hidden===String(isHidden()) && currentMail && !sheet.open;

  const head=mobileView?mobileHead():'<div class="listhead"><div class="row spaced">'+btn('menu','Menu','分类菜单','mob ib')+
    '<h1>邮箱收件</h1><div class="grow"></div>'+privacyButton()+'</div></div>';
  root.classList.add('inboxWorkspace');
  root.innerHTML=(mobileView?'':'<aside>'+sidebar()+'</aside>')+
    '<main class="listpane inboxPane">'+head+'<section id="records"></section>'+(mobileView?tabs():'')+'</main><section id="detail" hidden></section>';
  if(reusable&&!requestedMailbox){$('#records').append(old);return;}
  stopMail();
  $('#records').innerHTML='<div id="inboxPage" data-hidden="'+isHidden()+'">'+
    '<div class="mailCompose"><div class="row mailTop">'+I('Envelope',21)+'<strong class="grow clip">全部收件地址</strong>'+
    btn('refreshMail','RefreshCw','刷新邮件','ib')+'</div><p id="mailStatus" role="status"></p></div>'+
    '<div class="archiveTitle"><h2>收件箱</h2><small>NAS 归档保留 7 天</small></div><div id="mailResult"></div><button type="button" class="secondary" hidden id="mailMore" data-a="moreMail">加载更多</button></div>';
  const context=requestedMailbox?[requestedMailbox]:mailboxViews.get(old)||[];requestedMailbox='';queryMail(...context);
}
function queryMail(address="",term="") {
  if(demo)return toast('请先连接你的私人密码库');
  stopMail();
  const view=$('#inboxPage');
  if(!view||!db||document.hidden)return;
  mailboxViews.set(view,[address,term]);
  view.querySelector('.archiveTitle small').hidden=!!address;
  view.querySelector('[data-a=allMail]')?.remove();
  if(address)view.querySelector('.mailTop').insertAdjacentHTML('beforeend',action('allMail','全部','quiet'));
  $('#inboxPage .mailTop strong').textContent=address?(isHidden()?'••••••':address):'全部收件地址';
  const panel = currentMail = {controller:new AbortController()};
  const status = $('#mailStatus'), result = $('#mailResult');
  result.replaceChildren();
  status.textContent = '正在查询…';
  const more=$('#mailMore');
  more.hidden=true;
  let rows=[],revision='',next='',lastSuccess='',delay=5000,busyMail=false;
  let picking=false;
  const picked=new Set();
  view.querySelector('.archiveTools')?.remove();
  view.querySelector('.archiveTitle .mailSelect')?.remove();
  view.querySelector('.archiveTitle').classList.remove('choosing');
  if(!address){
    const tools=document.createElement('div');
    tools.className='archiveTools';
    tools.innerHTML='<div class="mailFind">'+I('Search',17)+'<input type="search" maxlength="180" autocomplete="off" placeholder="搜索地址、主题或验证码" aria-label="搜索归档邮件"><button type="button">搜索</button></div><div class="mailSelect"></div>';
    view.querySelector('.mailCompose').after(tools);
    const title=view.querySelector('.archiveTitle');
    const actions=tools.querySelector('.mailSelect');title.append(actions);
    const field=tools.querySelector('input');
    if(isHidden())field.type='password';
    field.spellcheck=false;
    field.value=term;
    const find=()=>queryMail('',field.value.trim());
    field.onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();e.stopPropagation();find()}};
    field.onsearch=()=>{if(term&&!field.value)find()};
    tools.querySelector('button').onclick=find;
    panel.tools=()=>{
      const area=actions;
      title.classList.toggle('choosing',picking);
      area.replaceChildren();
      function button(label,fn,danger=false){
        const el=document.createElement('button');el.type='button';el.textContent=label;el.onclick=fn;
        if(danger)el.className='removeMail';
        area.append(el);return el;
      }
      if(picking){
        button(rows.length>200?'选前 200 封':'全选已加载',()=>{picked.clear();for(const m of rows.slice(0,200))picked.add(m.id);paint()});
        button('删除 '+picked.size,async()=>{
          if(!picked.size||!confirm('从 NAS 删除所选 '+picked.size+' 封邮件？原邮箱不受影响。'))return;
          try{
            await request('inbox/batch-delete','POST',JSON.stringify([...picked]));
            if(panel===currentMail){toast('所选邮件已删除');queryMail('',term)}
          }catch(e){if(panel===currentMail)toast('删除失败，请刷新后重试')}
        },true).disabled=!picked.size;
      }else if(term)button('清除搜索',()=>queryMail());
      button(picking?'取消':'选择',()=>{picking=!picking;picked.clear();paint()});
    };
    panel.tools();
  }
  function paint(){
    const ids=new Set(rows.map(m=>m.id));
    for(const id of picked)if(!ids.has(id))picked.delete(id);
    result.innerHTML=rows.length?rows.map(render).join(''):emptyInbox(true);
    panel.tools?.();
    for(const el of result.querySelectorAll('[data-mailpick]'))el.onchange=()=>{
      const id=Number(el.dataset.mailpick);
      if(el.checked&&picked.size>=200){el.checked=false;toast('每次最多选择 200 封');return}
      if(el.checked)picked.add(id);else picked.delete(id);
      panel.tools?.();
    };
  }
  panel.more=()=>{if(next&&!busyMail)poll(true)};
  panel.refresh=()=>{if(!busyMail)poll(false)};
  const hint = text => {status.textContent = text;};
  async function fetchMail(id,append=false) {
    const path=address ? 'mailcode'+(id==null?'':'/detail')+'?e='+encodeURIComponent(address)+(id==null?'':'&id='+encodeURIComponent(id)) :
      id==null?(term?'inbox/search?limit=30&':'inbox?limit=30&')+(append?'before='+encodeURIComponent(next):'since='+encodeURIComponent(revision)):'inbox/detail?id='+encodeURIComponent(id);
    const controller=new AbortController(),cancel=()=>controller.abort();
    const timeout=setTimeout(cancel,18000);
    panel.controller.signal.addEventListener('abort',cancel,{once:true});
    let data;
    try{
      data=await (await request(path,term&&id==null?'POST':'GET',term&&id==null?term:undefined,{},controller.signal)).json();
    }finally{
      clearTimeout(timeout);
      panel.controller.signal.removeEventListener('abort',cancel);
    }
    if (!data || data.ok === false) throw Error('邮件服务不可用');
    return data;
  }
  panel.copy = i => copy(String(rows[i].code));
  panel.detail = async (i,button) => {
    const node = button.nextElementSibling;
    if (node.textContent) {
      node.hidden = !node.hidden;
      button.textContent = node.hidden ? '查看详情':'收起';
      return;
    }
    button.disabled = true;
    button.textContent = '读取中…';
    try {
      const data = await fetchMail(rows[i].id);
      if (panel !== currentMail || !button.isConnected) return;
      const m = data.item || data.mail || data;
      node.textContent = String(m.text || m.body || m.content || m.html || '无正文');
      node.hidden = false;
      button.textContent = '收起';
    } catch(e) {
      if (panel === currentMail) {button.textContent = '重试详情';hint(e.message);}
    } finally {button.disabled=false;}
  };
  function render(m,i) {
    const code=String(m.code??'').trim(), hidden=isHidden();
    const meta='<div class="mailSubject">'+esc(m.subject||'无主题')+'</div>'+
      '<div class="mailSender clip">'+esc(m.from||m.sender||'')+'</div>'+
      '<div class="mailMeta"><span>'+esc(m.to||address)+'</span><time>'+esc(m.date||m.time||'')+'</time></div>';
    return '<article class="mailItem card">'+(picking?'<label class="check"><input type="checkbox" data-mailpick="'+Number(m.id)+'" '+(picked.has(m.id)?'checked':'')+'>选择此邮件</label>':'')+'<div class="row"><div class="grow">'+
      (code ? '<strong class="mono">'+(hidden?'••••••':esc(code))+'</strong>':'未识别到验证码')+
      '</div>'+(code?action('copyMail','复制','secondary','Copy',String(i)):'')+'</div>'+
      (hidden?'':meta+
       (m.id!=null?action('mailDetail','查看详情','quiet','',String(i))+'<div class="mailBody" hidden></div>'+(address||picking?'':action('deleteMail','删除邮件','quiet danger','Trash2',String(m.id))):''))+'</article>';
  }
  async function poll(append=false) {
    clearTimeout(panel.timer);
    if(panel!==currentMail||busyMail)return;
    busyMail=true;
    more.disabled=true;
    try {
      const data=await fetchMail(null,append);
      if(panel!==currentMail)return;
      const items=data.items||data.mails;
      if(!Array.isArray(items))throw Error('邮件列表格式异常');
      delay=5000;
      if(!address&&!data.configured){
        if(data.lookupReady===false){
          hint('尚未配置邮件服务。请先在 NAS 上设置收件域名和 Worker 配对凭据。');
          result.replaceChildren();
          more.hidden=true;
          return;
        }
        hint('全域收件尚未接通，仍可临时查收单个邮箱。');
        result.innerHTML='<div class="mailCompose">'+input('singleAddress','临时查收','','邮箱前缀或完整地址',isHidden()?'password':'text')+action('singleLookup','查询','primary wide')+'</div>';
        more.hidden=true;
        return;
      }
      const removed=new Set(data.removed||[]);
      if(append||data.delta){
        if(items.length||removed.size){
          const merged=new Map(rows.map(m=>[m.id,m]));
          for(const m of items)merged.set(m.id,m);
          for(const id of removed)merged.delete(id);
          rows=[...merged.values()].sort((a,b)=>b.id-a.id);
          paint();
        }
      }else if(!result.childElementCount || revision!==data.revision || JSON.stringify(rows)!==JSON.stringify(items)){
        rows=items.filter(Boolean);
        paint();
      }
      if(!append)revision=data.revision||'';
      if(append||!data.delta)next=data.next||'';
      more.hidden=!next;
      if(address)$('#inboxPage .mailTop strong').textContent=isHidden()?'••••••':address;
      if(data.lastSuccess||!data.offline)lastSuccess=new Date(data.lastSuccess?data.lastSuccess*1000:Date.now()).toLocaleTimeString('zh-CN',{hour12:false});
      const usage=data.quotaBytes!=null?' · 归档 '+(data.archiveBytes/1048576).toFixed(1)+' / '+data.quotaBytes/1048576+' MiB':'';
      hint((data.quotaFull?'归档配额不足，请清理邮件或增加配额':data.offline?'NAS 收件中断 · 自动重试':'共 '+(data.total??rows.length)+' 封')+usage+(lastSuccess?' · 上次更新 '+lastSuccess:''));
      panel.timer=setTimeout(poll,5000);
    } catch(e) {
      if(panel!==currentMail)return;
      if(e.status===403){
        hint('请先启用或核对邮件保护');
        result.innerHTML=action('mailGrant','邮件访问保护','primary','LockKeyhole');
        return;
      }
      if([400,401].includes(e.status)){hint(e.status===400?'请检查取码邮箱和域名':e.message);return;}
      const wait=e.status===429?60000:delay;
      hint('连接中断 · '+wait/1000+' 秒后重试'+(lastSuccess?' · 上次更新 '+lastSuccess:''));
      panel.timer=setTimeout(()=>poll(append),wait);
      delay=Math.min(60000,wait*2);
    } finally{busyMail=false;more.disabled=false;}
  }
  poll();
}
