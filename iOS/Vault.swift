import SwiftUI
import CommonCrypto
import CryptoKit
import LocalAuthentication
typealias Row=[String:Any]
struct Issue:LocalizedError {
 let errorDescription:String?
 init(_ s:String){errorDescription=s}
}
struct Box:Codable {
 var format:String
 var salt:Data
 var iv:Data
 var ct:Data
 func derive(_ pass:String)throws->Data {
  let p=Array(pass.utf8), s=Array(salt)
  var out=[UInt8](repeating:0,count:32)
  let status=p.withUnsafeBytes{ b in
   CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),b.baseAddress?.assumingMemoryBound(to:CChar.self),p.count,s,s.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600000,&out,32)
  }
  guard status==0 else{throw Issue("无法生成密钥")}
  return Data(out)
 }
 func decrypt(_ key:Data)throws->Row{
  guard format=="mimaji-1",iv.count==12,salt.count==16,
   let sealed=try? AES.GCM.SealedBox(combined:iv+ct),
   let raw=try? AES.GCM.open(sealed,using:SymmetricKey(data:key)),
   let obj=try JSONSerialization.jsonObject(with:raw) as? Row,obj["rows"] is [Row] else{throw Issue("主密码不正确或密码库已变更")}
  return obj
 }
 func encrypt(_ obj:Row,_ key:Data)throws->Box{
  let sealed=try AES.GCM.seal(JSONSerialization.data(withJSONObject:obj),using:SymmetricKey(data:key))
  return Box(format:format,salt:salt,iv:Data(sealed.nonce),ct:sealed.ciphertext+sealed.tag)
 }
}
struct Snapshot:Codable{
 let host:String
 let tag:String
 let box:Box
 let date:Date
 static var file:URL{FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("vault.bin")}
}
enum Quick {
 static let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"cn.mimaji.quick",kSecAttrAccount as String:"vault"]
 static func forget(){SecItemDelete(query as CFDictionary);UserDefaults.standard.removeObject(forKey:"quick")}
 static func enable(_ data:Data)throws{
  guard let acl=SecAccessControlCreateWithFlags(nil,kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,.biometryCurrentSet,nil),LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,error:nil) else{throw Issue("请设置设备密码和面容或指纹")}
  forget()
  var q=query
  q[kSecAttrAccessControl as String]=acl
  q[kSecValueData as String]=data
  guard SecItemAdd(q as CFDictionary,nil)==errSecSuccess else{throw Issue("钥匙串不可用，请检查签名权限")}
  UserDefaults.standard.set(true,forKey:"quick")
 }
 static func read()throws->Data{
  var q=query
  q[kSecReturnData as String]=true
  let c=LAContext()
  c.localizedReason="解锁密码集"
  q[kSecUseAuthenticationContext as String]=c
  var result:CFTypeRef?
  guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess,let data=result as? Data else{throw Issue("验证未完成，请用主密码解锁")}
  return data
 }
}
final class NoRedirect:NSObject,URLSessionTaskDelegate{
 func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}

