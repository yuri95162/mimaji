import AuthenticationServices
import UIKit

@objc(PasswordProvider)
final class PasswordProvider:ASCredentialProviderViewController {
 private let stack=UIStackView()
 private let password=UITextField()
 private let info=UILabel()
 private let submit=UIButton(type:.system)
 private var target:URL?
 private var generation=0
 private var records=[Row]()
 private var file:URL?{FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:"group.cn.mimaji.personal")?.appendingPathComponent("current.json")}
 override func viewDidLoad(){
  super.viewDidLoad()
  view.backgroundColor = .systemGroupedBackground
  let scroll=UIScrollView()
  stack.axis = .vertical;stack.spacing=16
  scroll.translatesAutoresizingMaskIntoConstraints=false;stack.translatesAutoresizingMaskIntoConstraints=false
  view.addSubview(scroll);scroll.addSubview(stack)
  NSLayoutConstraint.activate([
   scroll.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor),
   scroll.leadingAnchor.constraint(equalTo:view.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:view.trailingAnchor),
   scroll.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor),
   stack.topAnchor.constraint(equalTo:scroll.contentLayoutGuide.topAnchor,constant:20),
   stack.leadingAnchor.constraint(equalTo:scroll.contentLayoutGuide.leadingAnchor,constant:24),
   stack.widthAnchor.constraint(equalTo:scroll.frameLayoutGuide.widthAnchor,constant:-48),
   stack.bottomAnchor.constraint(equalTo:scroll.contentLayoutGuide.bottomAnchor,constant:-24)
  ])
  let cancel=UIButton(type:.system)
  cancel.setTitle("取消",for:.normal)
  cancel.addAction(UIAction{[weak self] _ in
   self?.clear()
   self?.extensionContext.cancelRequest(withError:NSError(domain:ASExtensionErrorDomain,code:ASExtensionError.userCanceled.rawValue))
  },for:.touchUpInside)
  let title=UILabel();title.text="密码集";title.font = .preferredFont(forTextStyle:.largeTitle)
  info.numberOfLines=0
  password.placeholder="主密码";password.isSecureTextEntry=true;password.borderStyle = .roundedRect
  password.heightAnchor.constraint(greaterThanOrEqualToConstant:48).isActive=true
  submit.configuration = .filled();submit.setTitle("解锁并选择账号",for:.normal)
  submit.addAction(UIAction{[weak self] _ in self?.unlock()},for:.touchUpInside)
  for v in [cancel,title,info,password,submit] as [UIView]{stack.addArrangedSubview(v)}
  NotificationCenter.default.addObserver(self,selector:#selector(clear),name:NSNotification.Name("NSExtensionHostDidEnterBackgroundNotification"),object:nil)
 }
 @objc private func clear(){
  generation+=1;password.text=nil;records=[]
  for item in stack.arrangedSubviews.dropFirst(5){item.removeFromSuperview()}
  password.isHidden=false;submit.isHidden=false;submit.isEnabled=target != nil
 }
 override func viewDidDisappear(_ animated:Bool){super.viewDidDisappear(animated);clear()}
 override func prepareCredentialList(for serviceIdentifiers:[ASCredentialServiceIdentifier]){
  loadViewIfNeeded()
  target=serviceIdentifiers.compactMap{item->URL? in
   let u=URL(string:item.type == .domain ? "https://"+item.identifier:item.identifier)
   guard let u=u,u.scheme=="https",u.host != nil,u.user==nil,u.password==nil else{return nil}
   return u
  }.first
  clear()
  info.text=target.map{"请确认填充目标\n"+($0.host ?? "")+($0.port.map{":\($0)"} ?? "")} ?? "没有可验证的 HTTPS 网站或关联域名"
 }
 private func unlock(){
  guard let target=target,let secret=password.text,!secret.isEmpty else{return}
  password.text=nil;password.resignFirstResponder()
  guard let file=file,let data=try? Data(contentsOf:file),let box=try? JSONDecoder().decode(Box.self,from:data) else{
   info.text="请先在密码集的设置中启用系统自动填充并同步";return
  }
  let current=generation
  submit.isEnabled=false
  Task{
   defer{submit.isEnabled=true}
   do{
    let obj=try await Task.detached{try box.decrypt(box.derive(secret))}.value
    guard generation==current else{return}
    records=(obj["rows"] as? [Row] ?? []).filter{r in
     guard (r["trash"] as? NSNumber)?.int64Value ?? 0 == 0,
           let pass=r["pass"] as? String,!pass.isEmpty,let name=r["user"] as? String,!name.isEmpty,
           let s=(r["link"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
           let u=URL(string:s.contains("://") ? s:"https://"+s),u.scheme=="https",u.user==nil,u.password==nil else{return false}
     return u.host?.lowercased()==target.host?.lowercased() && (u.port ?? 443)==(target.port ?? 443)
    }
    info.text=(target.host ?? "")+":"+String(target.port ?? 443)+(records.isEmpty ? "\n未找到网址和端口完全匹配的账号":"\n选择要填入的账号")
    password.isHidden=true;submit.isHidden=true
    for (i,row) in records.enumerated(){
     let button=UIButton(type:.system)
     button.configuration = .tinted()
     button.setTitle(row["user"] as? String,for:.normal)
     button.addAction(UIAction{[weak self] _ in
      guard let self=self,self.generation==current,self.records.indices.contains(i) else{return}
      guard (try? Data(contentsOf:file))==data else{self.clear();self.info.text="副本已变化，请重新打开";return}
      let record=self.records[i]
      let credential=ASPasswordCredential(user:record["user"] as! String,password:record["pass"] as! String)
      self.clear()
      self.extensionContext.completeRequest(withSelectedCredential:credential,completionHandler:nil)
     },for:.touchUpInside)
     stack.addArrangedSubview(button)
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+45){[weak self] in if self?.generation==current{self?.clear()}}
   }catch{info.text=(target.host ?? "")+"\n解锁失败，请检查主密码或重新同步"}
  }
 }
}
