import SwiftUI
import CryptoKit
import UIKit
import UniformTypeIdentifiers

struct VaultExport:FileDocument {
 static var readableContentTypes:[UTType]{[.json]}
 let box:Box
 init(_ box:Box){self.box=box}
 init(configuration:ReadConfiguration)throws{
  guard let bytes=configuration.file.regularFileContents else{throw Issue("无法读取备份")}
  box=try JSONDecoder().decode(Box.self,from:bytes)
 }
 func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{
  FileWrapper(regularFileWithContents:try JSONEncoder().encode(box))
 }
}

extension Dictionary where Key==String, Value==Any {
 func str(_ k:String)->String{self[k] as? String ?? ""}
 var title:String{[str("platform"),str("name"),str("user"),"未命名"].first{!$0.isEmpty}!}
 var caption:String{let n=str("name");return n.isEmpty || n==title ? title:title+" · "+n}
 var safeTitle:String{
  let label=str("platform")
  return label.isEmpty || label==str("user") || label.contains("@") ? (str("kind").isEmpty ? "账号":str("kind")):label
 }
 var deleted:Bool{(self["trash"] as? NSNumber)?.int64Value ?? 0 > 0}
}
extension Vault {
 var entries:[Row]{data?["rows"] as? [Row] ?? []}
 func write(_ row:Row,_ tag:String,done:@escaping ()->Void){
  perform{
   guard var obj=self.data else{return}
   var rows=self.entries
   if let i=rows.firstIndex(where:{$0.str("uid")==row.str("uid")}){rows[i]=row}else{rows.insert(row,at:0)}
   obj["rows"]=rows
   try await self.save(obj,base:tag)
   done()
  }
 }
}
struct Draft:Identifiable{
 let id=UUID()
 var row:Row
 let tag:String
}
func fresh(_ kind:String="登录账号")->Row{["uid":UUID().uuidString,"kind":kind,"trash":0]}
func stamp()->Int64{Int64(Date().timeIntervalSince1970*1000)}
func randomPass(_ count:Int,_ symbols:Bool=true)->String{
 var sets=["abcdefghijkmnopqrstuvwxyz","ABCDEFGHJKLMNPQRSTUVWXYZ","23456789"]
 if symbols{sets.append("!@#$%&*+-=?_")}
 let chars=Array(sets.joined())
 var result=sets.map{$0.randomElement()!}
 while result.count<count{result.append(chars.randomElement()!)}
 return String(result.shuffled())
}

let blue=Color(uiColor:UIColor{ c in c.userInterfaceStyle == .dark ? UIColor(red:0.43,green:0.72,blue:1,alpha:1):UIColor(red:0.09,green:0.32,blue:0.80,alpha:1) })
let muted=Color(uiColor:UIColor{c in c.userInterfaceStyle == .dark ? UIColor(white:0.75,alpha:1):UIColor(red:0.32,green:0.37,blue:0.46,alpha:1)})
let royal=LinearGradient(colors:[Color(red:0.06,green:0.37,blue:0.79),Color(red:0.13,green:0.23,blue:0.69),Color(red:0.32,green:0.22,blue:0.70)],startPoint:.topLeading,endPoint:.bottomTrailing)
struct Sky:View {
 @Environment(\.colorScheme) var theme
 var body:some View{
  ZStack{
   Color(uiColor:.systemGroupedBackground)
   LinearGradient(colors:[blue.opacity(theme == .dark ? 0.16:0.055),.clear,.clear],startPoint:.top,endPoint:.bottom)
   RadialGradient(colors:[.cyan.opacity(0.09),.clear],center:.topLeading,startRadius:0,endRadius:270)
  }.ignoresSafeArea()
 }
}
func site(_ s:String)->URL?{
 let raw=s.precomposedStringWithCompatibilityMapping.trimmingCharacters(in:.whitespacesAndNewlines)
 guard !raw.isEmpty,!raw.contains("\\"),raw.rangeOfCharacter(from:.whitespacesAndNewlines)==nil else{return nil}
 let local=raw.range(of:#"^(localhost|127\.\d+\.\d+\.\d+|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+)([:/?#]|$)"#,options:.regularExpression) != nil
 let candidate=raw.contains("://") ? raw:(local ? "http://":"https://")+raw
 guard let u=URL(string:candidate),let scheme=u.scheme?.lowercased(),["http","https"].contains(scheme),
       let host=u.host,!host.isEmpty,u.user==nil,u.password==nil else{return nil}
 return u
}
func destination(_ row:Row)->URL?{
 if !row.str("link").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return site(row.str("link"))}
 if row["linkCleared"] as? Bool == true{return nil}
 for key in ["platform","name"]{
  let label=row.str(key).precomposedStringWithCompatibilityMapping.trimmingCharacters(in:.whitespacesAndNewlines)
  if label.range(of:#"^(https?://|(\d{1,3}\.){3}\d{1,3}([:/?#]|$)|[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}([:/?#]|$))"#,options:.regularExpression) != nil,let url=site(label){return url}
 }
 return nil
}
extension View{
 func panel(_ radius:CGFloat=20)->some View{
  background(Color(uiColor:.secondarySystemGroupedBackground).opacity(0.96),in:RoundedRectangle(cornerRadius:radius,style:.continuous))
   .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).stroke(Color.primary.opacity(0.035),lineWidth:1).allowsHitTesting(false))
   .shadow(color:.black.opacity(0.025),radius:6,y:2)
 }
 func insetPage()->some View{
  padding(.horizontal,18).padding(.top,8).padding(.bottom,20).frame(maxWidth:650).frame(maxWidth:.infinity)
 }
}
struct Waves:View{
 var body:some View{
  GeometryReader{g in
   ZStack{
    royal
    ForEach(0..<4,id:\.self){i in
     Circle().stroke(.white.opacity(0.16),lineWidth:1).frame(width:CGFloat(125+i*48)).position(x:g.size.width*0.94,y:g.size.height*0.03)
    }
    Circle().fill(.white.opacity(0.07)).frame(width:290).position(x:50,y:g.size.height+115)
   }.frame(width:g.size.width,height:g.size.height).clipped()
  }.allowsHitTesting(false)
 }
}
struct Jewel:View{
 var size:CGFloat=80
 var body:some View{
  Image(systemName:"key").font(.system(size:size*0.5,weight:.semibold)).rotationEffect(.degrees(45)).foregroundColor(.white).frame(width:size,height:size)
   .background(royal).overlay(Circle().fill(.white.opacity(0.15)).frame(width:size*1.45).offset(x:-size*0.32,y:-size*0.78))
   .clipShape(RoundedRectangle(cornerRadius:size*0.275,style:.continuous))
   .overlay(RoundedRectangle(cornerRadius:size*0.275,style:.continuous).stroke(.white.opacity(0.5)))
   .shadow(color:blue.opacity(0.24),radius:size/6,y:size/10)
 }
}
private enum Marks{
 static let raw:[String:[String]]={
  guard let url=Bundle.main.url(forResource:"marks",withExtension:"json"),let bytes=try? Data(contentsOf:url) else{return [:]}
  return (try? JSONDecoder().decode([String:[String]].self,from:bytes)) ?? [:]
 }()
 static let aliases:[(String,String)]=raw.flatMap{id,data in data[0].split(separator:"|").map{(String($0),id)}}.sorted{$0.0.count>$1.0.count}
 static let cache=NSCache<NSString,UIImage>()
 static func icon(_ r:Row)->UIImage?{
  let t=r.title.lowercased().trimmingCharacters(in:.whitespacesAndNewlines),url=r.str("link").lowercased()
  let name=r.str("icon")
  func byHost(_ value:String)->String?{
   guard value.contains("."),let u=URL(string:value.contains("://") ? value:"https://"+value),
         ["http","https"].contains(u.scheme?.lowercased() ?? ""),u.user==nil,let host=u.host?.lowercased() else{return nil}
   let h=host.hasSuffix(".") ? String(host.dropLast()):host
   return aliases.first{a,_ in a.contains(".") && (h==a || h.hasSuffix("."+a))}?.1
  }
  let match=aliases.first{a,_ in t==a} ?? aliases.first{a,id in
   guard a.count>=2,t.hasPrefix(a) else{return false}
   if ["telecom","cmcc","unicom","psbc"].contains(id){return true}
   return t.dropFirst(a.count).first.map{" ·#(（-_/|｜【".contains($0)} ?? false
  }
  let automatic=byHost(url) ?? byHost(t) ?? match?.1 ?? ""
  let id=raw[name] != nil ? name:automatic
  if let img=cache.object(forKey:id as NSString){return img}
  guard let val=raw[id],let bytes=Data(base64Encoded:val[1]),let img=UIImage(data:bytes) else{return nil}
  cache.setObject(img,forKey:id as NSString);return img
 }
}
struct Mark:View{
 @EnvironmentObject var v:Vault
 let row:Row
 var size:CGFloat=44
 var body:some View{
  let colors:[Color]=[.indigo,.teal,.blue,.purple,.orange,.pink]
  let idx=Int(row.title.unicodeScalars.first?.value ?? 0)%colors.count
  Group{
   if let img=Marks.icon(row){Image(uiImage:img).resizable()}
   else if row.str("kind")=="生成的密码"{Image(systemName:"dice.fill").font(.title2).foregroundColor(.white).frame(width:size,height:size).background(royal)}
   else{Text(String((v.shown ? row.title:row.safeTitle).prefix(1)).uppercased()).font(.system(size:size*0.45,weight:.semibold,design:.rounded)).foregroundColor(.white).frame(width:size,height:size).background(colors[idx].gradient)}
  }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:size*0.31,style:.continuous)).shadow(color:.black.opacity(0.08),radius:3,y:2)
 }
}
struct SymbolTile:View{
 let name:String
 var color:Color=blue
 var body:some View{Image(systemName:name).font(.system(size:16,weight:.medium)).foregroundColor(.white).frame(width:32,height:32).background(color.gradient,in:RoundedRectangle(cornerRadius:10))}
}
struct Placeholder:View{
 let icon:String
 let title:String
 let hint:String
 var body:some View{
  VStack(spacing:11){
   Image(systemName:icon).font(.system(size:30,weight:.medium)).frame(width:66,height:66).background(.blue.opacity(0.09),in:Circle()).foregroundColor(.blue)
   Text(title).font(.headline)
   Text(hint).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
  }.padding(28).frame(maxWidth:.infinity)
 }
}
struct CodeTile:View{
 @EnvironmentObject var v:Vault
 let row:Row
 let copy:(String)->Void
 var body:some View{
  TimelineView(.periodic(from:.now,by:1)){tick in
   if let (code,left)=CodeView.code(row.str("totp"),tick.date){
    let period=Int(URLComponents(string:row.str("totp"))?.queryItems?.first{$0.name=="period"}?.value ?? "") ?? 30
    Button{copy(code)}label:{
     HStack{
      Text(v.shown ? String(code.prefix(code.count/2))+" "+String(code.suffix(code.count-code.count/2)):"••• •••").font(.system(size:28,weight:.semibold,design:.rounded)).monospacedDigit().tracking(1).minimumScaleFactor(0.65)
      Spacer()
      ZStack{
       Circle().stroke(.blue.opacity(0.12),lineWidth:3)
       Circle().trim(from:0,to:CGFloat(left)/CGFloat(max(1,period))).stroke(style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
       Text("\(left)").font(.caption.bold()).monospacedDigit()
      }.frame(width:34,height:34)
     }.foregroundColor(left<=5 ? .orange:.blue)
    }.buttonStyle(.plain)
   }else{Text("请检查验证码密钥").font(.caption).foregroundStyle(.secondary)}
  }
 }
}

struct PrivacyControl:View{
 @EnvironmentObject var v:Vault
 var body:some View{
  Button{v.shown.toggle();v.lastAction=Vault.now}label:{
   Image(systemName:v.shown ? "eye.slash":"eye").font(.system(size:17,weight:.regular))
    .foregroundColor(muted).frame(width:44,height:44).contentShape(Rectangle())
  }.accessibilityLabel(v.shown ? "隐藏全部":"显示全部")
 }
}
// Keep touch tracking and the live counter outside the SwiftUI render loop.
private struct LengthControl:UIViewRepresentable {
 @Binding var count:Int
 let activity:()->Void
 final class Bar:UIView {
  let slider=UISlider()
  let number=UILabel()
  var commit:((Int)->Void)?
  var previous = -1
  var activity:(()->Void)?
  var original=20
  var dragging=false
  weak var scroller:UIScrollView?
  var wasDelayed=true
  override func didMoveToWindow(){
   super.didMoveToWindow()
   if let scroll=scroller{scroll.delaysContentTouches=wasDelayed;scroller=nil}
   guard window != nil else{return}
   var parent=superview
   while let view=parent{
    if let scroll=view as? UIScrollView{
     scroller=scroll
     wasDelayed=scroll.delaysContentTouches
     scroll.delaysContentTouches=false
     break
    }
    parent=view.superview
   }
  }
  override init(frame:CGRect){
   super.init(frame:frame)
   let title=UILabel()
   title.text="密码长度"
   title.font = .preferredFont(forTextStyle:.body)
   number.textColor = .systemBlue
   number.font = .monospacedDigitSystemFont(ofSize:16,weight:.semibold)
   number.textAlignment = .right
   number.widthAnchor.constraint(equalToConstant:82).isActive=true
   let header=UIStackView(arrangedSubviews:[title,number])
   slider.isExclusiveTouch=true
   slider.minimumValue=12
   slider.maximumValue=64
   slider.accessibilityLabel="密码长度"
   slider.addTarget(self,action:#selector(began),for:.touchDown)
   slider.addTarget(self,action:#selector(changed),for:.valueChanged)
   slider.addTarget(self,action:#selector(ended),for:[.touchUpInside,.touchUpOutside])
   slider.addTarget(self,action:#selector(cancelled),for:.touchCancel)
   let stack=UIStackView(arrangedSubviews:[header,slider])
   stack.axis = .vertical
   stack.translatesAutoresizingMaskIntoConstraints=false
   addSubview(stack)
   NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:leadingAnchor),stack.trailingAnchor.constraint(equalTo:trailingAnchor),stack.topAnchor.constraint(equalTo:topAnchor),stack.bottomAnchor.constraint(equalTo:bottomAnchor),slider.heightAnchor.constraint(equalToConstant:48)])
  }
  required init?(coder:NSCoder){fatalError()}
  func show(_ n:Int){
   guard previous != n else{return}
   previous=n
   number.text="\(n) 位"
   slider.accessibilityValue=number.text
  }
  @objc func began(){original=previous;dragging=true;activity?()}
  @objc func cancelled(){
   dragging=false
   slider.value=Float(original)
   show(original)
  }
  @objc func changed(){
   activity?()
   show(Int(slider.value.rounded()))
   if !dragging && !slider.isTracking{ended()}
  }
  @objc func ended(){
   dragging=false
   let n=Int(slider.value.rounded())
   slider.value=Float(n)
   show(n)
   commit?(n)
  }
 }
 func makeUIView(context:Context)->Bar{Bar(frame:.zero)}
 func updateUIView(_ bar:Bar,context:Context){
  bar.activity=activity
  bar.commit={count=$0}
  if !bar.dragging && !bar.slider.isTracking && bar.previous != count{
   bar.slider.value=Float(count)
   bar.show(count)
  }
 }
}

private final class GeneratorState:ObservableObject{
 var length=20
 @Published var password=randomPass(20)
 @Published var symbols=true
}
private struct GeneratorControls:View{
 @EnvironmentObject var v:Vault
 @ObservedObject var model:GeneratorState
 @Binding var label:String
 @FocusState.Binding var naming:Bool
 let copy:(String)->Void
 func roll(){v.lastAction=Vault.now;model.password=randomPass(model.length,model.symbols)}
 var body:some View{
  VStack(spacing:16){

   VStack(alignment:.leading,spacing:16){
    HStack{Label("随机密码",systemImage:"key.fill").font(.subheadline.weight(.medium));Spacer()
     Button{roll()}label:{Image(systemName:"arrow.clockwise").frame(width:40,height:40).background(.white.opacity(0.18),in:Circle())}.accessibilityLabel("重新生成")}
    Text(v.shown ? model.password:"•••• •••• •••• ••••").font(.system(size:18,weight:.semibold,design:.monospaced)).lineLimit(3,reservesSpace:true).minimumScaleFactor(0.65).frame(maxWidth:.infinity,alignment:.leading).privacySensitive()
    Button{v.lastAction=Vault.now;copy(model.password)}label:{Label("复制密码",systemImage:"doc.on.doc").font(.subheadline.bold()).foregroundColor(blue).frame(maxWidth:.infinity,minHeight:45).background(.white,in:Capsule())}
   }.foregroundColor(.white).padding(20).background(Waves()).clipShape(RoundedRectangle(cornerRadius:26)).shadow(color:blue.opacity(0.18),radius:12,y:6)
   VStack(spacing:10){
    LengthControl(count:Binding(get:{model.length},set:{value in v.lastAction=Vault.now;if model.length != value{model.length=value;roll()}}),activity:{v.lastAction=Vault.now}).frame(height:76)
    Divider()
    Toggle("包含特殊符号",isOn:$model.symbols).onChange(of:model.symbols){_ in roll()}
   }.padding(18).panel()
   HStack{
    VStack(alignment:.leading,spacing:4){
     Text("记录名称").font(.caption.weight(.medium)).foregroundColor(muted)
     TextField("",text:$label,prompt:Text("可选").foregroundColor(muted)).focused($naming).submitLabel(.done).onSubmit{naming=false}
    }
    Button("保存"){
     v.lastAction=Vault.now
     var r=fresh("生成的密码");let clean=label.trimmingCharacters(in:.whitespacesAndNewlines);r["platform"]=clean.isEmpty ? "随机密码":clean;r["pass"]=model.password;r["changed"]=stamp()
     naming=false;v.write(r,v.snapshot?.tag ?? ""){label="";roll()}
    }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(!v.online || v.busy)
   }.padding(14).panel(19).id("saveGenerator")
   }.disabled(v.writing)
 }
}

struct NativeLibrary:View {
 @EnvironmentObject var v:Vault
 @State private var tab=0
 @State private var filter="全部"
 @State private var query=""
 @State private var draft:Draft?
 @State private var purge=false
 @State private var purgeTag=""
 @State private var logs=false
 @State private var organize=false
 @State private var groupManager=false
 @State private var dav=false
 @State private var backupPanel=false
 @State private var folderStatus=""
 private var backupID:String{
  guard let snap=v.snapshot else{return ""}
  return "daily."+SHA256.hash(data:Data(snap.host.utf8)+snap.box.salt).map{String(format:"%02x",$0)}.joined()
 }
 @MainActor func dailyCopy() async {
  guard v.open,v.online,!v.conflict,!v.busy,let snap=v.snapshot,snap.host==v.host else{return}
  let store=UserDefaults.standard,id=backupID
  guard let bookmark=store.data(forKey:id),store.string(forKey:id+".tag") != snap.tag,
    Date().timeIntervalSince1970-store.double(forKey:id+".last")>=86400 else{return}
  guard v.activeBackups.insert(id).inserted else{return}
  defer{v.activeBackups.remove(id)}
  do{
   let name=try await Task.detached(priority:.utility){ () throws -> String in
    var stale=false
    let url=try URL(resolvingBookmarkData:bookmark,options:[],relativeTo:nil,bookmarkDataIsStale:&stale)
    guard !stale,url.startAccessingSecurityScopedResource() else{throw Issue("请重新选择文件夹")}
    defer{url.stopAccessingSecurityScopedResource()}
    let dest=url.appendingPathComponent("Mimaji-"+String(Int(Date().timeIntervalSince1970))+"-"+UUID().uuidString+".json")
    let data=try JSONEncoder().encode(snap.box)
    guard UserDefaults.standard.data(forKey:id)==bookmark else{throw CancellationError()}
    try data.write(to:dest,options:.withoutOverwriting)
    guard try Data(contentsOf:dest)==data else{throw Issue("写入校验失败")}
    return dest.lastPathComponent
   }.value
   guard store.data(forKey:id)==bookmark,backupID==id else{return}
   store.set(snap.tag,forKey:id+".tag");store.set(Date().timeIntervalSince1970,forKey:id+".last")
   store.set(name,forKey:id+".name")
   folderStatus="已写入所选目录";v.event("自动备份已写入目录")
  }catch{
   guard store.data(forKey:id)==bookmark,backupID==id else{return}
   folderStatus="自动备份失败，请检查目录权限和空间"
   v.message=folderStatus;v.event(folderStatus)
  }
 }
 @State private var diagnostics=false
 @State private var exporting=false
 @State private var export:VaultExport?
 @State private var review=false
 @State private var bin=false
 @State private var showDraft=false
 @FocusState private var naming:Bool
 @State private var copied=false
 @State private var generatorState=GeneratorState()
 @State private var label=""

