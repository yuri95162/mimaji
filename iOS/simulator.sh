#!/bin/bash
# Build an isolated simulator app. It contains only a synthetic, offline vault.
set -eu
target="$(xcrun simctl list devices available -j | python3 -c 'import json,sys;print(next(d["udid"] for ver,devices in json.load(sys.stdin)["devices"].items() if "iOS" in ver for d in devices if d["name"].startswith("iPhone")))' )"

xcrun simctl boot "$target" || true
app="$RUNNER_TEMP/Mimaji.app"
mkdir -p "$app"
cp Info.plist "$app/"
plutil -replace CFBundleSupportedPlatforms.0 -string iPhoneSimulator "$app/Info.plist"
plutil -replace CFBundleIdentifier -string cn.mimaji.audit "$app/Info.plist"
cp ../Android/native/src/main/assets/marks.json sample.json "$app/"
python3 - <<'PY'
from pathlib import Path
s=Path("Mimaji.swift").read_text().replace("else if p == .active","else if false && p == .active")
start=s.index("   .task{if !store.host.isEmpty")
end=s.index("\n",start)
Path("Audit.swift").write_text(s[:start]+'''
   .task{
    let shot=ProcessInfo.processInfo.environment["SHOT"] ?? ""
    if shot=="0" || shot=="3"{Vault.testDevicePairing(shot)}
    if shot=="gate"{UserDefaults.standard.set(shot,forKey:"ready");return}
    let sealed=try! JSONDecoder().decode(Box.self,from:Data(contentsOf:Bundle.main.url(forResource:"sample",withExtension:"json")!))
    store.snapshot=Snapshot(host:"https://example.invalid",tag:"demo",box:sealed,date:Date())
    if shot=="unlock"{store.host="https://nas.example.com";store.online=true;UserDefaults.standard.set(shot,forKey:"ready");return}
    try! await store.unlock("example-only")
    let row=store.entries.first!
    if shot=="0"{
     store.lastAction=Vault.now-1
     precondition(!store.expired)
     store.lastAction=Vault.now-1801
     precondition(store.expired)
     store.lastAction=Vault.now
     store.data?["savedGroups"]=["空组"]
     precondition(store.groupNames.contains("空组"))
    }
    precondition(row.identity=="sample" && row.str("pass")=="test-only")
    if shot=="0"{
    let k=try! sealed.derive("example-only")
    let result=try! sealed.encrypt(store.data!,k)
    let check=try! result.decrypt(k)
    precondition((check["rows"] as! [Row]).count==1)
    }
    var list=[Row]()
    for (i,title) in ["Apple","微信","GitHub","Google","支付宝","阿里云","Docker","Microsoft"].enumerated(){
     let r:Row=["uid":String(i),"user":"hello@example.com","platform":title,"group":i%2==0 ? "个人":"工作","pass":"example","fav":i==0,"totp":i<3 ? "JBSWY3DPEHPK3PXP":""]
     list.append(r)
    }
    store.data=["rows":list];store.online=true
    precondition(site("192.0.2.2:1234")?.scheme=="http")
    precondition(site("example.com")?.scheme=="https")
    precondition(site("https://user:pass@example.com")==nil)
    precondition(store.shown)
    precondition(destination(["platform":"192.0.2.9：18787"])?.port==18787)
    store.shown=shot != "edit"
    if shot=="0"{
     let generated=randomPass(25)
     precondition(generated.count==25 && generated.contains(where:{$0.isNumber}) && generated.contains(where:{$0.isUppercase}) && generated.contains(where:{!$0.isLetter && !$0.isNumber}))
     store.checkpoint(list[0],tag:"demo")
     precondition(store.resumeDraft()?.row.identity=="0")
     store.pending=nil
    }
    store.host="https://nas.example.com"
    UserDefaults.standard.set("SIM_OK",forKey:"audit")
   }'''+s[end:])
