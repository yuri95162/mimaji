const originalFields=new WeakMap();
let customIndex = 0,
  editorSource = null,
  draftBox = null;
function bindField(node,field){
  const area=node.querySelector('textarea');
  area.value=field.value;
  originalFields.set(node,{field,initial:area.value,name:node.querySelector('input').value});
}
function readField(node,trim=true){
  const original=originalFields.get(node);
  const name=node.querySelector('input').value;
  const value=node.querySelector('textarea').value;
  return {
    ...original?.field,
    name:original?.name===name ? original.field.name : trim ? name.trim() : name,
    value:original?.initial===value ? original.field.value : value,
    secret:node.querySelector('[type=checkbox]').checked
  };
}
function custom(f = { name: '', value: '', secret: true }) {
  let n = ++customIndex;
  return `<div class="custom"><div class="row">${input('fn' + n, '字段名称', f.name)}${btn('remove', 'Trash2', '移除字段', 'ib danger')}</div><label class="input"><span>内容</span><textarea class="${f.secret ? 'obscured' : ''}" rows="2" spellcheck="false">${esc(f.value)}</textarea></label><label class="check"><input type="checkbox" ${f.secret ? 'checked' : ''}>遮挡此字段</label></div>`;
}
function withMailbox(fields, source, trim) {
  const address = val('mailBoxInput');
  const original = source.d.fields;
  const mailbox = original.find(f => f.name === '取码邮箱');
  if (source.initial.get('mailBoxInput') === address) {
    // Editing unrelated fields must not change mailbox order, metadata or whitespace.
    original.forEach((f, i) => {
      if (f.name === '取码邮箱') fields.splice(i, 0, f);
    });
  } else {
    const value = trim ? address.trim() : address;
    if (value) fields.push({...mailbox, name:'取码邮箱', value, secret:false});
  }
  return fields;
}
function editorIcon(){
  const saved=editorSource.d.icon;
  return !$('#brandId').dataset.selected && saved && !Object.hasOwn(catalog,saved) ? saved : val('brandId');
}
function keepField(node){
  return node.querySelector('textarea').value!=='' || originalFields.get(node)?.initial==='';
}
function linkedValues(keepEmpty=true){
  return $$('#linkedRows .custom').filter(n=>keepEmpty||keepField(n)).map(n=>readField(n));
}
function maskEditor(){
  const hide=isHidden();
  for(const id of ['user','pass','totp','link','mailBoxInput','name','tags']){
    const el=sheet.querySelector('#'+id);
    if(el?.tagName==='INPUT')el.type=hide?'password':'text';
  }
  sheet.querySelector('.formbody').classList.toggle('maskEditor',hide);
  if(!CSS.supports('-webkit-text-security','disc'))sheet.querySelectorAll('textarea').forEach(el=>{
    el.readOnly=hide;el.title=hide?'请使用顶部显示按钮后再编辑':'';
  });
  sheet.querySelector('.privacy-toggle').outerHTML=privacyButton();
}
// Keep unedited values byte-for-byte, including CRLF and leading whitespace.
function editorValue(id, trim=false){
  const value=val(id), source=editorSource;
  if (source.initial.get(id) === value) return source.d[id === 'rawNote' ? 'legacyRaw' : id] ?? '';
  return trim ? value.trim() : value;
}
const categoryForms = {"登录账号": ["账号", "平台", "账号", "密码", "网址"], "银行账户": ["银行账户", "银行名称", "网银用户名", "网银登录密码", "网银网址", "持卡人", "银行卡号 / 账号", "开户行", "预留手机号"], "API": ["API", "服务名称", "项目 / 应用", "登录密码", "接口地址", "Key ID", "API Key", "Secret", "权限范围"], "邮箱": ["邮箱", "邮箱服务商", "邮箱地址", "邮箱密码", "登录网址", "应用专用密码", "恢复邮箱", "IMAP 服务器", "SMTP 服务器"], "证件": ["证件", "证件类型", "持有人", "查询密码", "查询网址", "证件号码", "签发机关", "签发日期", "有效期至"], "无线网络": ["无线网络", "网络名称 / SSID", "管理账号", "Wi-Fi 密码", "管理地址", "加密方式", "安装位置"]};
function categoryForm(group){
  return Object.hasOwn(categoryForms,group) ? categoryForms[group] : categoryForms['登录账号'];
}
function setupCategoryPanel(){
  const select=$('#groupChoice');
  const panel=document.createElement('details');
  panel.className='categoryPanel';
  const summary=document.createElement('summary');
  const grid=document.createElement('div');
  const icons=['KeyRound','Landmark','Server','Inbox','CreditCard','Wifi'];
  const colors=['#3679eb','#009882','#8253d9','#db792b','#cf527c','#178cac'];
  const badge=i=>'<i style="--tone:'+(colors[i]||'#516bc9')+'">'+I(icons[i]||'Layers',18)+'</i>';
  const buttons=Array.from(select.options,(option,index)=>{
    const button=document.createElement('button');
    button.type='button';
    button.innerHTML=badge(index-1)+esc(option.text);
    button.onclick=()=>{
      select.selectedIndex=index;
      panel.open=false;
      summary.focus({preventScroll:true});
      select.dispatchEvent(new Event('change',{bubbles:true}));
    };
    return button;
  });
  const sync=()=>{
    const index=select.selectedIndex;
    summary.innerHTML=badge(index-1)+'<span><small>分类</small>'+esc(index?select.options[index].text:'选择分类')+'</span>'+I('ChevronDown',17);
    buttons.forEach((b,i)=>b.setAttribute('aria-pressed',String(index===i)));
  };
  grid.append(...buttons.slice(1,-1));
  const actions=document.createElement("aside");
  actions.append(buttons.at(-1),buttons[0]);
  grid.append(actions);
  panel.append(summary,grid);
  const label=select.closest('label');
  label.style.display='none';
  label.after(panel);
  select.addEventListener('change',sync);
  sync();
}
function refreshCategory(){
  const form=categoryForm(val('groupChoice').slice(6));
  ['platform','user','pass','link'].forEach((key,i)=>{
    const field=$('#'+key);
    field.closest('label').querySelector('span').textContent=form[i+1];
    field.placeholder=key==='link'?'https://':'未填写';
  });
  const target=$('#categoryFields');
  for(const key of ['pass','link']){
    const optional=form[0]==='证件'||(form[0]==='API'&&key==='pass');
    const label=$('#'+key).closest('label');
    if(optional)$('#editorMore summary').after(label);
    else target.before(label);
  }
  target.replaceChildren();
  for(const node of $$('#customs .custom')){
    if(node.dataset.template===node.querySelector('input').value && !node.querySelector('textarea').value)node.remove();
    else node.style.display='';
  }
  for(const name of form.slice(5)){
    let node=$$('#customs .custom').find(n=>n.querySelector('input').value===name);
    if(!node){
      $('#customs').insertAdjacentHTML('beforeend',custom({name,value:'',secret:true}));
      node=$('#customs').lastElementChild;
      node.dataset.template=name;
    }
    node.style.display='none';
    const area=node.querySelector('textarea');
    const label=document.createElement('label');
    label.className='input';
    label.innerHTML='<span>'+esc(name)+'</span><textarea rows="1" autocomplete="off" spellcheck="false" autocapitalize="off"></textarea>';
    const control=label.querySelector('textarea');
    control.value=area.value;
    control.oninput=()=>{
      area.value=control.value;
      node.querySelector('[type=checkbox]').checked=true;
      area.classList.add('obscured');
    };
    target.append(label);
  }
}
function edit(d = empty(), isNew = false) {
  if (mobile.matches && isNew && tabCode(mode) === 'home' && kindFilter && !d.platform)
    d.kind = kindFilter;
  if (isNew && mode.startsWith('g:')) d.group = mode.slice(2);
  const groupChoices = [
    ['', '未分类'],
    ...Array.from(new Set([...Object.keys(categoryForms),...groupNames(),d.group].filter(Boolean))).map((v) => ['group:' + v, v]),
    ['__new_group__', '＋ 新建分类…'],
  ];
  modal(
    isNew ? '新增记录' : '编辑记录',
    brandEditor(d) +
      select('groupChoice', '分类', groupChoices, d.group ? 'group:' + d.group : '') +
      '<div id="newGroupWrap" class="newGroupWrap" hidden>' +
      input('newGroup', '新分类名称', '', '例如 家庭、工作') +
      '</div>' +

      input('platform', '平台', d.platform, '例如 Apple、家庭 NAS') +
      input('user', '账号', d.user, '邮箱、手机号或用户名') +
      (/[\r\n]/.test(d.pass)
        ? '<label class="input"><span>多行密码</span><textarea id="pass" autocomplete="off" autocapitalize="off" autocorrect="off" rows="3" spellcheck="false"></textarea>'+
          btn('make','WandSparkles','生成新密码')+'</label>'
        : input(
        'pass',
        '密码',
        d.pass,
        '输入或生成密码',
        'password',
        btn('make', 'WandSparkles', '生成新密码'),
      )) +
      input('link', '网址', d.link, 'https://') +
      '<div id="categoryFields"></div>' +
      '<details id="editorMore"><summary>更多信息</summary>' +
      input('mailBoxInput', '取码邮箱', mailBox(d), '可选，接收邮件验证码', 'email') +
      input('totp', '动态验证码密钥', d.totp, 'Base32 或 otpauth://', 'password') +
      `<label class="input"><span>备注</span><textarea id="note" rows="3" placeholder="添加备注">${esc(d.note)}</textarea></label>` +
      input('name', '别名或编号', d.name) +
      select(
        'kind',
        '资料类型',
        types.map((t) => [t, t]),
        d.kind,
      ) +
      input('tags', '标签', d.tags, '多个标签以逗号分隔') +
      input('expires', '到期日期', d.expires, '', 'date') +
      '<div id="customs">' +
      d.fields.filter(f=>f.name !== '取码邮箱').map(custom).join('') +
      '</div>' +
      action('addField', '自定义字段', 'quiet', 'Plus') +
      '<div id="linkedRows">'+d.refs.map(custom).join('')+'</div>'+action('addRef','添加关联信息','quiet','Plus')+
      (d.legacyRaw ? '<label class="input"><span>原始说明</span><textarea id="rawNote" rows="3"></textarea></label>' : '')+
      (d.legacyRaw || d.refs.length ? '<label class="check danger"><input type="checkbox" id="removeLegacy">保存时移除'+[d.legacyRaw && '原始说明',d.refs.length && '关联信息'].filter(Boolean).join('和')+'</label>'  : '')+
      '</details>',
    action('close', '取消', 'secondary') + action('ok', '保存'),
    async () => {
      const base = savedRecord(d,isNew);
      let r = { ...d, changed: now() };
      for (let k of [
        'platform',
        'user',
        'link',
        'kind',
        'totp',
        'name',
        'tags',
        'expires',
      ])
        r[k] = editorValue(k,true);
      const groupChoice = val('groupChoice');
      r.group =
        groupChoice === '__new_group__'
          ? val('newGroup').trim()
          : groupChoice.startsWith('group:')
            ? groupChoice.slice(6)
            : '';
      if(r.group!==base.group)checkGroupName(r.group);
      if (groupChoice === '__new_group__') need(r.group, '请输入新分类名称');
      r.icon = editorIcon();
      r.note = editorValue('note');
      r.pass = editorValue('pass');
      r.refs=linkedValues(false);
      if($('#rawNote'))r.legacyRaw=editorValue('rawNote');
      r.linkCleared=!r.link && !!(base.link||base.linkCleared||editorSource.d.linkCleared||$('#link').dataset.edited);
      if ($('#removeLegacy')?.checked){r.refs=[];r.legacyRaw=''}
      need(r.platform||r.name, '请填写平台或名称');
      if (r.link && r.link !== base.link) {
        const url = websiteUrl(r.link);
        need(url, '请输入网址或 IP:端口，地址中不能包含账号密码');
        r.link = url;
      }
      if (r.totp && (isNew || r.totp !== base.totp)) {
        need(!existingToken(r.totp,r.uid),'此口令已保存，请在验证码页查看');
      }
      r.fields = $$('#customs .custom')
        .filter(keepField).map(n=>readField(n));
      need(
        r.fields.every((f) => f.name || !f.value),
        '请补全自定义字段或移除空项',
      );
      need(!r.fields.some(f=>f.name==='取码邮箱'), '请使用上方的取码邮箱栏');
      r.fields = withMailbox(r.fields, editorSource, true);
      rememberPassword(base,r);
      if (
        r.user &&
        (isNew || r.user !== base.user || r.platform !== base.platform) &&
        db.rows.some(
          (x) => !x.trash && x.uid !== r.uid && x.platform === r.platform && x.user === r.user,
        ) &&
        !confirm('已有相同账号，仍要保存吗？')
      )
        return;
      await commit(
        { ...db, rows: isNew ? [r, ...db.rows] : db.rows.map((x) => (x.uid === r.uid ? r : x)) },
        '已保存',
        () => {
          if (mobile.matches) {
            if (opened || isNew) selected = r.uid;
            if (isNew && !opened && mode === 'all' && !kindFilter && !q) {
              detailY = $('#records').scrollTop;
              opened = true;
            }
            return;
          }
          if (!subset(mode).some((x) => x.uid === r.uid)) mode = 'all';
          q = '';
          selected = r.uid;
          opened = true;
        },
      );
      if (!mobile.matches) $('.selected')?.scrollIntoView({ block: 'nearest' });
    },
  );
  const top=sheet.querySelector('header');
  top.classList.add('editTop');
  if(!top.querySelector('.sheetUp'))top.querySelector('h2').before(sheet.querySelector('footer [data-a=close]'));
  top.querySelector('.ib:last-child').replaceWith(sheet.querySelector('footer [data-a=ok]'));
  sheet.querySelector('footer').remove();
  const dateField=$('#expires');
  if(d.expires && !dateField.value){
    dateField.type='text';
    dateField.value=d.expires;
  }
  if ($('#pass').tagName === 'TEXTAREA') $('#pass').value = d.pass;
  $('#note').value = d.note;
  if($('#rawNote'))$('#rawNote').value = d.legacyRaw || '';
  const initial=new Map();
  for(const field of sheet.querySelectorAll('input,select,textarea')){
    if(field.id)initial.set(field.id,field.value);
  }
  editorSource = { d, isNew, initial };
  const original=d.fields.filter(f=>f.name!=='取码邮箱');
  $$('#customs .custom').forEach((n,i)=>bindField(n,original[i]));
  $$('#linkedRows .custom').forEach((n,i)=>bindField(n,d.refs[i]));
  sheet.querySelectorAll('[data-a=see]').forEach(el=>el.remove());
  sheet.querySelector('header h2').insertAdjacentHTML('afterend',privacyButton());
  setupCategoryPanel();
  refreshCategory();
  maskEditor();
  chooseBrand();
  $('#link').addEventListener('input',()=>$('#link').dataset.edited='1');
  for(const field of sheet.querySelectorAll('input,textarea')){
    field.autocomplete='off';field.setAttribute('data-1p-ignore','');field.setAttribute('data-lpignore','true');
  }
  $('#newGroupWrap').hidden = $('#groupChoice').value !== '__new_group__';
  sheet.querySelector('.formbody').oninput = () => (dirty = true);
  sheet.querySelector('.formbody').onchange = (e) => {
    if (e.target.id === 'groupChoice') {
      refreshCategory();maskEditor();
      const creating = e.target.value === '__new_group__';
      $('#newGroupWrap').hidden = !creating;
      dirty = true;
      if (creating) $('#newGroup').focus();
    }
    if (e.target.id === 'newGroup') dirty = true;
    if (e.target.type === 'checkbox')
      e.target
        .closest('.custom')
        ?.querySelector('textarea')
        .classList.toggle('obscured', e.target.checked);
  };
}
let clipTimer, clipGeneration=0;
async function expireOwnedClip(value) {
  const generation=++clipGeneration;
  clearTimeout(clipTimer);
  try {
    const digest=async v=>new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(v)));
    const expected=await digest(value);
    value=null;
    if(generation!==clipGeneration)return;
    clipTimer=setTimeout(async()=>{
      try{
        if(!document.hasFocus() || (await navigator.permissions.query({name:'clipboard-read'})).state!=='granted')return;
        const items=await navigator.clipboard.read();
        if(items.length!==1||items[0].types.length!==1||items[0].types[0]!=='text/plain')return;
        const actual=await digest(await (await items[0].getType('text/plain')).text());
        if(generation===clipGeneration && document.hasFocus() && expected.every((v,i)=>actual[i]===v))
          await navigator.clipboard.writeText('');
      }catch{}
    },45000);
  }catch{}
}
async function copy(text, token = epoch, record = null, what = '') {
  if (token !== epoch || !db) return;
  try {
    await navigator.clipboard.writeText(text);
    expireOwnedClip(text);
    if (token === epoch) {

      if (record) recent.set(record.uid, now());
      toast(what ? what + '已复制' : '已复制到剪贴板');
    }
  } catch {
    if (token === epoch) toast('浏览器未允许复制，请检查剪贴板权限');
  }
}
async function run(a, v, b) {
  if(['saveGen','copyGen','roll','use'].includes(a) && $('#len') &&
    ($('#len').dataset.tracking || +val('len')!==genState?.n))return toast('请先松开长度滑杆');
  let d = cur(),
    token = epoch;
  if (a === 'close') return dismiss();
  if (a === 'dismissAll') {
    if (dirty && !confirm('放弃尚未保存的编辑？')) return;
    return dismiss(true);
  }
  if (a === 'submit') return submit(v);
  if (a === 'retry') return boot();
  if (a === 'demo') {
    if (failed || draftBox) return toast('请先解锁并处理上次修改');
    return startDemo();
  }
  if (a === 'see') {
    let x = $('#' + v);
    x.type = x.type === 'password' ? 'text' : 'password';
    b.innerHTML = I(x.type === 'password' ? 'Eye' : 'EyeOff');
    if (x.type === 'text')
      setTimeout(() => {
        if (x.isConnected) {
          x.type = 'password';
          b.innerHTML = I('Eye');
        }
      }, 15000);
    return;
  }
  if (!db) return;
  if (failed && !['reload', 'rescue', 'lock', 'sync'].includes(a)) {
    return modal(
      '仍有未保存的修改',
      info('先下载未保存的副本，再重新加载。') +
        action('rescue', '下载未保存的加密副本', 'secondary wide', 'Download'),
      action('reload', '重新加载', 'primary'),
    );
  }
  const patch = (p, msg, after) =>
    commit({ ...db, rows: db.rows.map((x) => (x.uid === selected ? { ...x, ...p, changed:now() } : x)) }, msg, after);
  switch (a) {
    case 'previewToken':return previewToken();
    case 'clearToken':$('#tokenSeed').value='';$('#tokenTitle').value='';$('#tokenPreview').hidden=true;return;
    case 'copyToken':return copy(await otp(val('tokenSeed').trim()));
    case 'saveToken':{
      const totp=val('tokenSeed').trim(),platform=val('tokenTitle').trim();
      if(!platform)return toast('请填写记录名称');
      if($('#tokenPreview').hidden||totp.length<8)return toast('请先查询动态口令');
      const match=existingToken(totp);
      if(match){q='';selected=match.uid;opened=true;draw();return toast('此口令已保存，已打开已有记录');}
      const row={...empty(),totp,platform,changed:now()};
      return commit({...db,rows:[row,...db.rows]},'动态口令已保存',()=>{selected=row.uid;q='';});
    }
    case 'singleLookup':if(val('singleAddress').trim())return queryMail(val('singleAddress').trim());return;
    case 'refreshMail':return currentMail?currentMail.refresh():resumeMail();
    case 'moreMail':return currentMail?.more();
    case 'mailCode':{
      const address=mailBox(db.rows.find(row=>row.uid===v)||d);
      requestedMailbox=address;
      go('mail');
      return;
    }
    case 'allMail':return queryMail();
    case 'deleteMail':{
      if(!confirm('从 NAS 删除这封邮件？所有设备都将同步移除。'))return;
      const panel=currentMail;
      await request('inbox/delete?id='+encodeURIComponent(v),'POST');
      if(panel===currentMail){panel?.refresh();toast('已删除邮件');}
      return;
    }
    case 'copyMail': return currentMail?.copy(v);
    case 'mailDetail': currentMail?.detail(v,b); return;
    case 'showEventLog': return showEventLog();
    case 'clearLog': eventLog = []; localStorage.removeItem('mimaji-event-log'); dismiss(); return toast('日志已清空');
    case 'clearLegacyInfo': {
      const count = legacyInfoCount();
      if (!count) return toast('当前密码库没有旧版原始说明或关联信息');
      return modal(
        '清除原始说明与关联信息',
        info(`将从 ${count} 条记录中删除旧版原始说明和关联信息。`) +
          info('账号、密码、备注、自定义字段、分类和密码历史都会保留。此操作无法撤销，请先确认。'),
        action('close', '取消', 'secondary') +
          action('confirmClearLegacyInfo', '确认清除', 'primary red', 'Trash2'),
      );
    }
    case 'confirmClearLegacyInfo': {
      const count = legacyInfoCount();
      if (!count) return dismiss();
      const rows = db.rows.map((r) => {
        const clean = { ...r, refs: [] };
        delete clean.legacyRaw;
        return clean;
      });
      return commit(
        { ...db, rows },
        `已清除 ${count} 条记录的原始说明与关联信息`,
      );
    }
    case 'tab':
      return changeTab(v);
    case 'saved':
      return showSaved();
    case 'expand':
      return expandPanel(v);
    case 'restoreRow':
      return rowAction(a, v);
    case 'filters':
      return openFilters();
    case 'resetView':
      $('#sortChoice').value = 'new';
      $('#kindChoice').value = '';
      return;
    case 'clearKind':
      kindFilter = '';
      return draw();
    case 'recordPage':{
      const next=Number(v);
      if(!Number.isSafeInteger(next)||next<0||next*pageSize>=matchingIds.length)return;
      recordPage=next;selected=matchingIds[next*pageSize];opened=false;
      drawList();$('#records').scrollTop=0;return;
    }
    case 'selectRows':
      return toggleSelect();
    case 'pickRow':
      if(!selectedBatch)return;
      if (selectedBatch.has(v)) selectedBatch.delete(v);
      else selectedBatch.add(v);
      return updateBulk();
    case 'toggleAll': {
      if(!selectedBatch)return;
      const els = matchingIds;
      selectedBatch =
        selectedBatch.size === els.length ? new Set() : new Set(els);
      return updateBulk();
    }
    case 'saveGen':
      return saveGen();
    case 'fastpass':
    case 'fastuser':
    case 'fastcode':
    case 'quick':
    case 'rowedit':
    case 'rowtrash':
    case 'rowstar':
      return rowAction(a, v);
    case 'ok':
      return modalFn?.();
    case 'lock':
      return lock();
    case 'logout':
      await request('logout', 'POST');
      lock();
      return gate();
    case 'reload':
      if (confirm('确定已下载需要保留的内容？重新加载将舍弃未保存的修改。')) location.reload();
      return;
    case 'rescue':
      download(failed, '未同步副本');
      return;
    case 'sync':
      if (failed) return run('settings');
      if (demo) return toast('演示库使用虚构数据，不会保存');
      return refresh(true);
    case 'menu':
      return modal(
        '密码集',
        menu() +
          option('syncNow', demo ? '演示模式' : sync, 'CloudCheck') +
          option('settings', '设置', 'Settings') +
          option('lock', demo ? '退出演示' : '立即锁定', 'LockKeyhole'),
      );
    case 'syncNow':
      dismiss(true);
      return run('sync');
    case 'settings':
      return settings();
    case 'backup':
      return backups();
    case 'mailGrant':{
      if(!key||demo)return;
      const state=await (await request('mail-grant')).json();
      if(token!==epoch)return;
      const hex=data=>Array.from(data,x=>x.toString(16).padStart(2,'0')).join('');
      const existing=/^[0-9a-f]{64}$/.test(db.mailGrant);
      if(state.configured){
        return modal('邮件访问保护',info(state.matched?'已启用。其他设备同步密码库后即可使用。':'当前密码库与 NAS 的邮件授权不匹配。请同步或恢复带原授权的密码库。已保留现有配置。'),action('close','关闭'));
      }
      const base=etag;
      return modal('启用邮件保护',info('授权将保存在加密密码库中，NAS 自动保存校验值。其他设备同步后即可使用。无需修改容器配置。')+
        (state.fresh?'':input('confirmDevice','请再次验证设备访问码','','仅用于本次确认','password')),
        action('ok','启用邮件保护'),async()=>{
          need(base===etag && !failed,'请先同步密码库并处理未保存修改');
          if(!state.fresh){
            const code=val('confirmDevice').trim();
            need(code,'请输入设备访问码');
            try{await request('connect','POST',code)}
            catch(e){if(e.status===401)throw Error('设备访问码不正确');throw e}
          }
          if(token!==epoch || base!==etag)return;
          const grant=existing?db.mailGrant:hex(random(32));
          if(!existing)await commit({...db,mailGrant:grant},'已保存授权，正在配对');
          if(token!==epoch || failed || db?.mailGrant!==grant)return;
          try{
            await request('mail-grant','POST',undefined,{'If-Match':etag});
          }catch(e){
            if(token===epoch)modal('邮件配对未完成',info(e.message+'。授权已保留，可重新打开邮件访问保护再试。'),action('close','关闭'));
            return;
          }
          if(token!==epoch)return;
          dismiss(true);draw();toast('邮件保护已启用，其他设备请同步密码库');
        });
    }
    case 'davForget':
      localStorage.removeItem('mimaji.dav.v1');
      $('#davUser').value=$('#davSecret').value='';
      $('#davKeep').checked=false;
      b.hidden=true;
      return toast('已清除本机凭据');
    case 'dailyReport':{
      if(demo||!key)return;
      const report=await (await request('backups')).json();
      if(token!==epoch||!db)return;
      return modal('自动备份与记录',
        info(esc(report.summary))+
        info('NAS 每 15 分钟检查一次变更，每个目标每 24 小时最多成功一次。保留最近 30 份本地加密库，不自动删除云端文件。启用方式见测试包。')+
        (report.events.length?report.events.map(e=>'<div class="card" style="padding:12px;overflow-wrap:anywhere"><small>'+esc(new Date(e.at).toLocaleString())+'</small><br>'+esc(e.message)+'</div>').join(''):info('还没有自动备份记录。')),
        action('close','完成'));
    }
    case 'nutstore':{
      if(demo||!key)return;
      const storage='mimaji.dav.v1',aad=enc.encode('mimaji.dav.v1|'+location.origin+'|'+salt);
      let saved=null,exists=false;
      try{
        const raw=localStorage.getItem(storage);
        if(raw){
          exists=true;
          const data=JSON.parse(raw);
          saved=JSON.parse(dec.decode(await crypto.subtle.decrypt({name:'AES-GCM',iv:bytes(data.iv),additionalData:aad},key,bytes(data.ct))));
        }
      }catch{}
      if(token!==epoch||!key)return;
      modal('坚果云备份',info('只上传 NAS 当前保存的加密密码库。坚果云账号与第三方应用密码将通过 NAS 发送至坚果云，成功后可在此浏览器加密记住。公用设备请取消勾选。')+
        input('davUser','坚果云账号','','注册邮箱')+input('davSecret','第三方应用密码','','请勿使用登录密码','password')+
        '<label class="check"><input id="davKeep" type="checkbox" checked>在此浏览器记住账号和应用密码</label>'+
        (exists?action('davForget','清除本机凭据','quiet'):''),

        action('ok','备份加密密码库'),async()=>{
          const account=val('davUser').trim(),secret=val('davSecret').trim();
          need(account&&secret&&!account.includes(':'),'请输入账号和第三方应用密码');
          const keep=$('#davKeep').checked;
          let res;
          try{res=await request('nutstore','POST',JSON.stringify({account,secret}),{'If-Match':etag})}
          catch(e){
            if(e.davCode){
              const hint={401:'请使用坚果云账号和第三方应用密码',403:'请检查应用授权和目录写入权限',404:'请检查备份目录',409:'请检查 Mimaji 文件夹',412:'文件冲突，请重试',429:'请求过于频繁，请稍后再试',507:'云空间不足'}[e.davCode];
              throw Error((e.davStage==='MKCOL'?'创建目录':e.davStage==='GET'?'读回校验':'上传')+'失败 ('+e.davCode+') · '+(hint||'请检查 WebDAV 服务'));
            }
            if(e.status===403)throw Error('坚果云拒绝访问，请检查账号、应用密码及写入权限');
            if(e.status===502)throw Error('坚果云暂时不可用，请检查 NAS 网络与云空间');
            throw e;
          }
          const result=await res.json();
          if(token!==epoch)return;
          let message=(result.verified?'读回校验通过 · '+result.bytes+' 字节 · ':'已上传，未验证 · ')+result.name;
          try{
            if(keep){
              const iv=random(12);
              const ct=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:aad},key,enc.encode(JSON.stringify({account,secret})));
              if(token!==epoch)return;
              localStorage.setItem(storage,JSON.stringify({iv:b64(iv),ct:b64(ct)}));
            }else localStorage.removeItem(storage);
          }catch{message='备份成功，本机凭据更新失败'}
          if(token!==epoch)return;
          dismiss(true);logEvent('坚果云备份','成功');toast(message);
        });
      if(saved){$('#davUser').value=saved.account;$('#davSecret').value=saved.secret}
      return;
    }
    case 'organizeHistory':return reviewHistory();
    case 'groupsEdit':{
      const groups=groupNames(),base=etag;
      modal('分组管理',select('groupSource','操作',[['','＋ 新增分组'],...groups.map(g=>[g,g+' · '+db.rows.filter(r=>r.group===g).length+' 条'])],'')+
        input('groupDest','分组名称','','例如 家庭、工作')+info('最多 64 个字符。改名、合并或移除会同步更新回收站内的分组，记录会保留。'),
        action('ok','新增分组'),async()=>{
          const from=val('groupSource'),to=val('groupDest').trim();
          need(etag===base,'密码库已更新，请关闭后重试');
          checkGroupName(to);
          need(from||to,'请填写分组名称');
          need(from!==to,'分组名称未变化');
          need(from||!groups.includes(to),'分组已存在');
          const count=db.rows.filter(r=>r.group===from).length;
          if(from&&!confirm((to?(groups.includes(to)?'合并到':'重命名为')+'「'+to+'」':'移除分组「'+from+'」')+'？涉及 '+count+' 条记录（含回收站），记录不会删除。'))return;
          const names=new Set(storedGroups());
          names.delete(from);
          if(to)names.add(to);
          const rows=from?db.rows.map(r=>r.group===from?{...r,group:to,changed:now()}:r):db.rows;
          await commit({...db,savedGroups:[...names],rows},'分组已更新',()=>{if(from&&mode==='g:'+from)mode=to?'g:'+to:'all'});
        });
      const update=()=>{
        const button=sheet.querySelector('[data-a=ok]');
        button.textContent=!val('groupSource')?'新增分组':!val('groupDest').trim()?'移除分组':'确认修改';
        button.setAttribute('aria-label',button.textContent);
      };
      $('#groupSource').onchange=()=>{$('#groupDest').value=val('groupSource');update()};
      $('#groupDest').oninput=update;
      return;
    }
    case 'batch':
      return batchDialog();
    case 'pickall': {
      let nodes = $$('[data-batch]'),
        checked = nodes.some((x) => !x.checked);
      nodes.forEach((n) => (n.checked = checked));
      nodes[0]?.dispatchEvent(new Event('change',{bubbles:true}));
      return;
    }
    case 'batchGroup':
    case 'batchTrash':
    case 'batchRestore':
    case 'batchFav':
      return doBatch(a);
    case 'csv':
      if (demo) return toast('请在 NAS 连接后导入');
      return importCSV();
    case 'import':
      if (demo) return toast('请在 NAS 连接后导入');
      return importFile();
    case 'export':
      if (demo) return toast('演示库不保存数据');
      {
        let box = await seal(db, key, salt);
        if (token === epoch) download(box);
        return;
      }
    case 'change':
      return modal(
        '更换主密码',
        input('current', '当前主密码', '', '', 'password') +
          input('newpw', '新主密码', '', '至少 12 个字符', 'password') +
          input('again', '确认新主密码', '', '', 'password') +
          info('新密码仅用于新版本。旧的加密备份仍使用原密码，其他页面需要重新解锁。'),
        action('ok', '确认更换'),
        async () => {
          const old = val('current'),
            p = val('newpw'),
            k = key,
            s = salt,
            data = db;
          need(p === val('again') && p.length >= 12, '请输入两次相同的新主密码，至少 12 个字符');
          await unseal(await seal(data, k, s), await derive(old, s));
          let ns = b64(random(16)),
            nk = await derive(p, ns);
          if (token === epoch) await commit(data, '主密码已更换', () => {}, nk, ns);
        },
      );
    case 'mode':
      return go(v);
    case 'togglePrivacy':
      maskOverride=!isHidden();
      if(sheet.open&&editorSource){maskEditor();draw();return;}
      const seed=$('#tokenSeed')?.value, title=$('#tokenTitle')?.value, preview=$('#tokenPreview')?.hidden===false;
      dismiss(true);draw();
      if(seed&&$('#tokenSeed')){$('#tokenSeed').value=seed;$('#tokenTitle').value=title||'';if(preview)await previewToken();}
      return toast(isHidden()?'本次已隐藏详情':'本次已显示详情');
    case 'types':
      return modal(
        '资料类型',
        types
          .filter((t) => subset('t:' + t).length)
          .map((t, j) => nav('t:' + t, 'Folder', t, groupColors[j % 5], subset('t:' + t).length))
          .join('') || info('尚未添加任何资料'),
      );
    case 'clear':
      q = '';
      return draw();
    case 'item':
      return openItem(v);
    case 'back':
      return phoneBack();
    case 'sort':
      return modal(
        '排序方式',
        [
          ['new', '最近更新'],
          ['recent', '最近复制（本次解锁）'],
          ['az', '按名称'],
          ['group', '按分类'],
        ]
          .map(([id, t]) => option('order', t, id === ordering ? 'Check' : 'ArrowDownUp', id))
          .join(''),
      );
    case 'order':
      ordering = v;
      dismiss();
      drawList();
      $('#records').scrollTop = 0;
      return;
    case 'fav':
      return patch({ fav: !d.fav }, d.fav ? '已取消收藏' : '已收藏');
    case 'gen':
      return generator();
    case 'roll':
      return roll();
    case 'copyGen':
      return copy(genState.value, epoch, null, '密码');
    case 'use':
      edit({ ...empty(), platform: genState.name, pass: genState.value }, true);
      dirty = true;
      return;
    case 'make':
      if (!val('pass') || confirm('替换当前输入的密码？保存后生效。')) {
        $('#pass').value = generate();
        dirty = true;
        toast('已生成 20 位密码');
      }
      return;
    case 'add':
      return edit(empty(), true);
    case 'edit':
      return edit(d);
    case 'addRef':
      $('#linkedRows').insertAdjacentHTML('beforeend',custom());
      $('#linkedRows .custom:last-child input').focus();dirty=true;return;
    case 'addField':
      $('#customs').insertAdjacentHTML('beforeend', custom());
      $('#customs .custom:last-child input').focus();
      return;
    case 'remove':
      b.closest('.custom').remove();
      dirty = true;
      return;
    case 'copy':
      return copy(v==='link' ? siteFor(d)||d.link : getVal(d,v),token,d);
    case 'openSite': {
      const site = websiteUrl(v);
      if (!site) return toast('网站地址无效');
      const tab = window.open(site, '_blank', 'noopener,noreferrer');
      if (tab) tab.opener = null;
      return;
    }
    case 'code':
      return copy(await otp(d.totp), token, d);
    case 'more':
      return modal(
        '更多操作',
        option('duplicate', '复制为新账号', 'Copy') +
          option('trash', '移至回收站', 'Trash2', '', 'danger'),
      );
    case 'duplicate':
      return edit(
        { ...d, uid: uid(), name: (d.name || d.platform) + ' 副本', legacyRaw: '', refs: [], history: [], fav: false },
        true,
      );
    case 'trash':
      return modal(
        '移至回收站？',
        info(recordTitle(d) + ' 可在回收站中恢复。'),
        action('close', '取消', 'secondary') + action('ok', '移至回收站', 'primary red'),
        () => patch({ trash: now() }, '已移至回收站', () => (opened = false)),
      );
    case 'restore':
      return patch({ trash: 0 }, '已恢复', () => (opened = false));
    case 'erase':
      return modal(
        '永久删除？',
        info('将从当前密码库永久删除「' + recordTitle(d) + '」。已有历史备份仍会保留此项。'),
        action('close', '取消', 'secondary') + action('ok', '永久删除', 'primary red'),
        () =>
          commit(
            { ...db, rows: db.rows.filter((x) => x.uid !== selected) },
            '已删除',
            () => (opened = false),
          ),
      );
    case 'clearTrash': {
      const count = db.rows.filter((x) => x.trash).length;
      if (!count) return toast('回收站已经是空的');
      return modal(
        '清空回收站？',
        info(`将永久删除回收站中的 ${count} 条记录，此操作无法撤销。NAS 历史备份中可能仍保留这些记录。`) +
          info('建议先确认重要记录已恢复或已备份。'),
        action('close', '取消', 'secondary') +
          action('confirmClearTrash', '永久清空', 'primary red', 'Trash2'),
      );
    }
    case 'confirmClearTrash': {
      const count = db.rows.filter((x) => x.trash).length;
      return commit(
        { ...db, rows: db.rows.filter((x) => !x.trash) },
        `已清空回收站（${count} 条）`,
        () => {
          activePanel = 'trash';
          opened = false;
        },
      );
    }
  }
}
document.addEventListener('click', async (e) => {
  let b = e.target.closest('[data-a]');
  if (!b || busy) return;
  let a = b.dataset.a,
    token = epoch;
  if (a === 'sync' || a === 'syncNow') {
    await run(a);
    return;
  }
  busy = true;
  document.body.classList.add('working');
  try {
    await run(a, b.dataset.v, b);
  } catch (error) {
    if (token === epoch && (a === 'submit'||a==='bio'))
      logEvent({connect:'设备认证',create:'创建主密码',unlock:'解锁密码库',offline:'离线解锁'}[b.dataset.v] || '登录', '失败');
    if (token === epoch && error.status === 401 && (a === 'submit'||a==='bio') && b.dataset.v !== 'connect') {
      gate('connect');
      return;
    }
    if (token === epoch) {
      let n = sheet.open ? $('#sheet .error') : $('.gatecard .error');
      if (n) n.textContent = error.message;
      else toast(error.message);
    }
  } finally {
    busy = false;
    syncBack();
    document.body.classList.remove('working');
  }
});
document.addEventListener('keydown', (e) => {
  if (e.isComposing) return;
  if (e.key === 'Enter' && !db && e.target.tagName === 'INPUT') {
    e.preventDefault();
    $('[data-a=submit]')?.click();
  }
  if (!db) return;
  if (sheet.open) {
    if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') $('#sheet [data-a=ok]')?.click();
    return;
  }
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
    e.preventDefault();
    root.classList.remove('opened');
    opened = false;
    if (selectedBatch) toggleSelect();
    if (!$('#query')) go('all');
    $('#query').focus();
    $('#query').select();
  }
  if (e.key === 'Escape') {
    if (
      mobile.matches &&
      (opened || selectedBatch || mode === savedMode || (mode === 'me' && activePanel))
    )
      navigateBack();
    else if (opened) run('back');
    else if (q) run('clear');
  }
  if (!mobile.matches && ['ArrowDown', 'ArrowUp'].includes(e.key)) {
    let r = $('.record.selected'),
      n = e.key === 'ArrowDown' ? r?.nextElementSibling : r?.previousElementSibling;
    if (n) {
      e.preventDefault();
      openItem(n.dataset.v);
      n.scrollIntoView({ block: 'nearest' });
    }
  }
});
document.addEventListener('keydown',e=>{if(e.key==='Tab')document.body.classList.add('keyboard')},true);
document.addEventListener('pointerdown',()=>document.body.classList.remove('keyboard'),true);
for (let name of ['keydown', 'pointerdown', 'wheel', 'touchstart', 'input', 'click'])
  document.addEventListener(
    name,
    () => {
      if (db && idleFor() >= db.timeout * 60000) lock();
      noteActivity();
    },
    { passive: true, capture: true },
  );