 @AppStorage("quick") var quick=false
 var tag:String{v.snapshot?.tag ?? ""}
 var rows:[Row]{
  let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
  return v.entries.filter{r in
  guard r.deleted == (filter=="回收站" && tab==0) else{return false}
  if tab==1{return !r.str("totp").isEmpty}
  if tab==2{return r.str("kind")=="生成的密码"}
  if !["全部","回收站"].contains(filter) && !(filter=="收藏" && r["fav"] as? Bool==true) && r.str("group") != filter{return false}
  return term.isEmpty || ["platform","name","link","user","group","tags"].contains{r.str($0).localizedCaseInsensitiveContains(term)}
 }}
 func copy(_ s:String){
  UIPasteboard.general.setItems([["public.utf8-plain-text":s]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(45)])
  UISelectionFeedbackGenerator().selectionChanged();copied=true
  DispatchQueue.main.asyncAfter(deadline:.now()+1.4){copied=false}
 }

 @State private var path=[String]()

 @State private var keyboard=false
 @State private var sort=false
 @AppStorage("serverName") var serverName="我的 NAS"
 var groups:[String]{v.groupNames}
 var visibleGroups:[String]{["全部","收藏"] + (filter=="回收站" ? ["回收站"]:[]) + groups}
 var results:[Row]{sort ? rows.sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}:rows}
 var eye:some View{PrivacyControl()}
 func header(_ name:String)->some View{
  HStack(spacing:5){
   Text(name).font(.system(size:30,weight:.bold)).tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
   Spacer(minLength:2)
   if tab==0{
    Button{v.message="";organize=true}label:{Image(systemName:"checklist").frame(width:40,height:44)}.accessibilityLabel("批量整理").disabled(!v.online || v.busy)
    Button{sort.toggle();v.message=sort ? "已按名称排序":"已恢复原顺序"}label:{
     Image(systemName:"arrow.up.arrow.down").font(.system(size:17,weight:.medium)).foregroundColor(sort ? blue:muted).frame(width:44,height:44)
    }.accessibilityLabel(sort ? "恢复原顺序":"按名称排序")
   }
   eye
   if tab==0 && filter != "回收站"{
    Button{guard !v.busy else{return};var record=fresh();if groups.contains(filter){record["group"]=filter};draft=Draft(row:record,tag:tag)}label:{Image(systemName:"plus").font(.system(size:19,weight:.semibold)).foregroundColor(.white).frame(width:42,height:42).background(royal,in:Circle())}.buttonStyle(.plain).allowsHitTesting(!v.busy).disabled(!v.online).accessibilityLabel("新建记录")
   }
  }.foregroundStyle(.primary)
 }
 func rowView(_ r:Row)->some View{
  HStack(spacing:0){
   Button{path.append(r.identity)}label:{
    HStack(spacing:13){
     Mark(row:r)
     VStack(alignment:.leading,spacing:4){
      HStack(spacing:5){
       Text(v.shown ? r.caption:r.safeTitle).font(.system(size:17,weight:.semibold)).lineLimit(1)
       if r["fav"] as? Bool==true{Image(systemName:"star.fill").font(.caption2).foregroundColor(.orange)}
      }
      let sub=[r.str("user"),r.str("group"),r.str("kind")].first{!$0.isEmpty && $0 != r.title} ?? ""
      if !sub.isEmpty{
       HStack(spacing:6){
        if !v.shown && !r.str("group").isEmpty{Text(r.str("group"));Text("·")}
        Text(v.shown ? sub:"••••••")
       }.foregroundStyle(muted).font(.subheadline).lineLimit(1)
      }
     }
     Spacer(minLength:2)
    }.frame(minHeight:72).contentShape(Rectangle())
   }.buttonStyle(.plain)
   if tab==1 || r.str("pass").isEmpty{
    Button{path.append(r.identity)}label:{Image(systemName:"chevron.right").font(.footnote.bold()).frame(width:44,height:44)}.foregroundStyle(.secondary)
   }else{
    Button{copy(r.str("pass"))}label:{Image(systemName:"doc.on.doc").font(.system(size:17,weight:.medium)).foregroundStyle(blue).frame(width:34,height:34).background(blue.opacity(0.075),in:Circle()).frame(width:46,height:46)}.accessibilityLabel("复制密码")
   }
  }.padding(.leading,15).padding(.trailing,6)
   .contextMenu{
    if !r.str("pass").isEmpty{Button("复制密码"){copy(r.str("pass"))}}
    if !r.str("user").isEmpty{Button("复制账号"){copy(r.str("user"))}}
    Button("编辑"){draft=Draft(row:r,tag:tag)}.disabled(!v.online)
    Button(r.deleted ? "恢复":"移入回收站"){trash(r)}.disabled(!v.online)
   }
 }
 func records(_ items:[Row])->some View{
  LazyVStack(spacing:0){
   ForEach(items,id:\.identity){r in
    rowView(r)
    if r.identity != items.last?.identity{Divider().padding(.leading,72)}
   }
  }.panel()
 }
 func trash(_ entry:Row){var r=entry;r["trash"]=r.deleted ? 0:stamp();r["changed"]=stamp();v.write(r,tag){path=[]}}
 func field(_ title:String,_ value:String,_ secret:Bool)->some View{
  Button{copy(value)}label:{
   HStack{VStack(alignment:.leading,spacing:6){
    Text(title).font(.caption).foregroundStyle(.secondary)
    Text(!v.shown ? "••••••••••••":value).font(secret ? .body.monospaced():.body).multilineTextAlignment(.leading)
   };Spacer();Image(systemName:"doc.on.doc").foregroundStyle(.secondary)}
   .padding(16).contentShape(Rectangle())
  }.buttonStyle(.plain)
 }
 @ViewBuilder func detail(_ id:String)->some View{
  if let r=v.entries.first(where:{$0.identity==id}){
   ScrollView{
    VStack(spacing:18){
     Mark(row:r,size:72)
     Text(v.shown ? r.caption:r.safeTitle).font(.title2.bold()).multilineTextAlignment(.center)
     HStack(spacing:14){
      Button{var a=r;a["fav"]=r["fav"] as? Bool != true;a["changed"]=stamp();v.write(a,tag){}}label:{Image(systemName:r["fav"] as? Bool==true ? "star.fill":"star").foregroundColor(.orange).frame(width:46,height:46).panel(24)}.disabled(!v.online)
      
     }
     VStack(spacing:0){
      let keys=["user","pass","name","group","link","note","expires","tags","state"].filter{!r.str($0).isEmpty || ($0=="link" && destination(r) != nil)}
      ForEach(keys,id:\.self){k in
       if k=="link",let url=destination(r){
        HStack(spacing:0){
         let value=url.absoluteString
         VStack(alignment:.leading,spacing:6){
          Text("网址").font(.caption).foregroundStyle(.secondary)
          Text(v.shown ? value:"••••••••")
         }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
         Link(destination:url){Image(systemName:"arrow.up.right.square").font(.title3).frame(width:48,height:50)}.accessibilityLabel("打开网站")
         Button{copy(value)}label:{Image(systemName:"doc.on.doc").frame(width:48,height:50)}.foregroundStyle(.secondary).accessibilityLabel("复制网址").padding(.trailing,4)
        }
       }else if k=="state"{
        let label=["active":"可用","used":"已用","off":"停用"][r.str(k)] ?? r.str(k)
        field("状态",label,false)
       }else{field(captionFor(k,r),r.str(k),k=="pass")}
       if k != keys.last{Divider().padding(.leading,16)}
      }
     }.panel()
     if !r.str("totp").isEmpty{CodeTile(row:r,copy:copy).padding().panel()}
     if !r.mailbox.isEmpty{MailButton(address:r.mailbox).padding().panel()}
     if !r.str("legacyRaw").isEmpty{field("原始说明",r.str("legacyRaw"),true).panel()}
     ForEach(["fields","refs","history"],id:\.self){key in
      let extra=r[key] as? [Row] ?? []
      if !extra.isEmpty{
       VStack(spacing:0){ForEach(extra.indices,id:\.self){i in field(extra[i].str("name"),extra[i].str("value"),true)}}.panel()
      }
     }
     Button{trash(r)}label:{Label(r.deleted ? "恢复记录":"移入回收站",systemImage:r.deleted ? "arrow.uturn.backward":"trash").frame(maxWidth:.infinity,minHeight:50)}.foregroundColor(r.deleted ? .blue:.red).panel().disabled(!v.online)
    }.insetPage()
   }.background(Sky()).navigationTitle("账号详情").navigationBarTitleDisplayMode(.inline)
    .toolbar{ToolbarItemGroup(placement:.navigationBarTrailing){eye;Button("编辑"){draft=Draft(row:r,tag:tag)}.disabled(!v.online || v.busy)}}
  }
 }
 var home:some View{
  VStack(spacing:13){
   HStack(spacing:9){
    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
    TextField("",text:$query,prompt:Text("搜索账号、名称或网站").foregroundColor(muted)).autocorrectionDisabled().textInputAutocapitalization(.never)
    if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}}
   }.padding(.horizontal,15).frame(height:46).panel(16)
   ScrollView(.horizontal,showsIndicators:false){
    HStack(spacing:8){
     ForEach(visibleGroups,id:\.self){g in
      Button{filter=g}label:{
       HStack(spacing:5){
        Image(systemName:categorySymbol(g)).font(.system(size:14,weight:.medium))
        Text(g)
       }.font(.subheadline.weight(.medium)).foregroundColor(filter==g ? .white:.primary).padding(.horizontal,14).frame(height:42)
        .background(filter==g ? blue:Color(uiColor:.secondarySystemGroupedBackground).opacity(0.9),in:RoundedRectangle(cornerRadius:15))
        .animation(.easeOut(duration:0.12),value:filter==g)
      }
     }
    }
   }
   let items=results
   HStack(spacing:5){
    Text(filter=="回收站" ? "回收站" : "密码记录").foregroundStyle(muted)
    Text("\(items.count)").monospacedDigit().foregroundStyle(muted)
    Spacer()
    if filter=="回收站"{
     Button("清空回收站",role:.destructive){purgeTag=tag;purge=true}.disabled(!v.online || v.busy || !query.isEmpty || items.isEmpty)
    }
    if filter != "回收站"{
     Image(systemName:v.online ? "checkmark.icloud":"icloud.slash").foregroundColor(v.online ? .teal:muted)
     Text(v.online ? "已同步":"只读").font(.caption).foregroundColor(muted)
    }
   }.font(.subheadline.weight(.medium)).padding(.horizontal,4)
   if items.isEmpty{
    if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
     Placeholder(icon:"magnifyingglass",title:"没有匹配的账号",hint:"试试其他名称或账号")
     Button("清空搜索"){query=""}.buttonStyle(.bordered).buttonBorderShape(.capsule)
    }else if filter=="全部" || filter=="回收站"{
     Placeholder(icon:filter=="全部" ? "key":"trash",title:filter=="全部" ? "暂无记录":"回收站为空",hint:filter=="全部" ? "点右上角加号创建记录":"已移除的记录会保留在这里")
    }else{
     Placeholder(icon:filter=="收藏" ? "star":"folder",title:filter=="收藏" ? "还没有收藏":"当前分类暂无记录",hint:"切换到全部查看其他账号")
     Button("查看全部记录"){filter="全部";query=""}.buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
   }
   else{records(items)}
  }
 }
 @State private var emailMode=false
 var codes:some View{
  VStack(spacing:18){
   HStack(spacing:5){
    ForEach([false,true],id:\.self){mail in
     Button{withAnimation(.easeInOut(duration:0.18)){emailMode=mail}}label:{
      Label(mail ? "邮箱收件":"2FA 动态口令",systemImage:mail ? "tray.fill":"timer")
       .font(.system(size:16,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.78)
       .foregroundColor(emailMode==mail ? blue:muted).frame(maxWidth:.infinity,minHeight:50)
       .background(emailMode==mail ? Color(uiColor:.secondarySystemGroupedBackground):.clear,in:RoundedRectangle(cornerRadius:16,style:.continuous))
       .shadow(color:.black.opacity(emailMode==mail ? 0.05:0),radius:4,y:2)
     }.buttonStyle(.plain).accessibilityAddTraits(emailMode==mail ? .isSelected:[])
    }
   }.padding(5).background(Color.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:21,style:.continuous))
   if emailMode{MailPanel(address:"",input:"",query:"")}
   else{dynamicCodes}
  }
 }
 var dynamicCodes:some View{
  LazyVStack(spacing:14){
   QuickToken(copy:copy,open:{path.append($0)})
   if !rows.isEmpty{Text("已保存的口令").font(.headline).frame(maxWidth:.infinity,alignment:.leading)}
   ForEach(rows,id:\.identity){r in
    VStack(spacing:0){
     rowView(r)
     Divider().padding(.horizontal,16)
     if !r.str("totp").isEmpty{CodeTile(row:r,copy:copy).padding(17)}

    }.panel()
   }
  }
 }
 var generator:some View{
  VStack(spacing:16){
   GeneratorControls(model:generatorState,label:$label,naming:$naming,copy:copy)
   let saved=rows
   if !saved.isEmpty{Text("已保存 · \(saved.count)").font(.subheadline.bold()).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading);records(saved)}
  }
 }
 func sync(){v.refreshVault(manual:true)}
 func changeTimeout(_ value:Int){
  guard var obj=v.data else{return}
  obj["timeout"]=value
  let base=tag
  v.perform{try await v.save(obj,base:base)}
 }
 func clearTrash(){
  guard !purgeTag.isEmpty,purgeTag==v.snapshot?.tag else{v.message="密码库已更新，请重新确认";return}
  guard var obj=v.data else{return}
  obj["rows"]=v.entries.filter{!$0.deleted}
  let base=tag
  v.perform{try await v.save(obj,base:base);filter="全部"}
 }
 @ViewBuilder func option(_ icon:String,_ tint:Color,_ text:String,_ value:String="")->some View{
  HStack(spacing:12){
   SymbolTile(name:icon,color:tint)
   Text(text).foregroundColor(.primary)
   Spacer()
   if !value.isEmpty{Text(value).font(.subheadline).foregroundColor(muted)}
   Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundColor(muted)
  }.contentShape(Rectangle()).frame(minHeight:54)
 }
 var settings:some View{
  VStack(alignment:.leading,spacing:13){
   VStack(alignment:.leading,spacing:13){
    HStack{
     Image(systemName:"externaldrive.connected.to.line.below").font(.title2)
     Text(serverName).font(.title3.bold()).lineLimit(1)
     Spacer()
     Label(v.reconnecting ? "重连中" : (v.online ? "已连接":"只读"),systemImage:v.online ? "checkmark.circle.fill":"icloud.slash").font(.caption.bold())
    }
    if !v.online && !v.syncProblem.isEmpty{Text(v.syncProblem).font(.footnote)}
    Text(v.shown ? v.host:"••••••••").font(.subheadline).lineLimit(2)
    Divider().overlay(.white.opacity(0.3))
    HStack{
     Text("\(v.entries.filter{!$0.deleted}.count) 条记录").font(.subheadline)
     Spacer()
     Button{sync()}label:{Label(v.refreshing ? "同步中…" : "立即同步",systemImage:"arrow.triangle.2.circlepath").font(.subheadline.bold()).padding(.horizontal,14).frame(height:38).background(.white.opacity(0.16),in:Capsule())}.disabled(v.busy)
    }
   }.foregroundColor(.white).padding(19).background(Waves()).clipShape(RoundedRectangle(cornerRadius:23))
   Text("安全").font(.subheadline.bold()).foregroundColor(muted).padding(.leading,6)
   VStack(spacing:0){
    Button{diagnostics=true}label:{
     option("key",.teal,"系统自动填充",!v.hasProvider ? "缺少扩展":v.sharedURL==nil ? "检查签名":v.sharing ? "已共享":"设置")
    }
    Divider().padding(.leading,44)
    HStack(spacing:12){SymbolTile(name:"eye.slash",color:blue)
     Toggle("解锁后默认隐藏",isOn:Binding(get:{v.data?["privacy"] as? Bool ?? false},set:{flag in
      guard var obj=v.data else{return}
      obj["privacy"]=flag
      let base=tag
      v.perform{try await v.save(obj,base:base);v.shown = !flag}
     })).disabled(v.busy || !v.online)
    }.frame(minHeight:56)
    Divider().padding(.leading,44)
    HStack(spacing:12){SymbolTile(name:"faceid",color:.indigo)
     Toggle("生物识别",isOn:Binding(get:{quick},set:{on in if on{v.perform{try v.enable();v.message="已启用生物识别"}}else{Quick.forget();v.message="已关闭生物识别";v.event("关闭生物识别")}})).disabled(v.busy)
    }.frame(minHeight:56)
    Divider().padding(.leading,44)
    Menu{
     ForEach([1,5,10,15,30],id:\.self){m in Button("\(m) 分钟"){changeTimeout(m)}}
    }label:{option("timer",.orange,"自动锁定","\(v.data?["timeout"] as? Int ?? 5) 分钟")}.disabled(!v.online || v.busy)
   }.padding(.horizontal,16).panel()
   Text("密码库").font(.subheadline.bold()).foregroundColor(muted).padding(.leading,6)
   VStack(spacing:0){
    Button{groupManager=true}label:{option("folder.badge.gearshape",.indigo,"分组管理")}
    Divider().padding(.leading,44)
    Button{review=true}label:{option("checkmark.shield",blue,"安全检查")}
    Divider().padding(.leading,44)
    Button{
     if let box=v.snapshot?.box{export=VaultExport(box);exporting=true}
    }label:{option("square.and.arrow.up",.indigo,"导出加密备份")}.disabled(v.busy || v.snapshot==nil)
    Divider().padding(.leading,44)
    Button{backupPanel=true}label:{option("clock.arrow.circlepath",.indigo,"自动备份与记录","查看")}
    Divider().padding(.leading,44)
    Button{dav=true}label:{option("cloud",blue,"坚果云备份","加密副本")}.disabled(v.busy || v.snapshot==nil)
    Divider().padding(.leading,44)
    Button{
     v.perform{
      try await v.load()
      guard v.open,let box=v.snapshot?.box else{return}
      export=VaultExport(box);exporting=true;v.message="已核对 NAS，请选择 iCloud 云盘"
     }
    }label:{option("icloud",blue,"备份至 iCloud 云盘","选择位置")}.disabled(v.busy || v.snapshot==nil)
    Divider().padding(.leading,44)
    Button{bin=true}label:{option("trash",.gray,"回收站","\(v.entries.filter{$0.deleted}.count)")}
    Divider().padding(.leading,44)
    Button{logs=true}label:{option("list.bullet.rectangle",.teal,"活动日志","本机与收件")}
    Divider().padding(.leading,44)
    Button{v.manage=true;v.lock()}label:{option("externaldrive",blue,"管理服务器","先锁定")}
   }.padding(.horizontal,16).panel()
   MobileUpdateView()
   Button{v.lock()}label:{Label("立即锁定",systemImage:"lock.fill").foregroundColor(.red).frame(maxWidth:.infinity,minHeight:52)}.panel()
   Text("密码集  ·  2.1.14").font(.caption).foregroundColor(muted).frame(maxWidth:.infinity).padding(.vertical,4)
  }
 }
 var dock:some View{
  HStack(spacing:0){
   ForEach(0..<4,id:\.self){i in
    let on=tab==i
    Button{
     withAnimation(.easeOut(duration:0.18)){naming=false;tab=i}
    }label:{
     VStack(spacing:4){
      Image(systemName:["key","timer","dice","gearshape"][i]).font(.system(size:20,weight:on ? .semibold:.regular)).frame(height:23)
      Text(["密码","验证码","生成器","设置"][i]).font(.system(size:12,weight:on ? .semibold:.medium))
     }.foregroundColor(on ? .blue:.secondary).frame(maxWidth:.infinity,minHeight:55)
      .background(Color.blue.opacity(on ? 0.11:0),in:Capsule())
    }.accessibilityAddTraits(on ? .isSelected:[])
   }
  }.padding(5).frame(maxWidth:430).background(.regularMaterial,in:Capsule())
   .overlay(Capsule().stroke(.white.opacity(0.36))).shadow(color:.indigo.opacity(0.10),radius:9,y:3)
   .padding(.horizontal,16).padding(.top,4).padding(.bottom,6)
 }
 var body:some View{
  NavigationStack(path:$path){
   VStack(spacing:0){
    header(["密码集","验证码","密码生成器","设置"][tab])
     .padding(.horizontal,18).padding(.vertical,8).frame(maxWidth:650)
    ScrollViewReader{proxy in
     ScrollView{
      Group{
       switch tab{case 0:home;case 1:codes;case 2:generator;default:settings}
      }.insetPage()
     }.id(tab == 0 && sort ? -1:tab).scrollDismissesKeyboard(.interactively).refreshable{v.refreshVault(manual:true)}
      .onChange(of:naming){on in
       if on{DispatchQueue.main.asyncAfter(deadline:.now()+0.36){if naming{withAnimation{proxy.scrollTo("saveGenerator",anchor:.bottom)}}}}
      }
    }.clipped()
    if !keyboard{dock}
   }
    .background(Sky()).toolbar(.hidden,for:.navigationBar)
    .navigationDestination(for:String.self){id in detail(id).toolbar(.visible,for:.navigationBar)}
  }
  .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillShowNotification)){_ in keyboard=true}
  .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillHideNotification)){_ in keyboard=false}
  .fileExporter(isPresented:$exporting,document:export,contentType:.json,defaultFilename:"密码集-加密备份-\(Int(Date().timeIntervalSince1970))"){result in
   export=nil
   switch result{
   case .success:v.event("导出加密备份");v.message="备份已导出"
   case .failure:v.message="备份未导出"
   }
  }
  .sheet(isPresented:$diagnostics){FillDiagnostics()}
  .sheet(isPresented:$bin){RecycleBin()}
  .sheet(isPresented:$review){SecurityReview()}
  .confirmationDialog("清空回收站？",isPresented:$purge,titleVisibility:.visible){
   Button("永久删除回收站全部记录",role:.destructive){clearTrash()}
   Button("取消",role:.cancel){}
  }message:{Text("当前密码库中的记录无法恢复，历史备份可能仍保留副本。")}
  .sheet(isPresented:$groupManager){GroupManager{filter="全部";query=""}}
  .sheet(isPresented:$organize){OrganizePanel(){filter="全部";query=""}}
  .sheet(isPresented:$dav){CloudPanel()}
  .sheet(isPresented:$backupPanel){
   AutoBackupPanel(id:backupID,status:$folderStatus){await dailyCopy()}
  }
  .task(id:backupID){
   while !Task.isCancelled{
    await dailyCopy()
    try? await Task.sleep(nanoseconds:300_000_000_000)
   }
  }
  .sheet(isPresented:$logs){ActivityPanel()}
  .onAppear{showDraft=v.resumeDraft() != nil}
  .alert("恢复未保存的编辑？",isPresented:$showDraft){
   Button("继续编辑"){draft=v.resumeDraft()}
   Button("丢弃",role:.destructive){v.pending=nil}
  }
  .sheet(item:$draft,onDismiss:{keyboard=false}){d in Editor(d:d)}
  .overlay(alignment:.bottom){
   if copied || !v.message.isEmpty || !v.online{
    Text(copied ? "已复制":(!v.message.isEmpty ? v.message:"离线只读")).font(.footnote.bold()).padding(.horizontal,18).padding(.vertical,10).background(.regularMaterial,in:Capsule()).padding(.bottom,66).allowsHitTesting(false)
   }
  }
  .simultaneousGesture(DragGesture(minimumDistance:0).onChanged{_ in v.lastAction=Vault.now},including:tab==2 ? .subviews:.all)
  .onChange(of:query){_ in v.lastAction=Vault.now}
  .onChange(of:label){_ in v.lastAction=Vault.now}
  .task(id:v.message){
   let value=v.message
   if !value.isEmpty && v.online{
    try? await Task.sleep(nanoseconds:3_500_000_000)
    if !Task.isCancelled && v.message==value{v.message=""}
   }
  }
  .task{
   while !Task.isCancelled {
    try? await Task.sleep(nanoseconds:1_000_000_000)
    if Task.isCancelled{return}
    if v.expired{v.lock();return}
   }
  }
  .task{while !Task.isCancelled{
   try? await Task.sleep(nanoseconds:12_000_000_000)
   if Task.isCancelled{return}

   if draft==nil && !groupManager && !organize && !dav && !review && !bin && !naming && !purge && !v.busy && !v.needsCode && !v.conflict{v.refreshVault()}
  }}
 }
}
extension Dictionary where Key==String,Value==Any{var identity:String{str("uid")}}
let names=["platform":"平台","name":"名称","user":"账号","pass":"密码","link":"网址","group":"分类","totp":"验证码密钥","note":"备注","expires":"到期时间","tags":"标签","state":"状态"]
struct FillDiagnostics:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 var body:some View{
  NavigationStack{
   List{
    Section("安装状态"){
     Label(v.hasProvider ? "已检测到填充扩展":"未检测到填充扩展",systemImage:v.hasProvider ? "checkmark.circle":"exclamationmark.triangle")
     if !v.hasProvider{
      Text("请安装文件名带 AutoFill 的版本。若已经安装，请检查侧载工具是否删除了扩展。").font(.subheadline)
     }else if v.sharedURL==nil{
      Text("主程序无法访问共享组。请核对主程序与扩展的描述文件，确保它们都授权了 group.cn.mimaji.personal。").font(.subheadline)
     }else{
      Label("主程序可访问共享组",systemImage:"checkmark.circle")
      Toggle("共享加密副本",isOn:Binding(get:{v.sharing},set:{on in if on{v.share()}else{v.stopSharing()}}))
      if !v.message.isEmpty{Text(v.message).font(.footnote)}
     }
    }
    Section("在 iPhone 上启用"){
     Text("在系统设置中搜索“自动填充”，选择密码集。如果列表中没有密码集，请检查主程序和扩展的自动填充签名权限。")
     Text("打开共享并同步后，在支持的登录表单选择密码集，确认网站后输入主密码。仅匹配网址栏中相同的 HTTPS 主机和端口。")
    }.font(.subheadline)
    Section{Text("无法使用扩展时，可在密码集里复制账号和密码，再返回登录页面粘贴。").font(.footnote).foregroundColor(muted)}
   }.navigationTitle("系统自动填充").navigationBarTitleDisplayMode(.inline)
    .toolbar{Button("完成"){close()}}
  }
 }
}
struct RecycleBin:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 @State private var confirm=false
 @State private var base=""
 func empty(){
  guard var obj=v.data,base==v.snapshot?.tag else{v.message="密码库已更新，请重新确认";return}
  obj["rows"]=v.entries.filter{!$0.deleted}
  v.perform{try await v.save(obj,base:base)}
 }
 var body:some View{
  let deleted=v.entries.filter{$0.deleted}
  NavigationStack{
   List{
    if deleted.isEmpty{Label("回收站为空",systemImage:"trash").foregroundColor(muted)}
    ForEach(deleted,id:\.identity){r in
     HStack{
      Mark(row:r)
      VStack(alignment:.leading){
       Text(v.shown ? r.caption:r.safeTitle)
       Text(v.shown ? r.str("user"):"••••••").font(.caption).foregroundColor(muted)
      }
      Spacer()
      Button("恢复"){
       var row=r;row["trash"]=0;row["changed"]=stamp()
       v.write(row,v.snapshot?.tag ?? ""){}
      }.buttonStyle(.borderless).disabled(!v.online || v.busy)
     }
    }
    if !deleted.isEmpty{
     Button("清空回收站",role:.destructive){base=v.snapshot?.tag ?? "";confirm=true}.disabled(!v.online || v.busy)
    }
    if !v.message.isEmpty{Text(v.message).font(.footnote)}
   }.navigationTitle("回收站").navigationBarTitleDisplayMode(.inline)
    .toolbar{ToolbarItem(placement:.cancellationAction){Button("返回"){close()}};ToolbarItem(placement:.confirmationAction){PrivacyControl()}}
    .confirmationDialog("永久删除回收站全部记录？",isPresented:$confirm,titleVisibility:.visible){
     Button("永久删除",role:.destructive){empty()}
     Button("取消",role:.cancel){}
    }
  }
 }
}
struct SecurityReview:View{
 @State private var edit:Draft?
 func entry(_ r:Row)->some View{
  Button{edit=Draft(row:r,tag:v.snapshot?.tag ?? "")}label:{
   HStack{
    Mark(row:r,size:36)
    VStack(alignment:.leading){
     Text(v.shown ? r.caption:r.safeTitle).foregroundColor(.primary)
     Text(v.shown ? r.str("user"):"••••••").font(.caption).foregroundColor(muted)
    }
    Spacer();Image(systemName:"pencil")
   }
  }.disabled(!v.online || v.busy)
 }
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 var body:some View{
  let rows=v.entries.filter{!$0.deleted && !$0.str("pass").isEmpty}
  let grouped=Dictionary(grouping:rows,by:{Data($0.str("pass").utf8)})
  let reused=rows.filter{(grouped[Data($0.str("pass").utf8)]?.count ?? 0)>1}
  let short=rows.filter{$0.str("pass").count<12}
  NavigationStack{
   List{
    Section{Text("仅在本机检查当前密码库。已排除回收站和没有密码的记录。").font(.subheadline).foregroundColor(muted)}
    Section("重复使用 · \(reused.count) 条"){ForEach(reused,id:\.identity){r in entry(r)}}
    Section("少于 12 个字符 · \(short.count) 条"){ForEach(short,id:\.identity){r in entry(r)}}
    if reused.isEmpty && short.isEmpty{Label("未发现重复或过短的密码",systemImage:"checkmark.circle")}
   }.navigationTitle("安全检查").navigationBarTitleDisplayMode(.inline)
    .toolbar{ToolbarItem(placement:.cancellationAction){Button("返回"){close()}};ToolbarItem(placement:.confirmationAction){PrivacyControl()}}
    .sheet(item:$edit){item in Editor(d:item)}
  }
 }
}
struct RelatedEditor:View {
 let showOriginal:Bool
 @EnvironmentObject var v:Vault
 @Binding var d:Draft
 func list(_ k:String)->[Row]{d.row[k] as? [Row] ?? []}
 func store(_ k:String,_ a:[Row]){d.row[k]=a;v.lastAction=Vault.now;v.checkpoint(d.row,tag:d.tag)}
 func managed(_ key:String,_ index:Int)->Bool{
  guard key=="fields" else{return false}
  let fields=list(key),name=fields[index].str("name")
  if name=="取码邮箱"{return true}
  return forms[d.row.str("group")]?.dropFirst(5).contains(name)==true && fields.firstIndex{$0.str("name")==name}==index
 }
 func binding(_ k:String,_ i:Int,_ field:String)->Binding<String>{
  Binding(get:{let a=list(k);return a.indices.contains(i) ? a[i].str(field):""},set:{newValue in
   var a=list(k);guard a.indices.contains(i) else{return}
   a[i][field]=newValue;store(k,a)
  })
 }
 var body:some View{
  if showOriginal{Section("原始说明"){
   let b=Binding<String>(get:{d.row.str("legacyRaw")},set:{d.row["legacyRaw"]=$0;v.checkpoint(d.row,tag:d.tag)})
   if v.shown{TextField("未填写",text:b,axis:.vertical)}else{SecureField("未填写",text:b)}
  }}
  ForEach(["fields","refs"],id:\.self){k in
   Section(k=="fields" ? "自定义字段":"关联信息"){
    ForEach(list(k).indices,id:\.self){i in
     if !managed(k,i){
      VStack(alignment:.leading){
       HStack{
        TextField("字段名称",text:binding(k,i,"name"))
        Button(role:.destructive){var a=list(k);if a.indices.contains(i){a.remove(at:i);store(k,a)}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)
       }
       if v.shown{TextField("字段内容",text:binding(k,i,"value"),axis:.vertical)}
       else{SecureField("字段内容",text:binding(k,i,"value"))}
      }
     }
    }
    Button("添加字段"){store(k,list(k)+[["name":"","value":"","secret":true]])}
   }
  }
 }
}
private func validGroup(_ value:String)->Bool{
 !["全部","收藏","回收站"].contains(value) && value.unicodeScalars.count<=64 &&
 value.unicodeScalars.allSatisfy{$0.value>=32 && !(127...159).contains($0.value)}
}
private struct GroupManager:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 let didChange:()->Void
 @State private var source=""
 @State private var name=""
 @State private var base=""
 @State private var confirm=false
 var target:String{name.trimmingCharacters(in:.whitespacesAndNewlines)}
 var invalid:Bool{
  source==target || !validGroup(target) || (source.isEmpty && v.groupNames.contains(target))
 }
 var action:String{
  if source.isEmpty{return "新增分组"}
  if target.isEmpty{return "移除分组"}
  return v.groupNames.contains(target) ? "合并分组":"重命名"
 }
 func apply(){
  guard !invalid,v.online,var obj=v.data,base==v.snapshot?.tag else{v.message="数据已更新，请重新打开分组管理";return}
  var names=Set(v.savedGroups)
  names.remove(source)
  if !target.isEmpty{names.insert(target)}
  obj["savedGroups"]=names.sorted()
  if !source.isEmpty{
   var rows=v.entries
   for i in rows.indices where rows[i].str("group")==source{
    rows[i]["group"]=target
    rows[i]["changed"]=stamp()
   }
   obj["rows"]=rows
  }
  let tag=base
  v.perform{try await v.save(obj,base:tag);didChange();close()}
 }
 @State private var editing=false
 @State private var removing=false
 @State private var query=""
 @FocusState private var focused:Bool
 private var groups:[String]{v.groupNames.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}}
 private func edit(_ group:String){
  source=group;name=group;base=v.snapshot?.tag ?? "";editing=true
 }
 private var editor:some View{
  VStack(alignment:.leading,spacing:18){
   HStack(spacing:12){
    SymbolTile(name:source.isEmpty ? "folder.badge.plus":categorySymbol(source),color:.indigo)
    VStack(alignment:.leading,spacing:3){
     Text(source.isEmpty ? "新建分组":source).font(.headline).lineLimit(1)
     Text(source.isEmpty ? "为相关记录取一个好记的名字":"修改名称不会删除记录").font(.caption).foregroundStyle(.secondary)
    }
   }
   VStack(alignment:.leading,spacing:10){
    TextField("例如：工作、家庭、旅行",text:$name).focused($focused).autocorrectionDisabled()
     .padding(15).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:14))
     .onChange(of:name){_ in v.lastAction=Vault.now}
    HStack{
     if !validGroup(target){Text("请避开系统名称和控制字符").foregroundColor(.red)}
     else if !target.isEmpty && source != target && v.groupNames.contains(target){
      Text(source.isEmpty ? "已有同名分组":"同名分组将合并，记录全部保留").foregroundColor(.orange)
     }
     Spacer()
     Text("\(target.unicodeScalars.count) / 64").monospacedDigit()
    }.font(.caption).foregroundStyle(.secondary)
   }
   Button{
    focused=false
    if source.isEmpty{apply()}else{confirm=true}
   }label:{Text(target.isEmpty && !source.isEmpty ? "保存名称":action).frame(maxWidth:.infinity).frame(height:34)}
    .buttonStyle(.borderedProminent).disabled(target.isEmpty || invalid || !v.online || v.busy)
   if !source.isEmpty{
    Button(role:.destructive){focused=false;removing=true}label:{Label("移除分组",systemImage:"trash").frame(maxWidth:.infinity,minHeight:44)}
     .disabled(!v.online || v.busy)
   }
   if !v.message.isEmpty{Text(v.message).font(.footnote)}
   Spacer()
  }.padding(20).background(Color(uiColor:.systemGroupedBackground))
   .navigationTitle(source.isEmpty ? "新增分组":"编辑分组").navigationBarTitleDisplayMode(.inline)
   .onAppear{focused=true}
   .confirmationDialog(action+" · 涉及 "+String(affected)+" 条记录（含回收站）",isPresented:$confirm,titleVisibility:.visible){
    Button(action){apply()}
   }
   .confirmationDialog("移除「"+source+"」？",isPresented:$removing,titleVisibility:.visible){
    Button("仅移除分组",role:.destructive){name="";apply()}
   }message:{Text("保留全部 "+String(affected)+" 条记录（含回收站），将它们移至未分组。")}
 }
 private var affected:Int{v.entries.filter{$0.str("group")==source}.count}
 private var writable:Bool{v.online && !v.busy}
 var body:some View{
  let counts=Dictionary(grouping:v.entries,by:{$0.str("group")})
  NavigationStack{
   ScrollView{
    VStack(alignment:.leading,spacing:16){
     HStack(spacing:14){
      Image(systemName:"folder.fill").font(.title2).foregroundColor(.indigo).frame(width:48,height:48).background(Color.indigo.opacity(0.1),in:RoundedRectangle(cornerRadius:15))
      VStack(alignment:.leading,spacing:4){
       Text("\(v.groupNames.count) 个分组").font(.title3.bold())
       Text("\(counts[""]?.count ?? 0) 条未分组 · 含回收站").font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      Button{edit("")}label:{Label("新增",systemImage:"plus").font(.subheadline.bold()).padding(.vertical,4)}
       .buttonStyle(.borderedProminent).disabled(!writable)
     }.padding(16).panel()
     if !v.online{
      Button{v.perform{try await v.load()}}label:{Label("只读中 · 点此重新同步",systemImage:"arrow.clockwise")}.disabled(v.busy)
      if !v.syncProblem.isEmpty{Text(v.syncProblem).font(.caption).foregroundStyle(.secondary)}
     }
     if v.groupNames.count>5{
      HStack{Image(systemName:"magnifyingglass");TextField("搜索分组",text:$query).autocorrectionDisabled()}.padding(12).panel()
     }
     if groups.isEmpty{
      VStack(spacing:12){
       Image(systemName:"folder.badge.plus").font(.system(size:38)).foregroundStyle(.indigo)
       Text(query.isEmpty ? "还没有分组":"未找到分组").font(.headline)
       Text(query.isEmpty ? "新建分组后，可在编辑记录时选择分组。":"试试其他关键词").font(.subheadline).foregroundStyle(.secondary)
      }.frame(maxWidth:.infinity).padding(.vertical,36).panel()
     }else{
      VStack(spacing:0){
       ForEach(groups,id:\.self){group in
        if group != groups.first{Divider().padding(.leading,48)}
        Button{edit(group)}label:{
         HStack(spacing:14){
          SymbolTile(name:categorySymbol(group),color:.indigo)
          Text(group).foregroundColor(.primary).lineLimit(2)
          Spacer()
          Text("\(counts[group]?.count ?? 0) 条").font(.subheadline).foregroundStyle(.secondary)
          Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
         }.frame(minHeight:62).contentShape(Rectangle())
        }.disabled(!writable)
       }
      }.padding(.horizontal,16).panel()
      Text("点按分组可重命名、合并或移除。").font(.footnote).foregroundStyle(.secondary)
     }
    }.padding(18)
   }.background(Color(uiColor:.systemGroupedBackground)).navigationTitle("分组管理").navigationBarTitleDisplayMode(.inline)
    .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){close()}.disabled(v.busy)}}
    .navigationDestination(isPresented:$editing){editor}
  }
 }
}
private func categorySymbol(_ g:String)->String{
 switch g{
 case "全部":return "square.grid.2x2.fill"
 case "收藏":return "star.fill"
 case "回收站":return "trash"
 case "银行账户":return "building.columns.fill"
 case "登录账号":return "key.fill"
 case "API":return "server.rack"
 case "邮箱":return "envelope.fill"
 case "证件":return "person.text.rectangle.fill"
 case "无线网络":return "wifi"
 default:return "square.stack.3d.up.fill"
 }
}
private let categories=["登录账号", "银行账户", "API", "邮箱", "证件", "无线网络"]
private let forms:[String:[String]]=[
"登录账号":["账号", "平台", "账号", "密码", "网址"],
"银行账户":["银行账户", "银行名称", "网银用户名", "网银登录密码", "网银网址", "持卡人", "银行卡号 / 账号", "开户行", "预留手机号"],
"API":["API", "服务名称", "项目 / 应用", "登录密码", "接口地址", "Key ID", "API Key", "Secret", "权限范围"],
"邮箱":["邮箱", "邮箱服务商", "邮箱地址", "邮箱密码", "登录网址", "应用专用密码", "恢复邮箱", "IMAP 服务器", "SMTP 服务器"],
"证件":["证件", "证件类型", "持有人", "查询密码", "查询网址", "证件号码", "签发机关", "签发日期", "有效期至"],
"无线网络":["无线网络", "网络名称 / SSID", "管理账号", "Wi-Fi 密码", "管理地址", "加密方式", "安装位置"]
]
private func captionFor(_ key:String,_ row:Row)->String{
 if let i=["platform","user","pass","link"].firstIndex(of:key),let form=forms[row.str("group")]{return form[i+1]}
 return names[key] ?? key
}
private struct CategoryFields:View{
 @EnvironmentObject var v:Vault
 @Binding var d:Draft
 @State private var creating=false
 @State private var custom=""
 var mainKeys:[String]{
  if category=="证件"{return ["platform","user"]}
  if category=="API"{return ["platform","user","link"]}
  return ["platform","user","pass","link"]
 }
 @State private var expanded=false
 @Environment(\.accessibilityReduceMotion) private var reduceMotion
 func badge(_ g:String,_ small:Bool)->some View{
  let colors:[Color]=[.blue,.teal,.purple,.orange,.pink,.cyan,.indigo]
  let i=categories.firstIndex(of:g) ?? 6
  return Image(systemName:categorySymbol(g)).font(.system(size:small ? 15:19,weight:.medium)).foregroundColor(colors[i]).frame(width:small ? 28:40,height:small ? 28:40).background(colors[i].opacity(0.13),in:RoundedRectangle(cornerRadius:11))
 }
 var options:some View{
  let others=v.groupNames.filter{!categories.contains($0)}
  return VStack(spacing:6){
   LazyVGrid(columns:[GridItem(.adaptive(minimum:128),spacing:8)],spacing:8){
    ForEach(categories+others.sorted(),id:\.self){g in
     let selected=g==category
     Button{choose(g)}label:{
      HStack(spacing:6){
       badge(g,true)
       Text(g).font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.84)
       Spacer(minLength:0)
       if selected{Image(systemName:"checkmark").font(.caption.bold()).foregroundColor(blue)}
      }.padding(.horizontal,8).frame(minHeight:52)
       .background(selected ? blue.opacity(0.10):Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:14))
       .overlay(RoundedRectangle(cornerRadius:14).stroke(selected ? blue:Color.clear))
     }.buttonStyle(.plain)
    }
   }
   HStack{
    Button{custom="";creating=true}label:{Label("自定义分类",systemImage:"plus")}
    Spacer()
    Button("移出分类"){choose("")}.foregroundColor(.secondary)
   }.font(.subheadline).buttonStyle(.borderless).frame(minHeight:44)
  }
 }
 var basic:some View{
    Section("基本信息"){ForEach(mainKeys,id:\.self){k in
     let text=Binding<String>(get:{d.row.str(k)},set:{value in d.row[k]=value;if k=="link"{d.row["linkCleared"]=value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty};v.lastAction=Vault.now;v.checkpoint(d.row,tag:d.tag)})
     VStack(alignment:.leading){Text(captionFor(k,d.row)).font(.caption).foregroundStyle(.secondary)
      if k != "platform" && k != "group" && !v.shown{SecureField("未填写",text:text).id(k)}
      else{TextField("未填写",text:text,axis:.vertical).id(k).textContentType(UITextContentType(rawValue:"")).textInputAutocapitalization(.never).autocorrectionDisabled()}
     }
    }
    if mainKeys.contains("pass"){Button("生成随机密码"){d.row["pass"]=randomPass(20);v.checkpoint(d.row,tag:d.tag)}}
    }
 }
 var category:String{d.row.str("group")}
 func choose(_ value:String){
  withAnimation(reduceMotion ? nil:.easeOut(duration:0.14)){expanded=false}
  guard value != category else{return}
  d.row["group"]=value
  v.checkpoint(d.row,tag:d.tag)
 }
 func binding(_ name:String)->Binding<String>{
  Binding(get:{(d.row["fields"] as? [Row])?.first{$0.str("name")==name}?.str("value") ?? ""},set:{value in
   var fields=d.row["fields"] as? [Row] ?? []
   if let i=fields.firstIndex(where:{$0.str("name")==name}){fields[i]["value"]=value;fields[i]["secret"]=true}
   else if !value.isEmpty{fields.append(["name":name,"value":value,"secret":true])}
   d.row["fields"]=fields
   v.lastAction=Vault.now
   v.checkpoint(d.row,tag:d.tag)
  })
 }
 var body:some View{
  Section{
   Button{
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)
    withAnimation(reduceMotion ? nil:.easeOut(duration:0.16)){expanded.toggle()}
   }label:{
    HStack(spacing:12){
     badge(category,false)
     VStack(alignment:.leading,spacing:3){
      Text("分类").font(.caption).foregroundStyle(.secondary)
      Text(category.isEmpty ? "选择分类":category).font(.headline).lineLimit(1)
     }
     Spacer()
     Image(systemName:"chevron.down").font(.subheadline.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 180:0))
    }.contentShape(Rectangle()).padding(.vertical,4)
   }.buttonStyle(.plain)
   Group{if expanded{options}}
   .alert("自定义分类",isPresented:$creating){
    TextField("分类名称",text:$custom)
    Button("取消",role:.cancel){}
    Button("确定"){choose(custom.trimmingCharacters(in:.whitespacesAndNewlines))}.disabled(custom.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
   }
  }
  basic
  if let form=forms[category],form.count>5{
   Section(category+"信息"){
    ForEach(Array(form.dropFirst(5)),id:\.self){name in
     VStack(alignment:.leading){
      Text(name).font(.caption).foregroundStyle(.secondary)
      if v.shown{TextField("未填写",text:binding(name),axis:.vertical).textInputAutocapitalization(.never).autocorrectionDisabled()}
      else{SecureField("未填写",text:binding(name))}
     }
    }
   }
  }
 }
}
struct Editor:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 @State private var discard=false
 @State var d:Draft
 @State private var more=false
 @State private var showOriginal=false
 var body:some View{
  NavigationStack{
   Form{
    Section{HStack{Spacer();Mark(row:d.row,size:62);Spacer()}}.listRowBackground(Color.clear)
    CategoryFields(d:$d)
    Section{
     DisclosureGroup("更多信息",isExpanded:$more){

     VStack(alignment:.leading){
      Text("取码邮箱").font(.caption).foregroundColor(muted)
      let binding=Binding<String>(get:{d.row.mailbox},set:{d.row.mailbox=$0;v.lastAction=Vault.now;v.checkpoint(d.row,tag:d.tag)})
      if v.shown{TextField("邮箱地址",text:binding).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()}
      else{SecureField("邮箱地址",text:binding)}
     }
    let optionalKeys=d.row.str("group")=="证件" ? ["pass","link"] : (d.row.str("group")=="API" ? ["pass"]:[])
    ForEach(optionalKeys+["totp","note","tags","expires","name"],id:\.self){k in
     let text=Binding<String>(get:{d.row.str(k)},set:{value in d.row[k]=value;if k=="link"{d.row["linkCleared"]=value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty};v.lastAction=Vault.now;v.checkpoint(d.row,tag:d.tag)})
     VStack(alignment:.leading,spacing:4){
      Text(captionFor(k,d.row)).font(.caption).foregroundColor(muted)
      if k != "group" && !v.shown{SecureField("未填写",text:text)}
      else{TextField("未填写",text:text,axis:.vertical).id(k).textContentType(UITextContentType(rawValue:"")).textInputAutocapitalization(.never).autocorrectionDisabled()}
     }
    }

    }
    }
    if more{RelatedEditor(showOriginal:showOriginal,d:$d)}
    if !v.message.isEmpty{Text(v.message).foregroundColor(.red)}
    if !v.online{Button("重新连接"){v.perform{try await v.load()}}}
    if v.online,let latest=v.snapshot?.tag,latest != d.tag{
     Section("其他设备已更新。保留原记录并另存当前编辑。"){
      Button("转为新副本"){
       var copy=d.row
       copy["uid"]=UUID().uuidString
       copy["name"]=copy.str("name")+"（副本）"
       d=Draft(row:copy,tag:latest)
       v.checkpoint(copy,tag:latest)
       v.message="正在编辑副本，请确认后保存"
      }
     }
    }
   }.onAppear{if !d.row.str("legacyRaw").isEmpty{showOriginal=true}}.disabled(v.busy).scrollContentBackground(.hidden).background(Sky()).navigationTitle(v.entries.contains{$0.identity==d.row.identity} ? "编辑记录":"新建记录").navigationBarTitleDisplayMode(.inline).toolbar{
    ToolbarItem(placement:.cancellationAction){Button("取消"){if v.pending != nil{discard=true}else{close()}}.disabled(v.busy)}
    ToolbarItemGroup(placement:.confirmationAction){PrivacyControl();Button("保存"){
     var row=d.row;row["changed"]=stamp()
     let group=row.str("group").trimmingCharacters(in:.whitespacesAndNewlines)
     if !validGroup(group) && group != v.entries.first(where:{$0.identity==row.identity})?.str("group"){v.message="分类名最多 64 个字符，不能使用系统名称或控制字符";return}
     row["group"]=group
     for k in ["fields","refs"]{
      row[k]=(row[k] as? [Row] ?? []).filter{field in
       !field.str("value").isEmpty || !field.str("name").isEmpty || field.keys.contains{!["name","value","secret"].contains($0)}
      }
     }
     if !row.str("totp").isEmpty && row.str("totp") != (v.entries.first{$0.identity==row.identity}?.str("totp") ?? ""){
      guard let config=CodeView.config(row.str("totp")),config.bytes.count>=5 else{v.message="请输入有效的 Base32 密钥或 otpauth:// 链接";return}
      if v.entries.contains(where:{!$0.deleted && $0.identity != row.identity && CodeView.config($0.str("totp"))==config}){v.message="此口令已保存，请在验证码页查看";return}
     }
     if let old=v.entries.first(where:{$0.identity==row.identity})?.str("pass"),!old.isEmpty,old != row.str("pass"){
      let previous=row["history"] as? [Row] ?? []
      let history=[["name":"历史密码","value":old,"secret":true] as Row]+previous
      row["history"]=previous.count>5 ? history:Array(history.prefix(5))
     }
     v.write(row,d.tag){v.pending=nil;close()}
    }.disabled(v.busy || !v.online || d.tag != v.snapshot?.tag || d.row.title=="未命名")}
   }
  }.confirmationDialog("放弃尚未保存的修改？",isPresented:$discard,titleVisibility:.visible){
   Button("放弃修改",role:.destructive){v.pending=nil;close()}
   Button("继续编辑",role:.cancel){}
  }.interactiveDismissDisabled().simultaneousGesture(DragGesture(minimumDistance:0).onChanged{_ in v.lastAction=Vault.now})
 }
}





