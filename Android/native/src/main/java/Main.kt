package cn.mimaji.personal

import android.os.Bundle
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import android.view.WindowManager
import android.content.*
import android.net.Uri
import android.util.Base64
import androidx.activity.ComponentActivity
import androidx.activity.compose.*
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.font.FontWeight
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.*
import org.json.*
import java.net.*
import java.security.SecureRandom
import javax.crypto.*
import javax.crypto.spec.*
import javax.net.ssl.HttpsURLConnection
import java.util.UUID
import java.nio.ByteBuffer

private fun enc(b:ByteArray)=Base64.encodeToString(b,Base64.NO_WRAP)
private fun dec(s:String)=Base64.decode(s,Base64.DEFAULT)
private val rng=SecureRandom()
private fun password(n:Int,symbols:Boolean=true):String{
 val sets=mutableListOf("abcdefghijkmnopqrstuvwxyz","ABCDEFGHJKLMNPQRSTUVWXYZ","23456789")
 if(symbols)sets.add("!@#$%&*+-=?_")
 val chars=sets.joinToString("")
 val result=sets.map{it[rng.nextInt(it.length)]}.toMutableList()
 while(result.size<n)result.add(chars[rng.nextInt(chars.length)])
 java.util.Collections.shuffle(result,rng)
 return result.joinToString("")
}
private fun JSONObject.text(k:String)=if(isNull(k)) "" else optString(k)
private fun JSONObject.title()=text("platform").ifBlank{text("name").ifBlank{text("user").ifBlank{"未命名"}}}
private fun JSONObject.rows()=getJSONArray("rows").let{a->List(a.length()){a.getJSONObject(it)}}
private fun JSONObject.displayTitle(show:Boolean):String{
 if(show)return listOf(text("platform"),text("name")).filter{it.isNotBlank()}.distinct().joinToString(" · ").ifEmpty{title()}
 return text("platform").takeUnless{it.isBlank()||it==text("user")||'@' in it}?:text("kind").ifBlank{"账号"}
}
private fun site(raw:String):Uri?=runCatching{
 val s=java.text.Normalizer.normalize(raw,java.text.Normalizer.Form.NFKC).trim()
 require(s.isNotEmpty() && s.none{it.isWhitespace()||it=='\\'})
 val local=Regex("""^(localhost|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+)([:/?#]|$)""").containsMatchIn(s)
 val u=Uri.parse(if("://" in s)s else (if(local)"http://" else "https://")+s).normalizeScheme()
 require(u.scheme in listOf("http","https") && !u.host.isNullOrEmpty() && u.userInfo==null)
 require(!u.encodedAuthority.orEmpty().contains('%') && !u.encodedAuthority.orEmpty().endsWith(":"))
 require(u.encodedAuthority.orEmpty().substringAfterLast(':',"").let{it.isEmpty() || it.toIntOrNull() in 1..65535 || u.encodedAuthority.orEmpty().endsWith("]")})
 u
}.getOrNull()
private fun destination(row:JSONObject):Uri?{
 if(row.text("link").isNotBlank())return site(row.text("link"))
 if(row.optBoolean("linkCleared"))return null
 for(k in listOf("platform","name")){
  val text=java.text.Normalizer.normalize(row.text(k),java.text.Normalizer.Form.NFKC).trim()
  if(Regex("""^(https?://|(\d{1,3}\.){3}\d{1,3}([:/?#]|$)|[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}([:/?#]|$))""").containsMatchIn(text))site(text)?.let{return it}
 }
 return null
}
private data class TokenConfig(val secret:List<Byte>,val algo:String,val digits:Int,val period:Int)
private fun tokenConfig(input:String):TokenConfig?=runCatching{
 val value=input.trim()
 val u=if(value.startsWith("otpauth://",true))Uri.parse(value).also{require(it.authority.equals("totp",true))} else null
 val digits=u?.getQueryParameter("digits")?.toInt()?:6
 val period=u?.getQueryParameter("period")?.toInt()?:30
 val algo=u?.getQueryParameter("algorithm")?.uppercase()?.replace("-","")?:"SHA1"
 require(digits in listOf(6,8) && period in 10..300 && algo in listOf("SHA1","SHA256","SHA512"))
 var bits=0;var buf=0
 val raw=java.io.ByteArrayOutputStream()
 val normalized=(u?.getQueryParameter("secret")?:value).uppercase().filterNot{it.isWhitespace()||it=='-'}.trimEnd('=')
 require(normalized.length%8 !in listOf(1,3,6))
 for(c in normalized){
  val i="ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(c);require(i>=0)
  buf=(buf shl 5) or i;bits+=5
  if(bits>=8){bits-=8;raw.write(buf ushr bits)}
 }
 require(raw.size()>0)
 TokenConfig(raw.toByteArray().toList(),algo,digits,period)
}.getOrNull()
private fun otp(value:String,now:Long):String=runCatching{
 val (secret,algo,digits,period)=requireNotNull(tokenConfig(value))
 val mac=Mac.getInstance("Hmac"+algo)
 mac.init(SecretKeySpec(secret.toByteArray(),mac.algorithm))
 val hash=mac.doFinal(ByteBuffer.allocate(8).putLong(now/1000/period).array())
 (ByteBuffer.wrap(hash,hash.last().toInt() and 15,4).int and Int.MAX_VALUE).toString().padStart(digits,'0').takeLast(digits)
}.getOrDefault("")