document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    document.body.classList.add('away');
    if(db && mode==='mail'){stopMail();$('#mailResult')?.replaceChildren()}
    if(db && idleFor()>=db.timeout*60000){lock();return}
    if (db) {
      detail();
      for (let x of $$('input[type=text]'))
        if (x.parentNode.querySelector('[data-a=see]')) x.type = 'password';
    }
  } else {
    if (db && idleFor() >= db.timeout * 60000) lock();
    document.body.classList.remove('away');
    resumeMail();
    tick();
    refresh();
  }
});
window.addEventListener('pagehide', () => {
  if (db) lock();
});
window.addEventListener('beforeunload', (e) => {
  if ((((dirty || busy) && db) || failed || draftBox) && !demo) {
    e.preventDefault();
    e.returnValue = '';
  }
});
sheet.addEventListener('cancel', (e) => {
  if (busy) e.preventDefault();
});
setInterval(tick, 1000);
setInterval(() => {
  if (!document.hidden) refresh();
}, 12000);
boot();

function savedRecord(d,isNew){
      const base = isNew ? empty() : db.rows.find(x => x.uid === d.uid);
      need(base, '原记录已不存在，请重新打开');
      return base;
}
function rememberPassword(base,r){
      if (base.pass && base.pass !== r.pass)
        r.history = [{ name: date(now()) + ' 替换', value: base.pass, secret: true }, ...base.history].slice(
          0,
          Math.max(5,base.history.length),
        );
}
