// Cloud-Mail adapter. Call from the existing mail Worker ahead of its interactive routes.
// The NAS stores a random service credential. Only its SHA-256 digest is needed here.
export async function mimajiInbox(request, env) {
  const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'};
  const fail=status=>Response.json({ok:false},{headers,status});
  if(request.method!=='GET')return fail(405);
  const value=request.headers.get('Authorization')||'';
  if(!/^Bearer [a-f0-9]{64}$/.test(value)||!env.MIMAJI_KEY_HASH)return fail(403);
  const hash=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(value.slice(7)));
  const hex=Array.from(new Uint8Array(hash),x=>x.toString(16).padStart(2,'0')).join('');
  if(hex!==env.MIMAJI_KEY_HASH)return fail(403);
  const url=new URL(request.url);
  const after=Number(url.searchParams.get('after')||0);
  const domain=String(env.MIMAJI_DOMAIN||'').toLowerCase();
  if(!Number.isSafeInteger(after)||after<0)return fail(400);
  if(!/^[a-z0-9.-]+$/.test(domain)||!String(env.ALLOW_DOMAINS||'').toLowerCase().split(',').map(s=>s.trim()).includes(domain))return fail(403);
  if(!await checkRate(env,request.headers.get('cf-connecting-ip')||'unknown'))return fail(429);
  const size=10;
  async function page(num,includeBody=false,latest=false){
    const r=await fetch(env.CM_API_BASE+'/public/emailList',{
      method:'POST',redirect:'manual',headers:{'content-type':'application/json',Authorization:env.CM_PUBLIC_TOKEN},
      body:JSON.stringify({toEmail:'%@'+domain,size:latest?1:size,num,includeBody,timeSort:latest?'desc':'asc',isDel:0})
    });
    if(!r.ok)throw Error();
    const obj=await r.json();
    if(obj.code!==200||!Array.isArray(obj.data))throw Error();
    for(const m of obj.data)if(!Number.isSafeInteger(Number(m.emailId))||!String(m.toEmail).toLowerCase().endsWith('@'+domain))throw Error();
    return obj.data;
  }
  try{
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
    const clip=(v,n)=>String(v??'').slice(0,n);
    const items=rows.filter(m=>Number(m.emailId)>after).map(m=>({
      id:Number(m.emailId),to:String(m.toEmail),from:clip([m.sendEmail,m.sendName].filter(Boolean).join(' · '),512),
      subject:clip(m.subject,1024),date:clip(m.createTime,64),code:clip(extractCode(m),64),
      text:clip(m.text||stripTags(m.content||''),48000)
    }));
    return Response.json({ok:true,items},{headers});
  }catch{return fail(502)}
}
