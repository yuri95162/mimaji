function recordFingerprint(row) {
  return JSON.stringify(row, (_, value) =>
    value && typeof value === 'object' && !Array.isArray(value)
      ? Object.fromEntries(Object.keys(value).sort().map(k => [k, value[k]]))
      : value);
}
function importCSV() {
  modal(
    '导入 CSV',
    info(
      '选择带表头的 UTF-8 文件，支持账号、密码、网站、名称、备注、分类和 TOTP。密码保留空格，不自动识别成网址。',
    ) +
      '<input id="csvfile" type="file" accept=".csv,.tsv">' +
      info('仅在本地解析。CSV 文件含明文密码，请妥善保管。'),
    action('ok', '检查文件'),
    async () => {
      let f = $('#csvfile').files[0],
        token = epoch;
      need(f && f.size <= 5 * 1024 * 1024, '请选择 5 MB 以内的 CSV 文件');
      let text = await f.text();
      if (epoch !== token) return;
      let lines;
      try {
        lines = csvTable(
          text.replace(/^\uFEFF/, ''),
          text.split(/\r?\n/)[0].includes('\t') ? '\t' : ',',
        );
      } catch {
        throw Error('请检查 CSV 的引号和分隔符');
      }
      const names = {
        platform: ['platform', '平台', '网站名称', 'service'],
        name: ['名称', 'name', 'title', '编号'],
        user: ['账号', '用户名', '邮箱', 'username', 'user', 'login_username', 'email', '登录名'],
        pass: ['密码', 'password', 'pass', 'login_password'],
        totp: ['2fa', '2fa 密钥', 'totp', 'login_totp', 'otp'],
        note: ['备注', 'notes', 'note'],
        link: ['网站', '网址', 'url', 'link', 'login_uri', '地址'],
        group: ['分类', '分组', 'group', 'folder'],
        tags: ['标签', 'tags'],
      };
      const head = lines.shift() || [],
        keys = head.map((s) =>
          Object.keys(names).find((k) => names[k].includes(s.trim().toLowerCase())),
        );
      need(keys.includes('pass') || keys.includes('user'), '未找到账号或密码列，请检查第一行表头');
      const candidates = [],
        bad = [],
        invalid = [];
      const sig = (r) =>
        recordFingerprint([
          r.platform,
          r.name,
          r.user,
          r.pass,
          r.link,
          r.totp,
          r.fields,
          r.note,
          r.group,
          r.tags,
        ]);
      let known = new Set(db.rows.filter(r => !r.trash).map(sig)),
        duplicates = 0;
      lines.forEach((cells, i) => {
        if (cells.length !== keys.length) {
          bad.push(i + 2);
          return;
        }
        let r = empty();
        cells.forEach((v, j) => {
          if (!v) return;
          let k = keys[j];
          if (k && !r[k]) r[k] = v;
          else r.fields.push({ name: head[j] || '附加信息', value: v, secret: true });
        });
        if (!r.platform && r.name) {
          r.platform = r.name;
          r.name = '';
        }
        if (!r.platform && r.link)
          try {
            r.platform = new URL(r.link).hostname;
          } catch {}
        r.platform = r.platform || '未分类';
        if (r.totp)
          try {
            otpConfig(r.totp);
          } catch {
            invalid.push(i + 2);
          }
        r.changed = now();
        candidates.push(r);
      });
      need(!bad.length, '以下行列数不一致，请修正后重试。行号 ' + bad.slice(0, 12).join('、'));
      need(!invalid.length, '以下行的 TOTP 无效，请修正后重试。行号 ' + invalid.slice(0, 12).join('、'));
      resolveImportGroups(candidates);
      const list = candidates.filter(r => {
        const key=sig(r);
        if(known.has(key)){duplicates++;return false;}
        known.add(key);
        return true;
      });
      modal(
        '确认导入',
        info(
          '可新增 ' +
            list.length +
            ' 条，空密码 ' +
            list.filter((r) => !r.pass).length +
            ' 条，跳过重复 ' +
            duplicates +
            ' 条。相同账号的不同密码将分别保留。',
        ) +
          info(
            '列映射顺序为 ' +
              keys
                .map(
                  (k) =>
                    ({
                      name: '名称',
                      platform: '平台',
                      pass: '密码',
                      user: '账号',
                      link: '网址',
                      note: '备注',
                      group: '分类',
                      tags: '标签',
                      totp: '验证码密钥',
                    })[k] || '保密字段',
                )
                .join('、'),
          ),
        list.length ? action('ok', '确认导入') : action('close', '关闭'),
        () =>
          commit({ ...db, rows: [...db.rows, ...list] }, '导入完成', () => {
            if (mobile.matches && mode === 'me') return;
            mode = 'all';
            q = selected = '';
            opened = false;
          }),
      );
    },
  );
}