s=Path("Native.swift").read_text()
s=s.replace("try await v.load(silent:true)","return")
s=s.replace('var tab=0','var tab=Int(ProcessInfo.processInfo.environment["SHOT"] ?? "0") ?? 0')
s=s.replace('var path=[String]()','var path=ProcessInfo.processInfo.environment["SHOT"]=="detail" ? ["0"]:[]')
s=s.replace('var draft:Draft?', 'var draft:Draft? = ProcessInfo.processInfo.environment["SHOT"]=="edit" ? Draft(row:["uid":"0","platform":"工行","group":"银行账户","pass":"sample","user":"hello@example.com"],tag:"demo"):nil')
s=s.replace('var expanded=false','var expanded=true')
s=s.replace('func makeUIView(context:Context)->Bar{Bar(frame:.zero)}',"""func makeUIView(context:Context)->Bar{
 let probe=Bar(frame:.zero)
 var commits=[Int]()
 probe.commit={commits.append($0)}
 for end in [64,12,48,32]{
  probe.slider.sendActions(for:.touchDown)
  let start=probe.slider.value
  for i in 1...260{
   probe.slider.value=start+(Float(end)-start)*Float(i)/260
   probe.slider.sendActions(for:.valueChanged)
  }
  precondition(probe.previous==end)
  probe.slider.sendActions(for:.touchUpInside)
 }
 probe.slider.sendActions(for:.touchDown)
 probe.slider.value=64
 probe.slider.sendActions(for:.valueChanged)
 probe.slider.sendActions(for:.touchCancel)
 precondition(probe.slider.value==32 && probe.previous==32)
 precondition(commits==[64,12,48,32])
 return Bar(frame:.zero)
}""")
# Mark a visible SwiftUI page, not just the arrival of sample data.
s=s.replace('struct NativeLibrary:View {', """
extension View{
 func readyFrame(_ requested:String)->some View{
  self.onAppear{
   guard ProcessInfo.processInfo.environment["SHOT"]==requested else{return}
   DispatchQueue.main.asyncAfter(deadline:.now()+1.5){
    UserDefaults.standard.set(requested,forKey:"ready")
   }
  }
 }
}
struct NativeLibrary:View {
""")
s=s.replace("case 0:home;case 1:codes;case 2:generator;default:settings", 'case 0:home.readyFrame("0");case 1:codes.readyFrame("1");case 2:generator.readyFrame("2");default:settings.readyFrame("3")')
s=s.replace('id in detail(id).toolbar','id in detail(id).readyFrame("detail").toolbar')
s=s.replace('d in Editor(d:d)','d in Editor(d:d).readyFrame("edit")')
Path("Preview.swift").write_text(s)
PY
# Keep all pairing probes confined to a disposable simulator identity.
cp Vault.swift SimulatorVault.swift
cat >> SimulatorVault.swift <<'SWIFT'

extension Vault {
 static func testDevicePairing(_ shot:String){
  let client=Vault()
  client.host="https://pairing.example.invalid"
  let fixture="m1_"+String(repeating:"a",count:32)
  if shot=="0" {
   try! client.remember(fixture)
   client.lock()
   precondition(client.pairing()==fixture)
   client.host="https://pairing.example.invalid:8443"
   precondition(client.pairing()==nil)
  }else{
   precondition(client.pairing()==fixture)
   SecItemDelete(client.pairingQuery as CFDictionary)
   precondition(client.pairing()==nil)
  }
 }
}
SWIFT
# Give the ad-hoc simulator build its own Keychain access group.
cat > "$RUNNER_TEMP/audit.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>application-identifier</key><string>SIMULATOR1.cn.mimaji.audit</string>
<key>keychain-access-groups</key><array><string>SIMULATOR1.cn.mimaji.audit</string></array>
</dict></plist>
PLIST
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" -target "$(uname -m)-apple-ios16.0-simulator" SimulatorVault.swift OTP.swift Preview.swift Audit.swift -o "$app/Mimaji" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$RUNNER_TEMP/audit.plist"
codesign --force --sign - "$app"
xcrun simctl bootstatus "$target" -b
xcrun simctl install "$target" "$app"
export SIMCTL_CHILD_SHOT=0
xcrun simctl launch "$target" cn.mimaji.audit -AppleLanguages "(zh-Hans)"
data=$(xcrun simctl get_app_container "$target" cn.mimaji.audit data)
for n in {1..50}; do
 if plutil -p "$data/Library/Preferences/cn.mimaji.audit.plist" 2>/dev/null | grep -q SIM_OK; then
  echo SIM_OK
  mkdir -p "$RUNNER_TEMP/shots"
  for shot in 0 3 2 1 detail edit unlock gate; do
    if [ "$shot" != 0 ]; then
     export SIMCTL_CHILD_SHOT=$shot
     xcrun simctl launch --terminate-running-process "$target" cn.mimaji.audit -AppleLanguages "(zh-Hans)"
    fi
    for wait in {1..55}; do
     if [ "$(plutil -extract ready raw -o - "$data/Library/Preferences/cn.mimaji.audit.plist" 2>/dev/null || true)" = "$shot" ];then break; fi
     sleep 1
    done
    test "$(plutil -extract ready raw -o - "$data/Library/Preferences/cn.mimaji.audit.plist")" = "$shot"
    sleep 7
    xcrun simctl io "$target" screenshot "$RUNNER_TEMP/shots/$shot.png"
    if [ "$shot" == 1 ];then
     sleep 9
     xcrun simctl io "$target" screenshot "$RUNNER_TEMP/shots/otp.png"
     if cmp -s "$RUNNER_TEMP/shots/1.png" "$RUNNER_TEMP/shots/otp.png";then
      sleep 9
      xcrun simctl io "$target" screenshot "$RUNNER_TEMP/shots/otp.png"
      ! cmp -s "$RUNNER_TEMP/shots/1.png" "$RUNNER_TEMP/shots/otp.png" || exit 1
     fi
    fi
  done
  exit 0
 fi
 sleep 1
done
plutil -p "$data/Library/Preferences/cn.mimaji.audit.plist" || true
xcrun simctl spawn "$target" log show --last 2m --predicate 'process == "Mimaji"' | tail -15 || true
xcrun simctl io "$target" screenshot "$RUNNER_TEMP/screen.png"
exit 1






