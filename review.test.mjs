import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import vm from 'node:vm'
for (const root of ['public','Android/assets']) {
  const read = file => readFileSync(root+'/'+file+'.js','utf8')
  const transfer = read('transfer')
  const check = vm.runInNewContext(transfer.slice(transfer.indexOf('function resolveImportGroups'))+';resolveImportGroups',{
    need(ok,msg){if(!ok)throw Error(msg)},prompt:()=> '自定义'
  })
  const rows=['全部','收藏','回收站','普通'].map(group=>({group}))
  check(rows)
  assert.deepEqual(rows.map(r=>r.group),['自定义','自定义','自定义','普通'])
  const events=read('events')
  const save=vm.runInNewContext(events.slice(events.indexOf('function savedRecord('))+
    ';(d,isNew)=>{const r={...d};rememberPassword(savedRecord(d,isNew),r);return r}',{
    db:{rows:[{uid:'a',pass:'prior',history:[]}]},empty:()=>({pass:''}),now:()=>0,date:()=>'',need(v){if(!v)throw Error()}
  })
  assert.equal(save({uid:'a',pass:'updated',history:[]},false).history[0].value,'prior')
  assert.equal(save({uid:'a',pass:'prior',history:[]},false).history.length,0)
  assert.throws(()=>save({uid:'missing'},false))
}
console.log('PASS draft history and reserved import groups')

const source=readFileSync('public/transfer.js','utf8')
const plan=vm.runInNewContext(source+';reviewPlan',{recordTitle:x=>x.platform,sub:x=>x.user})
const original={uid:'a',platform:'sample',user:'demo',pass:'sample',history:[],group:'Dev',refs:[{name:'name',value:'value'}]}
const changed=(uid,extra)=>({...original,uid,...extra})
const actions=plan([original,changed('b',{changed:2}),changed('c',{history:[{value:'old'}]}),changed('d',{group:' dev '}),
 changed('e',{pass:'updated'}),changed('f',{trash:1}),changed('g',{refs:[]}),changed('h',{custom:true})])
assert.equal(actions.length,2)
assert.equal(actions[0].id,'b')
assert.equal(actions[1].to,'Dev')
console.log('PASS duplicate and group preview')

// Exercise the actual dialog callbacks with synthetic files and no network.
for (const root of ['public', 'Android/assets']) {
  const read = name => readFileSync(root+'/'+name+'.js','utf8')
  const core = read('core')
  const views = read('views')
  const start = views.indexOf('function importFile()')
  let submit, output, preview, restorePrefs, backup
  const context = {
    epoch:1, types:['a'], uid:()=> 'new', now:()=>1,
    input:()=>'', val:()=>'', action:()=>'', info:s=>s,
    need:(ok,msg)=>assert.ok(ok,msg),
    modal(title,body,buttons,cb){preview=body;submit=cb},
    $:id=>({checked:id==='#prefs' && restorePrefs,
      files:[{size:40,text:async()=>'platform,user,password\nDemo,A,B\nDemo,A,B'}]}),
    parseBackup:async()=>backup, commit:d=>{output=d}
  }
  vm.runInNewContext([
    core.slice(core.indexOf('function empty()'),core.indexOf('function normalize(')),
    read('transfer'),views.slice(start,views.indexOf('\n}',start)+2)
  ].join('\n'),context)
  for (restorePrefs of [true,false]) {
    for (const extra of [{},{mailGrant:'b'.repeat(64)}]) {
      context.db={rows:[],mailGrant:'a'.repeat(64),timeout:5,privacy:false}
      backup={rows:[{uid:'fixture'}],timeout:10,privacy:true,...extra}
      output=null
      context.importFile()
      await submit()
      await submit()
      assert.equal(output.mailGrant,context.db.mailGrant)
      assert.equal(output.timeout,restorePrefs?10:5)
      assert.equal(output.privacy,restorePrefs)
      assert.equal(output.rows.length,1)
    }
  }
  context.db={rows:[{uid:'one',refs:[{name:'A',value:'1'},{name:'B',value:'2'}]}]}
  backup={rows:[{uid:'one',refs:[{value:'1',name:'A'},{value:'2',name:'B'}]}]}
  context.importFile()
  await submit()
  assert.ok(!preview.includes('id="diffs"'))
  backup.rows[0].refs.reverse()
  context.importFile()
  await submit()
  assert.ok(preview.includes('id="diffs"'))
  if(root==='public'){
    context.prompt=()=> '历史分类'
    const preserved={uid:'item',pass:'test',fields:[{name:'key',value:'v'}],trash:100,group:'我的'}
    context.db={rows:[preserved],savedGroups:['我的','同名'],mailGrant:'a'.repeat(64)}
    backup={rows:[],savedGroups:['同名',' 空组 ','空组','全部'],mailGrant:'b'.repeat(64)}
    context.importFile()
    await submit()
    assert.ok(preview.includes('新增 2 个已保存分组'))
    await submit()
    assert.deepEqual([...output.savedGroups],['我的','同名','空组','历史分类'])
    assert.equal(output.rows[0],preserved)
    assert.equal(output.mailGrant,context.db.mailGrant)
    const check=vm.runInNewContext(read('transfer')+';checkGroupName',{need:(ok,msg)=>assert.ok(ok,msg)})
    assert.equal(check('  '+'🌙'.repeat(64)+' '),'🌙'.repeat(64))
    for(const bad of ['a'.repeat(65),'系统\n分类','全部','回收站','收藏'])assert.throws(()=>check(bad))
  }
  context.prompt=()=> 'Moved'
  context.$=()=>({files:[{size:50,text:async()=>'platform,user,password,group\nDemo,A,B,全部'}]})
  context.db={rows:[]}
  context.importCSV()
  await submit()
  await submit()
  assert.equal(output.rows[0].group,'Moved')
  context.db=output
  context.importCSV()
  await submit()
  assert.ok(preview.includes('可新增 0 条'))
  context.$=()=>({files:[{size:40,text:async()=>'platform,user,password\nDemo,A,B\nDemo,A,B'}]})
  for (const trash of [0,1]) {
    const row={...context.empty(),uid:'prior',platform:'Demo',user:'A',pass:'B',trash}
    context.db={rows:[row]}
    context.importCSV()
    await submit()
    assert.ok(preview.includes('可新增 '+trash+' 条'))
    if (trash) {
      await submit()
      assert.equal(output.rows.length,2)
      assert.equal(output.rows[0].trash,1)
      assert.equal(output.rows[1].trash,0)
    }
  }
  console.log('PASS import preferences and CSV trash handling',root)
}


