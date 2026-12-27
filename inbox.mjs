// Import into the existing email Worker. Only enqueue mail for your own domain.
export async function enqueue(env, mail) {
  const text = (v, size) => String(v ?? '').slice(0, size);
  await env.MIMAJI_QUEUE.prepare(
    'INSERT INTO mimaji_queue(recipient,sender,subject,body,code,received) VALUES(?,?,?,?,?,?)'
  ).bind(text(mail.to, 254), text(mail.from, 512), text(mail.subject, 1024),
    text(mail.text, 48000), text(mail.code, 64), new Date().toISOString()).run();
}

export async function inbox(request, env) {
  const headers = {'Cache-Control':'private, no-store'};
  const url = new URL(request.url);
  const deny = status => new Response(null, {status,headers});
  if (url.pathname !== '/api/mimaji-inbox') return deny(404);
  if (request.method !== 'GET') return deny(405);
  const token = env.MIMAJI_INBOX_TOKEN;
  if (!token || token.length < 32) return deny(503);
  const enc = new TextEncoder();
  const expected = enc.encode('Bearer ' + token);
  const provided = enc.encode(request.headers.get('Authorization') || '');
  if (expected.length !== provided.length || !crypto.subtle.timingSafeEqual(expected,provided)) return deny(403);
  const after = Number(url.searchParams.get('after') || 0);
  if (!Number.isSafeInteger(after) || after < 0) return deny(400);
  const db = env.MIMAJI_QUEUE;
  if (after) await db.prepare('DELETE FROM mimaji_queue WHERE id <= ?').bind(after).run();
  const {results} = await db.prepare(
    'SELECT id,recipient AS \"to\",sender AS \"from\",subject,body AS text,code,received AS date FROM mimaji_queue WHERE id > ? ORDER BY id ASC LIMIT 10'
  ).bind(after).all();
  return Response.json({ok:true,items:results},{headers});
}
