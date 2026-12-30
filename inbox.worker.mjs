// Dedicated Worker. No fallback to public mail handlers.
import {requireMailAccess,mimajiInbox} from './inbox.mjs'
const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}
const fail=status=>Response.json({ok:false},{headers,status})
const clip=(v,n)=>String(v??'').slice(0,n)
const stripTags=v=>clip(v,96000).replace(/<[^>]{0,2000}>/g,' ')
export function extractCode(m){
  // Prefer labelled codes. Never pick an unlabelled number from the footer.
  const fields=[m.subject,m.text,stripTags(m.content)]
  const hint=/(?:验证码|动态(?:口令|码)|校验码|确认码|登录码|安全码|授权码|驗證碼|(?:verification|security|login|sign.in|confirmation|authentication|one.time|access|verify)\s*(?:pass(?:word|code)?|code|pin)|\bOTP\b|your code)/giu
  for(const field of fields){
    const text=clip(field,48000).normalize('NFKC').replace(/&nbsp;|&#160;|\s+/gi,' ').replace(/[\u200B-\u200D\uFEFF]/g,'')
    for(const hit of text.matchAll(hint)){
      const tail=text.slice(hit.index+hit[0].length)
      const prefix=text.slice(0,hit.index)
      const after=tail.match(/^[\s:：,，、【(\[-]*(?:(?:is|为|是|如下|为您生成)\s*)?[:：\s【\[(#]*([a-z0-9]{3}[ -][a-z0-9]{3}|[a-z0-9]{4,8})(?![a-z0-9]|[./-]\d)/i)
      const before=prefix.match(/(?:^|[^\da-z./-])([a-z0-9]{4,8})\s*(?:is (?:your|the)|是您的|为您的|是你的|为你的)\s*$/i)
      for(const raw of [after?.[1],before?.[1]]){
        const code=raw?.replace(/[ -]/g,'')
        if(!code||!/\d/.test(code)||/^(?:19|20)\d{2}[01]\d[0-3]\d$/.test(code))continue
        // Accept a year-like PIN only with explicit wording or a label separator.
        if(/^(?:19|20)\d{2}$/.test(code) && raw===after?.[1] &&
           !/^\s*(?:[:：]|is\b|为|是)/i.test(tail))continue
        if(/[a-z]/i.test(code)&&(!/^[A-Z0-9]{6,8}$/.test(code)||!/[A-Z]/.test(code)))continue
        if(raw===after?.[1] && /^\s*(?:分钟|秒|小时|年|月|日|minutes?|seconds?|\d(?!\d{0,2}\s*(?:分钟|秒|小时|minutes?\b|seconds?\b|hours?\b)))/i.test(tail.slice(after[0].length)))continue
        return code
      }
    }
  }
  return ''
}
async function checkRate(env,ip){
  return (await env.MAIL_RATE.limit({key:ip})).success
}
export default {
 async fetch(request,env){
  try{
   const url=new URL(request.url),path=url.pathname
   if(!['/api/mimaji-inbox','/api/code','/api/mail'].includes(path))return fail(404)
   const denied=await requireMailAccess(request,env)
   if(denied)return denied
   if(!env.CM_PUBLIC_TOKEN||!env.MAIL_RATE||!env.CM_API_BASE)return fail(503)
   const base=new URL(env.CM_API_BASE)
   if(base.protocol!=='https:'||base.username||base.password||base.search||base.hash)return fail(503)
   if(path==='/api/mimaji-inbox')return await mimajiInbox(request,env,{checkRate,extractCode,stripTags})
   const root=String(env.MIMAJI_DOMAIN||'').trim().toLowerCase()
   const allow=String(env.ALLOW_DOMAINS||'').toLowerCase().split(',').map(d=>d.trim())
   const e=(url.searchParams.get('e')||'').trim().toLowerCase()
   const domain=e.split('@')[1]
   if(!root||!allow.includes(root)||!allow.includes(domain))return fail(403)
   if(!/^[a-z0-9_+.'-]{1,64}@[a-z0-9.-]+$/.test(e)||e.length>254||
      (domain!==root&&!domain.endsWith('.'+root))||url.searchParams.getAll('e').length!==1)return fail(400)
   const detail=path==='/api/mail',id=url.searchParams.get('id')
   if(detail&&(!/^[1-9]\d{0,15}$/.test(id)||url.searchParams.getAll('id').length!==1))return fail(400)
   if(!await checkRate(env,request.headers.get('cf-connecting-ip')||'unknown'))return fail(429)
   const response=await fetch(env.CM_API_BASE+'/public/emailList',{
    method:'POST',redirect:'manual',headers:{'content-type':'application/json',Authorization:env.CM_PUBLIC_TOKEN},
    body:JSON.stringify({toEmail:e,size:50,num:1,includeBody:true,timeSort:'desc',isDel:0})})
   if(!response.ok)return fail(502)
   const body=await response.json()
   if(body.code!==200||!Array.isArray(body.data))return fail(502)
   const rows=body.data.filter(m=>String(m?.toEmail||'').toLowerCase()===e&&Number.isSafeInteger(Number(m.emailId))&&Number(m.emailId)>0).slice(0,50)
   if(detail){
    const m=rows.find(m=>String(m.emailId)===id)
    if(!m)return fail(404)
    return Response.json({ok:true,item:{id,text:clip(m.text||stripTags(m.content),48000)}},{headers})
   }
   const items=rows.map(m=>({id:String(m.emailId),to:e,from:clip(m.sendEmail,256),date:clip(m.createTime,64),subject:clip(m.subject,500),code:extractCode(m)}))
   return Response.json({ok:true,items},{headers})
  }catch{return fail(502)}
 }
}
