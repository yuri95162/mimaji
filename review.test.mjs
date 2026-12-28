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