extension Dictionary where Key==String,Value==Any{
 var mailbox:String{
  get{(self["fields"] as? [Row])?.first{$0.str("name")=="取码邮箱"}?.str("value") ?? ""}
  set{
   var items=(self["fields"] as? [Row] ?? []).filter{$0.str("name") != "取码邮箱"}
   if !newValue.isEmpty{items.append(["name":"取码邮箱","value":newValue,"secret":false])}
   self["fields"]=items
  }
 }
}
struct ActivityPanel:View {
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var dismiss
 @State private var lines=[String]()
 @State private var failure=""
 @State private var loading=false
 private func reload() async{
  guard !loading else{return}
  guard let grant=v.data?["mailGrant"] as? String,grant.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil else{
   lines=[];failure="当前密码库没有收件授权。需要收件时，请在网页端「设置 → 邮件访问保护」完成配对，再同步密码库。";return
  }
  loading=true;defer{loading=false}
  do{
   let (bytes,_)=try await v.send("/api/inbox/log")
   lines=try JSONDecoder().decode([String].self,from:bytes)
   failure=""
  }catch{if !Task.isCancelled{failure=v.explain(error)}}
 }
 var body:some View{
  NavigationStack{
   List{
    Section("密码库同步"){
     Label(v.reconnecting ? "正在重新连接" : (v.online ? "已连接":"离线只读"),systemImage:v.online ? "checkmark.circle.fill":"icloud.slash")
     if let date=v.lastSync{Text("上次成功 · "+date.formatted(date:.abbreviated,time:.standard)).font(.footnote).foregroundStyle(.secondary)}
     if !v.online && !v.syncProblem.isEmpty{Text(v.syncProblem).font(.footnote)}
     if !v.online{Button("重新同步"){v.refreshVault(manual:true)}.disabled(v.busy)}
    }
    Section("NAS 收件 · 北京时间"){
     if loading{ProgressView("读取收件日志…")}
     if !failure.isEmpty{
      Text(failure).font(.subheadline)
      if !lines.isEmpty{Text("下方为上次读取的结果").font(.caption)}
      Button("重试收件日志"){Task{await reload()}}.disabled(loading)
     }else if !loading && lines.isEmpty{Text("暂无收件日志")}
     ForEach(lines.indices,id:\.self){i in Text(lines[i]).font(.subheadline)}
    }
    Section("本机活动"){ForEach(v.events.indices,id:\.self){i in Text(v.events[i]).font(.subheadline)}}
   }.refreshable{await reload()}.onChange(of:v.data?["mailGrant"] as? String){_ in Task{await reload()}}.navigationTitle("活动日志").navigationBarTitleDisplayMode(.inline).toolbar{Button("完成"){dismiss()}}
  }.task{await reload()}
 }
}
struct QuickToken:View{
 @EnvironmentObject var v:Vault
 let copy:(String)->Void
 let open:(String)->Void
 @State private var seed=""
 @State private var title=""
 @State private var checked=""
 @State private var error=""
 @FocusState private var focus:Bool
 func verify(){
  focus=false
  let key=seed.trimmingCharacters(in:.whitespacesAndNewlines)
  if (CodeView.config(key)?.bytes.count ?? 0)<5{error="请输入 Base32 密钥或 otpauth:// 链接";checked="";return}
  checked=key;error=""
 }
 var body:some View{
  VStack(alignment:.leading,spacing:14){
   Label("动态口令查询",systemImage:"key.fill").font(.headline)
   SecureField("输入密钥或 otpauth:// 链接",text:$seed).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus).submitLabel(.search).onSubmit(verify).padding(.horizontal,14).frame(height:52).background(Color.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:15)).onChange(of:seed){_ in checked="";error=""}
   if !error.isEmpty{Text(error).font(.footnote).foregroundStyle(.orange)}
   if checked.isEmpty{
    Button(action:verify){Text("查询动态口令").font(.headline).frame(maxWidth:.infinity,minHeight:50).foregroundStyle(.white).background(LinearGradient(colors:[Color.blue,Color.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:16))}.disabled(seed.isEmpty)
   }else{
    CodeTile(row:["totp":checked],copy:copy)
    TextField("记录名称",text:$title).padding(.horizontal,14).frame(height:50).background(Color.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
    HStack{
     Button("清空"){seed="";title="";checked=""}.frame(minWidth:68,minHeight:48)
     Button{
      let key=checked
      if let existing=v.entries.first(where:{!$0.deleted && CodeView.config($0.str("totp"))==CodeView.config(key)}){
       v.message="此口令已保存，已打开已有记录";open(existing.identity);return
      }
      var row=fresh();row["platform"]=title.trimmingCharacters(in:.whitespacesAndNewlines);row["totp"]=key;row["changed"]=stamp()
      v.write(row,v.snapshot?.tag ?? ""){seed="";checked="";title="";v.message="动态口令已保存"}
     }label:{Label("新增并保存",systemImage:"plus").frame(maxWidth:.infinity,minHeight:44)}.buttonStyle(.borderedProminent).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !v.online || v.busy)
    }
   }
  }.padding(18).panel()
 }
}
struct MailButton:View{
 let address:String
 @State private var active=false
 var body:some View{
  Button{active=true}label:{Label(address.isEmpty ? "邮箱收码":"获取邮件验证码",systemImage:"envelope").frame(maxWidth:.infinity,minHeight:42)}
   .sheet(isPresented:$active){NavigationStack{ScrollView{MailPanel(address:address,input:address,query:address).padding()}.navigationTitle("邮箱取码").navigationBarTitleDisplayMode(.inline).toolbar{Button("关闭"){active=false}}}}
 }
}
struct MailPanel:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var close
 let address:String
 @State var input:String
 @State var query:String
 @State private var messages:[Row]=[]
 @State private var configured=true
 @State private var removing=""
 @State private var filterMail=""
 @State private var term=""
 @State private var selecting=false
 @State private var picks=Set<String>()
 @State private var deleting=""
 var allMail:Bool{address.isEmpty}
 @State private var revision=""
 @State private var next=""
 @State private var loadingMore=false
 @State private var lastSuccess=""
 @State private var status=""
 @State private var retry=0
 @State private var detail=""
 @State private var bodyText=""
 @FocusState private var typing:Bool
 func fetch(_ id:String?=nil)async throws->Row{
  var q=URLComponents()
  q.queryItems=[URLQueryItem(name:"e",value:query)]
  if let id=id{q.queryItems?.append(URLQueryItem(name:"id",value:id))}
  let encoded=(q.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B")
  let token=loadingMore ? "&before="+next : "&since="+revision
  let path=allMail ? "/api/inbox"+(id.map{"/detail?id="+$0} ?? "?limit=30"+token) : "/api/mailcode"+(id==nil ? "":"/detail")+"?"+encoded
  let searching=allMail && id==nil && !term.isEmpty
  let (data,_)=try await v.send(searching ? "/api/inbox/search?limit=30"+token:path,body:searching ? Data(term.utf8):nil)
  try Task.checkCancellation()
  guard let obj=try JSONSerialization.jsonObject(with:data) as? Row,obj["ok"] as? Bool != false else{throw Issue("邮件服务不可用")}
  return obj
 }
 func search(){
  guard !input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
  typing=false
  query=input.trimmingCharacters(in:.whitespacesAndNewlines)
  messages=[];detail="";status="正在查询…";retry+=1
 }
 func poll()async{
  var wait=5
  while !Task.isCancelled{
   let more=loadingMore
   do{
    let obj=try await fetch()
    guard let rows=(obj["items"] ?? obj["mails"]) as? [Row] else{throw Issue("邮件列表格式异常")}
    if allMail{
     configured=obj["configured"] as? Bool ?? false
     if more || obj["delta"] as? Bool == true{
      let deleted=Set(obj["removed"] as? [Int64] ?? [])
      var ids=Set<Int64>()
      messages=(rows+messages).filter{ r in
       guard let n=(r["id"] as? NSNumber)?.int64Value else{return false}
       return !deleted.contains(n) && ids.insert(n).inserted
      }.sorted{(($0["id"] as? NSNumber)?.int64Value ?? 0) > (($1["id"] as? NSNumber)?.int64Value ?? 0)}
     }else{messages=rows}
     if !more{revision=obj.str("revision")}
     if more || obj["delta"] as? Bool != true{next=obj.str("next")}
     loadingMore=false
    }else{messages=rows}
    if allMail{picks.formIntersection(messages.map{String(describing:$0["id"] ?? "")})}
    let offline=obj["offline"] as? Bool == true
    if !offline{lastSuccess=Date().formatted(date:.omitted,time:.standard)}
    let total=(obj["total"] as? Int) ?? messages.count
    status = !configured ? "等待接入域名收件服务" : (offline ? "NAS 收件中断 · 自动重试" : "共 \(total) 封 · 已更新 "+lastSuccess)
    wait=5
   }catch{
    if Task.isCancelled{return}
    status="连接中断 · \(wait) 秒后重试"+(lastSuccess.isEmpty ? "":" · 上次 "+lastSuccess)
   }
   do{try await Task.sleep(nanoseconds:UInt64(wait)*1_000_000_000)}catch{return}
   if status.hasPrefix("连接中断"){wait=min(wait*2,60)}
  }
 }
 @ViewBuilder func message(_ row:Row)->some View{
  let code=(row["code"] as? NSNumber)?.stringValue ?? row.str("code")
  let id=String(describing:row["id"] ?? "")
  VStack(alignment:.leading,spacing:8){
   if selecting{Button{if picks.contains(id){picks.remove(id)}else if picks.count<200{picks.insert(id)}}label:{Label(picks.contains(id) ? "已选":"选择",systemImage:picks.contains(id) ? "checkmark.circle.fill":"circle").frame(minHeight:36)}}
   if !code.isEmpty{
    HStack{
     Text(v.shown ? code:"••••••").font(.system(size:30,weight:.bold,design:.rounded).monospacedDigit()).tracking(2).foregroundStyle(Color.accentColor).minimumScaleFactor(0.65).lineLimit(1)
     Spacer()
     Button("复制"){UIPasteboard.general.setItems([["public.utf8-plain-text":code]],options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(45)]);status="验证码已复制"}.buttonStyle(.bordered).buttonBorderShape(.capsule)
    }
   }else{Text("未识别到验证码").foregroundStyle(.secondary)}
   if v.shown{
    if allMail{Text("收件人  "+row.str("to")).font(.subheadline).foregroundStyle(.secondary)}
    Text(row.str("subject")).font(.headline).lineLimit(2).truncationMode(.tail)
    Text(row.str("from").isEmpty ? row.str("sender"):row.str("from")).font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
    Text(row.str("date").isEmpty ? row.str("time"):row.str("date")).font(.caption).foregroundStyle(.secondary)
    if !id.isEmpty{
     HStack{Button(detail==id ? "收起":"查看详情"){bodyText="读取中…";detail=detail==id ? "":id}.buttonStyle(.borderless)
     Spacer();if allMail{Button("删除邮件",role:.destructive){removing=id}.frame(minHeight:44)}}
     if detail==id{Text(bodyText).font(.callout)}
    }
   }
  }.padding(.vertical,6)
 }
 func applyTerm(){
  term=filterMail.trimmingCharacters(in:.whitespacesAndNewlines)
  detail="";revision="";next="";loadingMore=false;messages=[];picks.removeAll();retry+=1
 }
 var mailTools:some View{
  VStack(spacing:10){
   HStack{
    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
    Group{
     if v.shown{TextField("收件人、发件人、主题或验证码",text:$filterMail)}
     else{SecureField("收件人、发件人、主题或验证码",text:$filterMail)}
    }.autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.search).onSubmit(applyTerm)
    if !filterMail.isEmpty || !term.isEmpty{Button{filterMail="";applyTerm()}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}}
    Button("搜索",action:applyTerm).frame(minHeight:42)
   }.padding(.horizontal,12).panel()
   HStack{
    if selecting{
     Button(messages.count>200 ? "选前 200 封":"全选已加载"){picks=Set(messages.prefix(200).map{String(describing:$0["id"] ?? "")})}
     Spacer()
     Button("删除 "+String(picks.count),role:.destructive){removing=picks.sorted().joined(separator:",")}.disabled(picks.isEmpty)
    }else{Text("NAS 归档保留 7 天").font(.footnote).foregroundStyle(.secondary);Spacer()}
    Button(selecting ? "取消":"选择"){selecting.toggle();picks.removeAll()}.frame(minHeight:40)
   }.padding(.horizontal,6)
  }
 }
 var addresses:[String]{Array(Set(v.entries.filter{!$0.deleted}.map{$0.mailbox}.filter{!$0.isEmpty})).sorted()}
 var compose:some View{
  VStack(alignment:.leading,spacing:14){
   HStack{
    Image(systemName:"envelope.fill").foregroundStyle(.blue)
    Text(query.isEmpty ? "收件邮箱":(v.shown ? query:"••••••")).font(.headline).lineLimit(1).truncationMode(.middle)
    Spacer()
    if !query.isEmpty{Button{input=query;search()}label:{Image(systemName:"arrow.clockwise").frame(width:36,height:32)}.accessibilityLabel("刷新")}
   }
   HStack(spacing:10){
    HStack{
     Group{
      if v.shown{TextField("邮箱前缀或完整地址",text:$input)}
      else{SecureField("邮箱地址",text:$input)}
     }.keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing).submitLabel(.search).onSubmit(search)
     if !input.isEmpty{Button{input="";query="";messages=[];detail="";retry+=1;status="";typing=true}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.tertiary)}.accessibilityLabel("清空")}
    }.padding(.horizontal,12).frame(height:48).background(.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:15))
    Button(action:search){Text("查询").font(.headline).frame(width:68,height:48).foregroundStyle(.white).background(LinearGradient(colors:[Color.blue,Color.indigo],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:15))}.disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
   }
   if v.shown && !addresses.isEmpty{
    ScrollView(.horizontal,showsIndicators:false){HStack{ForEach(addresses,id:\.self){a in Button(a){input=a;search()}.font(.caption).buttonStyle(.bordered).buttonBorderShape(.capsule)}}}
   }
   Text(status.isEmpty ? "查询后每 5 秒检查一次新邮件":status).font(.footnote).foregroundStyle(.secondary)
  }.padding(16).panel()
 }
 var body:some View{
  VStack(alignment:.leading,spacing:16){
   if address.isEmpty{
    HStack{
     VStack(alignment:.leading,spacing:7){Label("全部收件地址",systemImage:"tray.full.fill").font(.headline);Text(status.isEmpty ? "正在同步…":status).font(.footnote).foregroundStyle(.secondary)}
     Spacer()
     Button{loadingMore=false;retry+=1}label:{Label("刷新",systemImage:"arrow.clockwise").frame(minWidth:76,minHeight:40)}.buttonStyle(.bordered)
    }.padding(16).panel()
    mailTools
   }else{compose}
   Text("收件箱").font(.headline).padding(.leading,5)
   if messages.isEmpty{
    VStack(spacing:12){
     Image(systemName:"tray.fill").font(.system(size:32)).foregroundStyle(.blue.gradient).frame(width:72,height:72).background(.blue.opacity(0.09),in:Circle())
     Text(query.isEmpty ? "查看邮件验证码":"暂无邮件").font(.headline)
     Text(configured ? "收到新邮件后会显示在这里":"请在 NAS 配置域名收件服务").font(.subheadline).foregroundStyle(.secondary)
    }.frame(maxWidth:.infinity).padding(.vertical,44).panel()
   }
   LazyVStack(spacing:12){
    ForEach(messages.indices,id:\.self){i in message(messages[i]).frame(maxWidth:.infinity,alignment:.leading).padding(16).panel()}
   }
   if allMail && !next.isEmpty{Button(loadingMore ? "加载中…":"加载更多"){loadingMore=true;retry+=1}.disabled(loadingMore).frame(minHeight:44)}
  }.confirmationDialog("从 NAS 删除 "+String(removing.split(separator:",").count)+" 封邮件？原邮箱不受影响。",isPresented:Binding(get:{!removing.isEmpty},set:{if !$0{removing=""}}),titleVisibility:.visible,presenting:removing.isEmpty ? nil:removing){ id in
   Button("删除邮件",role:.destructive){deleting=id}
  }.task(id:deleting){
   if !deleting.isEmpty{
    do{
     let ids=deleting.split(separator:",").compactMap{Int64($0)}
     guard !ids.isEmpty else{throw Issue("未选择邮件")}
     _=try await v.send("/api/inbox/batch-delete",body:JSONEncoder().encode(ids))
     detail="";loadingMore=false;picks.removeAll();selecting=false;revision="";retry+=1
    }
    catch{status="删除失败，请重试"}
    deleting=""
   }
  }.task(id:retry){await poll()}.task(id:detail){
   if !detail.isEmpty{
    do{
     let result=try await fetch(detail)
     let mail=(result["item"] as? Row) ?? (result["mail"] as? Row) ?? result
     bodyText=["text","body","content","html"].map{mail.str($0)}.first{!$0.isEmpty} ?? "无正文"
    }catch{if !Task.isCancelled{bodyText=error.localizedDescription}}
   }
  }
 }
}