@MainActor final class Vault:ObservableObject {
 @Published var host=UserDefaults.standard.string(forKey:"host") ?? ""
 @Published var message=""
 @Published var busy=false
 @Published var online=false
 @Published var needsCode=false
 @Published var snapshot:Snapshot?
 @Published var data:Row?
 private var key=Data()
 @Published var activeBackups=Set<String>()
 private var generation=0
 private let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
 @Published private(set) var syncProblem=""
 @Published private(set) var reconnecting=false
 func explain(_ error:Error)->String{
  if error is DecodingError{return "服务响应格式异常，请检查代理和服务版本"}
  guard let e=error as? URLError else{return error.localizedDescription}
  let reason:String
  switch e.code{
  case .cannotFindHost,.dnsLookupFailed:reason="域名解析失败，请检查 MagicDNS 和分流"
  case .timedOut:reason="连接超时，请检查 Tailscale 路由"
  case .cannotConnectToHost:reason="无法连接服务器，请检查端口和分流"
  case .networkConnectionLost:reason="网络连接中断，请检查 VPN 路由"
  case .notConnectedToInternet:reason="网络不可用"
  case .secureConnectionFailed,.serverCertificateUntrusted,.serverCertificateHasBadDate,.serverCertificateHasUnknownRoot,.serverCertificateNotYetValid:reason="HTTPS 校验失败，请检查证书和代理解密"
  default:reason="网络请求失败"
  }
  return reason+" ("+String(e.code.rawValue)+")"
 }
 private func readNAS(_ request:URLRequest) async throws -> (Data,URLResponse){
  let initial=generation,server=host
  do{return try await session.data(for:request)}
  catch let e as URLError{
   guard [.cannotFindHost,.dnsLookupFailed,.timedOut,.cannotConnectToHost,.networkConnectionLost,.notConnectedToInternet].contains(e.code) else{throw e}
   let vault=request.url?.path=="/api/vault"
   if vault{reconnecting=true}
   defer{if vault{reconnecting=false}}
   try await Task.sleep(nanoseconds:800_000_000)
   guard generation==initial,server==host else{throw CancellationError()}
   // Use a fresh connection after a VPN route change. Never follow redirects.
   let fresh=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
   defer{fresh.finishTasksAndInvalidate()}
   var retry=request;retry.timeoutInterval=8
   return try await fresh.data(for:retry)
  }
 }
 var manage=false
 @Published var writing=false
 @Published var shown=false
 @Published var events=[String]()
 @Published var lastSync:Date?
 @Published var conflict=false
 // Darwin CLOCK_MONOTONIC includes time asleep, independent of wall-clock changes.
 static var now:Double{Double(clock_gettime_nsec_np(CLOCK_MONOTONIC))/1e9}
 var lastAction=Vault.now
 var expired:Bool{open && Vault.now-lastAction >= Double(min(30,max(1,data?["timeout"] as? Int ?? 5)))*60}
 var savedGroups:[String]{data?["savedGroups"] as? [String] ?? []}
 var groupNames:[String]{
  let names=savedGroups+entries.filter{!$0.deleted}.map{$0.str("group")}
  return Set(names.filter{!["","全部","收藏","回收站"].contains($0)}).sorted()
 }
 var pending:(box:Box,tag:String)?
 func event(_ name:String){
  events.insert(Date().formatted(date:.omitted,time:.standard)+"   "+name,at:0)
  events=Array(events.prefix(60))
 }
 func checkpoint(_ row:Row,tag:String){
  guard open,let old=snapshot,tag==old.tag else{return}
  if let sealed=try? old.box.encrypt(["rows":[row]],key){pending=(sealed,tag)}
 }
 func resumeDraft()->Draft?{
  guard let saved=pending,saved.tag==snapshot?.tag,
        let obj=try? saved.box.decrypt(key),let row=(obj["rows"] as? [Row])?.first else{return nil}
  return Draft(row:row,tag:saved.tag)
 }
 var sessionID=UUID()
 var open:Bool{data != nil}
 func lock(){cancelRefresh();shown=false;sessionID=UUID();generation+=1;key=Data();data=nil;message=""}
 private var davQuery:[String:Any]{[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"cn.mimaji.dav.v1",kSecAttrAccount as String:"local"]}
 func davRead()->[String]{
  guard open,let salt=snapshot?.box.salt else{return []}
  var q=davQuery
  q[kSecReturnData as String]=true
  var value:CFTypeRef?
  guard SecItemCopyMatching(q as CFDictionary,&value)==errSecSuccess,let bytes=value as? Data,
   let a=try? JSONDecoder().decode([String].self,from:bytes),a.count==4,a[0]==host,a[1]==salt.base64EncodedString() else{return []}
  return a
 }
 func davClear()->Bool{
  let status=SecItemDelete(davQuery as CFDictionary)
  return status==errSecSuccess || status==errSecItemNotFound
 }
 func davSave(_ user:String,_ password:String,_ salt:Data)->Bool{
  guard open,snapshot?.box.salt==salt,let bytes=try? JSONEncoder().encode([host,salt.base64EncodedString(),user,password]) else{return false}
  let values:[String:Any]=[kSecValueData as String:bytes,kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
  let result=SecItemUpdate(davQuery as CFDictionary,values as CFDictionary)
  if result==errSecItemNotFound{return SecItemAdd(davQuery.merging(values){_,b in b} as CFDictionary,nil)==errSecSuccess}
  return result==errSecSuccess
 }
 // Keep the device credential out of shared cookies, backups and iCloud.
 private var pairingQuery:[String:Any]{
  [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"cn.mimaji.pair.v1",kSecAttrAccount as String:host]
 }
 private func pairing()->String?{
  var q=pairingQuery
  q[kSecReturnData as String]=true
  var result:CFTypeRef?
  guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess,let bytes=result as? Data else{return nil}
  return String(data:bytes,encoding:.utf8)
 }
 private func remember(_ sid:String)throws{
  let attrs:[String:Any]=[kSecValueData as String:Data(sid.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
  var status=SecItemUpdate(pairingQuery as CFDictionary,attrs as CFDictionary)
  if status==errSecItemNotFound{status=SecItemAdd(pairingQuery.merging(attrs){_,b in b} as CFDictionary,nil)}
  guard status==errSecSuccess else{throw Issue("本机未能保存设备授权，请重新验证")}
 }
 func revokePairing() async throws{
  _=try await send("/api/logout",body:Data())
  revokeLocal()
 }
 private func revokeLocal(){
  lock();stopSharing();Quick.forget()
  snapshot=nil;needsCode=true;online=false;lastSync=nil
  SecItemDelete(pairingQuery as CFDictionary)
  try? FileManager.default.removeItem(at:Snapshot.file)
  message="设备授权已失效，请重新验证"
 }
 func reset(){
  SecItemDelete(pairingQuery as CFDictionary)
  _=davClear()
  stopSharing()
  pending=nil;events=[];syncProblem="";lastSync=nil;conflict=false;lock(); Quick.forget(); snapshot=nil;online=false;needsCode=false
  try? FileManager.default.removeItem(at:Snapshot.file)
  HTTPCookieStorage.shared.cookies?.forEach{HTTPCookieStorage.shared.deleteCookie($0)}
  host=""; UserDefaults.standard.removeObject(forKey:"host")
 }
 func validAddress(_ address:String)throws->String{
  let a=address.trimmingCharacters(in:.whitespacesAndNewlines)
  guard var u=URLComponents(string:a.contains("://") ? a:"https://"+a),u.scheme=="https",!(u.host ?? "").isEmpty,u.user==nil,u.password==nil,u.query==nil,["","/","/healthz","/index.html"].contains(u.path) else{throw Issue("请填写 HTTPS 服务地址，可包含端口")}
  u.path="";u.fragment=nil
  guard let url=u.url else{throw Issue("地址无效")}
  return url.absoluteString
 }
 func select(_ next:String) async throws{
  let g=generation
  guard let url=URL(string:next+"/healthz") else{throw Issue("地址无效")}
  var check=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:12)
  check.httpShouldHandleCookies=false
  let (raw,response)=try await session.data(for:check)
  guard g==generation,(response as? HTTPURLResponse)?.statusCode==200,
    String(data:raw,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)=="ok" else{throw Issue("没有连接到密码集，请检查网址和 Tailscale 状态")}
  reset()
  host=next
  UserDefaults.standard.set(next,forKey:"host")
 }
 @Published private(set) var refreshing=false
 private var refreshTask:Task<Void,Never>?
 private var refreshID=UUID()
 private func cancelRefresh(){
  refreshID=UUID()
  refreshTask?.cancel();refreshTask=nil;refreshing=false
 }
 func refreshVault(manual:Bool=false){
  guard open,!busy,!writing,!needsCode,manual || !conflict else{return}
  if refreshTask != nil{
   guard manual else{return}
   cancelRefresh()
  }
  let id=UUID()
  refreshID=id;refreshing=manual
  refreshTask=Task{
   defer{if id==refreshID{refreshing=false;refreshTask=nil}}
   guard id==refreshID else{return}
   do{
    try await load(silent:!manual)
    if manual && id==refreshID && online{message="同步完成"}
   }catch{
    if id==refreshID{message=explain(error)}
   }
  }
 }
 func perform(_ block:@escaping @MainActor () async throws->Void){
  guard !busy else{message="正在同步，请稍后重试";return}
  cancelRefresh()
  busy=true;message=""
  Task{defer{busy=false};do{try await block()}catch is CancellationError{}catch{message=explain(error)}}
 }
 func send(_ path:String,body:Data?=nil,tag:String?=nil)async throws->(Data,HTTPURLResponse){
  guard let url=URL(string:host+path) else{throw Issue("服务地址无效")}
  var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
  let origin=host
  let credential=pairing()
  r.httpShouldHandleCookies=false
  if let credential=credential{r.setValue("mmj="+credential,forHTTPHeaderField:"Cookie")}
  if path=="/api/connect"{r.setValue("mobile-v1",forHTTPHeaderField:"X-Mimaji-Pair")}
  r.setValue("1",forHTTPHeaderField:"X-Mimaji")
  if path.hasPrefix("/api/inbox") || path.hasPrefix("/api/mailcode"){
   guard open else{throw Issue("请先解锁密码库")}
   if let token=data?["mailGrant"] as? String,token.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil{
    r.setValue(token,forHTTPHeaderField:"X-Mimaji-Mail")
   }
  }
  r.httpBody=body
  r.httpMethod=tag != nil ? "PUT":body == nil ? "GET":"POST"
  r.setValue(tag,forHTTPHeaderField:"If-Match")
  if r.httpMethod=="GET",path=="/api/vault",let s=snapshot,s.host==host{
   r.setValue(s.tag,forHTTPHeaderField:"If-None-Match")
  }
  let result:(Data,URLResponse)
  if r.httpMethod=="GET" && ["/api/vault","/api/inbox/log"].contains(path){
   result=try await readNAS(r)
  }else{result=try await session.data(for:r)}
  if path=="/api/vault" && r.httpMethod=="GET"{try Task.checkCancellation()}
  let (bytes,resp)=result
  guard let h=resp as? HTTPURLResponse else{throw Issue("服务响应无效")}
  guard host==origin else{throw Issue("服务已切换，请重新连接")}
  if path=="/api/connect",h.statusCode==204{
   guard let header=h.value(forHTTPHeaderField:"Set-Cookie"),
         let sid=HTTPCookie.cookies(withResponseHeaderFields:["Set-Cookie":header],for:url).first(where:{$0.name=="mmj"})?.value,
         sid.range(of:"^[A-Za-z0-9_-]{32,35}$",options:.regularExpression) != nil else{throw Issue("未收到设备授权")}
   try remember(sid)
  }
  switch h.statusCode{
  case 200,204,304:return (bytes,h)
  case 401:
   if path != "/api/connect",credential==pairing(){
    if credential != nil{revokeLocal()}else{needsCode=true;online=false}
   }
   throw Issue("请验证设备访问码")
  case 403 where path=="/api/inbox/log":
   throw Issue("NAS 拒绝收件授权（403）。请在网页端「设置 → 邮件访问保护」核对配对，再同步密码库。")
  case 403:throw Issue("访问被拒绝，请同步密码库并核对授权")
  case 412:conflict=true;online=false;throw Issue("其他设备已修改密码库。请返回列表刷新，再重新编辑。")
  case 429:throw Issue("尝试过多，请稍后再试")
  default:throw Issue("服务返回 HTTP \(h.statusCode)")
  }
 }
 func load(code:String?=nil,silent:Bool=false)async throws{
  let g=generation
  if !open,snapshot==nil,let bytes=try? Data(contentsOf:Snapshot.file),let cache=try? JSONDecoder().decode(Snapshot.self,from:bytes),cache.host==host{snapshot=cache}
  if !silent && open{event("请求同步")}
  var received=false
  defer{if !received && !Task.isCancelled && g==generation{online=false}}
  if let code=code{_=try await send("/api/connect",body:Data(code.trimmingCharacters(in:.whitespacesAndNewlines).utf8))}
  let bytes:Data,h:HTTPURLResponse
  do{(bytes,h)=try await send("/api/vault")}
  catch{
   guard g==generation else{return}
   if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled{received=true;return}
   let detail=explain(error)
   if detail != syncProblem{event("同步失败 · "+detail)}
   syncProblem=detail
   if silent{return}
   throw error
  }
  guard g==generation else{return}
  guard !Task.isCancelled else{return}
  if !syncProblem.isEmpty{event("NAS 连接已恢复");syncProblem=""}
  if h.statusCode==304,snapshot != nil{
   received=true;needsCode=false;online=true;lastSync=Date();conflict=false;return
  }
  guard let tag=h.value(forHTTPHeaderField:"ETag"),!bytes.isEmpty else{throw Issue("请确认已在网页端创建密码库")}
  let box=try JSONDecoder().decode(Box.self,from:bytes)
  if let prev=snapshot,prev.box.salt != box.salt{
   stopSharing();pending=nil;Quick.forget();try? FileManager.default.removeItem(at:Snapshot.file);lock()
  }
  if open && tag != snapshot?.tag{data=try box.decrypt(key)}
  snapshot=Snapshot(host:host,tag:tag,box:box,date:Date())
  received=true;needsCode=false;online=true;lastSync=Date();conflict=false
  if open{cache()}
 }
 @Published var sharing=UserDefaults.standard.bool(forKey:"shareAutofill")
 var hasProvider:Bool{
  guard let directory=Bundle.main.builtInPlugInsURL,let entries=try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) else{return false}
  return entries.contains{url in
   guard url.pathExtension=="appex",let info=Bundle(url:url)?.infoDictionary?["NSExtension"] as? [String:Any] else{return false}
   return info["NSExtensionPointIdentifier"] as? String=="com.apple.authentication-services-credential-provider-ui"
  }
 }
 var sharedURL:URL?{
  guard hasProvider else{return nil}
  return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.cn.mimaji.personal")?.appendingPathComponent("current.json")
 }
 func stopSharing(){
  if let url=sharedURL{try? FileManager.default.removeItem(at:url)}
  sharing=false;UserDefaults.standard.removeObject(forKey:"shareAutofill")
 }
 func share(){
  guard let url=sharedURL,let box=snapshot?.box else{message="请检查扩展和共享组签名";return}
  do{
   try JSONEncoder().encode(box).write(to:url,options:[.atomic,.completeFileProtection])
   sharing=true;UserDefaults.standard.set(true,forKey:"shareAutofill")
  }catch{stopSharing();message="自动填充副本未更新，请重新启用"}
 }
 func cache(){
  if sharing{share()}
  do{try JSONEncoder().encode(snapshot).write(to:Snapshot.file,options:[.atomic,.completeFileProtection])}catch{message="服务器已同步，本机离线副本未更新"}
 }
 func unlock(_ password:String?)async throws{
  guard let box=snapshot?.box else{return}
  let g=generation
  let k=try await Task.detached{try password.map{try box.derive($0)} ?? Quick.read()}.value
  let obj=try await Task.detached{try box.decrypt(k)}.value
  guard g==generation else{return}
  data=obj;key=k;shown = !(obj["privacy"] as? Bool ?? false);lastAction=Vault.now;event("已解锁")
  if online{cache()}
 }
 func enable()throws{guard open else{return};try Quick.enable(key)}
 func save(_ obj:Row,base:String,newKey:Data?=nil,newSalt:Data?=nil)async throws{
  guard open,online,let old=snapshot,old.tag==base,obj["rows"] is [Row] else{throw Issue("请重新同步后再保存")}
  writing=true;defer{writing=false}
  var source=old.box
  if let salt=newSalt{source.salt=salt}
  let g=generation
  let input=source,k=newKey ?? key
  let box=try await Task.detached{try input.encrypt(obj,k)}.value
  guard g==generation else{throw Issue("已锁定，请核对保存结果")}
  let payload=try JSONEncoder().encode(box)
  let tag:String
  do{
   let (_,h)=try await send("/api/vault",body:payload,tag:base)
   guard let value=h.value(forHTTPHeaderField:"ETag"),!value.isEmpty else{throw URLError(.badServerResponse)}
   tag=value
  }catch is URLError{
   // Never retry a write blindly. Compare the exact envelope sent to the NAS.
   guard !Task.isCancelled,g==generation,host==old.host,
     let (bytes,h)=try? await send("/api/vault"),bytes==payload,
     let value=h.value(forHTTPHeaderField:"ETag"),!value.isEmpty else{
    throw Issue("保存结果未确认，请重新同步并核对")
   }
   tag=value
  }
  guard g==generation,host==old.host,snapshot?.tag==base else{throw Issue("请重新连接并核对保存结果")}
  if let k=newKey{Quick.forget();key=k}
  snapshot=Snapshot(host:host,tag:tag,box:box,date:Date())
  data=obj;lastSync=Date();event("已保存更改");message="已保存";cache()
 }
 func change(_ current:String,_ next:String,base:String)async throws{
  guard let snap=snapshot,let obj=data,next.count>=12 else{throw Issue("新密码至少 12 个字符")}
  let g=generation
  var salt=Data(count:16)
  guard salt.withUnsafeMutableBytes({SecRandomCopyBytes(kSecRandomDefault,16,$0.baseAddress!)})==errSecSuccess else{throw Issue("无法生成随机数")}
  var box=snap.box
  box.salt=salt
  let fresh=box
  let pair=try await Task.detached{try (snap.box.derive(current),fresh.derive(next))}.value
  guard g==generation,pair.0==key else{throw Issue("当前主密码不正确")}
  try await save(obj,base:base,newKey:pair.1,newSalt:salt)
 }
}
