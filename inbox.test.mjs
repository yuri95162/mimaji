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

import worker from './inbox.worker.mjs'
const testEnv={...env,CM_PUBLIC_TOKEN:'fixture',MAIL_RATE:{limit:async()=>({success:true})}}
let queries=0
globalThis.fetch=async(url,options)=>{
 ++queries
 assert.equal(options.headers.Authorization,'fixture')
 assert.equal(options.redirect,'manual')
 const whole=JSON.parse(options.body).toEmail.startsWith('%')
 const fixture={emailId:123,toEmail:'first@example.org',subject:'验证码 123456',text:'body'}
 return Response.json({code:200,data:whole?[fixture]:[fixture,{...fixture,emailId:124,toEmail:'second@example.org'}]})
}
async function route(path,status,token=auth,config=testEnv){
 const res=await worker.fetch(new Request('https://mail.example.org/api/'+path,{headers:{Authorization:'Bearer '+token}}),config)
 assert.equal(res.status,status,path)
 assert.match(res.headers.get('Cache-Control'),/no-store/)
 return res.json()
}
for(const path of ['code?e=first@example.org','mail?e=first@example.org&id=123','mimaji-inbox']){
 await route(path,403,'bad')
 await route(path,403,auth,{...testEnv,MIMAJI_KEY_HASH:''})
 await route(path,429,auth,{...testEnv,MAIL_RATE:{limit:async()=>({success:false})}})
}
await route('list',404)
await route('code?e=first@other.example.org',403)
assert.equal(queries,0)
const only=await route('code?e=first@example.org',200)
assert.equal(only.items.length,1)
assert.equal(only.items[0].code,'123456')
assert.equal(only.items[0].text,undefined)
await route('mail?e=first@example.org&id=124',404)
assert.equal((await route('mail?e=first@example.org&id=123',200)).item.text,'body')
assert.equal((await route('mimaji-inbox',200)).items[0].code,'123456')
console.log('PASS dedicated Worker routes, pairing, rate limits, recipient isolation')

import {extractCode as otpFromMail} from './inbox.worker.mjs'
for(const [text,expected] of [
 ['验证码：１２３４５６','123456'],['Your login code is 092 381','092381'],
 ['987654 is your verification code','987654'],['动态口令为 123-567','123567'],
 ['OTP: A1B2C3','A1B2C3'],['验证码有效期 10 分钟，订单号 123456',''],
 ['验证码：1920','1920'],['Your code is 2024','2024'],['验证码 2024',''],
 ['验证码：2026年12月',''],['验证码：20261229',''],['验证码：2026-12-29',''],['验证码 13812345678',''],['订单 123456',''],
 ['验证码 123456 5分钟内有效','123456'],['OTP: 123456 10 minutes','123456'],['验证码 123456 7890',''],
 ['验证码 1234 秒内有效',''],['Your security code: 012345','012345']
])assert.equal(otpFromMail({text}),expected,text)
assert.equal(otpFromMail({content:'<b>验证码</b> &nbsp; <strong>098123</strong>'}),'098123')
console.log('PASS labelled OTP fixtures')

{
 const domains={...env,ALLOW_DOMAINS:'example.org,sub.example.org,unrelated.test'}
 const headers={Authorization:'Bearer '+auth,'X-Inbox-Scan':'2','X-Inbox-Slot':'1','X-Inbox-Root':'example.org'}
 const invoke=()=>mimajiInbox(new Request('https://example.org/api/mimaji-inbox',{headers}),domains)
 let queries=0
 globalThis.fetch=async(_,options)=>{
   queries++
   assert.equal(JSON.parse(options.body).toEmail,'%@sub.example.org')
   return Response.json({code:200,data:[{...msg(7),toEmail:'in@sub.example.org'},msg(8)]})
 }
 const result=await (await invoke()).json()
 assert.equal(result.domains,2)
 assert.deepEqual(result.items.map(m=>m.id),[7])
 headers['X-Inbox-Scan']='bad'
 assert.equal((await invoke()).status,400)
 headers['X-Inbox-Root']='other.test'
 assert.equal((await invoke()).status,409)
 assert.equal(queries,2)
 console.log('PASS allowed subdomain rotation and configuration mismatch')
}