struct OrganizePanel:View {
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var dismiss
 let done:()->Void
 @State private var ids=Set<String>()
 @State private var source:String?
 @State private var dest=""
 @State private var search=""
 @State private var confirm=false
 @State private var base=""
 var active:[Row]{v.entries.filter{!$0.deleted}}
 var groups:[String]{v.groupNames}
 var visible:[Row]{active.filter{r in
  (source==nil || r.str("group")==source) && (search.isEmpty || r.caption.localizedCaseInsensitiveContains(search) || r.str("user").localizedCaseInsensitiveContains(search))
 }}
 func apply(_ op:String){
  guard var obj=v.data,!ids.isEmpty else{return}
  var entries=v.entries
  for j in entries.indices where ids.contains(entries[j].identity) && !entries[j].deleted{
   if op=="group"{entries[j]["group"]=dest.trimmingCharacters(in:.whitespacesAndNewlines)}
   else if op=="trash"{entries[j]["trash"]=stamp()}
   else{entries[j]["fav"]=op=="fav"}
   entries[j]["changed"]=stamp()
  }
  obj["rows"]=entries
  v.perform{try await v.save(obj,base:base);done();dismiss()}
 }
 @State private var moving=false
 var target:String{dest.trimmingCharacters(in:.whitespacesAndNewlines)}
 var body:some View{
  NavigationStack{
   VStack(spacing:0){
    HStack{
     Menu{
      Button("全部分类"){source=nil;ids=[]}
      Button("未分类"){source="";ids=[]}
      ForEach(groups,id:\.self){g in Button(g){source=g;ids=[]}}
     }label:{HStack{Text(source == "" ? "未分类":(source ?? "全部分类")).lineLimit(1);Image(systemName:"chevron.down").font(.caption)}}
     Spacer()
     Button(!ids.isEmpty && ids.count==visible.count ? "取消全选":"全选"){
      ids=ids.count==visible.count ? []:Set(visible.map{$0.identity})
     }.disabled(visible.isEmpty)
    }.padding(.horizontal,20).frame(height:46)
    List{
     if visible.isEmpty{Text("没有匹配的记录").foregroundStyle(.secondary)}
     ForEach(visible,id:\.identity){r in
      Button{if !ids.insert(r.identity).inserted{ids.remove(r.identity)}}label:{
       HStack(spacing:12){
        Image(systemName:ids.contains(r.identity) ? "checkmark.circle.fill":"circle").font(.title3).foregroundColor(ids.contains(r.identity) ? blue:muted)
        Mark(row:r,size:36)
        VStack(alignment:.leading,spacing:4){
         Text(v.shown ? r.caption:r.safeTitle).font(.headline).lineLimit(1)
         Text(v.shown && !r.str("user").isEmpty ? r.str("user"):(r.str("group").isEmpty ? "未分类":r.str("group"))).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer()
       }.frame(minHeight:48).contentShape(Rectangle())
      }.buttonStyle(.plain)
     }
    }.listStyle(.plain).scrollDismissesKeyboard(.immediately)
    if !v.message.isEmpty{Text(v.message).font(.footnote).foregroundStyle(.secondary)}
   }.searchable(text:$search,placement:.navigationBarDrawer(displayMode:.always),prompt:"搜索平台、名称或账号")
    .onChange(of:search){_ in ids=[]}
    .navigationTitle(ids.isEmpty ? "选择密码":"已选 \(ids.count) 项").navigationBarTitleDisplayMode(.inline)
    .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
    .safeAreaInset(edge:.bottom){
     HStack(spacing:18){
      Button{dest="";moving=true}label:{Label("移动分类",systemImage:"folder").frame(maxWidth:.infinity,minHeight:34)}.buttonStyle(.borderedProminent)
      Menu{
       Button("收藏"){apply("fav")}
       Button("取消收藏"){apply("unfav")}
       Button("移入回收站",role:.destructive){confirm=true}
      }label:{Label("更多",systemImage:"ellipsis.circle").frame(minHeight:44)}
     }.padding(.horizontal,20).padding(.vertical,10).background(.regularMaterial).disabled(ids.isEmpty || !v.online)
    }.disabled(v.busy)
    .onAppear{if base.isEmpty{base=v.snapshot?.tag ?? ""}}
    .confirmationDialog("移入回收站 \(ids.count) 条记录？",isPresented:$confirm,titleVisibility:.visible){Button("移入回收站",role:.destructive){apply("trash")}}
    .sheet(isPresented:$moving){
     NavigationStack{
      Form{
       Section("新建或选择分类"){TextField("输入新分类名称",text:$dest)}
       Section{
        ForEach(groups,id:\.self){g in Button{dest=g}label:{HStack{Text(g);Spacer();if g==target{Image(systemName:"checkmark")}}}}
       }
       Button("移出分类"){dest="";moving=false;apply("group")}
      }.navigationTitle("移动 \(ids.count) 项").navigationBarTitleDisplayMode(.inline)
       .toolbar{
        ToolbarItem(placement:.cancellationAction){Button("取消"){moving=false}}
        ToolbarItem(placement:.confirmationAction){Button("移动"){moving=false;apply("group")}.disabled(target.isEmpty || !validGroup(target))}
       }.disabled(v.busy || !v.online)
     }.presentationDetents([.medium,.large])
    }
  }
 }
}
struct CloudPanel:View {
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var dismiss
 @State private var account=""
 @State private var secret=""
 @State private var status=""
 @State private var sending=false
 @State private var remember=true
 @State private var saved=false
 var body:some View{
  NavigationStack{
   Form{
    Section("坚果云 WebDAV"){
     TextField("坚果云账号",text:$account).textInputAutocapitalization(.never).autocorrectionDisabled()
     SecureField("第三方应用密码",text:$secret)
     Toggle("在本机记住账号和应用密码",isOn:$remember)
     if saved{Button("清除本机凭据",role:.destructive){
      if v.davClear(){saved=false;account="";secret="";remember=false;status="已清除"}else{status="清除失败，请重试"}
     }}
    }.disabled(sending)
    Section{
     Button(sending ? "正在上传…":"备份加密密码库"){sending=true}
      .disabled(sending || account.isEmpty || account.contains(":") || secret.isEmpty)
     Text(status).font(.footnote)
    }footer:{Text("只上传已保存的加密密码库至坚果云 Mimaji 文件夹，每次新建文件。备份成功后按选择保存到本机钥匙串。")}
   }.navigationTitle("坚果云备份").navigationBarTitleDisplayMode(.inline)
    .toolbar{Button("关闭"){dismiss()}}
    .onAppear{
     let a=v.davRead()
     if a.count==4{account=a[2];secret=a[3];saved=true}
    }
    .task(id:sending){
     guard sending else{return}
     defer{sending=false}
     status="正在连接坚果云…"
     let name="Mimaji-"+String(stamp())+"-"+String(UUID().uuidString.prefix(8))+".json"
     let session=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
     defer{session.invalidateAndCancel()}
     do{
      status="正在核对 NAS 最新版本…"
      let originalSalt=v.snapshot?.box.salt
      try await v.load()
      try Task.checkCancellation()
      guard v.open,let box=v.snapshot?.box,box.salt==originalSalt else{throw Issue("请重新解锁并核对密码库")}
      let user=account.trimmingCharacters(in:.whitespacesAndNewlines)
      let password=secret.trimmingCharacters(in:.whitespacesAndNewlines)
      guard !user.isEmpty && !password.isEmpty else{throw Issue("请填写账号和第三方应用密码")}
      var req=URLRequest(url:URL(string:"https://dav.jianguoyun.com/dav/Mimaji/")!,timeoutInterval:45)
      req.httpMethod="MKCOL"
      req.setValue("Basic "+Data((user+":"+password).utf8).base64EncodedString(),forHTTPHeaderField:"Authorization")
      let (_,folder)=try await session.data(for:req)
      let code=(folder as? HTTPURLResponse)?.statusCode ?? 0
      guard [200,201,204,405].contains(code) else{status=davError(code,"创建目录");return}
      status="正在上传加密备份…"
      req.url=req.url?.appendingPathComponent(name)
      req.httpMethod="PUT"
      req.setValue("*",forHTTPHeaderField:"If-None-Match")
      req.setValue("application/json",forHTTPHeaderField:"Content-Type")
      let content=try JSONEncoder().encode(box)
      let (_,res)=try await session.upload(for:req,from:content)
      let result=(res as? HTTPURLResponse)?.statusCode ?? 0
      guard [200,201,204].contains(result) else{status=davError(result,"上传");return}
      try Task.checkCancellation()
      req.httpMethod="GET"
      req.setValue(nil,forHTTPHeaderField:"If-None-Match")
      req.cachePolicy = .reloadIgnoringLocalCacheData
      status="正在读回校验…"
      let (file,reply)=try await session.download(for:req)
      defer{try? FileManager.default.removeItem(at:file)}
      guard (reply as? HTTPURLResponse)?.statusCode==200 else{throw Issue("云端读回失败")}
      let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize
      guard size==content.count,try Data(contentsOf:file,options:.mappedIfSafe)==content else{throw Issue("云端文件与备份不符")}
      try Task.checkCancellation()
      let ok=remember ? v.davSave(user,password,box.salt):v.davClear()
      if ok{saved=remember}
      if !remember{secret=""}
      status=ok ? "读回校验通过 · \(content.count) 字节 · "+name:"备份成功，本机凭据更新失败";v.event("坚果云备份成功")
     }catch{status="备份未完成 · "+error.localizedDescription}
    }
  }
 }
}

private func davError(_ code:Int,_ stage:String)->String{
 let hints=[401:"请使用坚果云账号和第三方应用密码",403:"请检查应用授权和目录写入权限",404:"未找到备份目录",409:"请检查 Mimaji 文件夹",412:"文件冲突，请重试",429:"请求过于频繁，请稍后再试",507:"云空间不足"]
 return stage+"失败 ("+String(code)+") · "+(hints[code] ?? "请检查 WebDAV 服务")
}

struct AutoBackupPanel:View{
 @EnvironmentObject var v:Vault
 @Environment(\.dismiss) var dismiss
 let id:String
 @Binding var status:String
 let run:() async -> Void
 @State private var picking=false
 @State private var report="正在读取…"
 var body:some View{
  NavigationStack{
   Form{
    Section("iCloud 云盘或本机目录"){
     let prefs=UserDefaults.standard
     let enabled=prefs.data(forKey:id) != nil
     Text(enabled ? "自动备份已开启":"自动备份未开启")
     Button(enabled ? "更换文件夹":"选择文件夹并开启"){picking=true}.disabled(v.activeBackups.contains(id))
     if enabled{Button("停止自动备份",role:.destructive){
      prefs.removeObject(forKey:id);status="已停止，已有文件保留"
     }.disabled(v.activeBackups.contains(id))}
     if !status.isEmpty{Text(status)}
     if let file=prefs.string(forKey:id+".name"){Text("最近写入 "+file).font(.caption)}
     Text("请在文件选择器中选取 iCloud 云盘目录。应用在线解锁时每 5 分钟检查，有变更且距上次成功满 24 小时才写新文件。仅含加密密码库。目录写入成功不代表云端上传已完成。").font(.footnote).foregroundColor(.secondary)
    }
    Section("NAS 自动备份"){Text(report).font(.footnote)}
   }.navigationTitle("自动备份与记录").navigationBarTitleDisplayMode(.inline)
   .toolbar{Button("完成"){dismiss()}}
   .fileImporter(isPresented:$picking,allowedContentTypes:[.folder]){result in
    do{
     let url=try result.get()
     guard url.startAccessingSecurityScopedResource() else{throw Issue("无法访问目录")}
     defer{url.stopAccessingSecurityScopedResource()}
     let bookmark=try url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil)
     let prefs=UserDefaults.standard
     guard !v.activeBackups.contains(id) else{status="备份写入中，请完成后重新选择";return}
     prefs.set(bookmark,forKey:id)
     for suffix in [".tag",".last",".name"]{prefs.removeObject(forKey:id+suffix)}
     status="已选择，在线时自动写入";Task{await run()}
    }catch{status="未更改目录，请确认访问权限"}
   }
   .task{
    do{
     let (data,_)=try await v.send("/api/backups")
     guard let obj=try JSONSerialization.jsonObject(with:data) as? Row,let text=obj["summary"] as? String else{throw Issue("格式错误")}
     var lines=[text]
     if text.hasPrefix("未启用 NAS 定时备份"){lines.append("NAS 计划任务独立于密码库同步。启用时请将容器环境变量 MIMAJI_DAILY 设为 1，保留原数据卷，确认 /backups 已挂载且可写，再重新创建容器。")}
     for r in (obj["events"] as? [Row] ?? []).prefix(10){
      let d=Date(timeIntervalSince1970:(r["at"] as? Double ?? 0)/1000)
      lines.append(d.formatted()+"  "+(r["message"] as? String ?? ""))
     }
     report=lines.joined(separator:"\n\n")
    }catch{report="无法读取备份状态，请检查连接或 NAS 版本"}
   }
  }
 }
}

