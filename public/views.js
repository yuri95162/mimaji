const navItems = [
  ['all', 'KeyRound', '全部密码', '#237bff'],
  ['fav', 'Star', '个人收藏', '#ff9c00'],
  ['otp', 'Timer', '2FA 动态口令', '#8661f9'],
  ['mail','Envelope','邮箱收件','#267cff'],
  ['risk', 'ShieldAlert', '安全检查', '#f06949'],
  ['trash', 'Trash2', '回收站', '#858b99'],
];
const groupColors = ['#5c8bff', '#a574f5', '#22ae89', '#f29846', '#eb7298'];
function subset(m) {
  let counts = new Map();
  if (m === 'risk')
    for (let d of db.rows) if (!d.trash && d.pass) counts.set(d.pass, (counts.get(d.pass) || 0) + 1);
  return db.rows.filter((d) =>
    m === 'trash'
      ? d.trash
      : !d.trash &&
        (m === 'all' ||
          (m === 'fav' && d.fav) ||
          (m === 'otp' && d.totp) ||
          (m === 'risk' && (issues(d, []).length || counts.get(d.pass) > 1)) ||
          m === 'g:' + d.group ||
          m === 't:' + d.kind),
  );
}
const storedGroups = () => Array.isArray(db.savedGroups) ? db.savedGroups.filter(g=>typeof g==='string' && g.trim() && !['全部','收藏','回收站'].includes(g)) : [];
const groupNames = () => [
  ...new Set(
    [...storedGroups(), ...subset('all').map(r=>r.group).filter(Boolean)],
  ),
];
const pageName = () => navItems.find(([id]) => id === mode)?.[2] || mode.slice(2);
function nav(m, icon, title, color, count) {
  return `<button class="nav ${mode === m ? 'active' : ''}" data-a="mode" data-v="${esc(m)}"><i style="color:${color}">${I(icon, 20)}</i><span class="clip">${esc(title)}</span><small>${count}</small></button>`;
}
function menu() {
  const counts=new Map(storedGroups().map(g=>[g,0]));
  for(const r of db.rows)if(!r.trash&&r.group)counts.set(r.group,(counts.get(r.group)||0)+1);
  const groups = [...counts.keys()];
  return `<div class="navgroup">${navItems.map(([m, i, t, c]) => nav(m, i, t, c, m==='mail'?'':subset(m).length)).join('')}</div>
 ${groups.length ? '<h4>我的分类</h4>' + groups.map((g, j) => nav('g:' + g, 'Folder', g, groupColors[j % 5], counts.get(g))).join('') : ''}
 <h4>工具</h4>${action('groupsEdit','分组管理','nav','Folder') + action('types', '资料类型', 'nav', 'Layers') + action('batch', '批量整理', 'nav', 'CheckCheck') + action('gen', '密码生成器', 'nav', 'Dices') + action('backup', '导入与备份', 'nav', 'Archive')}`;
}
function sidebar() {
  return `<div class="brand">${mark}<strong>密码集</strong></div><div class="sidenav">${menu()}</div><div class="sidefoot">${action('settings', '设置', 'nav', 'Settings') + btn('lock', demo ? 'LogOut' : 'LockKeyhole', demo ? '退出演示' : '立即锁定', 'ib glass')}</div>`;
}
function draw() {
  if (!db) return;
  const sy =
      mobile.matches && root.classList.contains('opened') ? detailY : $('#records')?.scrollTop || 0,
    ys = $('.sidenav')?.scrollTop || 0;
  root.className = 'workspace' + (opened ? ' opened' : '');
  if (mode === 'mail') {
    drawInbox();
    if (mobile.matches) syncBack();
    return;
  }
  stopMail();
  root.innerHTML = mobile.matches
    ? '<main class="listpane">' +
      mobileHead() +
      '<section id="records"></section>' +
      tabs() +
      '</main><section id="detail"></section>'
    : `<aside>${sidebar()}</aside>
 <main class="listpane"><div class="listhead"><div class="row spaced"><button class="mob ib" data-a="menu" aria-label="分类菜单">${I('Menu', 22)}</button>
 <h1 class="clip">${esc(pageName())}</h1><span id="count"></span><div class="grow"></div>${(mode === 'trash' && subset('trash').length ? action('clearTrash', '清空', 'quiet danger', 'Trash2') : '') + action('batch','选择','quiet') + btn('sort', 'ArrowDownUp', '排序', 'ib sort') + btn('add', 'Plus', '新增密码', 'plus ib')}</div>
 <div class="search">${I('Search', 17)}<input id="query" type="search" placeholder="搜索密码、账号或网站" value="${esc(q)}" autocapitalize="off" autocomplete="off" aria-label="搜索密码"><kbd>⌘ K</kbd></div></div>
 <section id="records"></section>
 <div class="mob dock">${
   navItems
     .slice(0, 3)
     .map(([m, i, t]) =>
       btn('mode', i, t, m === mode ? 'on' : '', m, m === 'fav' ? '收藏' : m === 'all' ? '密码' : t),
     )
     .join('') + action('menu', '更多', '', 'LayoutGrid')
 }</div></main>
 <section id="detail"></section>`;
  if (mobile.matches) {
    const current = $('.chips .current'),
      chips = $('.chips');
    if (current && current.offsetLeft + current.offsetWidth > chips.clientWidth)
      chips.scrollLeft = current.offsetLeft - 24;
  }
  if ($('#query'))
    $('#query').oninput = (e) => {
      q = e.target.value;
      drawList();
      $('#records').scrollTop = 0;
    };
  drawList();
  $('#records').scrollTop = sy;
  if ($('.sidenav')) $('.sidenav').scrollTop = ys;
  if (mobile.matches) syncBack();
}
let matchingIds=[],pageKey="",recordPage=0;
const pageSize=150;
function drawList() {
  matchingIds=[];
  if(mode==='mail') return;
  if (mobile.matches && ['me', 'generator'].includes(mode)) {
    $('#records').innerHTML = specialPhone();
    if (mode === 'generator') renderRoll();
    if (
      opened &&
      (!cur() ||
        (mode === 'generator' && cur().trash) ||
        (mode === 'me' && !!cur().trash !== (activePanel === 'trash')))
    ) {
      opened = false;
      root.classList.remove('opened');
    }
    detail();
    return;
  }
  const words = q.toLowerCase().trim().split(/\s+/);
  let list = subset(mode)
    .filter((d) => !mobile.matches || tabCode(mode) !== 'home' || !kindFilter || d.kind === kindFilter)
    .filter((d) =>
      words.every((w) =>
        [d.platform, d.user, d.name, d.link, d.group, d.tags, d.kind]
          .join(' ')
          .toLowerCase()
          .includes(w),
      ),
    );
  list.sort((a, b) =>
    ordering === 'recent'
      ? (recent.get(b.uid) || b.used) - (recent.get(a.uid) || a.used)
      : ordering === 'az'
        ? label(a).localeCompare(label(b), 'zh-CN')
        : ordering === 'group'
          ? a.group.localeCompare(b.group, 'zh-CN')
          : mode === 'trash'
            ? b.trash - a.trash
            : b.changed - a.changed,
  );
  if (!list.some((d) => d.uid === selected)) {
    selected = list[0]?.uid || '';
    opened = false;
    root.classList.remove('opened');
  }
  if ($('#count')) $('#count').textContent = list.length;
  matchingIds=list.map(r=>r.uid);
  const nextKey=JSON.stringify([mode,q,ordering,kindFilter]);
  if(pageKey!==nextKey){pageKey=nextKey;recordPage=0;}
  const pages=Math.ceil(list.length/pageSize);
  recordPage=Math.min(recordPage,Math.max(0,pages-1));
  if(!selectedBatch&&pages>1){
    const index=matchingIds.indexOf(selected);
    if(index>=0)recordPage=Math.floor(index/pageSize);
  }
  list=list.slice(recordPage*pageSize,(recordPage+1)*pageSize);
  $('#records').innerHTML =
    mobile.matches && list.length
      ? phoneRows(list)
      : list
          .map(
            (d) =>
              `<button class="record ${d.uid === selected ? 'selected' : ''}" data-a="item" data-v="${d.uid}">${tile(d)}<span class="grow"><strong class="clip">${esc(recordTitle(d))}</strong><small class="clip">${esc(isHidden() ? '••••••••' : sub(d))}</small></span>${d.fav ? '<i class="star">' + I('Star', 14) + '</i>' : ''}${mode === 'otp' && d.totp && !isHidden() ? '<b data-code="' + d.uid + '"></b>' : ''}</button>`,
          )
          .join('') ||
        (mobile.matches
          ? mobileEmpty()
          : `<div class="empty">${I(q ? 'SearchX' : 'Inbox', 36)}<h3>${q ? '没有匹配的账号' : mode === 'all' ? '开始使用密码集' : mode === 'risk' ? '暂无待检查项' : '这里还没有记录'}</h3>${q ? action('clear', '清空搜索', 'quiet') : mode === 'all' ? action('add', '添加第一条密码', 'primary', 'Plus') + action('backup', '从钥集导入', 'quiet', 'FileUp') : action('mode', '全部密码', 'quiet', '', 'all')}</div>`);
  if(pages>1){
    const controls='<div class="row pageNav">'+(recordPage?action('recordPage','上一页','quiet','',String(recordPage-1)):'')+
      '<span>'+ (recordPage+1)+' / '+pages+'</span>'+(recordPage+1<pages?action('recordPage','下一页','quiet','',String(recordPage+1)):'')+'</div>';
    $('#records').insertAdjacentHTML('afterbegin',controls);
    $('#records').insertAdjacentHTML('beforeend',controls);
  }
  if(mode==='otp'){
    const records=$('#records');
    if(!list.length) records.replaceChildren();
    records.insertAdjacentHTML('afterbegin','<section class="quickToken"><h3>动态口令查询</h3>'+
      '<input id="tokenSeed" type="password" autocomplete="off" spellcheck="false" aria-label="验证码密钥" placeholder="密钥或 otpauth:// 链接">'+
      action('previewToken','查询动态口令','primary wide','Timer')+
      '<div id="tokenPreview" hidden><div class="row"><strong class="grow"></strong><small></small>'+btn('copyToken','Copy','复制动态口令')+'</div>'+
      '<input id="tokenTitle" aria-label="记录名称" placeholder="记录名称" autocomplete="off"><div class="row">'+action('clearToken','清空','quiet')+action('saveToken','新增并保存','primary grow','Plus')+'</div></div></section>');
    $('#tokenSeed').oninput=()=>{$('#tokenPreview').hidden=true;};
    $('#tokenSeed').onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();e.stopPropagation();previewToken();}};
  }
  if (mobile.matches && selectedBatch) updateBulk();
  detail();
}
function getVal(d, k) {
  const m = /^(fields|history|refs)(\d+)$/.exec(k);
  return m ? d[m[1]][+m[2]]?.value : d[k];
}
function field(d, k, t, secret = false, href = '') {
  let v = getVal(d, k);
  const target = k === 'link' ? siteFor(d) : '';
  if (target) v = target;
  if (!v || ((k.startsWith('refs') || k === 'legacyRaw') && !v.trim())) return '';
  let hidden = isHidden(),
    mask = hidden ? '••••••••••••' : esc(v);
  let openable = !hidden && !!(target || websiteUrl(href));
  return `<div class="field"><div class="grow"><small>${esc(t)}</small><div class="value ${hidden ? 'masked' : ''} ${secret ? 'mono' : ''}">${mask}</div></div>${openable ? btn('openSite', 'Link2', '在新标签页打开网站', 'ib', target || websiteUrl(href)) : ''}${btn('copy','Copy','复制'+t,'ib',k)}</div>`;
}
function detail() {
  if (mobile.matches && !opened) {
    $('#detail').replaceChildren();
    tick();
    return;
  }
  let d = cur();
  const top = `<div class="toolbar">${btn('back', 'ChevronLeft', '返回', 'ib mob')}<button id="sync" data-a="sync" aria-label="同步密码库"></button><div class="grow"></div>${privacyButton()}
 ${d ? (d.trash ? action('restore', '恢复', 'pill', 'RotateCcw') + btn('erase', 'Trash2', '永久删除', 'ib danger') : btn('fav', 'Star', d.fav ? '取消收藏' : '收藏', 'ib glass ' + (d.fav ? 'star' : '')) + action('edit', '编辑', 'pill glass', 'Pencil') + btn('more', 'Ellipsis', '更多操作', 'ib glass')) : ''}</div>`;
  $('#detail').innerHTML = top + '<div id="scroll"></div>';
  statusBar();
  const scroll = $('#scroll');
  if (!d) {
    scroll.innerHTML = `<div class="empty">${mark}<h3>${db.rows.length ? '选择一条密码' : '你的私人密码库'}</h3>${info(db.rows.length ? '选择左侧记录，查看详细信息。' : '在浏览器内完成加密，多台设备共享一份密码库。')}</div>`;
    return;
  }
  let alerts = issues(d, db.rows);
  const form=categoryForm(d.group);
  let creds =
    field(d, 'user', form[2]) +
    field(d, 'pass', form[3], true) +
    field(d, 'link', d.linkTitle || form[4], false, d.link);
  let extras = d.fields.map((x, i) => field(d, 'fields' + i, x.name, x.secret)).join('');
  let extraNote = field(d, 'note', '备注', d.kind === '安全笔记');
  let refs = d.refs.map((x, i) => field(d, 'refs' + i, x.name, x.secret !== false)).join('');
  if (d.legacyRaw) refs = field(d, 'legacyRaw', '原始说明', true) + refs;
  let tags = isHidden()?[]:[
    d.group,
    ...d.tags.split(/[,，]/),
    d.kind !== types[0] ? d.kind : '',
    d.expires ? '到期 ' + d.expires : '',
    ({ active: '可用', used: '已用', off: '停用' }[d.state] || d.state),
  ].filter(Boolean);
  scroll.innerHTML = `<div class="detailwrap">
 <div class="hero">${tile(d)}<h2>${esc(recordTitle(d))}</h2><div class="tags">${tags.map((t, i) => '<span>' + (d.group && !i ? I('Folder', 13) : I('Tag', 12)) + esc(t) + '</span>').join('')}</div></div>
 ${creds ? '<div class="card">' + creds + '</div>' : ''}
 ${mailBox(d) && !d.trash ? action('mailCode','获取邮件验证码','secondary wide','Envelope',d.uid) : ''}
 ${d.totp ? `<div class="card"><div class="field otp"><div class="grow"><small>动态验证码</small><b ${isHidden() ? '' : 'data-code="' + d.uid + '"'}>${isHidden() ? '••• •••' : '—'}</b></div><i class="ring"></i>${btn('code', 'Copy', '复制验证码')}</div></div>` : ''}
 ${extras ? '<div class="card">' + extras + '</div>' : ''}
 ${extraNote ? '<div class="card note">' + extraNote + '</div>' : ''}
 ${refs ? '<details class="card"><summary>' + (d.legacyRaw ? (d.refs.length ? '原始说明与关联信息' : '原始说明') : '关联信息') + '</summary>' + refs + '</details>' : ''}
 ${d.history.length ? '<details class="card"><summary>密码历史 · ' + d.history.length + '</summary>' + d.history.map((x, i) => field(d, 'history' + i, x.name || '旧密码', true)).join('') + '</details>' : ''}
 <div class="timestamp">${I('Clock', 13)}${d.changed ? '更新于 ' + date(d.changed) : '暂无更新日期'}</div></div>`;
  tick();
}
async function tick() {
  if (!db) return;
  if (idleFor() >= db.timeout * 60000) {
    lock();
    return;
  }
  if(document.hidden)return;
  if($('#tokenPreview') && !$('#tokenPreview').hidden) previewToken();
  for (let n of $$('[data-code]')) {
    if (!db || !n.getClientRects().length) continue;
    if (!crypto.subtle) {
      n.textContent = '需 HTTPS';
      continue;
    }
    let d = db.rows.find((x) => x.uid === n.dataset.code),
      ring = n.closest('.otp')?.querySelector('.ring');
    try {
      let cfg = otpConfig(d.totp),
        time = now(),
        s = Math.floor(time / 1000),
        left = cfg.period - (s % cfg.period);
      if (ring) {
        ring.textContent = left;
        ring.style.setProperty('--angle', (360 * left) / cfg.period + 'deg');
      }
      let slot = String(Math.floor(s / cfg.period));
      if (n.dataset.slot === slot) continue;
      n.dataset.slot = slot;
      let code = await otp(d.totp, time);
      if (n.isConnected && n.dataset.slot === slot)
        n.textContent = code.slice(0, code.length / 2) + ' ' + code.slice(code.length / 2);
    } catch {
      n.textContent = '密钥无效';
      n.removeAttribute('data-code');
    }
  }
}
function go(m) {
  stopMail();
  const keepQuery = mobile.matches && tabCode(mode) === 'home' && tabCode(m) === 'home';
  mode = m;
  selected = '';
  if (!keepQuery) q = '';
  opened = false;
  dismiss(true);
  draw();
  $('#records').scrollTop = 0;
}
function openItem(id) {
  if (mobile.matches) detailY = $('#records').scrollTop;
  selected = id;
  opened = true;
  syncBack();
  root.classList.add('opened');
  $$('.record').forEach((el) => el.classList.toggle('selected', el.dataset.v === id));
  detail();
}
function option(a, t, i, v = '', cls = '') {
  return `<button class="option ${cls}" data-a="${a}" data-v="${esc(v)}">${I(i)}<span class="grow">${esc(t)}</span>${I('ChevronRight', 15)}</button>`;
}
function settings() {
  const legacyCount = legacyInfoCount();
  modal(
    '设置',
    `<div class="settinglogo">${mark}<b>密码集</b><small>个人版 · 1.2.5</small></div>` +
      select(
        'timeout',
        '闲置自动锁定',
        [1, 5, 10, 15, 30].map((n) => [n, n + ' 分钟']),
        db.timeout,
      ) +
        `<label class="check"><input type="checkbox" id="privacy" ${db.privacy ? 'checked' : ''}>解锁后默认隐藏详情（所有设备）</label>` +
      (demo
        ? info('演示库使用虚构数据，修改仅本次有效。')
        : option('change', '更换主密码', 'KeyRound') + option('mailGrant','邮件访问保护','LockKeyhole') + option('logout', '断开此设备', 'LogOut')) +
        option('organizeHistory','重复记录与分类整理','Layers')+option('groupsEdit','分组管理','Folder') +
        option('showEventLog', '查看操作及登录日志', 'List') +
        (legacyCount
          ? option('clearLegacyInfo', '清除旧版原始说明与关联信息', 'Trash2', '', 'danger')
          : '') +
        info('眼睛按钮仅切换本次查看，不会改变其他设备的显示状态。') +
        (mobile.matches ? '' : option('lock', demo ? '退出演示' : '立即锁定', 'LockKeyhole')),
    action('ok', '完成'),
    () => commit({ ...db, timeout: +val('timeout'), privacy: $('#privacy').checked }, '设置已保存'),
  );
}
function backups() {
  modal(
    '导入与备份',
    info('支持原版「钥集」加密网页和密码集加密备份。请先在原浏览器中保存最新的加密网页。') +
      option('import', '导入加密文件', 'FileUp') +
      option('csv', '导入 CSV 表格', 'FileText') + option('organizeHistory','重复记录与分类整理','Layers') +
      option('export', '下载加密备份', 'FileDown') +
      (demo?'':option('dailyReport','自动备份与记录','Archive')+option('nutstore','坚果云备份','Cloud')) +
      info(
        demo
          ? '演示环境不读取私人文件。连接 NAS 后可使用导入和备份。'
          : '备份包含回收站、历史密码和设置。请保管好当前主密码。NAS 同时保留最近 10 次写入前的副本。',
      ),
  );
}
function importFile() {
  modal(
    '导入加密文件',
    `<input type="file" id="file" accept=".html,.htm,.json"><div id="importinfo"></div>` +
      input('oldpass', '文件的主密码或原解锁码', '', '', 'password') +
      info('文件仅在浏览器中解密。密钥和明文不会上传。'),
    action('ok', '检查文件'),
    async () => {
      let token = epoch;
      let obj = await parseBackup($('#file').files[0], val('oldpass'));
      if (token !== epoch || !db) return;
      const ids = new Set(db.rows.map((x) => x.uid)),
        list = obj.rows.filter((r) => !ids.has(r.uid)),
        invalid = list.filter((d) => d.totp && issues(d, []).includes('验证码密钥无效')).length;
      const byID = new Map(db.rows.map((r) => [r.uid, r]));
      const diffs = obj.rows.filter(
        (r) => ids.has(r.uid) && recordFingerprint(byID.get(r.uid)) !== recordFingerprint(r),
      );
      const incoming = (Array.isArray(obj.savedGroups) ? obj.savedGroups : [])
        .filter(g=>typeof g==='string' && g.trim()).map(group=>({group}));
      resolveImportGroups([...list,...diffs,...incoming]);
      const names=new Set(Array.isArray(db.savedGroups)?db.savedGroups:[]);
      const before=names.size;
      for(const {group} of incoming)names.add(group);
      const added=names.size-before;
      modal(
        '确认导入',
        info(
          `新增 ${added} 个已保存分组。可新增 ${list.length} 条，其中回收站 ${list.filter((r) => r.trash).length} 条。已跳过 ${obj.rows.length - list.length} 条相同编号的记录。${invalid ? '有 ' + invalid + ' 条验证码密钥需修正。' : ''}`,
        ) +
          info('将合并记录，保留当前主密码。不同编号的同名账号会分别保存。') +
          (diffs.length
            ? '<label class="check"><input type="checkbox" id="diffs" checked>将 ' +
              diffs.length +
              ' 条内容不同的同编号记录另存为副本</label>'
            : '') +
          (!db.rows.length
            ? '<label class="check"><input id="prefs" type="checkbox" checked>同时恢复自动锁定与隐私设置</label>'
            : ''),
        list.length || diffs.length || added ? action('ok', '确认导入') : action('close', '关闭'),
        () =>
          commit(
            {
              ...db,
              savedGroups:[...names],
              ...($('#prefs')?.checked ? {timeout: obj.timeout, privacy: obj.privacy} : {}),
              rows: [
                ...db.rows,
                ...list,
                ...($('#diffs')?.checked
                  ? diffs.map((r) => ({
                      ...r,
                      uid: uid(),
                      name: (r.name || r.platform) + ' · 恢复副本',
                    }))
                  : []),
              ],
            },
            '导入完成',
            () => {
              if (mobile.matches && mode === 'me') return;
              mode = 'all';
              q = selected = '';
              opened = false;
            },
          ),
      );
    },
  );
}

async function previewToken(){
  const field=$('#tokenSeed'), panel=$('#tokenPreview'), key=field.value.trim();
  try{
    if(key.length<8) throw Error();
    const time=now(), cfg=validatedOtp(key), value=await otp(key,time);
    if(!panel.isConnected || key!==field.value.trim())return;
    panel.hidden=false;
    panel.querySelector('strong').textContent=isHidden()?'••• •••':value;
    panel.querySelector('small').textContent=(cfg.period-Math.floor(time/1000)%cfg.period)+' 秒';
  }catch{panel.hidden=true;toast('请输入有效的 Base32 密钥或 otpauth:// 链接');}
}