// A legacy favorite toggle must retain fields introduced by newer clients.
for(const root of ['public','Android/assets']){
 const source=readFileSync(root+'/core.js','utf8')
 const {empty,normalize}=vm.runInNewContext(source+';({empty,normalize})',{crypto,TextEncoder,TextDecoder})
 const data={mailGrant:'f'.repeat(64),privacy:false,timeout:5,rows:[
   {...empty(),linkCleared:true,extra:1,fields:[{name:'x',value:'y',secret:true,extra:2}]}
 ]}
 assert.equal(JSON.stringify(normalize(data)),JSON.stringify(data))
 const events=readFileSync(root+'/events.js','utf8')
 const raw='  first\r\nsecond🔵  '
 let shown=raw.replace('\r','')
 const value=vm.runInNewContext(events.slice(events.indexOf('function editorValue'),events.indexOf('function edit('))+';editorValue',{
   editorSource:{d:{pass:raw},initial:new Map([['pass',shown]])},val:()=>shown
 })
 assert.equal(value('pass'),raw)
 shown='replacement'
 assert.equal(value('pass'),shown)
 console.log('PASS extension fields and multiline editor',root)
}

// An intermediary can answer a PUT without committing it to the vault.
for (const root of ['public','Android/assets']) {
  const app=readFileSync(root+'/app.js','utf8')
  const start=app.indexOf('async function vaultVersion(')
  const upload=app.indexOf('async function upload(')
  assert.ok(start>=0 && upload>start)
  let response
  const api=vm.runInNewContext(app.slice(start,app.indexOf('function gate(',start))+
    app.slice(upload,app.indexOf('\n}',upload)+2)+';({upload,vaultVersion})',{
      TextEncoder,crypto:globalThis.crypto,AbortSignal,epoch:1,
      localStorage:{getItem:()=> 'a'.repeat(32)},
      fetch:(_,opt)=>{assert.equal(opt.headers['X-Mimaji-Web'],'a'.repeat(32));return response(opt.method)}
    })
  const box={format:'test',ct:'sample'},body=JSON.stringify(box)
  const headers={ETag:await api.vaultVersion(body)}
  for(const status of [200,201,202,304,204]){
    response=method=>method==='PUT'?new Response(null,{status,headers:status===204?{ETag:'wrong'}:headers}):
      new Response('{}',{headers})
    await assert.rejects(api.upload(box,'old',1),/未能确认/)
  }
  response=()=>new Response(null,{status:204,headers})
  assert.equal((await api.upload(box,'old',1)).status,204)
  response=method=>method==='PUT'?new Response(null,{status:202,headers}):new Response(body,{headers})
  assert.equal((await api.upload(box,'old',1)).status,200)
  console.log('PASS strict vault acknowledgement and readback',root)
}