function batchDialog() {
  const byId=new Map(db.rows.map(r=>[r.uid,r]));
  const rows = mode === 'me' ? subset('all') : matchingIds.map(id=>byId.get(id)).filter(Boolean);
  need(rows.length, '请先选择有记录的分类');
  modal(
    '批量整理',
    '<div class="pickSummary"><strong id="batchCount"></strong>'+action('pickall','全选','quiet')+'</div>'+
      rows
        .map(
          (r) =>
            `<label class="check"><input type="checkbox" data-batch="${r.uid}"><span class="clip">${esc(recordTitle(r))} · ${esc(isHidden() ? '••••' : sub(r))}</span></label>`,
        )
        .join(''),
    mode === 'trash'
      ? action('batchRestore', '恢复')
      : action('batchTrash', '回收站', 'secondary') +
          action('batchFav', '收藏', 'secondary') +
          action('batchGroup', '移动分类'),
  );
  const count=$('#batchCount');
  function update(){
    const n=$$('[data-batch]:checked').length;
    count.textContent='已选 '+n+' / '+rows.length;
    sheet.querySelector('[data-a=pickall]').textContent=n===rows.length?'取消全选':'全选';
    sheet.querySelectorAll('footer button').forEach(el=>el.disabled=!n);
  }
  sheet.querySelector('.formbody').addEventListener('change',update);
  update();
}
function checkGroupName(name){
  need(!['全部','收藏','回收站'].includes(name.trim()),'该名称已用于系统分类，请换个分类名');
  need([...name.trim()].length<=64 && !/[\x00-\x1f\x7f-\x9f]/.test(name.trim()),'分类名最多 64 个字符，不能包含控制字符');
  return name.trim();
}
function doBatch(a) {
  let ids = selectedBatch
    ? new Set(selectedBatch)
    : new Set($$('[data-batch]:checked').map((x) => x.dataset.batch));
  need(ids.size, '请先选择记录');
  let msg = {
    batchFav: '加入收藏',
    batchGroup: '移动分类',
    batchTrash: '移至回收站',
    batchRestore: '恢复记录',
  }[a];
  modal(
    msg,
    info('将对选中的 ' + ids.size + ' 条记录执行操作。') +
      (a === 'batchGroup' ? input('dest', '分类名称', '', '选择或输入新分类，留空移出分类').replace('<input ', '<input list="knownGroups" ') + '<datalist id="knownGroups">'+groupNames().map(g=>'<option value="'+esc(g)+'"></option>').join('')+'</datalist>' : ''),
    action('ok', '确定'),
    () =>
      commit(
        {
          ...db,
          rows: db.rows.map((r) =>
            ids.has(r.uid)
              ? {
                  ...r,changed:now(),
                  ...(a === 'batchGroup'
                    ? { group: checkGroupName(val('dest')) }
                    : a === 'batchFav'
                      ? { fav: true }
                      : { trash: a === 'batchTrash' ? now() : 0 }),
                }
              : r,
          ),
        },
        '操作完成',
        () => {
          selectedBatch = null;
        },
      ),
  );
}
function csvTable(src, sep) {
  let quoted = false,
    lines = [],
    row = [],
    txt = '';
  for (let i = 0; i < src.length; i++) {
    let c = src[i];
    if (c === '"') {
      if (quoted && src[i + 1] === '"') {
        txt += '"';
        i++;
      } else if (quoted || !txt) quoted = !quoted;
      else txt += c;
    } else if (c === sep && !quoted) {
      row.push(txt);
      txt = '';
    } else if ((c === '\r' || c === '\n') && !quoted) {
      if (c === '\r' && src[i + 1] === '\n') i++;
      row.push(txt);
      if (row.some((x) => x.trim())) lines.push(row);
      row = [];
      txt = '';
    } else txt += c;
  }
  if (quoted) throw Error();
  row.push(txt);
  if (row.some((x) => x.trim())) lines.push(row);
  return lines;
}
function holdEditor() {
  let r = { ...editorSource.d };
  for (let k of [
    'platform',
    'user',
    'link',
    'kind',
    'totp',
    'name',
    'tags',
    'expires',
    'pass',
    'note',
  ])
    r[k] = editorValue(k);
  const choice=val('groupChoice');
  r.group=choice==='__new_group__'?val('newGroup').trim():choice.slice(6);
  r.icon = editorIcon();
  r.refs=linkedValues();
  if($('#rawNote'))r.legacyRaw=editorValue('rawNote');
  r.linkCleared=!r.link&&!!(editorSource.d.link||r.linkCleared||$('#link').dataset.edited);
  if ($('#removeLegacy')?.checked){r.refs=[];r.legacyRaw=''}
  r.fields = $$('#customs .custom').filter(n=>!n.dataset.template||keepField(n)).map(n=>readField(n,false));
  r.fields = withMailbox(r.fields, editorSource, false);
  draftBox = seal({ r, isNew: editorSource.isNew, etag }, key, salt).catch(() => null);
}
async function resumeEditor(held, k, version) {
  const token = epoch;
  try {
    const { r, isNew, etag: previous } = await unseal(await held, k);
    if (epoch !== token) return;
    draftBox = null;
    if (previous !== version) {
      edit({ ...r, uid: uid(), name: (r.name || r.platform) + ' · 草稿' }, true);
      toast('原库已变化，已作为新记录恢复');
    } else {
      selected = r.uid;
      edit(r, isNew);
      toast('已恢复未保存的编辑');
    }
    dirty = true;
  } catch {
    if (epoch === token) {
      draftBox = null;
      toast('主密码已变更或暂存失败，无法恢复草稿');
    }
  }
}

