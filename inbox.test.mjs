import {mimajiInbox} from './inbox.mjs'
import assert from 'node:assert/strict'
import {randomBytes,createHash} from 'node:crypto'
const auth=randomBytes(32).toString('hex'),env={MIMAJI_KEY_HASH:createHash('sha256').update(auth).digest('hex'),MIMAJI_DOMAIN:'example.org',ALLOW_DOMAINS:'example.org',CM_API_BASE:'https://invalid.test'}
const msg=id=>({emailId:id,toEmail:'box'+id+'@example.org',text:'synthetic',subject:'test',code:''})
let db=Array.from({length:137},(_,i)=>msg(i+1)), allow=true, calls=0, up=200
globalThis.checkRate=async()=>allow;globalThis.extractCode=m=>m.code;globalThis.stripTags=s=>s
globalThis.fetch=async(url,o)=>{
 ++calls;assert.equal(o.redirect,'manual')
 let q=JSON.parse(o.body);assert.equal(q.toEmail,'%@example.org')
 return Response.json({code:200,data:(q.timeSort==='asc'?db:db.slice().reverse()).slice(q.size*(q.num-1),q.size*q.num)},{status:up})
}
async function run(after,status=200,method='GET',authorized=true){
 let r=await mimajiInbox(new Request('https://example.org/api/mimaji-inbox?after='+after,{method,headers:authorized?{Authorization:'Bearer '+auth}:{}}),env)
 assert.equal(r.status,status);assert.match(r.headers.get('cache-control'),/no-store/);return (await r.json()).items
}
await run(0,403,'GET',false);await run(0,405,'POST');await run(-1,400);allow=false;await run(0,429);allow=true;assert.equal(calls,0)
let seen=[]
for(let n=0;n<20;n++){let rows=await run(seen.at(-1)||0);if(!rows.length)break;seen.push(...rows.map(m=>m.id))}
assert.deepEqual(seen,db.map(m=>m.emailId))
db.splice(1,12);db.push(msg(138));assert.deepEqual((await run(137)).map(m=>m.id),[138])
db.push({...msg(139),toEmail:'test@other.example'});await run(138,502);db.pop()
up=302;await run(138,502);up=500;await run(138,502);up=200
console.log('PASS auth, method, invalid cursor, rate, 137 entries, shifted pages, domain checks, redirects, upstream failure')
let history=new Map()
async function scan(n,after=0){
 const headers={Authorization:'Bearer '+auth,'X-Inbox-Scan':String(n),'X-Inbox-Head':history.get(1)||'','X-Inbox-Page':history.get(n)||''}
 const res=await mimajiInbox(new Request('https://example.org/api/mimaji-inbox?after='+after,{headers}),env)
 assert.equal(res.status,200);const data=await res.json()
 history.set(1,data.head);history.set(n,data.window)
 return data.items.map(m=>m.id)
}
db=[msg(1),msg(3),msg(2)]
assert.deepEqual(await scan(2,2),[2,3,1])
assert.deepEqual(await scan(2,3),[])
db=Array.from({length:35},(_,i)=>msg(i+1))
const seenIDs=new Set(await scan(2))
db.push(msg(36))
for(const n of [3,4,2,3,4])for(const id of await scan(n,36))seenIDs.add(id)
assert.equal(seenIDs.size,36)
db.splice(3,0,msg(37))
assert.ok((await scan(4,36)).includes(37))
console.log("PASS reordered IDs, head and historical replay, overlapping pages, new arrival and unchanged pages")

db=[msg(501),{...msg(502),toEmail:'foreign@example.net'},msg(503)]
assert.deepEqual(await scan(2),[503,501])
db[1]=msg(502)
assert.deepEqual(await scan(2),[503,502,501])
console.log('PASS isolated bad row and replay after correction')

import {requireMailAccess} from './inbox.mjs'
for(const path of ['/api/code','/api/mail']){
 const req=token=>new Request('https://example.org'+path,{headers:{Authorization:token}})
 assert.equal((await requireMailAccess(req(''),env)).status,403)
 assert.equal((await requireMailAccess(req('Bearer '+'0'.repeat(64)),env)).status,403)
 assert.equal(await requireMailAccess(req('Bearer '+auth),env),null)
}
console.log('PASS interactive mail guard')
