// Cloud-Mail adapter. Call from the existing mail Worker ahead of its interactive routes.
// The NAS stores a random service credential. Only its SHA-256 digest is needed here.
export async function mimajiInbox(request, env, helpers={}) {
  const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'};
  const fail=status=>Response.json({ok:false},{headers,status});
  const denied=await requireMailAccess(request,env);
  if(denied)return denied;
  const url=new URL(request.url);
  const after=Number(url.searchParams.get('after')||0);
  const root=String(env.MIMAJI_DOMAIN||'').trim().toLowerCase();
  const allowed=new Set(String(env.ALLOW_DOMAINS||'').toLowerCase().split(',').map(s=>s.trim()));
  if(!/^[a-z0-9.-]+$/.test(root)||!allowed.has(root))return fail(403);
  if(request.headers.has('X-Inbox-Root')&&request.headers.get('X-Inbox-Root')!==root)return fail(409);
  // One explicitly allowed domain per request keeps the upstream query budget bounded.
  const domains=[root,...[...allowed].filter(d=>d.endsWith('.'+root)&&/^[a-z0-9-]+(\.[a-z0-9-]+)*$/.test(d)).sort()];
  const slot=Number(request.headers.get('X-Inbox-Slot')||0);
  if(!Number.isSafeInteger(slot)||slot<0)return fail(400);
  const domain=domains[slot%domains.length];
  if(!Number.isSafeInteger(after)||after<0)return fail(400);

  if(!await (helpers.checkRate||checkRate)(env,request.headers.get('cf-connecting-ip')||'unknown'))return fail(429);
  const valid=m=>{
    const parts=String(m?.toEmail||'').toLowerCase().split('@');
    return Number.isSafeInteger(Number(m?.emailId))&&Number(m.emailId)>0&&parts.length===2&&!!parts[0]&&parts[1]===domain;
  };
  const size=10;
  async function page(num,includeBody=false,latest=false,scan=false){
    const r=await fetch(env.CM_API_BASE+'/public/emailList',{
      method:'POST',redirect:'manual',headers:{'content-type':'application/json',Authorization:env.CM_PUBLIC_TOKEN},
      body:JSON.stringify({toEmail:'%@'+domain,size:latest?1:size,num,includeBody,timeSort:(latest||scan)?'desc':'asc',isDel:0})
    });
    if(!r.ok)throw Error();
    const obj=await r.json();
    if(obj.code!==200||!Array.isArray(obj.data))throw Error();
    if(!scan && obj.data.some(m=>!valid(m)))throw Error();
    return obj.data;
  }
  try{
    const clip=(v,n)=>String(v??'').slice(0,n);
    const render=rows=>rows.map(m=>({
      id:Number(m.emailId),to:String(m.toEmail),from:clip([m.sendEmail,m.sendName].filter(Boolean).join(' · '),512),
      subject:clip(m.subject,1024),date:clip(m.createTime,64),code:clip((helpers.extractCode||extractCode)(m),64),
      text:clip(m.text||(helpers.stripTags||stripTags)(m.content||''),48000)
    }));
    // New NAS builds recheck the newest page plus a rotating historical
    // window. Page order can shift, so compare the whole ID set, never max ID.
    const scan=Number(request.headers.get('X-Inbox-Scan'));
    if(request.headers.has('X-Inbox-Scan')){
      if(!/^\d+$/.test(request.headers.get('X-Inbox-Scan')))return fail(400);
      if(!Number.isSafeInteger(scan)||scan<2||scan>1000000)return fail(400);
      async function windowAt(num,known){
        let rows=await page(num,false,false,true);
        const ids=()=>rows.map(m=>valid(m)?String(m.emailId):'-').join(',');
        const changed=rows.length>0 && ids()!==known;
        if(changed)rows=await page(num,true,false,true);
        return {key:ids(),full:rows.length===size,items:changed?render(rows.filter(valid)):[]};
      }
      const head=await windowAt(1,request.headers.get('X-Inbox-Head'));
      const window=head.full ? await windowAt(scan,request.headers.get('X-Inbox-Page')) : {items:[],key:'',full:false};
      const items=Array.from(new Map([...head.items,...window.items].map(m=>[m.id,m])).values());
      return Response.json({ok:true,items,domains:domains.length,head:head.key,window:window.key,more:window.full},{headers});
    }
    // Retain the previous contract for older NAS binaries.
    const latest=await page(1,false,true);
    if(!latest.length||Number(latest[0].emailId)<=after)return Response.json({ok:true,items:[]},{headers});
    // Find the first ascending page with an unseen ID, even if upstream deletions shifted pages.
    const past=async n=>{const rows=await page(n);return rows.length===size&&Number(rows.at(-1).emailId)<=after};
    let lo=0,hi=1;
    if(after){
      while(await past(hi)){lo=hi;hi=Math.min(1000000,hi*2);if(hi===lo)throw Error()}
      while(hi-lo>1){const mid=Math.floor((lo+hi)/2);if(await past(mid))lo=mid;else hi=mid}
    }
    const rows=await page(hi,true);
    const items=render(rows.filter(m=>Number(m.emailId)>after));
    return Response.json({ok:true,items},{headers});
  }catch{return fail(502)}
}

// Run this guard before every interactive mail handler, including aliases.
export async function requireMailAccess(request,env) {
  const fail=status=>Response.json({ok:false},{status,headers:{'Cache-Control':'no-store'}});
  if(request.method!=='GET')return fail(405);
  const token=request.headers.get('Authorization')||'';
  if(!/^Bearer [a-f0-9]{64}$/.test(token)||!env.MIMAJI_KEY_HASH)return fail(403);
  const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(token.slice(7)));
  const hex=Array.from(new Uint8Array(hash),x=>x.toString(16).padStart(2,'0')).join('');
  return hex===env.MIMAJI_KEY_HASH ? null : fail(403);
}