function resolveImportGroups(rows) {
  const choices=new Map();
  for(const r of rows){
    const group=(r.group||'').trim();
    if(!['全部','收藏','回收站'].includes(group)&&[...group].length<=64&&!/[\x00-\x1f\x7f-\x9f]/.test(group)){
      if(r.group)r.group=group;
      continue;
    }
    if(!choices.has(group)){
      const next=prompt('导入分类「'+group.slice(0,80)+'」不符合命名规则。请输入新名称，取消将停止导入。','导入 · '+group)?.trim();
      need(next && !['全部','收藏','回收站'].includes(next) && [...next].length<=64 && !/[\x00-\x1f\x7f-\x9f]/.test(next),'导入已取消，请使用不含控制字符的非系统分类名，最多 64 个字符');
      choices.set(group,next);
    }
    r.group=choices.get(group);
  }
}

// Only metadata that cannot change a login is ignored. Keep passwords, notes,
// custom fields, history and extension data in the comparison.
function reviewPlan(rows){
 const seen=new Map(),groups=new Map(),choices=[];
 for(const r of rows){
  if(r.trash)continue;
  const {uid,changed,used,trash,...content}=r;
  const fingerprint=recordFingerprint(content);
  const first=seen.get(fingerprint);
  if(first)choices.push({type:'copy',id:uid,keep:first.uid,label:recordTitle(r),sub:sub(r)});
  else seen.set(fingerprint,r);
  if(r.group)groups.set(r.group,(groups.get(r.group)||0)+1);
 }
 const names=new Map();
 for(const [name,n] of groups){
  const trim=name.trim().replace(/\s+/g,' '),key=trim.normalize('NFKC').toLowerCase();
  let to=names.get(key);
  if(to===undefined){
    to=['全部','收藏','回收站'].includes(trim)?'历史 · '+trim:trim;
    names.set(key,to);
  }
  if(name!==to)choices.push({type:'group',name,to,n});
 }
 return choices;
}
function reviewHistory(){
 const plan=reviewPlan(db.rows);
 if(!plan.length)return toast('未发现完全重复的记录或可合并分类');
 const preview=plan.slice(0,200);
 const label=(x,i)=>{
  const title=x.type==='copy'?'重复记录 · '+(isHidden()?'••••':x.label):'合并分类 · '+(isHidden()?'••••':x.name+' → '+(x.to||'未分类'));
  const desc=x.type==='copy'?(isHidden()?'':x.sub+' · ')+'保留首条，副本移入回收站':x.n+' 条记录，保留内容';
  return '<label class="reviewRow"><input type="checkbox" data-review="'+i+'"><span>'+esc(title)+'<small>'+esc(desc)+'</small></span></label>';
 };
 modal('重复记录与分类整理',info('找到 '+plan.length+' 项建议，本次显示 '+preview.length+' 项。只处理勾选项。密码、备注、历史或其他内容不同的记录会保留。分类合并后如需撤销，请从备份恢复。')+
  preview.map(label).join(''),action('close','取消','secondary')+action('ok','处理所选'),async()=>{
   const chosen=$$('[data-review]:checked').map(el=>preview[+el.dataset.review]);
   need(chosen.length,'请先选择要处理的项目');
   const remove=new Set(chosen.filter(x=>x.type==='copy').map(x=>x.id));
   const rename=new Map(chosen.filter(x=>x.type==='group').map(x=>[x.name,x.to]));
   if(!confirm('将 '+remove.size+' 条副本移入回收站，调整 '+rename.size+' 个分类。确认继续？'))return;
   const at=now();
   for(const to of rename.values())checkGroupName(to);
   const rows=db.rows.map(r=>{
     const next=rename.has(r.group)?{...r,group:rename.get(r.group),changed:at}:r;
     return !r.trash && remove.has(r.uid)?{...next,trash:at,changed:at}:next;
   });
   await commit({...db,rows,savedGroups:[...new Set(storedGroups().map(g=>rename.get(g)??g).filter(Boolean))]},'整理完成',()=>{mode='all';selected='';q=''});
  });
}