private data class Reply(val body:String,val tag:String?,val cookie:String?)
@OptIn(ExperimentalFoundationApi::class,ExperimentalLayoutApi::class,ExperimentalMaterial3Api::class)
open class Main:ComponentActivity(){
 open fun recipient()=""
 open fun fill(user:String,pass:String){}
 private val prefs by lazy{getSharedPreferences("profile",0)}
 private var host by mutableStateOf("")
 private lateinit var device:Device
 private var session:String?=null
 private var box by mutableStateOf<JSONObject?>(null)
 private var db by mutableStateOf<JSONObject?>(null)
 private var key:ByteArray?=null
 private var tag by mutableStateOf("")
 private var busy by mutableStateOf(false)
 private var message by mutableStateOf("")
 private var needCode by mutableStateOf(false)
 private var epoch by mutableIntStateOf(0)
 private var work:Job?=null
 private var last=0L
 private var token=""
 private var quick by mutableStateOf(false)
 private var readOnly by mutableStateOf(true)
 private var editing by mutableStateOf<JSONObject?>(null)
 private var editTag=""
 private var editConflict by mutableStateOf(false)
 private var selected by mutableStateOf("")
 private var revealed by mutableStateOf(false)
 private var manage=false
 private var exportBytes:ByteArray?=null
 private var writing by mutableStateOf(false)
 private val exportBackup=registerForActivityResult(androidx.activity.result.contract.ActivityResultContracts.CreateDocument("application/json")){uri->
  val bytes=exportBytes
  exportBytes=null
  if(uri!=null && bytes!=null)lifecycleScope.launch{
   val ok=withContext(Dispatchers.IO){
    runCatching{checkNotNull(contentResolver.openOutputStream(uri,"wt")).use{it.write(bytes)}}.isSuccess
   }
   message=if(ok)"加密备份已导出" else "导出失败，请检查存储位置"
   if(ok)event("已导出加密备份")
  }
 }
 private var pending:Pair<String,JSONObject>?=null
 private var promptDraft by mutableStateOf(false)
 private companion object { var pendingClip:String?=null; var expiresAt=0L }
 private val events=mutableStateListOf<String>()
 private fun event(label:String){
  events.add(0,android.text.format.DateFormat.format("HH:mm:ss",System.currentTimeMillis()).toString()+"   "+label)
  if(events.size>60)events.removeAt(60)
 }
 private fun seal(data:JSONObject,source:JSONObject,k:ByteArray):JSONObject{
  val c=Cipher.getInstance("AES/GCM/NoPadding")
  c.init(Cipher.ENCRYPT_MODE,SecretKeySpec(k,"AES"))
  return JSONObject(source.toString()).put("iv",enc(c.iv)).put("ct",enc(c.doFinal(data.toString().toByteArray())))
 }
 private fun checkpoint(item:JSONObject){
  editing=item
  val k=key?:return
  val source=box?:return
  pending=editTag to seal(JSONObject().put("rows",JSONArray().put(item)),source,k)
 }
 private fun clearExpiredClip(){
  val id=pendingClip?:return
  if(android.os.SystemClock.elapsedRealtime()<expiresAt)return
  val manager=getSystemService(ClipboardManager::class.java)
  runCatching{
   val desc=manager.primaryClipDescription ?: return
   if(desc.extras?.getString("id")==id)manager.clearPrimaryClip()
   pendingClip=null
  }
 }
 override fun onWindowFocusChanged(focused:Boolean){super.onWindowFocusChanged(focused);if(focused)clearExpiredClip()}
 private fun lock(){
  editConflict=false;promptDraft=false;epoch++;work?.cancel();device.stop();token="";db=null;key=null;editing=null;selected="";revealed=false;busy=false;message=""
 }
 // Keep FLAG_SECURE in the task switcher. Never refresh last on resume.
 override fun onStart(){super.onStart();if(expired())lock()}
 override fun onResume(){super.onResume();if(expired())lock()}
 override fun onStop(){if(expired()||isFinishing)lock();super.onStop()}
 private fun expired()=db?.let{android.os.SystemClock.elapsedRealtime()-last>=it.optInt("timeout",5).coerceIn(1,30)*60000L}?:false
 override fun onUserInteraction(){super.onUserInteraction();if(expired())lock();last=android.os.SystemClock.elapsedRealtime()}
 override fun onCreate(state:Bundle?){
  super.onCreate(state);enableEdgeToEdge();window.isNavigationBarContrastEnforced=false
  window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
  host=prefs.getString("origin","").orEmpty()
  if(host=="https://setup.invalid")host=""
  device=Device(this,host);quick=host.isNotEmpty()&&device.enabled()
  if(host.isNotEmpty()){cache();runJob{session=withContext(Dispatchers.IO){device.restoreSession()};sync()}}
  setContent{
   MaterialTheme(colorScheme=if(isSystemInDarkTheme())darkColorScheme(primary=Color(0xff96beff)) else lightColorScheme(primary=Color(0xff1865d7),background=Color(0xffeff4fc))){
    androidx.compose.runtime.key(epoch){Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
     val dark=isSystemInDarkTheme()
     LaunchedEffect(dark){
      // A system theme transition can reattach the navigation bar after Compose updates.
      for(wait in listOf(0L,350L,1200L)){
       delay(wait)
       val bars=androidx.core.view.WindowCompat.getInsetsController(window,window.decorView)
       bars.isAppearanceLightStatusBars=!dark
       bars.isAppearanceLightNavigationBars=!dark
       window.decorView.requestApplyInsets()
      }
     }
     // Surface already paints the full window. Avoid three more full-screen
     // gradient passes on every frame of a gesture.
     Box(Modifier.fillMaxSize(),contentAlignment=Alignment.TopCenter){
      if(db==null)Gate() else Library(db!!)
      Box(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().imePadding().padding(bottom=92.dp)){Notice()}
     }
    }}
   }
  }
  lifecycleScope.launch{while(isActive){delay(1000);if(expired())lock()}}
  lifecycleScope.launch{
   while(isActive){delay(12000);if(db==null)continue
    if(expired())lock()
    else if(!busy&&!needCode&&editing==null)runJob{sync()}
   }
  }
 }
 private fun cache(){box=runCatching{JSONObject(device.read()).getJSONObject("box")}.getOrNull()}
 private fun runJob(action:suspend ()->Unit){
  if(busy){message="操作进行中，请稍后重试";return}
  busy=true;message=""
  val id=epoch
  work=lifecycleScope.launch{
   try{action()}catch(e:Exception){if(epoch==id)message=if(e is IllegalStateException)e.message.orEmpty() else "操作未完成，请检查网络、HTTPS 和主密码"}
   finally{if(epoch==id)busy=false}
  }
 }
 private class AuthRequired:IllegalStateException("请验证设备访问码")
 private fun revokeLocal(){
  lock()
  session=null;box=null;tag="";quick=false;needCode=true;readOnly=true
  device.clearSession();device.forget();device.clearCache()
  message="设备授权已失效，请重新验证"
 }
 private suspend fun request(path:String,body:String?=null,base:String?=null,server:String=host):Reply{
  val grant=if(server==host&&(path.startsWith("/api/inbox")||path.startsWith("/api/mailcode"))){
   checkNotNull(db){"请先解锁密码库"}.optString("mailGrant").takeIf{it.matches(Regex("[0-9a-f]{64}"))}
  }else null
  val sid=session
  val validator=if(path=="/api/vault"&&body==null&&box!=null)tag else ""
  return try{withContext(Dispatchers.IO){
   val c=URL(server+path).openConnection() as HttpsURLConnection
   try{
    c.connectTimeout=12000;c.readTimeout=15000;c.instanceFollowRedirects=false;c.useCaches=false
    c.setRequestProperty("X-Mimaji","1")
    if(path=="/api/connect")c.setRequestProperty("X-Mimaji-Pair","mobile-v1")
    if(grant!=null)c.setRequestProperty("X-Mimaji-Mail",grant)
    if(server==host&&sid!=null)c.setRequestProperty("Cookie",sid)
    if(validator.isNotEmpty())c.setRequestProperty("If-None-Match",validator)
    if(base!=null)c.setRequestProperty("If-Match",base)
    if(body!=null){
     c.requestMethod=if(base==null)"POST" else "PUT";c.doOutput=true
     c.outputStream.use{it.write(body.toByteArray())}
    }
    when(c.responseCode){
     200,204->Reply(c.inputStream.bufferedReader().use{it.readText()},c.getHeaderField("ETag"),c.getHeaderField("Set-Cookie")?.substringBefore(';'))
     304->Reply("",validator,null)
     401->throw AuthRequired()
     403->error("访问被拒绝，请同步密码库并核对授权")
     412->error("其他设备已修改，请先核对最新版本")
     else->error("服务响应 "+c.responseCode)
    }
   }finally{c.disconnect()}
  }}catch(e:AuthRequired){
   // Only a rejection of the current paired session invalidates offline data.
   if(sid!=null && sid==session && server==host && path!="/api/connect")revokeLocal()
   throw e
  }
 }
 private fun decrypt(b:JSONObject,k:ByteArray):JSONObject{
  require(b.getString("format")=="mimaji-1")
  val c=Cipher.getInstance("AES/GCM/NoPadding")
  c.init(Cipher.DECRYPT_MODE,SecretKeySpec(k,"AES"),GCMParameterSpec(128,dec(b.getString("iv"))))
  return JSONObject(String(c.doFinal(dec(b.getString("ct"))),Charsets.UTF_8)).also{it.rows()}
 }
 private suspend fun sync(code:String?=null){
  try{
   if(code!=null){
    session=request("/api/connect",code.trim()).cookie
    if(!withContext(Dispatchers.IO){device.saveSession(session)})message="本机未能记住设备授权"
   }
   val r=request("/api/vault")
   check(!r.tag.isNullOrBlank()){"请先在网页创建密码库"}
   if(r.body.isEmpty() && box!=null && tag.isNotEmpty() && tag==r.tag){
    if(readOnly)event("已恢复连接")
    readOnly=false;needCode=false;return
   }
   val next=JSONObject(r.body)
   if(box!=null && box!!.text("salt")!=next.text("salt")){
    pending=null;device.forget();quick=false;device.clearCache();lock()
   }
   val k=key
   if(k!=null && tag!=r.tag){db=withContext(Dispatchers.Default){decrypt(next,k)};if(!device.cache(next.toString()))message="本机离线副本未更新"}
   box=next;tag=r.tag;readOnly=false;needCode=false;event("同步完成")
  }catch(e:Exception){
   if(e is CancellationException)throw e
   readOnly=true;if(e is AuthRequired)needCode=true;throw e
  }
 }
 private fun unlock(pass:String,raw:ByteArray?=null)=runJob{
  val b=box?:error("请先连接")
  val (k,data)=withContext(Dispatchers.Default){
   val k=raw?:SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(PBEKeySpec(pass.toCharArray(),dec(b.getString("salt")),600000,256)).encoded
   k to decrypt(b,k)
  }
  key=k;db=data;revealed=!data.optBoolean("privacy");last=android.os.SystemClock.elapsedRealtime();if(!readOnly && !device.cache(b.toString()))message="本机离线副本未更新"
  event("已解锁")
  promptDraft=pending?.first==tag
 }
 fun verified(id:String,value:String){
  if(id!=token || id.isEmpty())return
  token="";quick=device.enabled()
  if(value.isEmpty())message="验证已取消或不可用" else if(value!="ok")unlock("",dec(value))
 }
 private fun save(item:JSONObject,base:String=tag,done:()->Unit={})=runJob{
  check(!readOnly&&base.isNotEmpty()&&base==tag){"请同步后再编辑"}
  val data=JSONObject(db!!.toString());val arr=data.getJSONArray("rows")
  val i=data.rows().indexOfFirst{it.text("uid")==item.text("uid")}
  if(item.text("totp").isNotEmpty() && item.text("totp")!=arr.optJSONObject(i)?.text("totp")){
   val cfg=tokenConfig(item.text("totp"))
   check(cfg!=null&&cfg.secret.size>=5){"请输入有效的 Base32 密钥或 otpauth:// 链接"}
   check(data.rows().none{it.text("uid")!=item.text("uid") && it.optLong("trash")==0L && tokenConfig(it.text("totp"))==cfg}){"此口令已保存，请在验证码页查看"}
  }
  val old=if(i>=0)arr.getJSONObject(i).text("pass") else ""
  val row=JSONObject(item.toString()).put("changed",System.currentTimeMillis())
  if(old.isNotEmpty()&&old!=row.text("pass")){
   val hist=JSONArray().put(JSONObject().put("name","历史密码").put("value",old).put("secret",true))
   row.optJSONArray("history")?.let{a->repeat(if(a.length()==5)4 else a.length()){hist.put(a.get(it))}}
   row.put("history",hist)
  }
  if(i<0)arr.put(row) else arr.put(i,row)
  submit(data,base){editing=null;pending=null;done()}
 }
 private suspend fun submit(data:JSONObject,base:String,done:()->Unit){
  check(!readOnly&&base.isNotEmpty()&&base==tag){"请同步后再编辑"}
  writing=true
  try{
  val source=box!!;val k=key!!
  val next=withContext(Dispatchers.Default){seal(data,source,k)}
  val payload=next.toString()
  val id=epoch
  val r=try{
   request("/api/vault",payload,base).also{
    if(it.tag.isNullOrEmpty())throw java.io.IOException("Missing ETag")
   }
  }catch(e:IllegalStateException){
   if(editing!=null && e.message?.startsWith("其他设备已修改")==true)editConflict=true
   throw e
  }catch(e:java.io.IOException){
   if(id!=epoch)throw e
   val latest=try{request("/api/vault")}catch(_:java.io.IOException){null}
   checkNotNull(latest?.takeIf{it.body==payload&&!it.tag.isNullOrEmpty()}){"保存结果未确认，请同步后核对"}
  }
  check(id==epoch&&tag==base){"请重新同步并核对保存结果"}
  tag=r.tag?:error("请重新同步");box=next;db=data;done()
  event("已保存更改")
  message=if(device.cache(next.toString()))"已保存" else "服务器已保存，本机离线副本未更新"
  }finally{writing=false}
 }
 private fun updateVault(change:(JSONObject)->Unit,done:()->Unit={}){
  val base=tag
  runJob{
   val data=JSONObject(db!!.toString())
   change(data)
   submit(data,base,done)
  }
 }
 private fun copy(value:String){
  val clip=ClipData.newPlainText("密码集",value)
  val id=UUID.randomUUID().toString()
  clip.description.extras=android.os.PersistableBundle().apply{putBoolean("android.content.extra.IS_SENSITIVE",true);putString("id",id)}
  val manager=getSystemService(ClipboardManager::class.java)
  window.decorView.performHapticFeedback(android.view.HapticFeedbackConstants.VIRTUAL_KEY);manager.setPrimaryClip(clip);message="已复制"
  pendingClip=id;expiresAt=android.os.SystemClock.elapsedRealtime()+45000
  lifecycleScope.launch{delay(45000);clearExpiredClip()}
 }
 private fun fresh(kind:String="登录账号")=JSONObject().put("uid",UUID.randomUUID().toString()).put("kind",kind)
 private val marks by lazy { JSONObject(assets.open("marks.json").bufferedReader().use{it.readText()}) }
 private val aliases by lazy { marks.keys().asSequence().filterNot{it.startsWith("@")}.flatMap{id->marks.getJSONArray(id).getString(0).split('|').map{it to id}}.sortedByDescending{it.first.length}.toList() }
 private val images=android.util.LruCache<String,ImageBitmap>(80)
 private fun image(id:String):ImageBitmap{
  images.get(id)?.let{return it}
  val bytes=dec(marks.getJSONArray(id).getString(1))
  return android.graphics.BitmapFactory.decodeByteArray(bytes,0,bytes.size).asImageBitmap().also{images.put(id,it)}
 }
 private val ocean=Brush.linearGradient(listOf(Color(0xff195fc8),Color(0xff233bb8),Color(0xff5952db)))
 private val surfaceColor:Color @Composable get()=if(isSystemInDarkTheme())Color(0xff212938) else Color.White.copy(alpha=.91f)
 private val subdued:Color @Composable get()=if(isSystemInDarkTheme())Color(0xffbac6da) else Color(0xff637089)
 private val accent:Color @Composable get()=MaterialTheme.colorScheme.primary
 @Composable private fun Glyph(id:String,n:Int=21,color:Color=LocalContentColor.current,label:String?=null){
  val icon=runCatching{image("@"+id)}.getOrNull()
  if(icon!=null)Icon(icon,label,Modifier.size(n.dp),tint=color)
  else Icon(Icons.Default.Star,label,Modifier.size(n.dp),tint=color)
 }
 @Composable private fun Mark(r:JSONObject,n:Int=45){
  val title=r.displayTitle(revealed)
  val id=remember(title,r.text("icon"),r.text("link")){
   val t=title.trim().lowercase()
   fun byHost(input:String):String?{
    if('.' !in input)return null
    val u=runCatching{URI(if("://" in input)input else "https://"+input)}.getOrNull()?:return null
    if(u.scheme.lowercase() !in listOf("http","https")||u.userInfo!=null)return null
    val domain=u.host?.lowercase()?.trimEnd('.')?:return null
    return aliases.firstOrNull{(a,_)->'.' in a && (domain==a || domain.endsWith("."+a))}?.second
   }
   r.text("icon").takeIf{it.isNotEmpty()&&marks.has(it)}?:byHost(r.text("link").trim())?:byHost(t)?:
    aliases.firstOrNull{(a,_)->t==a}?.second?:aliases.firstOrNull{(a,id)->
     a.length>=2 && t.startsWith(a) && (id in listOf("telecom","cmcc","unicom","psbc") ||
      t.getOrNull(a.length)?.let{it in " ·#(（-_/|｜【"}==true)
    }?.second
  }
  val colors=listOf(0xff5665db,0xff109d94,0xff317af4,0xff9556d9,0xffef8124,0xffdc5075)
  val tone=Color(colors[title.first().code%colors.size])
  Box(Modifier.size(n.dp).shadow(2.dp,RoundedCornerShape(30),ambientColor=Color.Black.copy(.1f)).background(tone),contentAlignment=Alignment.Center){
   if(id!=null)Image(image(id),null,Modifier.fillMaxSize())
   else if(r.text("kind")=="生成的密码")Glyph("Dices",n/2,Color.White)
   else Text(title.take(1).uppercase(),fontSize=(n*.44).sp,color=Color.White,fontWeight=FontWeight.Bold)
  }
 }
 @Composable private fun Jewel(size:Int){
  Box(Modifier.size(size.dp).shadow(12.dp,RoundedCornerShape(30),spotColor=Color(0xff4089ff)).background(ocean),contentAlignment=Alignment.Center){
   Canvas(Modifier.fillMaxSize()){drawCircle(Color.White.copy(.18f),radius=this.size.width*.8f,center=Offset(this.size.width*.16f,-this.size.height*.26f))}
   Glyph("KeyRound",(size*.58).toInt(),Color.White)
  }
 }
 @Composable private fun Panel(modifier:Modifier=Modifier,content:@Composable ColumnScope.()->Unit){
  Column(modifier.fillMaxWidth().clip(RoundedCornerShape(23.dp)).background(surfaceColor.copy(alpha=1f)),content=content)
 }
 @Composable private fun Round(id:String,label:String,filled:Boolean=false,enabled:Boolean=true,action:()->Unit){
  Box(Modifier.size(44.dp).clip(CircleShape).then(if(filled&&!readOnly)Modifier.background(ocean) else Modifier.background(surfaceColor)).clickable(enabled=enabled,onClick=action),contentAlignment=Alignment.Center){
   Glyph(id,if(filled)24 else 21,if(filled)Color.White else if(!enabled)subdued else LocalContentColor.current,label)
  }
 }
 @Composable private fun Input(title:String,value:String,secret:Boolean=false,change:(String)->Unit){
  val search=title.startsWith("搜索")
  val focus=androidx.compose.ui.platform.LocalFocusManager.current
  val keyboard=androidx.compose.ui.platform.LocalSoftwareKeyboardController.current
  Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(surfaceColor).heightIn(min=if(search)48.dp else 56.dp).padding(horizontal=15.dp),verticalAlignment=Alignment.CenterVertically){
   if(search){Glyph("Search",20,subdued);Spacer(Modifier.width(10.dp))}
   BasicTextField(value,change,Modifier.weight(1f).padding(vertical=10.dp),singleLine=title!="备注",
    textStyle=MaterialTheme.typography.bodyLarge.copy(color=LocalContentColor.current),cursorBrush=SolidColor(accent),
    keyboardOptions=KeyboardOptions(keyboardType=if(secret)KeyboardType.Password else KeyboardType.Text,autoCorrectEnabled=false,imeAction=if(title=="备注")ImeAction.Default else ImeAction.Done),
    keyboardActions=KeyboardActions(onDone={keyboard?.hide();focus.clearFocus()}),
    visualTransformation=if(secret)PasswordVisualTransformation() else VisualTransformation.None,
    decorationBox={inner->Column{
     if(!search&&value.isNotEmpty())Text(title,color=subdued,fontSize=12.sp)
     Box{if(value.isEmpty())Text(title,color=subdued,fontSize=15.sp);inner()}
    }})
   if(search&&value.isNotEmpty())IconButton(onClick={change("")}){Glyph("X",18,subdued,"清空")}
  }
 }
 @Composable private fun Notice(){
  if(message.isNotEmpty()){
   LaunchedEffect(message){delay(3400);message=""}
   Surface(shape=CircleShape,color=MaterialTheme.colorScheme.inverseSurface,contentColor=MaterialTheme.colorScheme.inverseOnSurface){
    Text(message,Modifier.padding(horizontal=18.dp,vertical=10.dp),fontSize=14.sp)
   }
  }
 }
 @Composable private fun GateAction(label:String,icon:String,enabled:Boolean,onTap:()->Unit){
  Row(Modifier.fillMaxWidth().height(50.dp).alpha(if(enabled)1f else .65f)
   .clip(RoundedCornerShape(16.dp)).background(ocean).clickable(enabled=enabled,onClick=onTap),
   verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp,Alignment.CenterHorizontally)){
   if(busy)CircularProgressIndicator(Modifier.size(19.dp),color=Color.White,strokeWidth=2.dp)
   else Glyph(icon,18,Color.White)
   Text(label,fontSize=17.sp,fontWeight=FontWeight.SemiBold,color=Color.White)
  }
 }
 @Composable private fun GateField(title:String,value:String,privateText:Boolean=false,change:(String)->Unit){
  var show by remember{mutableStateOf(false)}
  Row(Modifier.fillMaxWidth().background(subdued.copy(.10f),RoundedCornerShape(16.dp)).heightIn(min=52.dp).padding(start=16.dp,end=6.dp),verticalAlignment=Alignment.CenterVertically){
   BasicTextField(value,change,Modifier.weight(1f).padding(vertical=14.dp),singleLine=true,
    textStyle=MaterialTheme.typography.bodyLarge.copy(color=LocalContentColor.current),
    cursorBrush=SolidColor(accent),
    visualTransformation=if(privateText&&!show)PasswordVisualTransformation() else VisualTransformation.None,
    keyboardOptions=KeyboardOptions(keyboardType=if(privateText)KeyboardType.Password else KeyboardType.Text,autoCorrectEnabled=false,imeAction=ImeAction.Done),
    decorationBox={inner->Box{if(value.isEmpty())Text(title,color=subdued,fontSize=16.sp);inner()}})
   if(privateText)IconButton(onClick={show=!show}){Glyph(if(show)"EyeOff" else "Eye",19,accent,"显示或隐藏输入")}
  }
 }
 @Composable private fun Gate(){
  var address by remember{mutableStateOf(host)}
  var setup by remember{mutableStateOf(host.isEmpty()||manage)}
  LaunchedEffect(Unit){manage=false}
  var code by remember{mutableStateOf("")}
  var pass by remember{mutableStateOf("")}
  var alias by remember{mutableStateOf(prefs.getString("serverName","").orEmpty())}
  var details by remember{mutableStateOf(false)}
  var offline by remember{mutableStateOf(false)}
  val verify=needCode&&!offline
  val compact=WindowInsets.ime.getBottom(androidx.compose.ui.platform.LocalDensity.current)>0
  Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()).padding(horizontal=22.dp,vertical=if(compact)8.dp else 22.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(16.dp,Alignment.CenterVertically)){
   Column(Modifier.widthIn(max=420.dp).fillMaxWidth().clip(RoundedCornerShape(30.dp)).background(surfaceColor).padding(horizontal=22.dp,vertical=30.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(15.dp)){
   if(!compact)Jewel(74)
   Text(if(setup)"连接密码集" else if(verify)"验证设备" else "密码集",fontSize=28.sp,fontWeight=FontWeight.Bold)
   if(setup){
    if(!compact)Text("首次连接后，会记住这台服务器。",color=subdued,fontSize=14.sp)
    Column(verticalArrangement=Arrangement.spacedBy(9.dp)){
     Text("服务器名称",color=subdued,fontSize=13.sp)
     GateField("我的 NAS",alias){alias=it.take(24)}
     Text("密码集 HTTPS 地址",color=subdued,fontSize=13.sp)
     GateField("粘贴域名或完整网址",address){address=it}
    }
    if(host.isNotEmpty())Text("切换服务将清除本机旧缓存和快捷解锁",fontSize=13.sp,color=subdued)
    GateAction(if(host.isEmpty())"连接 NAS" else "保存","ArrowRight",!busy&&address.isNotBlank()){runJob{
     val a=address.trim().trimEnd('/')
     val u=URI(if(a.contains("://"))a else "https://"+a)
     check(u.scheme=="https" && u.host!=null && u.path.isNullOrEmpty() && u.userInfo==null && u.query==null && u.fragment==null){"请填写 HTTPS 根地址"}
     val target=u.toString()
     check(request("/healthz",server=target).body.trim()=="ok"){"服务地址不正确"}
     if(target!=host){
      pending=null;events.clear();device.forget();device.clearCache();device.clearSession();device.clearDav();session=null;quick=false;box=null;tag="";host=target;device=Device(this@Main,host)
      prefs.edit().putString("origin",host).apply()
     }
     prefs.edit().putString("serverName",alias.trim()).apply()
     setup=false;offline=false;details=false;sync()
    }}
    if(host.isNotEmpty())TextButton(onClick={setup=false;alias=prefs.getString("serverName","").orEmpty();address=host}){Text("取消")}
   }else{
    Row(Modifier.clip(CircleShape).background(subdued.copy(.08f)).clickable{details=!details}.padding(horizontal=14.dp,vertical=9.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(7.dp)){
     Box(Modifier.size(8.dp).background(if(readOnly)Color(0xffed9325) else Color(0xff19b673),CircleShape))
     Text(alias.ifBlank{"我的 NAS"},color=accent,fontSize=14.sp,maxLines=1,overflow=TextOverflow.Ellipsis,modifier=Modifier.weight(1f,false))
     Glyph("ChevronDown",14,accent)
    }
    if(details){
     Text(host,color=subdued,fontSize=13.sp)
     if(!readOnly&&session!=null)TextButton(enabled=!busy,onClick={runJob{
      request("/api/logout","")
      revokeLocal()
     }}){Text("撤销授权并清除离线副本")}
    }
    if(verify){
     Text("首次验证后，本机将记住设备授权。",fontSize=13.sp,color=subdued)
     GateField("设备访问码",code,true){code=it}
     GateAction("验证设备","ShieldCheck",!busy&&code.isNotBlank()){val s=code;code="";runJob{sync(s)}}
     if(box!=null)TextButton(onClick={offline=true;code=""},enabled=!busy){Text("使用离线副本")}
    }else if(box!=null){
     if(readOnly)Text("离线副本 · 只读",fontSize=13.sp,color=subdued)
     GateField("主密码",pass,true){pass=it}
     GateAction("解锁","LockKeyhole",!busy&&pass.isNotEmpty()){unlock(pass);pass=""}
     if(quick)TextButton(onClick={token=UUID.randomUUID().toString();device.verify("",token)},enabled=!busy){Text("指纹或面容解锁")}
    }
    if(readOnly&&!verify)TextButton(enabled=!busy,onClick={offline=false;runJob{sync()}}){Text("重新连接")}
    TextButton(onClick={setup=true;pass="";code=""},enabled=!busy){Text("管理服务器",color=subdued,fontSize=13.sp)}
   }
   }
   if(!compact)Text("密码集  ·  2.1.14",fontSize=13.sp,color=subdued)
  }
 }
 @Composable private fun Library(data:JSONObject){
  var tab by remember{mutableIntStateOf(0)}
  var emailMode by remember{mutableStateOf(false)}
  var query by remember{mutableStateOf("")}
  var filter by remember{mutableStateOf("全部")}
  var name by remember{mutableStateOf("")}
  var size by remember{mutableIntStateOf(20)}
  var generated by remember{mutableStateOf(password(20))}
  var tick by remember{mutableLongStateOf(System.currentTimeMillis())}
  val all=remember(data){data.rows()}
  if(recipient().isNotEmpty()){
   val domain=intent.getStringExtra("domain").orEmpty().trim().lowercase()
   val matches=remember(data,domain){all.filter{r->
    val u=site(r.text("link"))
    domain.isNotBlank() && u!=null && u.host?.lowercase()==domain &&
     u.scheme=="https" && u.port in listOf(-1,443) &&
     r.optLong("trash")==0L && r.text("pass").isNotEmpty()
   }}
   Column(Modifier.fillMaxSize().safeDrawingPadding().padding(22.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
    Text("选择填充账号",fontSize=24.sp,fontWeight=FontWeight.Bold)
    Text(recipient(),fontSize=14.sp)
    TextButton(onClick={finish()}){Text("取消")}
    if(matches.isEmpty())Text("没有匹配该域名的账号，请返回密码集核对网址。")
    LazyColumn{items(matches.size){i->
     val r=matches[i]
     TextButton(onClick={fill(r.text("user"),r.text("pass"))},modifier=Modifier.fillMaxWidth()){
      Text(r.title()+"  ·  "+r.text("user"))
     }
    }}
   }
   return
  }
  val groups=remember(data){
   (savedGroups(data)+all.filter{it.optLong("trash")==0L}.map{it.text("group")})
    .filter{it.isNotBlank()&&it !in listOf("全部","收藏","回收站")}.distinct().sorted()
  }
  val current=all.find{it.text("uid")==selected}
  val edit=editing
  val tabs=listOf("密码","验证码","生成器","设置")
  var page by remember{mutableStateOf("")}
  var seedId by remember{mutableStateOf("")}
  var purge by remember{mutableStateOf<String?>(null)}
  if(purge!=null)AlertDialog(onDismissRequest={purge=null},title={Text("清空回收站？")},text={Text("将永久删除回收站全部记录，历史备份可能仍保留副本。")},confirmButton={
   TextButton(enabled=!busy&&!readOnly,onClick={
    val confirmed=purge
    purge=null
    if(confirmed!=tag){
     message="密码库已变化，请重新核对回收站"
     return@TextButton
    }
    updateVault({obj->
     val kept=JSONArray()
     obj.rows().filter{it.optLong("trash")==0L}.forEach{kept.put(it)}
     obj.put("rows",kept)
    }){filter="全部"}
   }){Text("永久删除",color=MaterialTheme.colorScheme.error)}
  },dismissButton={TextButton(onClick={purge=null}){Text("取消")}})
  if(promptDraft)AlertDialog(onDismissRequest={},title={Text("恢复未保存的编辑？")},confirmButton={
   TextButton(onClick={
    promptDraft=false
    pending?.takeIf{it.first==tag}?.let{saved->
     editTag=saved.first
     editing=decrypt(saved.second,key!!).rows().first()
    }
   }){Text("继续编辑")}
  },dismissButton={TextButton(onClick={pending=null;promptDraft=false}){Text("丢弃")}})
  var discard by remember{mutableStateOf(false)}
  if(discard)AlertDialog(onDismissRequest={discard=false},title={Text("放弃尚未保存的修改？")},confirmButton={
   TextButton(onClick={pending=null;editing=null;editConflict=false;discard=false}){Text("放弃修改")}
  },dismissButton={TextButton(onClick={discard=false}){Text("继续编辑")}})
  fun back(){when{edit!=null->{if(pending!=null)discard=true else {editConflict=false;editing=null}};selected!=""->selected="";page!=""->page="";query!=""->query="";else->tab=0}}
  BackHandler(page.isNotEmpty()||edit!=null||selected!=""||tab!=0||query!=""){if(!busy)back()}
  LaunchedEffect(tab,selected){if(tab==1||selected!="")while(true){tick=System.currentTimeMillis();delay(1000)}}
  val activeIcon=listOf("KeyRound","Timer","Dices","Settings")
  val focus=androidx.compose.ui.platform.LocalFocusManager.current
  val tracking=remember{java.util.concurrent.atomic.AtomicBoolean()}
  var symbols by remember{mutableStateOf(true)}
  var alphabetical by remember{mutableStateOf(false)}

  fun roll(){generated=password(size,symbols)}
  val term=query.trim()
  val filtered=remember(data,filter,term,tab,alphabetical){
    all.filter{r->
       (r.optLong("trash")>0)==(tab==0&&filter=="回收站") && when(tab){
        1->r.text("totp").isNotBlank()
        2->r.text("kind")=="生成的密码"
        else->(filter=="全部"||filter=="回收站"||filter=="收藏"&&r.optBoolean("fav")||r.text("group")==filter)&&listOf("name","platform","user","link","group","tags").any{r.text(it).contains(term,true)}
       }
    }.let{if(alphabetical)it.sortedBy{r->r.title().lowercase()} else it}
  }
  val listState=rememberLazyListState()
  LaunchedEffect(tab,query,filter,alphabetical){listState.scrollToItem(0)}
  val imeHeight=WindowInsets.ime.getBottom(androidx.compose.ui.platform.LocalDensity.current)
  val naming=tab==2 && edit==null && current==null && imeHeight>0
  LaunchedEffect(naming){
   if(naming)listState.scrollToItem(0)
  }
  Scaffold(containerColor=Color.Transparent,modifier=Modifier.imePadding(),bottomBar={
   if(page.isEmpty()&&edit==null&&current==null&&!WindowInsets.isImeVisible){
    Box(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal=16.dp,vertical=9.dp),contentAlignment=Alignment.Center){
     Row(Modifier.widthIn(max=440.dp).fillMaxWidth().background(surfaceColor,CircleShape).padding(5.dp)){
      tabs.forEachIndexed{i,title->
       val on=tab==i
       val color=if(on)accent else subdued
       Column(Modifier.weight(1f).clip(CircleShape).background(if(on)accent.copy(.11f) else Color.Transparent)
        .clickable{focus.clearFocus();tab=i;query=""}.padding(vertical=7.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(3.dp)){
        Glyph(activeIcon[i],22,color)
        Text(title,fontSize=12.sp,lineHeight=16.sp,fontWeight=if(on)FontWeight.Bold else FontWeight.Medium,color=color,maxLines=1)
       }
      }
     }
    }
   }
  }){padding->
   val inner=edit!=null||current!=null||page.isNotEmpty()
   Column(Modifier.padding(padding).widthIn(max=660.dp).fillMaxSize().padding(horizontal=18.dp)){
    Row(Modifier.fillMaxWidth().padding(top=10.dp,bottom=12.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
     if(inner)Round("ChevronLeft","返回"){if(!busy)back()}
     Text(when{edit!=null->if(all.any{it.text("uid")==edit.text("uid")})"编辑记录" else "新建记录";current!=null->"账号详情";page.isNotEmpty()->page;tab==0->"密码集";tab==2->"密码生成器";else->tabs[tab]},Modifier.weight(1f),fontSize=if(inner)21.sp else 30.sp,lineHeight=36.sp,letterSpacing=(-.6).sp,fontWeight=FontWeight.Bold,maxLines=1)
     IconButton(onClick={revealed=!revealed}){Glyph(if(revealed)"EyeOff" else "Eye",19,subdued,if(revealed)"隐藏全部" else "显示全部")}
     if(edit!=null)Button(enabled=!busy&&!editConflict&&edit.title()!="未命名",onClick={
    val groupName=edit.text("group").trim()
    if(!validGroup(groupName)&&groupName!=all.firstOrNull{it.text("uid")==edit.text("uid")}?.text("group")){
     message="分类名最多 64 个字符，不能使用系统名称或控制字符";return@Button
    }
    val result=JSONObject(edit.toString()).put("group",groupName)
    for(k in listOf("fields","refs")){
     val a=edit.optJSONArray(k)?:continue
     val kept=JSONArray()
     for(i in 0 until a.length()){
      val field=a.getJSONObject(i)
      if(field.text("value").isNotEmpty() || field.text("name").isNotEmpty() || field.keys().asSequence().any{it !in setOf("name","value","secret")}) kept.put(field)
     }
     result.put(k,kept)
    }
    save(result,editTag)
   },contentPadding=PaddingValues(horizontal=16.dp)){Text("保存")}
     if(current!=null&&edit==null)Round("Pencil","编辑",enabled=!readOnly&&!busy){editTag=tag;editing=JSONObject(current.toString())}
     if(tab==0&&!inner){
      TextButton(onClick={seedId="";page="批量整理"},enabled=!busy&&!readOnly,contentPadding=PaddingValues(0.dp),modifier=Modifier.width(42.dp)){Text("选择")}
      Round("ArrowUpDown",if(alphabetical)"恢复原顺序" else "按名称排序"){alphabetical=!alphabetical;message=if(alphabetical)"已按名称排序" else "已恢复原顺序"}
      if(filter!="回收站")Round("Plus","新建",true,!readOnly&&!busy){editTag=tag;editing=fresh().apply{if(filter in groups)put("group",filter)}}
     }

    }
    if(readOnly)Text(if(needCode)"只读 · 请锁定后验证设备" else "离线只读 · 正在尝试重连",color=subdued,fontSize=13.sp)
    when{
     edit!=null->{
      if(editConflict)Panel{
       Text("其他设备已更新。原记录不会被覆盖。",Modifier.padding(12.dp))
       TextButton(enabled=!busy,onClick={runJob{
        sync()
        if(key!=null&&!readOnly){
         val copy=JSONObject(edit.toString()).put("uid",UUID.randomUUID().toString()).put("name",edit.text("name")+"（副本）")
         editTag=tag;editConflict=false;checkpoint(copy);message="正在编辑副本，请确认后保存"
        }
       }}){Text("同步并转为新副本")}
      }
      Editor(edit,groups)
     }
     current!=null->Detail(current,tick)
     page=="回收站"->{
      val deleted=all.filter{it.optLong("trash")>0L}
      LazyColumn(verticalArrangement=Arrangement.spacedBy(10.dp)){
       if(deleted.isEmpty())item{Text("回收站为空",color=subdued)}
       items(deleted,key={it.text("uid")}){r->
        Panel{Row(Modifier.padding(14.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
         Mark(r,38)
         Column(Modifier.weight(1f)){Text(r.displayTitle(revealed));Text(if(revealed)r.text("user") else "••••••",color=subdued,fontSize=14.sp)}
         TextButton(enabled=!readOnly&&!busy,onClick={save(JSONObject(r.toString()).put("trash",0))}){Text("恢复")}
        }}
       }
       if(deleted.isNotEmpty())item{TextButton(enabled=!readOnly&&!busy,onClick={purge=tag}){Text("清空回收站",color=MaterialTheme.colorScheme.error)}}
      }
     }
     page=="分组管理"->GroupManager(groups,all){filter="全部";query="";page=""}
     page=="批量整理"->Organizer(all,groups,seedId){filter="全部";query="";page=""}
     page=="坚果云备份"->Nutstore()
     page=="安全检查"->Review(all)
     tab==3->Profile(all.count{it.optLong("trash")==0L},all.count{it.optLong("trash")>0L}){page=it}
     else->{
      if(tab==1){
       Row(Modifier.fillMaxWidth().padding(bottom=16.dp).clip(RoundedCornerShape(16.dp)).background(subdued.copy(.11f)).padding(4.dp)){
        listOf("2FA 动态口令","邮箱收件").forEachIndexed{i,label->
         val active=emailMode==(i==1)
         Box(Modifier.weight(1f).height(40.dp).clip(RoundedCornerShape(13.dp)).background(if(active)surfaceColor else Color.Transparent).clickable{emailMode=i==1},contentAlignment=Alignment.Center){
          Text(label,color=if(active)accent else subdued,fontWeight=FontWeight.SemiBold,fontSize=15.sp)
         }
        }
       }
      }
      if(tab==0){
       Input("搜索账号、名称或网站",query){query=it}
       Row(Modifier.horizontalScroll(rememberScrollState()).padding(vertical=14.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
        (listOf("全部","收藏")+(if(filter=="回收站")listOf("回收站") else emptyList())+groups).distinct().forEach{g->
         val on=filter==g
         val background by androidx.compose.animation.animateColorAsState(if(on)accent else surfaceColor,animationSpec=androidx.compose.animation.core.tween(120),label="分类")
         Row(Modifier.clip(RoundedCornerShape(15.dp)).background(background).clickable{filter=g}.padding(horizontal=14.dp,vertical=11.dp),horizontalArrangement=Arrangement.spacedBy(5.dp),verticalAlignment=Alignment.CenterVertically){
          val fg=if(on)MaterialTheme.colorScheme.onPrimary else LocalContentColor.current
          Glyph(when(g){"全部"->"LayoutGrid";"收藏"->"Star";"回收站"->"Trash2";else->categoryStyle(g).first},15,fg)
          Text(g,fontSize=14.sp,lineHeight=20.sp,color=fg,fontWeight=FontWeight.Medium)
         }
        }
       }
      }
      if(tab==0)Row(Modifier.fillMaxWidth().padding(start=4.dp,bottom=8.dp),verticalAlignment=Alignment.CenterVertically){
       Text((if(filter=="回收站")"回收站" else "密码记录")+"  "+filtered.size,Modifier.weight(1f),color=subdued,fontSize=14.sp,fontWeight=FontWeight.Medium)
       if(filter=="回收站")TextButton(enabled=!busy&&!readOnly&&filtered.isNotEmpty()&&query.isBlank(),onClick={purge=tag}){Text("清空回收站",color=MaterialTheme.colorScheme.error)}
      }
      if(tab==1&&emailMode)MailButton("",all.filter{it.optLong("trash")==0L}.map{mailbox(it)}.filter{it.isNotBlank()}.distinct().sorted())
      else LazyColumn(state=listState,modifier=Modifier.weight(1f,false),contentPadding=PaddingValues(bottom=if(naming)40.dp else 14.dp)){
       if(tab==1)item("quickToken"){QuickToken(tick,all)}
       if(tab==2){
        if(!naming){
        item{
         Column(Modifier.fillMaxWidth().padding(bottom=17.dp).clip(RoundedCornerShape(26.dp)).background(Color(0xff2554c7)).drawBehind{
          repeat(4){drawCircle(Color.White.copy(.16f),radius=(62+it*24).dp.toPx(),center=Offset(this.size.width*.94f,0f),style=Stroke(1.dp.toPx()))}
         }.padding(20.dp),verticalArrangement=Arrangement.spacedBy(14.dp)){
          Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
           Glyph("KeyRound",19,Color.White)
           Text("随机密码",Modifier.weight(1f),color=Color.White,fontWeight=FontWeight.Medium)
           IconButton(enabled=!writing,onClick={if(!tracking.get())roll()},modifier=Modifier.background(Color.White.copy(.18f),CircleShape)){Glyph("RefreshCw",19,Color.White,"重新生成")}
          }
          Text(if(revealed)generated else "•••• •••• •••• ••••",modifier=Modifier.fillMaxWidth(),minLines=if(revealed)3 else 1,color=Color.White,fontSize=18.sp,lineHeight=23.sp,fontFamily=FontFamily.Monospace,fontWeight=FontWeight.Bold)
          Button(onClick={if(!tracking.get())copy(generated)},modifier=Modifier.fillMaxWidth().height(46.dp),colors=ButtonDefaults.buttonColors(containerColor=Color.White,contentColor=Color(0xff2065e7))){
           Glyph("Copy",18);Spacer(Modifier.width(8.dp));Text("复制密码")
          }
         }
        }
        item{
         Panel{
          Column(Modifier.padding(horizontal=18.dp,vertical=12.dp)){
           LengthBar(size,!writing,tracking){next->if(size!=next){size=next;roll()}}
           DividerLine()
           Row(verticalAlignment=Alignment.CenterVertically){
            Text("包含特殊符号",Modifier.weight(1f));Switch(symbols,{if(!tracking.get()){symbols=it;roll()}},enabled=!writing)
           }
          }
         }
        }
        }
        item(key="generator-name"){
         Row(Modifier.fillMaxWidth().padding(vertical=16.dp).clip(RoundedCornerShape(18.dp)).background(surfaceColor).padding(end=9.dp),verticalAlignment=Alignment.CenterVertically){
          Box(Modifier.weight(1f)){Input("记录名称（可选）",name){if(!writing)name=it}}
          Button(onClick={if(tracking.get())return@Button;focus.clearFocus();save(fresh("生成的密码").put("platform",name.trim().ifBlank{"随机密码"}).put("pass",generated)){name="";roll()}},enabled=!busy&&!readOnly){Text("保存")}
         }
        }
        if(!naming&&filtered.isNotEmpty())item{SectionLabel("已保存 · "+filtered.size)}
       }
       if(filtered.isEmpty()&&tab==0)item{
        Column(Modifier.fillMaxWidth().padding(vertical=54.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(14.dp)){
         Box(Modifier.background(accent.copy(.09f),CircleShape).padding(20.dp)){Glyph("SearchX",32,accent)}
         Text(when{term.isNotEmpty()->"没有匹配的账号";filter=="收藏"->"还没有收藏";filter=="全部"->"暂无记录";else->"当前分类暂无记录"},fontWeight=FontWeight.Bold)
         when{
          term.isNotEmpty()->TextButton(onClick={focus.clearFocus();query=""}){Text("清空搜索")}
          filter!="全部"->TextButton(onClick={focus.clearFocus();filter="全部";query=""}){Text("查看全部记录")}
          else->Text("点右上角加号创建记录",color=subdued,fontSize=14.sp)
         }
        }
       }
       if(!naming)itemsIndexed(filtered,key={_,r->r.text("uid")}){i,r->
        val top=if(i==0||tab==1)23.dp else 0.dp
        val bottom=if(i==filtered.lastIndex||tab==1)23.dp else 0.dp
        Column(Modifier.padding(bottom=if(tab==1)14.dp else 0.dp).clip(RoundedCornerShape(top,top,bottom,bottom)).background(surfaceColor)){
         var menu by remember{mutableStateOf(false)}
         Box{
          DropdownMenu(expanded=menu,onDismissRequest={menu=false}){
           if(r.text("user").isNotEmpty())DropdownMenuItem(text={Text("复制账号")},onClick={menu=false;copy(r.text("user"))})
           if(r.text("pass").isNotEmpty())DropdownMenuItem(text={Text("复制密码")},onClick={menu=false;copy(r.text("pass"))})
           DropdownMenuItem(text={Text("编辑")},enabled=!busy&&!readOnly,onClick={menu=false;editTag=tag;editing=JSONObject(r.toString())})
           DropdownMenuItem(text={Text(if(r.optBoolean("fav"))"取消收藏" else "收藏")},enabled=!busy&&!readOnly,onClick={menu=false;save(JSONObject(r.toString()).put("fav",!r.optBoolean("fav")))})
           DropdownMenuItem(text={Text("多选")},enabled=!busy&&!readOnly,onClick={menu=false;seedId=r.text("uid");page="批量整理"})
          }
         }
         Row(Modifier.fillMaxWidth().combinedClickable(onLongClickLabel="快捷操作",onLongClick={focus.clearFocus();menu=true},onClick={focus.clearFocus();selected=r.text("uid")}).heightIn(min=74.dp).padding(start=15.dp,end=6.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(13.dp)){
          Mark(r)
          Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)){
           Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(5.dp)){
            Text(r.displayTitle(revealed),Modifier.weight(1f,false),fontSize=17.sp,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
            if(r.optBoolean("fav"))Icon(Icons.Default.Star,"收藏",Modifier.size(16.dp),tint=Color(0xffffab28))
           }
           val sub=listOf("user","group","kind").map{r.text(it)}.firstOrNull{it.isNotEmpty()&&it!=r.title()}
           if(sub!=null)Text(if(revealed)sub else listOf(r.text("group"),"••••••").filter{it.isNotBlank()}.joinToString("  ·  "),fontSize=14.sp,lineHeight=19.sp,color=subdued,maxLines=1,overflow=TextOverflow.Ellipsis)
          }
          if(tab!=1&&r.text("pass").isNotEmpty())IconButton(onClick={copy(r.text("pass"))}){Glyph("Copy",19,subdued,"复制密码")}
          else Box(Modifier.size(44.dp),contentAlignment=Alignment.Center){Glyph("ChevronRight",18,subdued)}
         }
         if(tab==1){DividerLine(16);Otp(r,tick,false)}
         else if(i<filtered.lastIndex)DividerLine(73)
        }
       }
      }
     }
    }
   }
  }
 }
 @Composable private fun DividerLine(left:Int=0){HorizontalDivider(Modifier.padding(start=left.dp),thickness=.6.dp,color=subdued.copy(.15f))}
 @Composable private fun SectionLabel(s:String){Text(s,Modifier.padding(start=6.dp,bottom=10.dp),color=subdued,fontSize=14.sp,fontWeight=FontWeight.SemiBold)}
 private fun mailbox(r:JSONObject):String{
  val a=r.optJSONArray("fields")?:return ""
  for(i in 0 until a.length()){
   val f=a.optJSONObject(i)?:continue
   if(f.text("name")=="取码邮箱")return f.text("value")
  }
  return ""
 }
 @Composable private fun QuickToken(tick:Long,rows:List<JSONObject>){
  var seed by remember{mutableStateOf("")}
  var checked by remember{mutableStateOf("")}
  var title by remember{mutableStateOf("")}
  val manager=androidx.compose.ui.platform.LocalFocusManager.current
  Panel(Modifier.padding(bottom=14.dp)){
   Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
    Text("动态口令查询",fontSize=18.sp,fontWeight=FontWeight.Bold)
    OutlinedTextField(
     value=seed,onValueChange={seed=it;checked=""},modifier=Modifier.fillMaxWidth(),
     label={Text("动态口令密钥")},placeholder={Text("粘贴密钥或 otpauth:// 链接",fontSize=14.sp)},
     leadingIcon={Glyph("KeyRound",20,accent)},singleLine=true,
     shape=RoundedCornerShape(14.dp),visualTransformation=PasswordVisualTransformation(),
     colors=OutlinedTextFieldDefaults.colors(unfocusedBorderColor=accent.copy(alpha=.62f),focusedBorderColor=accent,
      unfocusedContainerColor=accent.copy(alpha=.045f),focusedContainerColor=accent.copy(alpha=.07f)),
     keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Password,autoCorrectEnabled=false,imeAction=ImeAction.Done),
     keyboardActions=KeyboardActions(onDone={manager.clearFocus()})
    )
    if(seed.isBlank())Text("点按上方输入框，输入 Base32 密钥或粘贴 otpauth:// 链接。",color=subdued,fontSize=13.sp)
    if(checked.isEmpty()){
     Button(enabled=seed.isNotBlank(),modifier=Modifier.fillMaxWidth().height(50.dp),onClick={
      manager.clearFocus()
      val key=seed.trim()
      if((tokenConfig(key)?.secret?.size?:0)<5)message="请输入 Base32 密钥或 otpauth:// 链接" else checked=key
     }){Text("查询动态口令")}
    }else{
     Otp(JSONObject().put("totp",checked),tick,false)
     Input("记录名称",title){title=it}
     Row(verticalAlignment=Alignment.CenterVertically){
      TextButton(onClick={seed="";checked="";title=""}){Text("清空")}
      Button(enabled=title.isNotBlank()&&!busy&&!readOnly,modifier=Modifier.weight(1f).height(50.dp),onClick={
       val cfg=tokenConfig(checked)
       val existing=rows.firstOrNull{it.optLong("trash")==0L && tokenConfig(it.text("totp"))==cfg}
       if(existing!=null){selected=existing.text("uid");message="此口令已保存，已打开已有记录"}
       else save(fresh().put("platform",title.trim()).put("totp",checked)){seed="";title="";checked="";message="动态口令已保存"}
      }){Text("新增并保存")}
     }
    }
   }
  }
 }
 @Composable private fun MailButton(address:String,addresses:List<String> = emptyList()){
  if(address.isBlank()){Inbox(address,addresses);return}
  var open by remember(address){mutableStateOf(false)}
  TextButton(onClick={open=true},modifier=Modifier.fillMaxWidth()){Text("获取邮件验证码")}
  if(open)androidx.compose.ui.window.Dialog(onDismissRequest={open=false}){
   Surface(shape=RoundedCornerShape(26.dp),color=MaterialTheme.colorScheme.background){
    Column(Modifier.padding(12.dp)){
     Row(verticalAlignment=Alignment.CenterVertically){Text("邮箱取码",Modifier.weight(1f),fontWeight=FontWeight.Bold);TextButton(onClick={open=false}){Text("关闭")}}
     Inbox(address,addresses)
    }
   }
  }
 }
 @Composable private fun Inbox(address:String,addresses:List<String>){
  val shared=address.isBlank()
  var term by remember{mutableStateOf("")}
  var searchText by remember{mutableStateOf("")}
  var picking by remember{mutableStateOf(false)}
  var picks by remember{mutableStateOf(setOf<String>())}
  var removing by remember{mutableStateOf("")}
  var input by remember{mutableStateOf(address)}
  var query by remember{mutableStateOf(address)}
  var retry by remember{mutableIntStateOf(0)}
  var messages by remember{mutableStateOf(listOf<JSONObject>())}
  var status by remember{mutableStateOf(if(address.isBlank())"查询后每 5 秒检查一次新邮件" else "正在查询…")}
  var detail by remember{mutableStateOf("")}
  var body by remember{mutableStateOf("")}
  var revision by remember{mutableStateOf("")}
  var next by remember{mutableStateOf("")}
  var more by remember{mutableStateOf(false)}
  var lastSuccess by remember{mutableStateOf("")}
  suspend fun fetch(id:String?=null):JSONObject{
   val page=if(more)"before="+Uri.encode(next) else "since="+Uri.encode(revision)
   val path=if(shared)"/api/inbox"+(if(id==null)"?limit=30&"+page else "/detail?id="+Uri.encode(id)) else "/api/mailcode"+(if(id==null)"" else "/detail")+"?e="+Uri.encode(query.trim())+(if(id==null)"" else "&id="+Uri.encode(id))
   val j=JSONObject(if(shared&&id==null&&term.isNotBlank())request("/api/inbox/search?limit=30&"+page,term).body else request(path).body)
   check(j.optBoolean("ok",true)){"邮件服务不可用"}
   return j
  }
  LaunchedEffect(retry){
   if(!shared&&query.isBlank())return@LaunchedEffect
   var wait=5000L
   while(isActive){
    try{
     val j=fetch()
     val a=j.optJSONArray("items")?:j.getJSONArray("mails")
     val received=List(a.length()){a.getJSONObject(it)}
     val delta=j.optBoolean("delta")
     if(shared&&(more||delta)){
      val removed=j.optJSONArray("removed")?:JSONArray()
      val ids=List(removed.length()){removed.getLong(it)}.toSet()
      if(received.isNotEmpty()||ids.isNotEmpty())messages=(received+messages).filterNot{it.optLong("id") in ids}.distinctBy{it.optLong("id")}.sortedByDescending{it.optLong("id")}
     }else messages=received
     if(picks.isNotEmpty())picks=picks.intersect(messages.map{it.text("id")}.toSet())
     if(!more)revision=j.text("revision")
     if(more||!delta)next=j.text("next")
     more=false
     if(!j.optBoolean("offline"))lastSuccess=android.text.format.DateFormat.format("HH:mm:ss",System.currentTimeMillis()).toString()
     status=when{
      shared&&!j.optBoolean("configured")->"等待接入域名收件服务"
      j.optBoolean("offline")->"NAS 收件中断 · 自动重试"
      else->"共 "+j.optInt("total",messages.size)+" 封 · 已更新 "+lastSuccess
     }
     wait=5000L
     delay(wait)
    }catch(e:CancellationException){throw e}catch(e:Exception){
     status="连接中断 · "+wait/1000+" 秒后重试"+(if(lastSuccess.isEmpty())"" else " · 上次 "+lastSuccess)
     delay(wait);wait=minOf(wait*2,60000L)
    }
   }
  }
  LaunchedEffect(detail){
   if(detail.isNotEmpty())try{
    val j=fetch(detail)
    val m=j.optJSONObject("item")?:j.optJSONObject("mail")?:j
    body=listOf("text","body","content","html").map{m.text(it)}.firstOrNull{it.isNotBlank()}?:"无正文"
   }catch(e:CancellationException){throw e}catch(e:Exception){body="无法读取邮件"}
  }
  val manager=androidx.compose.ui.platform.LocalFocusManager.current
  if(removing.isNotEmpty())AlertDialog(onDismissRequest={removing=""},title={Text("从 NAS 删除 "+removing.split(",").size+" 封邮件？")},text={Text("所有设备同步移除，原邮箱不受影响。")},confirmButton={
   TextButton(onClick={
    val id=removing;removing=""
    runJob{request("/api/inbox/batch-delete",JSONArray(id.split(",").map{it.toLong()}).toString());picks=emptySet();picking=false;detail="";more=false;revision="";retry++;message="邮件已删除"}
   }){Text("删除",color=MaterialTheme.colorScheme.error)}
  },dismissButton={TextButton(onClick={removing=""}){Text("取消")}})
  fun lookup(value:String){
   if(value.isBlank())return
   manager.clearFocus();input=value.trim();query=input;messages=emptyList();detail="";status="正在查询…";retry++
  }
  Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom=16.dp),verticalArrangement=Arrangement.spacedBy(14.dp)){
   if(shared)Panel{
    Row(Modifier.fillMaxWidth().padding(16.dp),verticalAlignment=Alignment.CenterVertically){
     Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(7.dp)){
      Text("全部收件地址",fontSize=18.sp,fontWeight=FontWeight.Bold)
      Text(status,fontSize=13.sp,color=subdued)
     }
     TextButton(onClick={more=false;retry++}){Glyph("RefreshCw",18,accent);Text(" 刷新")}
    }
   }else Panel{
    Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
     Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
      Text("@",color=accent,fontWeight=FontWeight.Bold,fontSize=21.sp)
      Text(if(query.isBlank())"收件邮箱" else if(revealed)query else "••••••",Modifier.weight(1f),fontWeight=FontWeight.SemiBold,maxLines=1,overflow=androidx.compose.ui.text.style.TextOverflow.Ellipsis)
      if(query.isNotBlank())IconButton(onClick={lookup(query)},modifier=Modifier.size(36.dp)){Glyph("RefreshCw",17,accent,"刷新")}
     }
     Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(9.dp)){
      Row(Modifier.weight(1f).height(49.dp).background(subdued.copy(.09f),RoundedCornerShape(15.dp)).padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){
       BasicTextField(input,{input=it},Modifier.weight(1f),singleLine=true,
        textStyle=MaterialTheme.typography.bodyMedium.copy(color=LocalContentColor.current),cursorBrush=SolidColor(accent),
        visualTransformation=if(revealed)VisualTransformation.None else PasswordVisualTransformation(),
        keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Email,autoCorrectEnabled=false,imeAction=ImeAction.Search),
        keyboardActions=KeyboardActions(onSearch={lookup(input)}),
        decorationBox={inner->Box{if(input.isEmpty())Text("邮箱前缀或完整地址",fontSize=14.sp,color=subdued,maxLines=1);inner()}})
       if(input.isNotEmpty())IconButton(onClick={input="";query="";detail="";messages=emptyList();retry++;status="查询后每 5 秒检查一次新邮件"},modifier=Modifier.size(30.dp)){Glyph("X",15,subdued,"清空")}
      }
      Box(Modifier.size(68.dp,49.dp).clip(RoundedCornerShape(15.dp)).background(ocean).clickable(enabled=input.isNotBlank()){lookup(input)},contentAlignment=Alignment.Center){Text("查询",color=Color.White,fontWeight=FontWeight.SemiBold)}
     }
     if(revealed&&addresses.isNotEmpty())Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(8.dp)){
      addresses.forEach{a->Text(a,Modifier.clip(CircleShape).background(accent.copy(.08f)).clickable{lookup(a)}.padding(horizontal=12.dp,vertical=8.dp),fontSize=13.sp,color=accent)}
     }
     Text(status,fontSize=13.sp,color=subdued)
    }
   }
   if(shared){
    fun applyTerm(value:String){
     searchText=value;term=value.trim();manager.clearFocus();detail="";revision="";next="";more=false;messages=emptyList();picks=emptySet();retry++
    }
    Row(Modifier.fillMaxWidth().background(subdued.copy(.09f),RoundedCornerShape(15.dp)).padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){
     Glyph("Search",17,subdued)
     BasicTextField(searchText,{searchText=it},Modifier.weight(1f).padding(horizontal=8.dp),singleLine=true,
      visualTransformation=if(revealed)VisualTransformation.None else PasswordVisualTransformation(),
      textStyle=MaterialTheme.typography.bodyMedium.copy(color=LocalContentColor.current),cursorBrush=SolidColor(accent),
      keyboardOptions=KeyboardOptions(keyboardType=if(revealed) KeyboardType.Text else KeyboardType.Password,imeAction=ImeAction.Search,autoCorrectEnabled=false),
      keyboardActions=KeyboardActions(onSearch={applyTerm(searchText)}),
      decorationBox={field->if(searchText.isEmpty())Text("搜索地址、主题或验证码",fontSize=13.sp,color=subdued);field()})
     if(searchText.isNotEmpty()||term.isNotEmpty())IconButton(onClick={applyTerm("")}){Glyph("X",16,subdued)}
     TextButton(onClick={applyTerm(searchText)}){Text("搜索")}
    }
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
     if(picking){
      TextButton(onClick={picks=messages.take(200).map{it.text("id")}.toSet()}){Text(if(messages.size>200)"选前 200 封" else "全选已加载")}
      TextButton(enabled=picks.isNotEmpty(),onClick={removing=picks.joinToString(",")}){Text("删除 "+picks.size,color=MaterialTheme.colorScheme.error)}
     }else Text("NAS 归档保留 7 天",color=subdued,fontSize=13.sp)
     Spacer(Modifier.weight(1f))
     TextButton(onClick={picking=!picking;picks=emptySet()}){Text(if(picking)"取消" else "选择")}
    }
   }
   Text("收件箱",Modifier.padding(start=6.dp),fontSize=17.sp,fontWeight=FontWeight.Bold)
   if(messages.isEmpty())Panel{
    Column(Modifier.fillMaxWidth().padding(vertical=42.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(12.dp)){
     Box(Modifier.background(accent.copy(.09f),CircleShape).padding(20.dp)){Glyph("Inbox",32,accent)}
     Text(if(query.isEmpty())"查看邮件验证码" else "暂无邮件",fontWeight=FontWeight.Bold)
     Text("收到新邮件后会显示在这里",fontSize=14.sp,color=subdued)
    }
   }
   for(m in messages)Panel{
    Column(Modifier.fillMaxWidth().padding(17.dp),verticalArrangement=Arrangement.spacedBy(7.dp)){
     val code=m.text("code")
     val id=m.text("id")
     if(picking)TextButton(onClick={if(id in picks)picks=picks-id else if(picks.size<200)picks=picks+id}){Text(if(id in picks)"✓ 已选" else "○ 选择")}
     if(code.isNotBlank())Row(verticalAlignment=Alignment.CenterVertically){
      Text(if(revealed)code else "••••••",Modifier.weight(1f),fontSize=29.sp,fontWeight=FontWeight.Bold,color=accent,letterSpacing=2.sp)
      TextButton(onClick={copy(code);status="验证码已复制"}){Text("复制")}
     }else Text("未识别到验证码",fontSize=13.sp)
     if(revealed){
      if(shared)Text("收件人  "+m.text("to"),fontSize=14.sp,color=subdued)
      Text(m.text("subject"),fontWeight=FontWeight.SemiBold,maxLines=2,overflow=androidx.compose.ui.text.style.TextOverflow.Ellipsis)
      Text(m.text("from").ifBlank{m.text("sender")},fontSize=14.sp,maxLines=1,color=subdued,overflow=androidx.compose.ui.text.style.TextOverflow.Ellipsis)
      Text(m.text("date").ifBlank{m.text("time")},fontSize=12.sp,color=subdued)
      if(id.isNotBlank()){
       Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
       TextButton(onClick={body="读取中…";detail=if(detail==id)"" else id}){Text(if(detail==id)"收起" else "查看详情")}
       if(shared)TextButton(onClick={removing=id}){Text("删除邮件",color=MaterialTheme.colorScheme.error)}
       }
       if(detail==id)Text(body)
      }
     }
    }
   }
   if(shared&&next.isNotEmpty())TextButton(enabled=!more,modifier=Modifier.fillMaxWidth(),onClick={more=true;retry++}){Text(if(more)"加载中…" else "加载更多")}
  }
 }
 @Composable private fun Otp(r:JSONObject,tick:Long,includeMail:Boolean=true){
  val address=mailbox(r)
  if(includeMail&&address.isNotBlank())MailButton(address)
  val secret=r.text("totp")
  if(secret.isBlank())return
  val code=otp(secret,tick)
  val period=runCatching{Uri.parse(secret).getQueryParameter("period")?.toInt()}.getOrNull()?.coerceAtLeast(1)?:30
  val left=period-(tick/1000%period).toInt()
  val col=if(left<=5)Color(0xffee8024) else accent
  Row(Modifier.fillMaxWidth().clickable(enabled=code.isNotEmpty()){copy(code)}.padding(17.dp),verticalAlignment=Alignment.CenterVertically){
   Text(if(code.isEmpty())"请检查验证码密钥" else if(!revealed)"••• •••" else code.take(code.length/2)+" "+code.drop(code.length/2),Modifier.weight(1f),fontSize=if(code.isEmpty())15.sp else 28.sp,color=col,fontWeight=FontWeight.SemiBold,letterSpacing=1.sp)
   Box(contentAlignment=Alignment.Center){
    CircularProgressIndicator(progress={left.toFloat()/period},modifier=Modifier.size(36.dp),strokeWidth=3.dp,color=col,trackColor=col.copy(.12f))
    Text(left.toString(),fontSize=12.sp,color=col)
   }
  }
 }
 @Composable private fun Option(icon:String,label:String,c:Long,action:()->Unit){
  Row(Modifier.fillMaxWidth().clickable(onClick=action).padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
   Box(Modifier.size(32.dp).background(Color(c),RoundedCornerShape(10.dp)),contentAlignment=Alignment.Center){Glyph(icon,19,Color.White)}
   Text(label,Modifier.weight(1f));Glyph("ChevronRight",17,subdued)
  }
 }
 @Composable private fun Review(all:List<JSONObject>){
  val entries=all.filter{it.optLong("trash")==0L&&it.text("pass").isNotEmpty()}
  val counts=entries.groupingBy{it.text("pass")}.eachCount()
  val reused=entries.filter{counts.getValue(it.text("pass"))>1}
  val short=entries.filter{it.text("pass").codePointCount(0,it.text("pass").length)<12}
  LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp)){
   item{Text(if(readOnly)"离线只读，连接后即可修改" else "仅在本机检查，点按记录即可修改。",color=subdued,fontSize=14.sp)}
   listOf("重复使用" to reused,"少于 12 个字符" to short).forEach{(title,rows)->
    item{Text(title+" · "+rows.size+" 条",fontWeight=FontWeight.Bold,modifier=Modifier.padding(vertical=8.dp))}
    items(rows){r->Panel{
     Row(Modifier.fillMaxWidth().clickable(enabled=!readOnly&&!busy){editTag=tag;editing=JSONObject(r.toString())}.padding(14.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
      Mark(r,38)
      Column(Modifier.weight(1f)){Text(r.displayTitle(revealed));Text(if(revealed)r.text("user") else "••••••",color=subdued,fontSize=14.sp)}
      Glyph("Pencil",17,accent,"修改")
     }
    }}
   }
  }
 }
 @Composable private fun Organizer(rows:List<JSONObject>,groups:List<String>,seedId:String,done:()->Unit){
  val base=remember{tag}
  var picked by remember{mutableStateOf(if(seedId.isEmpty()) emptySet<String>() else setOf(seedId))}
  var group by remember{mutableStateOf<String?>(null)}
  var target by remember{mutableStateOf("")}
  var search by remember{mutableStateOf("")}
  var confirm by remember{mutableStateOf(false)}
  val visible=rows.filter{it.optLong("trash")==0L&&(group==null||it.text("group")==group)&&(it.title().contains(search,true)||it.text("name").contains(search,true)||it.text("user").contains(search,true))}
  fun applyBatch(op:String){
   if(base!=tag){message="记录已变更，请返回重新选择";return}
   val ids=picked
   updateVault({obj->obj.rows().filter{it.text("uid") in ids}.forEach{r->
    when(op){
     "group"->r.put("group",target.trim())
     "trash"->r.put("trash",System.currentTimeMillis())
     else->r.put("fav",op=="fav")
    }
    r.put("changed",System.currentTimeMillis())
   }},done)
  }
  if(confirm)AlertDialog(onDismissRequest={confirm=false},title={Text("移入回收站 "+picked.size+" 条记录？")},confirmButton={TextButton(onClick={confirm=false;applyBatch("trash")}){Text("移入回收站")}},dismissButton={TextButton(onClick={confirm=false}){Text("取消")}})
  var moving by remember{mutableStateOf(false)}
  var more by remember{mutableStateOf(false)}
  var filtering by remember{mutableStateOf(false)}
  val active=picked.isNotEmpty()&&!busy&&!readOnly
  if(moving)ModalBottomSheet(onDismissRequest={moving=false}){
   Column(Modifier.fillMaxWidth().padding(horizontal=22.dp).imePadding().navigationBarsPadding()){
    Text("移动 "+picked.size+" 项",fontWeight=FontWeight.Bold,fontSize=21.sp)
    Spacer(Modifier.height(12.dp))
    Input("输入新分类名称",target){target=it}
    LazyColumn(Modifier.weight(1f,false)){
     items(groups){g->Row(Modifier.fillMaxWidth().clickable{target=g}.padding(14.dp)){
      Text(g,Modifier.weight(1f),color=if(target==g)accent else LocalContentColor.current)
      if(target==g)Text("✓",color=accent)
     }}
    }
    Row(Modifier.fillMaxWidth().padding(vertical=10.dp),horizontalArrangement=Arrangement.SpaceBetween){
     TextButton(enabled=active,onClick={target="";moving=false;applyBatch("group")}){Text("移出分类")}
     Button(enabled=active&&target.isNotBlank()&&validGroup(target.trim()),onClick={moving=false;applyBatch("group")}){Text("确认移动")}
    }
   }
  }
  Input("搜索平台、名称或账号",search){search=it;picked=emptySet()}
  Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
   Box(Modifier.weight(1f)){
    TextButton(onClick={filtering=true}){Text((group?.ifEmpty{"未分类"}?:"全部分类")+" ▾",maxLines=1,overflow=TextOverflow.Ellipsis)}
    DropdownMenu(expanded=filtering,onDismissRequest={filtering=false}){
     (listOf<String?>(null,"")+groups).forEach{g->DropdownMenuItem(text={Text(g?.ifEmpty{"未分类"}?:"全部分类")},onClick={filtering=false;group=g;picked=emptySet()})}
    }
   }
   Text("已选 "+picked.size,color=subdued,fontSize=14.sp)
   TextButton(enabled=visible.isNotEmpty(),onClick={picked=if(picked.size==visible.size)emptySet() else visible.map{it.text("uid")}.toSet()}){Text(if(picked.isEmpty()||picked.size!=visible.size)"全选" else "取消全选")}
  }
  Column(Modifier.fillMaxSize()){
   LazyColumn(Modifier.weight(1f).clip(RoundedCornerShape(21.dp)).background(surfaceColor)){
    if(visible.isEmpty())item{Text("没有匹配的记录",Modifier.padding(16.dp),color=subdued)}
    itemsIndexed(visible,key={_,r->r.text("uid")}){i,r->
     val id=r.text("uid")
     Row(Modifier.fillMaxWidth().clickable(enabled=!busy){picked=if(id in picked)picked-id else picked+id}.padding(14.dp),horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
      Checkbox(id in picked,null)
      Mark(r,38)
      Column(Modifier.weight(1f)){
       Text(r.displayTitle(revealed),fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
       Text(if(revealed&&r.text("user").isNotEmpty())r.text("user") else r.text("group").ifEmpty{"未分类"},fontSize=14.sp,color=subdued,maxLines=1,overflow=TextOverflow.Ellipsis)
      }
     }
     if(i<visible.lastIndex)DividerLine(96)
    }
   }
   Row(Modifier.fillMaxWidth().padding(vertical=12.dp),horizontalArrangement=Arrangement.spacedBy(18.dp)){
    Button(enabled=active,modifier=Modifier.weight(1f).height(48.dp),onClick={target="";moving=true}){Text("移动分类")}
    Box{
     TextButton(enabled=active,onClick={more=true}){Text("更多  ···")}
     DropdownMenu(expanded=more,onDismissRequest={more=false}){
      listOf("fav" to "收藏","unfav" to "取消收藏","trash" to "移入回收站").forEach{(op,label)->
       DropdownMenuItem(enabled=active,text={Text(label)},onClick={more=false;if(op=="trash")confirm=true else applyBatch(op)})
      }
     }
    }
   }
  }
 }
 @Composable private fun Nutstore(){
  val salt=box?.getString("salt")?:return
  val stored=remember(salt){runCatching{device.restoreDav(salt)?.let{JSONObject(it)}}.getOrNull()}
  var account by remember(salt){mutableStateOf(stored?.optString("account")?:"")}
  var secret by remember(salt){mutableStateOf(stored?.optString("secret")?:"")}
  var keep by remember(salt){mutableStateOf(true)}
  var saved by remember(salt){mutableStateOf(stored!=null)}
  var status by remember{mutableStateOf("")}
  var sending by remember{mutableStateOf(false)}
  val scope=rememberCoroutineScope()
  Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)){
   Text("将已保存的加密密码库备份到坚果云 Mimaji 文件夹。成功后可在本机加密记住凭据。",color=subdued)
   Input("坚果云账号",account){if(!sending)account=it}
   Input("第三方应用密码",secret,true){if(!sending)secret=it}
   Row(verticalAlignment=Alignment.CenterVertically){
    Text("在本机记住账号和应用密码",Modifier.weight(1f))
    Switch(checked=keep,onCheckedChange={keep=it},enabled=!sending)
   }
   if(saved)TextButton(enabled=!sending,onClick={
    if(device.clearDav()){account="";secret="";saved=false;keep=false;status="已清除"}else status="清除失败，请重试"
   }){Text("清除本机凭据")}
   Button(modifier=Modifier.fillMaxWidth(),enabled=!sending&&account.isNotBlank()&&':' !in account&&secret.isNotEmpty()&&box!=null,onClick={
    val sourceTag=tag
    val content=checkNotNull(box).toString().toByteArray()
    val auth=android.util.Base64.encodeToString((account.trim()+":"+secret.trim()).toByteArray(),android.util.Base64.NO_WRAP)
    val name="Mimaji-"+System.currentTimeMillis()+"-"+UUID.randomUUID().toString().take(8)+".json"
    val credentials=JSONObject().put("account",account.trim()).put("secret",secret.trim()).toString()
    status="";sending=true
    scope.launch{
     try{
      status="正在核对 NAS 最新版本…"
      check(sourceTag.isNotEmpty()&&!readOnly){"请先连接 NAS。离线时可导出本地副本"}
      val latest=request("/api/vault")
      check(latest.tag==sourceTag&&tag==sourceTag&&key!=null){"NAS 版本已变化，请同步后重试"}
      status="正在连接坚果云…"
      withContext(Dispatchers.IO){
       val client=okhttp3.OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).callTimeout(45,java.util.concurrent.TimeUnit.SECONDS).build()
       fun send(folder:Boolean){
        val req=okhttp3.Request.Builder().url("https://dav.jianguoyun.com/dav/Mimaji/"+(if(folder)"" else name)).header("Authorization","Basic "+auth)
        if(folder)req.method("MKCOL",null) else req.header("If-None-Match","*").put(content.toRequestBody("application/json".toMediaType()))
        client.newCall(req.build()).execute().use{res->
         if(res.code !in listOf(200,201,204)&&!(folder&&res.code==405)){
          val hint=when(res.code){
           401->"请使用坚果云账号和第三方应用密码"
           403->"请检查应用授权和目录写入权限"
           404,409->"请检查 Mimaji 文件夹"
           412->"文件冲突，请重试"
           429->"请求过于频繁，请稍后再试"
           507->"云空间不足"
           else->"请检查 WebDAV 服务"
          }
          error((if(folder)"创建目录" else "上传")+"失败 ("+res.code+") · "+hint)
         }
        }
       }
       send(true);send(false)
       val read=okhttp3.Request.Builder().url("https://dav.jianguoyun.com/dav/Mimaji/"+name)
        .header("Authorization","Basic "+auth).header("Cache-Control","no-cache").build()
       client.newCall(read).execute().use{response->
        val source=response.body?.source()
        check(response.code==200 && source!=null && source.request(content.size.toLong()) &&
         source.readByteArray(content.size.toLong()).contentEquals(content) && source.exhausted()){
         "已上传但读回校验未通过，请检查云端文件"
        }
       }
      }
      val ok=if(keep)device.saveDav(salt,credentials) else device.clearDav()
      if(ok)saved=keep
      if(!keep)secret=""
      status=if(ok)"读回校验通过 · ${content.size} 字节 · "+name else "备份成功，本机凭据更新失败";event("坚果云备份成功")
     }catch(e:CancellationException){throw e}catch(e:Exception){status=when(e){
      is IllegalStateException->e.message?:"备份失败"
      is java.net.UnknownHostException->"无法解析坚果云域名，请检查 DNS"
      is javax.net.ssl.SSLException->"坚果云安全连接失败"
      is java.io.InterruptedIOException->"连接超时，请检查网络"
      else->"无法连接 NAS 或坚果云，请检查网络"
     }}finally{sending=false}
    }
   }){Text(if(sending)"上传中…" else "备份加密密码库")}
   Text(status)
  }
 }
 private fun validGroup(name:String)=name !in listOf("全部","收藏","回收站") &&
  name.codePointCount(0,name.length)<=64 && name.none{it.isISOControl()}
 private fun savedGroups(data:JSONObject):List<String>{
  val a=data.optJSONArray("savedGroups")?:return emptyList()
  return (0 until a.length()).mapNotNull{a.opt(it) as? String}
 }
 @Composable private fun GroupManager(groups:List<String>,rows:List<JSONObject>,done:()->Unit){
  var source by remember{mutableStateOf("")}
  var input by remember{mutableStateOf("")}
  var confirm by remember{mutableStateOf(false)}
  val base=remember{tag}
  val target=input.trim()
  val counts=remember(rows){rows.groupingBy{it.text("group")}.eachCount()}
  val label=when{
   source.isEmpty()->"新增分组"
   target.isEmpty()->"移除分组"
   target in groups->"合并分组"
   else->"重命名"
  }
  val valid=!busy&&!readOnly&&base==tag&&target!=source&&validGroup(target)&&(source.isNotEmpty()||target !in groups)
  fun applyChange(){
   if(!valid)return
   val old=source
   updateVault({data->
    val names=savedGroups(data).toMutableSet()
    names.remove(old)
    if(target.isNotEmpty())names.add(target)
    data.put("savedGroups",JSONArray(names.sorted()))
    if(old.isNotEmpty())data.rows().filter{it.text("group")==old}.forEach{
     it.put("group",target).put("changed",System.currentTimeMillis())
    }
   },done)
  }
  if(confirm)AlertDialog(onDismissRequest={confirm=false},title={Text(label)},text={Text("涉及 ${counts[source]?:0} 条记录（含回收站），记录会保留。")},
   confirmButton={TextButton(enabled=valid,onClick={confirm=false;applyChange()}){Text("确认")}},
   dismissButton={TextButton(onClick={confirm=false}){Text("取消")}})
  LazyColumn(verticalArrangement=Arrangement.spacedBy(10.dp)){
   item{
    Text(if(source.isEmpty())"新建空分组" else "编辑 · $source",fontWeight=FontWeight.Bold)
    Spacer(Modifier.height(10.dp))
    Input("分组名称",input){input=it}
    Row(verticalAlignment=Alignment.CenterVertically){
     if(source.isNotEmpty())TextButton(onClick={source="";input=""}){Text("取消编辑")}
     Spacer(Modifier.weight(1f))
     Button(enabled=valid,onClick={if(source.isEmpty())applyChange() else confirm=true}){Text(label)}
    }
    Text(when{
     base!=tag->"数据已更新，请重新进入分组管理"
     readOnly->"连接服务器后可修改"
     !validGroup(target)->"最多 64 个字符，不能使用系统名称或控制字符"
     source.isEmpty()&&target in groups->"分组已存在"
     else->"选择分组可改名，填入已有名称可合并，清空名称可移除分组。计数和修改包含回收站。"
    },color=subdued,fontSize=13.sp)
   }
   items(groups,key={it}){g->
    Panel{
     Row(Modifier.fillMaxWidth().clickable{source=g;input=g}.padding(15.dp),verticalAlignment=Alignment.CenterVertically){
      CategoryMark(g,true)
      Text(g,Modifier.weight(1f).padding(horizontal=10.dp))
      Text("${counts[g]?:0} 条",color=subdued)
      Spacer(Modifier.width(10.dp));Glyph("Pencil",16,accent)
     }
    }
   }
  }
 }
 private var cachedUpdate:JSONObject?=null
 private var updateTime=0L
 @Composable private fun MobileUpdate(){
  val scope=rememberCoroutineScope()
  var status by remember{mutableStateOf("")}
  var busy by remember{mutableStateOf(false)}
  var pending by remember{mutableStateOf<JSONObject?>(null)}
  val repo="yuri95162/mimaji"
  val releaseRoot="https://github.com/$repo/releases/download/"
  fun connection(address:String):HttpsURLConnection=(URL(address).openConnection() as HttpsURLConnection).apply{
   useCaches=false;connectTimeout=12000;readTimeout=30000
   setRequestProperty("User-Agent","Mimaji-Android")
  }
  val pm=packageManager
  val home="https://github.com/$repo"
  var page by remember{mutableStateOf(home+"/releases/latest")}
  var notes by remember{mutableStateOf("")}
  var latest by remember{mutableStateOf("")}
  var showing by remember{mutableStateOf(false)}
  var checkedAt by remember{mutableStateOf(0L)}
  val installed=remember{pm.getPackageInfo(packageName,0).versionName.orEmpty()}
  fun browse(url:String){
   runCatching{startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))}.onFailure{message="没有可用的浏览器"}
  }
  fun refresh(auto:Boolean=false){
   if(!busy)scope.launch{
    busy=true;status="正在检查版本…";pending=null;notes="";latest=""
    try{
     val meta=cachedUpdate?.takeIf{auto && System.currentTimeMillis()-updateTime in 0L..1800000L} ?: withContext(Dispatchers.IO){
      fun feed(address:String):JSONObject{
       val c=connection(address)
       try{
        check(c.responseCode==200)
        return JSONObject(c.inputStream.bufferedReader().use{it.readText()}).also{it.getJSONArray("assets");it.getString("tag_name")}
       }finally{c.disconnect()}
      }
      val release=try{feed(home+"/releases/latest/download/update.json")}
      catch(e:Exception){ensureActive();feed("https://api.github.com/repos/$repo/releases/latest")}
      run{
       val tag=release.getString("tag_name")
       check(tag.matches(Regex("v[0-9]+[.][0-9]+[.][0-9]+")))
       val assets=release.getJSONArray("assets")
       val pattern=Regex("Mimaji-([0-9]{1,3})[.]([0-9]{1,2})[.]([0-9]{1,2})[.]apk")
       val asset=(0 until assets.length()).map{assets.getJSONObject(it)}.single{pattern.matches(it.getString("name"))}
       val name=asset.getString("name")
       val v=checkNotNull(pattern.matchEntire(name)).groupValues.drop(1)
       val digest=asset.getString("digest")
       check(digest.matches(Regex("sha256:[a-f0-9]{64}")))
       asset.put("notes",release.optString("body").take(4000)).put("tag",tag).put("version",v.joinToString(".")).put("code",10000*v[0].toInt()+100*v[1].toInt()+v[2].toInt()).put("sha256",digest.substringAfter(":")).put("url",releaseRoot+tag+"/"+name)
      }
     }
     if(meta!==cachedUpdate){cachedUpdate=meta;updateTime=System.currentTimeMillis()}
     val current=pm.getPackageInfo(packageName,0).longVersionCode
     latest=meta.getString("version");notes=meta.optString("notes")
     page=home+"/releases/tag/"+meta.getString("tag")
     checkedAt=updateTime
     status=when{
      meta.getLong("code")<=current->"已是最新版本"
      else->{pending=meta;"下载后将核对签名，再由系统确认安装。"}
     }
    }catch(e:CancellationException){throw e}
    catch(_:Exception){status="检查失败，请检查 GitHub 连接或稍后重试"}
    finally{busy=false}
   }
  }
  LaunchedEffect(Unit){refresh(true)}
  Panel{
   Row(Modifier.fillMaxWidth().clickable{
    showing=true
    if(!busy&&(latest.isEmpty()||System.currentTimeMillis()-checkedAt>60000))refresh()
   }.padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
    Box(Modifier.size(32.dp).background(Color(0xff347ef6),RoundedCornerShape(10.dp)),contentAlignment=Alignment.Center){Glyph("ArrowDownToLine",19,Color.White)}
    Text("检查更新",Modifier.weight(1f))
    if(busy)CircularProgressIndicator(Modifier.size(18.dp),strokeWidth=2.dp)
    else if(pending!=null)Text("v"+latest,Modifier.background(Color(0x1aef4444),CircleShape).padding(horizontal=10.dp,vertical=3.dp),color=Color(0xffef5350),fontWeight=FontWeight.Bold,fontSize=14.sp)
    else Text("v"+installed,color=subdued,fontSize=14.sp)
    Glyph("ChevronRight",17,subdued)
   }
   DividerLine(60)
   Row(Modifier.fillMaxWidth().clickable{browse(home)}.padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
    Image(image("github"),null,Modifier.size(32.dp).background(Color.White,CircleShape))
    Column(Modifier.weight(1f)){Text("GitHub");Text("github.com/"+repo,color=subdued,fontSize=13.sp)}
    Glyph("ChevronRight",17,subdued)
   }
  }
  if(showing)ModalBottomSheet(onDismissRequest={showing=false},sheetState=rememberModalBottomSheetState(skipPartiallyExpanded=true)){
   Column(Modifier.fillMaxWidth().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal=20.dp,vertical=10.dp),verticalArrangement=Arrangement.spacedBy(14.dp)){
    val meta=pending
    Row(verticalAlignment=Alignment.CenterVertically){
     Text(if(meta==null)"检查更新" else "发现新版本 v"+latest,Modifier.weight(1f),fontSize=19.sp,fontWeight=FontWeight.Bold)
     TextButton(onClick={showing=false}){Text("关闭")}
    }
    Row(verticalAlignment=Alignment.CenterVertically){
     Text("当前 v"+installed,color=subdued,fontSize=14.sp)
     if(latest.isNotEmpty())Text("  →  v"+latest,color=accent,fontSize=14.sp,fontWeight=FontWeight.Bold)
     Spacer(Modifier.weight(1f))
     if(meta!=null)Text("%.1f MB".format(meta.getLong("size")/1000000.0),fontSize=13.sp,color=subdued)
    }
    Text(status,color=subdued,fontSize=14.sp)
    if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
    if(notes.isNotBlank())Text(notes,Modifier.fillMaxWidth().background(subdued.copy(alpha=.08f),RoundedCornerShape(14.dp)).padding(14.dp),fontSize=14.sp,lineHeight=22.sp)
    FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)){
     OutlinedButton(onClick={browse(home)}){Text("GitHub")}
     OutlinedButton(onClick={browse(page)}){Text("发布页")}
     if(!busy&&meta!=null)OutlinedButton(onClick={browse(meta.getString("url"))}){Text("浏览器下载")}
     if(!busy&&meta==null)Button(onClick={refresh()}){Text("重新检查")}
     if(!busy&&meta!=null)Button(onClick={
     if(!pm.canRequestPackageInstalls()){
      status="请允许密码集安装应用，返回后再点下载更新。"
      runCatching{startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+packageName)))}
     }else scope.launch{
      busy=true;status="正在下载并校验签名…"
      val origin=host
      val sid=session
      try{
       val apk=withContext(Dispatchers.IO){
        val version=meta.getString("version")
        val size=meta.getLong("size")
        check(version.matches(Regex("[0-9]+[.][0-9]+[.][0-9]+"))&&size in 1L..134217728L)
        val dir=java.io.File(cacheDir,"updates")
        dir.mkdirs()
        val file=java.io.File(dir,"Mimaji-$version.apk")
        fun transfer(address:String){
        val c=connection(address)
        c.readTimeout=60000
        try{
         c.instanceFollowRedirects=true
         if(c.responseCode!=200)throw java.io.IOException("HTTP "+c.responseCode)
         val hash=java.security.MessageDigest.getInstance("SHA-256")
         var count=0L
         c.inputStream.use{input->file.outputStream().use{out->
          val buf=ByteArray(65536)
          while(true){
           ensureActive()
           val n=input.read(buf)
           if(n<0)break
           count+=n;check(count<=size);hash.update(buf,0,n);out.write(buf,0,n)
          }
         }}
         check(count==size&&hash.digest().joinToString(""){"%02x".format(it)}==meta.getString("sha256"))
        }finally{c.disconnect()}
        }
        try{
         try{transfer(meta.getString("url"))}
         catch(e:CancellationException){throw e}
         catch(_:Exception){ensureActive();transfer(home+"/releases/latest/download/"+file.name)}
         val flags=android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES
         val installed=pm.getPackageInfo(packageName,flags)
         val info=checkNotNull(pm.getPackageArchiveInfo(file.path,flags))
         check(info.packageName==packageName&&info.versionName==version&&info.longVersionCode==meta.getLong("code")&&info.longVersionCode>installed.longVersionCode)
         val signed=checkNotNull(installed.signingInfo).apkContentsSigners
         check(signed.isNotEmpty()&&signed.toSet()==checkNotNull(info.signingInfo).apkContentsSigners.toSet())
         dir.listFiles()?.filter{it!=file&&it.extension=="apk"}?.forEach{it.delete()}
         file
        }catch(e:Exception){file.delete();throw e}
       }
       check(origin==host&&session==sid&&db!=null)
       val uri=androidx.core.content.FileProvider.getUriForFile(this@Main,packageName+".updates",apk)
       startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
       showing=false;status="已交给系统安装器"
      }catch(e:CancellationException){throw e}
      catch(e:java.io.IOException){status="下载失败 · "+(e.message?.takeIf{it.matches(Regex("HTTP [0-9]{3}"))} ?: e.javaClass.simpleName)+"。可改用浏览器下载。"}
      catch(_:Exception){status="安装文件校验失败或系统无法安装，请核对版本、签名及安装权限。"}
      finally{busy=false}
     }
    }){Text("下载 APK")}
    }
   }
  }
 }
 @Composable private fun Profile(total:Int,deleted:Int,open:(String)->Unit){
  var report by remember(host){mutableStateOf("")}
  var reportOpen by remember{mutableStateOf(false)}
  LaunchedEffect(reportOpen,host){
   if(reportOpen)report=try{
    val result=JSONObject(request("/api/backups").body)
    val events=result.getJSONArray("events")
    buildString{
     val summary=result.getString("summary")
     append(summary)
     if(summary.startsWith("未启用 NAS 定时备份"))append("\n\n这是 NAS 端的计划任务，独立于手机同步。\n\n启用方法：在 NAS 容器中设置 MIMAJI_DAILY=1，保留原数据卷，确认 /backups 已挂载且可写，再重新创建容器。")
     for(i in 0 until minOf(10,events.length())){
      val row=events.getJSONObject(i)
      append("\n\n"+java.text.DateFormat.getDateTimeInstance().format(java.util.Date(row.getLong("at")))+"\n"+row.getString("message"))
     }
    }
   }catch(e:Exception){"无法读取备份状态，请检查连接和 NAS 版本。"}
  }
  if(reportOpen)AlertDialog(onDismissRequest={reportOpen=false},title={Text("NAS 自动备份")},text={
   Text(report.ifEmpty{"正在读取…"},Modifier.verticalScroll(rememberScrollState()))
  },confirmButton={TextButton(onClick={reportOpen=false}){Text("完成")}})

  var timeout by remember{mutableStateOf(false)}
  var log by remember{mutableStateOf(false)}
  if(timeout)AlertDialog(onDismissRequest={timeout=false},title={Text("自动锁定")},text={
   Column{
    Text("切到后台会遮挡内容。未超时可直接返回，超时、手动锁定或重启应用后需解锁。",color=subdued,fontSize=14.sp)
    listOf(1,5,10,15,30).forEach{m->
     Row(Modifier.fillMaxWidth().clickable(enabled=!readOnly&&!busy){
      timeout=false;updateVault({it.put("timeout",m)})
     }.padding(vertical=13.dp),verticalAlignment=Alignment.CenterVertically){
      Text("$m 分钟",Modifier.weight(1f))
      if(m==db?.optInt("timeout",5))Glyph("Check",20,accent)
     }
    }
   }
  },confirmButton={TextButton(onClick={timeout=false}){Text("取消")}})
  var mailEvents by remember{mutableStateOf(listOf<String>())}
  var reloadLog by remember{mutableStateOf(0)}
  LaunchedEffect(log,reloadLog,db?.optString("mailGrant")){
   if(log)try{
    if(db?.optString("mailGrant")?.matches(Regex("[0-9a-f]{64}"))!=true){
     mailEvents=listOf("当前密码库没有收件授权。需要收件时，请在网页端「设置 → 邮件访问保护」配对，再同步密码库。")
     return@LaunchedEffect
    }
    mailEvents=listOf("正在读取…")
    val data=JSONArray(request("/api/inbox/log").body)
    mailEvents=List(data.length()){data.getString(it)}.ifEmpty{listOf("暂无收件日志")}
   }catch(e:CancellationException){throw e}catch(e:Exception){mailEvents=listOf(if(e.message?.contains("访问被拒绝")==true)"收件授权被拒绝（403），请在网页端核对邮件访问保护并同步。" else "无法读取 NAS 收件日志，请检查连接后重试。")}
  }
  if(log)AlertDialog(onDismissRequest={log=false},title={Text("活动日志")},text={
   Column(Modifier.verticalScroll(rememberScrollState())){
    Text("NAS 收件 · 北京时间",color=accent)
    mailEvents.forEach{Text(it,Modifier.padding(vertical=7.dp),fontSize=14.sp)}
    TextButton(onClick={reloadLog++}){Text("刷新收件日志")}
    Text("本机活动 · 仅本次运行",color=accent)
    events.forEach{Text(it,Modifier.padding(vertical=7.dp))}
   }
  },confirmButton={TextButton(onClick={log=false}){Text("完成")}})
  Column(Modifier.verticalScroll(rememberScrollState()),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(17.dp)){
   Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(23.dp)).background(ocean).padding(19.dp),verticalArrangement=Arrangement.spacedBy(13.dp)){
    Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
     Glyph("Server",24,Color.White)
     Text(prefs.getString("serverName","").orEmpty().ifBlank{"我的 NAS"},Modifier.weight(1f),fontSize=20.sp,fontWeight=FontWeight.Bold,color=Color.White)
     Text(if(readOnly)"离线只读" else "已连接",fontSize=14.sp,color=Color.White)
    }
    Text(if(revealed)host else "••••••••",color=Color.White,fontSize=14.sp,maxLines=2)
    HorizontalDivider(color=Color.White.copy(.22f))
    Row(verticalAlignment=Alignment.CenterVertically){
     Text("$total 条记录",Modifier.weight(1f),color=Color.White)
     TextButton(enabled=!busy,onClick={runJob{sync();message="同步完成"}},modifier=Modifier.background(Color.White.copy(.16f),CircleShape)){
      Glyph("RefreshCw",16,Color.White);Text(if(busy)" 同步中…" else " 立即同步",color=Color.White)
     }
    }
   }
   Panel{
    Option("Clock","自动锁定  ·  "+(db?.optInt("timeout",5)?:5)+" 分钟",0xffe28a23){if(readOnly)message="连接服务器后可修改" else timeout=true}
    DividerLine(60)

    Row(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=8.dp),verticalAlignment=Alignment.CenterVertically){
     Glyph("EyeOff",20,subdued)
     Text("解锁后默认隐藏",Modifier.weight(1f).padding(start=18.dp))
     Switch(checked=db?.optBoolean("privacy")==true,enabled=!busy&&!readOnly,onCheckedChange={flag->updateVault({it.put("privacy",flag)}){revealed=!flag}})
    }
    DividerLine(60);Option("Fingerprint",if(quick)"关闭生物识别" else "启用生物识别",0xff6c60ed){if(quick){device.forget();quick=false;message="已关闭生物识别";event("关闭生物识别")}else{token=UUID.randomUUID().toString();device.verify(enc(key!!),token)}}
    DividerLine(60);Option("KeyRound","系统自动填充",0xff347ef6){runCatching{startActivity(Intent(android.provider.Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE,Uri.parse("package:"+packageName)))}.onFailure{message="请在系统设置中选择密码集"}}
   }
   Panel{
    Option("Folder","分组管理",0xff5856d6){open("分组管理")}
    DividerLine(60);Option("ShieldCheck","安全检查",0xff347ef6){open("安全检查")}
    DividerLine(60);Option("Archive","NAS 自动备份",0xff347ef6){report="";reportOpen=true}
    DividerLine(60);Option("Server","坚果云备份",0xff347ef6){open("坚果云备份")}
    DividerLine(60);Option("Archive","导出加密备份",0xff5557cf){
     if(busy)message="正在同步，请稍后重试" else{
      exportBytes=box!!.toString().toByteArray()
      runCatching{exportBackup.launch("密码集-加密备份-"+System.currentTimeMillis()+".json")}.onFailure{exportBytes=null;message="请先安装文件管理器"}
     }
    }
    DividerLine(60);Option("Trash2","回收站  ·  $deleted",0xff64748b){open("回收站")}
    DividerLine(60);Option("History","活动日志",0xff079884){log=true}
    DividerLine(60);Option("Server","管理服务器",0xff2563cc){manage=true;lock()}
   }
   MobileUpdate()
   TextButton(onClick={lock()},modifier=Modifier.fillMaxWidth().height(54.dp).background(surfaceColor,RoundedCornerShape(18.dp))){Glyph("Lock",19,Color.Red);Text(" 立即锁定",color=Color.Red)}
   Text("密码集  ·  2.1.14",color=subdued,fontSize=13.sp)
  }
 }
 @Composable private fun Detail(r:JSONObject,tick:Long){
  val u=destination(r)
  Column(Modifier.verticalScroll(rememberScrollState()).padding(vertical=12.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(16.dp)){
   Mark(r,76)
   Text(r.displayTitle(revealed),fontSize=23.sp,fontWeight=FontWeight.Bold)
   Row(horizontalArrangement=Arrangement.spacedBy(12.dp)){
    if(!readOnly)IconButton(enabled=!busy,onClick={save(JSONObject(r.toString()).put("fav",!r.optBoolean("fav")))},modifier=Modifier.background(surfaceColor,CircleShape)){
     if(r.optBoolean("fav"))Icon(Icons.Default.Star,"取消收藏",tint=Color(0xffffab28)) else Glyph("Star",21,Color(0xffec9a17),"收藏")
    }

    if(r.text("pass")!="")Round("Copy","复制密码"){copy(r.text("pass"))}
   }

   Panel{
    val active=fields.filter{(k,_)->k!="platform"&&k!="totp"&&(r.text(k).isNotEmpty()||(k=="link"&&u!=null))}
    for((k,t) in active){
     if(k!=active.keys.first())DividerLine(16)
     Value(captionFor(r,k,t),if(k=="link" && u!=null)u.toString() else r.text(k),k=="pass",if(k=="link")u else null)
    }
   }
   if(r.text("totp")!=""||mailbox(r).isNotBlank())Panel{Otp(r,tick)}
   if(r.text("state").isNotBlank())Panel{
    val state=r.text("state")
    Value("状态",when(state){"active"->"可用";"used"->"已用";"off"->"停用";else->state},true)
   }
   if(r.text("legacyRaw").isNotBlank())Panel{Value("原始说明",r.text("legacyRaw"),true)}
   for(k in listOf("fields","refs","history")){
    val a=r.optJSONArray(k)?:continue
    if(a.length()>0)Panel{for(i in 0 until a.length()){val f=a.optJSONObject(i)?:continue;Value(f.text("name"),f.text("value"),true)}}
   }
   if(!readOnly)TextButton(enabled=!busy,onClick={save(JSONObject(r.toString()).put("trash",if(r.optLong("trash")==0L)System.currentTimeMillis() else 0L)){selected=""}},modifier=Modifier.fillMaxWidth().background(surfaceColor,RoundedCornerShape(18.dp))){Text(if(r.optLong("trash")==0L)"移入回收站" else "恢复",color=MaterialTheme.colorScheme.error)}
  }
 }
 @Composable private fun Value(title:String,value:String,secret:Boolean,u:Uri?=null){
  Row(Modifier.fillMaxWidth().clickable{copy(value)}.padding(16.dp),verticalAlignment=Alignment.CenterVertically){
   Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)){Text(title,color=subdued,fontSize=13.sp);Text(if(!revealed)"••••••••••••" else value)}
   if(u!=null)IconButton(onClick={runCatching{startActivity(Intent(Intent.ACTION_VIEW,u))}.onFailure{message="没有可用的浏览器"}}){Glyph("ArrowRight",19,accent,"打开网站")}
   IconButton(onClick={copy(value)}){Glyph("Copy",19,subdued,"复制")}
  }
 }
 private val forms=mapOf(
"登录账号" to listOf("账号", "平台", "账号", "密码", "网址"),
"银行账户" to listOf("银行账户", "银行名称", "网银用户名", "网银登录密码", "网银网址", "持卡人", "银行卡号 / 账号", "开户行", "预留手机号"),
"API" to listOf("API", "服务名称", "项目 / 应用", "登录密码", "接口地址", "Key ID", "API Key", "Secret", "权限范围"),
"邮箱" to listOf("邮箱", "邮箱服务商", "邮箱地址", "邮箱密码", "登录网址", "应用专用密码", "恢复邮箱", "IMAP 服务器", "SMTP 服务器"),
"证件" to listOf("证件", "证件类型", "持有人", "查询密码", "查询网址", "证件号码", "签发机关", "签发日期", "有效期至"),
"无线网络" to listOf("无线网络", "网络名称 / SSID", "管理账号", "Wi-Fi 密码", "管理地址", "加密方式", "安装位置")
 )
 private fun captionFor(r:JSONObject,k:String,fallback:String):String{
  val i=listOf("platform","user","pass","link").indexOf(k)
  return if(i<0)fallback else forms[r.text("group")]?.get(i+1)?:fallback
 }
 private val fields=mapOf("platform" to "平台","user" to "账号","pass" to "密码","link" to "网址","name" to "名称","group" to "分类","totp" to "验证码密钥","tags" to "标签","note" to "备注")
 @Composable private fun categoryStyle(name:String)=when(name){
   "登录账号"->"KeyRound" to Color(0xff3679eb)
   "银行账户"->"Landmark" to Color(0xff009882)
   "API"->"Server" to Color(0xff8253d9)
   "邮箱"->"Inbox" to Color(0xffdb792b)
   "证件"->"CreditCard" to Color(0xffcf527c)
   "无线网络"->"Wifi" to Color(0xff178cac)
   else->"Layers" to accent
  }
 @Composable private fun CategoryMark(name:String,small:Boolean=false){
  val (icon,tint)=categoryStyle(name)
  Box(Modifier.size(if(small)28.dp else 40.dp).background(tint.copy(.13f),RoundedCornerShape(11.dp)),contentAlignment=Alignment.Center){
   Glyph(icon,if(small)17 else 22,tint)
  }
 }
 // The native counter has fixed bounds. Dragging never writes Compose state.
 private fun android.widget.SeekBar.stateDescriptionCompat(n:Int){androidx.core.view.ViewCompat.setStateDescription(this,"$n 位")}
 private class LengthCounter(context:Context):android.view.View(context){
  val paint=android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply{
   textSize=16f*context.resources.displayMetrics.scaledDensity
   textAlign=android.graphics.Paint.Align.CENTER
   isFakeBoldText=true
  }
  private val labels=Array(65){"$it 位"}
  private var n=20
  fun show(value:Int){
   if(n==value)return
   n=value
   invalidate()
  }
  override fun onDraw(canvas:android.graphics.Canvas){
   val label=labels[n]
   canvas.drawText(label,width/2f,(height-paint.ascent()-paint.descent())/2f,paint)
  }
 }
 @Composable private fun LengthBar(length:Int,enabled:Boolean,tracking:java.util.concurrent.atomic.AtomicBoolean,commit:(Int)->Unit){
  val latest by rememberUpdatedState(commit)
  val tint=accent.toArgb()
  val ink=LocalContentColor.current.toArgb()
  androidx.compose.ui.viewinterop.AndroidView(modifier=Modifier.fillMaxWidth().height(86.dp).graphicsLayer(),factory={ctx->
   val density=ctx.resources.displayMetrics.density
   fun dp(n:Int)=(density*n).toInt()
   val title=android.widget.TextView(ctx).apply{text="密码长度";textSize=16f;gravity=android.view.Gravity.CENTER_VERTICAL}
   val counter=LengthCounter(ctx)
   val header=android.widget.LinearLayout(ctx).apply{
    addView(title,android.widget.LinearLayout.LayoutParams(0,-1,1f))
    addView(counter,dp(66),-1)
   }
   val track=object:android.widget.SeekBar(ctx){
    override fun onDetachedFromWindow(){tracking.set(false);super.onDetachedFromWindow()}
    override fun onTouchEvent(event:android.view.MotionEvent):Boolean{
     val action=event.actionMasked
     if(isEnabled && action==android.view.MotionEvent.ACTION_DOWN){
      tracking.set(true)
      parent?.requestDisallowInterceptTouchEvent(true)
     }
     if(action==android.view.MotionEvent.ACTION_CANCEL){
      val saved=tag as? Int ?: length
      progress=(saved-12)*100
      counter.show(saved)
     }
     val handled=super.onTouchEvent(event)
     if(action==android.view.MotionEvent.ACTION_CANCEL || action==android.view.MotionEvent.ACTION_UP || !handled)tracking.set(false)
     return handled
    }
   }.apply{
    background=null
    max=5200
    setKeyProgressIncrement(100)
    contentDescription="密码长度滑杆"
    setOnSeekBarChangeListener(object:android.widget.SeekBar.OnSeekBarChangeListener{
     var dragging=false
     override fun onStartTrackingTouch(bar:android.widget.SeekBar){dragging=true}
     override fun onProgressChanged(bar:android.widget.SeekBar,p:Int,user:Boolean){
      if(user){
       val n=12+(p+50)/100
       counter.show(n)
       if(!dragging){counter.contentDescription="$n 位";bar.stateDescriptionCompat(n);latest(n)}
      }
     }
     override fun onStopTrackingTouch(bar:android.widget.SeekBar){
      dragging=false
      val n=12+(bar.progress+50)/100
      counter.contentDescription="$n 位"
      bar.stateDescriptionCompat(n)
      latest(n)
     }
    })
   }
   android.widget.LinearLayout(ctx).apply{
    orientation=android.widget.LinearLayout.VERTICAL
    addView(header,-1,dp(32))
    addView(track,-1,dp(54))
   }
  },update={container->
   val header=container.getChildAt(0) as android.widget.LinearLayout
   val counter=header.getChildAt(1) as LengthCounter
   val bar=container.getChildAt(1) as android.widget.SeekBar
   (header.getChildAt(0) as android.widget.TextView).setTextColor(ink)
   bar.isEnabled=enabled
   if(bar.tag!=length){
    counter.show(length)
    counter.contentDescription="$length 位"
    bar.stateDescriptionCompat(length)
    bar.tag=length
    bar.progress=(length-12)*100
   }
   if(bar.thumbTintList?.defaultColor!=tint){
    counter.paint.color=tint
    counter.background=android.graphics.drawable.GradientDrawable().apply{
     setColor((tint and 0xffffff) or 0x18000000)
     cornerRadius=10*container.resources.displayMetrics.density
    }
    bar.thumbTintList=android.content.res.ColorStateList.valueOf(tint)
    bar.progressTintList=bar.thumbTintList
   }
  })
 }
 @Composable private fun Editor(r:JSONObject,groups:List<String>){
  var item by remember(r.text("uid")){mutableStateOf(JSONObject(r.toString()))}
  fun change(k:String,value:Any){
   val latest=JSONObject(item.toString()).put(k,value)
   if(k=="link")latest.put("linkCleared",value.toString().isBlank())
   item=latest
   checkpoint(latest)
  }
  Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom=15.dp),verticalArrangement=Arrangement.spacedBy(13.dp)){
   Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.Center){Mark(item,62)}
   var more by remember(r.text("uid")){mutableStateOf(false)}
   val hasOriginal=remember(r.text("uid")){r.text("legacyRaw").isNotEmpty()}
   var choosing by remember{mutableStateOf(false)}
   var custom by remember{mutableStateOf(false)}
   val category=item.text("group")
   val template=forms[category]?.drop(5).orEmpty()
   val focus=androidx.compose.ui.platform.LocalFocusManager.current
   Panel{
    Row(Modifier.fillMaxWidth().clickable{focus.clearFocus();choosing=!choosing}.padding(16.dp),verticalAlignment=Alignment.CenterVertically){
     CategoryMark(category)
     Column(Modifier.weight(1f).padding(horizontal=12.dp)){
      Text("分类",fontSize=12.sp,color=subdued)
      Text(category.ifEmpty{"选择分类"},fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
     }
     Box(Modifier.rotate(if(choosing)180f else 0f)){Glyph("ChevronDown",19,subdued)}
    }
    androidx.compose.animation.AnimatedVisibility(visible=choosing,
     enter=androidx.compose.animation.expandVertically(expandFrom=Alignment.Top,animationSpec=androidx.compose.animation.core.tween(165)),
     exit=androidx.compose.animation.shrinkVertically(shrinkTowards=Alignment.Top,animationSpec=androidx.compose.animation.core.tween(130))){
     Column(Modifier.padding(start=12.dp,end=12.dp,bottom=10.dp)){
      (forms.keys+groups).toList().chunked(2).forEach{pair->
       Row{
        pair.forEach{g->
         val selected=g==category
         val shape=RoundedCornerShape(14.dp)
         Row(Modifier.weight(1f).padding(3.dp).clip(shape)
          .background(if(selected)accent.copy(.10f) else subdued.copy(.06f))
          .border(1.dp,if(selected)accent else Color.Transparent,shape)
          .clickable{choosing=false;custom=false;if(!selected)change("group",g)}
          .padding(horizontal=9.dp,vertical=12.dp),verticalAlignment=Alignment.CenterVertically){
          CategoryMark(g,true)
          Text(g,Modifier.padding(start=7.dp).weight(1f),fontSize=14.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
          if(selected)Glyph("Check",15,accent)
         }
        }
        if(pair.size==1)Spacer(Modifier.weight(1f))
       }
      }
      Row{
       TextButton(onClick={choosing=false;custom=true}){Glyph("Plus",16);Text(" 自定义分类")}
       Spacer(Modifier.weight(1f))
       TextButton(onClick={choosing=false;custom=false;change("group","")}){Text("移出分类",color=subdued)}
      }
     }
    }
   }
   if(custom)Input("分类名称",category){change("group",it)}
   for(extra in listOf(false,true)){
    if(extra && template.isNotEmpty())Panel{
     template.forEach{name->
      val a=item.optJSONArray("fields")?:JSONArray()
      val index=(0 until a.length()).firstOrNull{a.getJSONObject(it).text("name")==name}
      androidx.compose.runtime.key(name){
       Input(name,index?.let{a.getJSONObject(it).text("value")}.orEmpty(),!revealed){value->
        val next=JSONArray(a.toString())
        val field=if(index==null)JSONObject().put("name",name).also{next.put(it)} else next.getJSONObject(index)
        field.put("value",value).put("secret",true)
        change("fields",next)
       }
      }
     }
    }
    if(extra){
     TextButton(onClick={more=!more},modifier=Modifier.fillMaxWidth()){
      Text("更多信息",Modifier.weight(1f));Text(if(more)"收起" else "展开")
     }
     if(!more)continue
    }
    val mainKeys=when(category){
     "证件"->listOf("platform","user")
     "API"->listOf("platform","user","link")
     else->listOf("platform","user","pass","link")
    }
    val list=fields.entries.filter{it.key!="group" && (it.key in mainKeys) != extra}
    Panel{
     for((k,t) in list){
      if(k!=list.first().key)DividerLine(16)
      androidx.compose.runtime.key(k){Input(captionFor(item,k,t),item.text(k),!revealed&&k!="platform"&&k!="group"){change(k,it)}}
      if(k=="pass"&&!extra)TextButton(enabled=!busy,onClick={item=JSONObject(item.toString()).put(k,password(20));checkpoint(item)},modifier=Modifier.padding(start=6.dp)){Glyph("WandSparkles",18);Text(" 生成随机密码")}
     }
    }
   }
   if(more){
   Panel{Input("取码邮箱",mailbox(item),!revealed){value->
    if(!busy){
     val a=item.optJSONArray("fields")?:JSONArray()
     val next=JSONArray()
     for(i in 0 until a.length())if(a.optJSONObject(i)?.text("name")!="取码邮箱")next.put(a.get(i))
     if(value.isNotEmpty())next.put(JSONObject().put("name","取码邮箱").put("value",value).put("secret",false))
     item=JSONObject(item.toString()).put("fields",next);checkpoint(item)
    }
   }}
   Input("到期日期",item.text("expires"),!revealed){change("expires",it)}
   if(hasOriginal)Input("原始说明",item.text("legacyRaw"),!revealed){change("legacyRaw",it)}
   for(k in listOf("fields","refs")){
    val a=item.optJSONArray(k)?:JSONArray()
    Text(if(k=="fields")"自定义字段" else "关联信息",color=subdued)
    for(i in 0 until a.length()){
     val field=a.getJSONObject(i)
     if(k=="fields"&&(field.text("name")=="取码邮箱" || (field.text("name") in template && (0 until i).none{a.getJSONObject(it).text("name")==field.text("name")})))continue
     fun modify(prop:String,value:String){
      val current=JSONArray(item.getJSONArray(k).toString())
      current.getJSONObject(i).put(prop,value);change(k,current)
     }
     androidx.compose.runtime.key(k,i){Panel{
      Input("字段名称",field.text("name")){modify("name",it)}
      Input("字段内容",field.text("value"),!revealed){modify("value",it)}
      TextButton(onClick={val list=JSONArray(a.toString());list.remove(i);change(k,list)}){Text("删除字段",color=MaterialTheme.colorScheme.error)}
     }}
    }
    TextButton(onClick={change(k,JSONArray(a.toString()).put(JSONObject().put("secret",true)))}){Text("添加字段")}
   }
   }
  }
 }
}