// A collapsed editor must not replace imported status or source notes on lock.
for (const root of ['public','Android/assets']) {
  const src=readFileSync(root+'/transfer.js','utf8')
  const hold=src.slice(src.indexOf('function holdEditor('),src.indexOf('async function resumeEditor('))
  for(const legacyRaw of ['', '旧版说明\r\n第二行']) {
    const record={state:'custom-status',legacyRaw}
    let draft
    vm.runInNewContext(hold+';holdEditor()',{
      editorSource:{d:record,isNew:false},draftBox:null,etag:'test',key:null,salt:'',
      $:id=>id==='#rawNote'&&legacyRaw?{}:null,$$:()=>[],val:()=>'',
      editorIcon:()=>'',linkedValues:()=>[],withMailbox:fields=>fields,
      editorValue(id){
        assert.notEqual(id,'state')
        if(id==='rawNote'){assert.ok(legacyRaw);return legacyRaw}
        return id==='link'?'https://example.org':''
      },
      seal:async obj=>{draft=obj.r}
    })
    assert.equal(draft.state,record.state)
    assert.equal(draft.legacyRaw,legacyRaw)
  }
  console.log('PASS collapsed editor draft preserves imported metadata',root)
}

{
  const read = file => readFileSync(file,'utf8')
  const events=read('public/events.js')
  const [forms,resolve]=vm.runInNewContext(events.slice(events.indexOf('const categoryForms'),events.indexOf('function refreshCategory'))+';[categoryForms,categoryForm]')
  const ios=read('iOS/Native.swift'), android=read('Android/native/src/main/java/Main.kt')
  for(const [category,labels] of Object.entries(forms)){
    const args=labels.map(x=>JSON.stringify(x)).join(', ')
    assert.ok(ios.includes('"'+category+'":['+args+']'),category)
    assert.ok(android.includes('"'+category+'" to listOf('+args+')'),category)
  }
  assert.equal(resolve('家庭'),forms['登录账号'])
  assert.equal(resolve('__proto__'),forms['登录账号'])
  const [icons,identify]=vm.runInNewContext(read('public/catalog.js')+'\n'+read('public/identity.js')+';[bankIcons,identify]',{label:r=>r.platform,URL})
  const marks=JSON.parse(read('Android/native/src/main/assets/marks.json'))
  assert.ok(Object.keys(icons).length>=21)
  for(const [id,base64] of Object.entries(icons)){
    assert.equal(marks[id][1],base64)
    assert.equal(identify({platform:marks[id][0].split('|')[1]}),id)
  }
  for(const [platform,id] of Object.entries({'工行':'icbc','建行':'ccb','农行':'abcchina','邮储':'psbc','交行':'bocom'}))
    assert.equal(identify({platform}),id)
  console.log('PASS category labels and bank icons across platforms')
}
{
  const read = file => readFileSync('public/'+file+'.js','utf8')
  const [icons,identify]=vm.runInNewContext(read('catalog')+'\n'+read('identity')+';[serviceIcons,identify]',{label:r=>r.platform,URL})
  const marks=JSON.parse(readFileSync('Android/native/src/main/assets/marks.json','utf8'))
  for(const [id,base64] of Object.entries(icons))assert.equal(marks[id][1],base64,id)
  for(const [platform,id] of Object.entries({'中国电信营业厅':'telecom','电信宽带':'telecom','天翼云盘':'cloud189','10086.cn':'cmcc','10010.com':'unicom','QQ邮箱':'qqmail','189.cn':'telecom','电子税务局':'taxcn','邮储银行':'psbc','中国邮储银行信用卡':'psbc','PsBc':'psbc'}))
    assert.equal(identify({platform}),id,platform)
  assert.equal(identify({platform:'邮储银行',link:'https://mail.qq.com/'}),'qqmail')
  assert.equal(identify({platform:'未知平台',link:'https://example.org/psbc.com/'}),'')
  assert.equal(identify({platform:'邮储银行',icon:'qqmail'}),'qqmail')
  const views=read('views')
  const db={rows:[{group:'旧组'},{group:'A'},{group:'已删除',trash:2}]}
  const groups=vm.runInNewContext(views.slice(views.indexOf('const storedGroups'),views.indexOf('const pageName'))+';groupNames',{db,subset:()=>db.rows.filter(r=>!r.trash)})
  assert.deepEqual([...groups()],['旧组','A'])
  db.savedGroups=['A','B','B','全部','',null]
  assert.deepEqual([...groups()],['A','B','旧组'])
  console.log('PASS existing and empty groups, service icons and telecom aliases')
}