private struct MobileUpdateView:View {
 @EnvironmentObject var v:Vault
 @State private var status="正在检查版本…"
 @State private var available:Release?
 @State private var file:URL?
 @State private var downloading=false
 private struct Release {
  let version,name,sha256:String
  let size:Int
  let url:URL
 }
 private struct Feed:Decodable{
  struct Asset:Decodable{let name:String;let digest:String?;let size:Int}
  let body:String?
  let tag_name:String
  let assets:[Asset]
 }
 private func fetch(_ url:URL) async throws -> Data{
  let config=URLSessionConfiguration.ephemeral
  config.requestCachePolicy = .reloadIgnoringLocalCacheData
  config.timeoutIntervalForRequest=45
  config.timeoutIntervalForResource=180
  config.httpShouldSetCookies=false
  config.urlCredentialStorage=nil
  let session=URLSession(configuration:config)
  defer{session.finishTasksAndInvalidate()}
  let (data,response)=try await session.data(from:url)
  guard let http=response as? HTTPURLResponse else{throw Issue("GitHub 响应异常")}
  if http.statusCode==429 || (http.statusCode==403 && http.value(forHTTPHeaderField:"X-RateLimit-Remaining")=="0"){
   throw Issue("GitHub 请求限流，请更换出口或稍后重试")
  }
  guard http.statusCode==200 else{throw Issue("GitHub HTTP "+String(http.statusCode))}
  return data
 }
 private var current:String{Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.1.14"}
 @State private var showing=false
 @State private var checking=false
 @State private var notes=""
 @State private var page="https://github.com/yuri95162/mimaji/releases/latest"
 @State private var latest=""
 @State private var lastCheck=Date.distantPast
 private let repo=URL(string:"https://github.com/yuri95162/mimaji")!
 @MainActor private static var cachedFeed:(date:Date,data:Data)?
 @MainActor private func refresh() async {
  guard !checking && !downloading else{return}
  checking=true
  defer{checking=false}
  status="正在检查版本…";file=nil;available=nil;notes="";latest=""
     do{
      let data:Data
      if let saved=Self.cachedFeed,Date().timeIntervalSince(saved.date)<1800 && !showing{data=saved.data}
      else{
       do{
        let raw=try await fetch(repo.appendingPathComponent("releases/latest/download/update.json"))
        _=try JSONDecoder().decode(Feed.self,from:raw)
        data=raw
       }catch{
        try Task.checkCancellation()
        data=try await fetch(URL(string:"https://api.github.com/repos/yuri95162/mimaji/releases/latest")!)
       }
      }
      let feed=try JSONDecoder().decode(Feed.self,from:data)
      let suffix=v.hasProvider ? "-AutoFill-unsigned.ipa":"-unsigned.ipa"
      let matches=feed.assets.filter{$0.name.hasPrefix("Mimaji-iOS-") && $0.name.hasSuffix(suffix) && $0.name.contains("-AutoFill-")==v.hasProvider}
      guard feed.tag_name.range(of:"^v[0-9]+[.][0-9]+[.][0-9]+$",options:.regularExpression) != nil,
       matches.count==1,let asset=matches.first,let digest=asset.digest,
       digest.range(of:"^sha256:[0-9a-f]{64}$",options:.regularExpression) != nil,
       (1...134217728).contains(asset.size) else{throw Issue("安装文件信息无效")}
      let version=String(asset.name.dropFirst("Mimaji-iOS-".count).dropLast(suffix.count))
      guard version.range(of:"^[0-9]{1,3}[.][0-9]{1,2}[.][0-9]{1,2}$",options:.regularExpression) != nil,
       let url=URL(string:"https://github.com/yuri95162/mimaji/releases/download/"+feed.tag_name+"/"+asset.name) else{throw Issue("版本信息无效")}
      let item=Release(version:version,name:asset.name,sha256:String(digest.dropFirst(7)),size:asset.size,url:url)
      try Task.checkCancellation()
      latest=version;page=repo.absoluteString+"/releases/tag/"+feed.tag_name
      notes=String((feed.body ?? "").prefix(4000))
      if showing || Self.cachedFeed?.data != data || Date().timeIntervalSince(Self.cachedFeed?.date ?? .distantPast)>=1800{Self.cachedFeed=(Date(),data)}
      lastCheck=Self.cachedFeed?.date ?? .distantPast
      if current.compare(item.version,options:.numeric) == .orderedAscending{
       available=item;status="可下载更新，完成后请使用原签名工具覆盖安装。"
      }else{status="已是最新版本"}
     }catch{status=(error as? Issue)?.errorDescription ?? "GitHub 检查失败，请检查网络或打开发布页"}
 }
 var body:some View{
  VStack(spacing:0){
   Button{
    showing=true
    if !checking && (latest.isEmpty || Date().timeIntervalSince(lastCheck)>60){Task{await refresh()}}
   }label:{
    HStack(spacing:12){
     SymbolTile(name:"arrow.down.to.line",color:.blue)
     Text("检查更新").foregroundColor(.primary)
     Spacer()
     if checking{ProgressView()}else if let item=available{
      Text("v"+item.version).font(.subheadline.bold()).foregroundColor(.red).padding(.horizontal,10).padding(.vertical,4).background(Color.red.opacity(0.09),in:Capsule())
     }else{Text("v"+current).font(.subheadline).foregroundColor(.secondary)}
     Image(systemName:"chevron.right").font(.caption.bold()).foregroundColor(.secondary)
    }.frame(minHeight:56).contentShape(Rectangle())
   }
   Divider().padding(.leading,44)
   Link(destination:repo){
    HStack(spacing:12){
     if let encoded=Marks.raw["github"]?.last,let bytes=Data(base64Encoded:encoded),let icon=UIImage(data:bytes){
      Image(uiImage:icon).resizable().scaledToFit().frame(width:32,height:32).background(Color.white,in:Circle())
     }else{SymbolTile(name:"chevron.left.forwardslash.chevron.right",color:.blue)}
     VStack(alignment:.leading,spacing:3){
      Text("GitHub").foregroundColor(.primary)
      Text("github.com/yuri95162/mimaji").font(.caption).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.75)
     }
     Spacer()
     Image(systemName:"chevron.right").font(.caption.bold()).foregroundColor(.secondary)
    }.frame(minHeight:66).contentShape(Rectangle())
   }
  }.padding(.horizontal,16).panel()
   .task{if Date().timeIntervalSince(lastCheck)>1800{await refresh()}}
   .sheet(isPresented:$showing){details.presentationDetents([.medium,.large]).presentationDragIndicator(.visible).interactiveDismissDisabled(downloading)}
 }
 private func download(_ item:Release) async throws -> URL{
  let alternate=repo.appendingPathComponent("releases/latest/download/"+item.name)
  for address in [item.url,alternate]{
   do{
    let config=URLSessionConfiguration.ephemeral
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.httpShouldSetCookies=false;config.urlCredentialStorage=nil
    config.timeoutIntervalForRequest=45;config.timeoutIntervalForResource=240
    let transfer=URLSession(configuration:config)
    defer{transfer.finishTasksAndInvalidate()}
    let (tmp,response)=try await transfer.download(from:address)
    try Task.checkCancellation()
    guard let http=response as? HTTPURLResponse else{throw Issue("下载响应异常")}
    guard http.statusCode==200 else{throw Issue("GitHub 下载失败 · HTTP "+String(http.statusCode))}
    let data=try Data(contentsOf:tmp,options:.mappedIfSafe)
    guard data.count==item.size else{throw Issue("下载不完整或内容被替换，请检查代理分流。")}
    guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==item.sha256 else{throw Issue("文件校验失败，已停止使用该文件。")}
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
    try data.write(to:url,options:[.atomic,.completeFileProtection])
    return url
   }catch{
    try Task.checkCancellation()
    if address==alternate{throw error}
    status="首次下载失败，正在尝试备用地址…"
   }
  }
  throw Issue("无法获取安装文件")
 }
 private var details:some View{
  VStack(alignment:.leading,spacing:14){
   HStack{
    Text(available.map{"发现新版本 v"+$0.version} ?? "检查更新").font(.headline)
    Spacer()
    Button("关闭"){showing=false}.disabled(downloading)
   }
   HStack(spacing:6){
    Text("当前 v"+current)
    Text(v.hasProvider ? "自动填充版":"普通版")
    if !latest.isEmpty{Image(systemName:"arrow.right");Text("v"+latest).foregroundColor(.blue)}
    Spacer()
    if let item=available{Text(String(format:"%.1f MB",Double(item.size)/1000000)).foregroundColor(.secondary)}
   }.font(.caption.weight(.medium)).minimumScaleFactor(0.75)
   HStack{if checking || downloading{ProgressView()};Text(status).font(.subheadline).foregroundColor(.secondary)}
   ScrollView{
    Text(notes.isEmpty ? "更新来自 GitHub Releases。请先备份密码库，保留原应用和签名账号。" : notes)
     .font(.subheadline).lineSpacing(4).frame(maxWidth:.infinity,alignment:.leading).padding(14)
   }.background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:14))
   if let item=available,file==nil{
    Link("在浏览器中下载 IPA",destination:item.url).font(.footnote)
   }
   HStack(spacing:12){
    Link("GitHub",destination:repo)
    Link("发布页",destination:URL(string:page)!)
    Spacer()
    if let file=file{
     ShareLink(item:file){Text("分享 IPA")}.buttonStyle(.borderedProminent)
    }else if available != nil{
     Button("下载 IPA"){downloading=true}.buttonStyle(.borderedProminent).disabled(downloading)
    }else{
     Button("重新检查"){Task{await refresh()}}.buttonStyle(.borderedProminent).disabled(checking)
    }
   }.buttonStyle(.bordered).font(.subheadline.weight(.medium)).minimumScaleFactor(0.8)
  }.padding(20).padding(.top,8)
    .task(id:downloading){
     guard downloading,let item=available else{return}
     status="正在下载并校验…"
     do{
      let url=try await download(item)
      try Task.checkCancellation()
      file=url;status="下载完成，已校验文件。请继续签名安装。"
     }catch let error as URLError{
      status="GitHub 下载连接失败（"+String(error.code.rawValue)+"），可用浏览器下载。"
     }catch{status=(error as? Issue)?.errorDescription ?? "无法保存安装文件，请检查可用空间。"}
     downloading=false
    }
 }
}
