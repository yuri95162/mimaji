#!/bin/bash
set -eu
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
# Only disposable signing material and synthetic records on a GitHub-hosted runner.
image="system-images;android-34;default;x86_64"
sdkmanager --install "$image" 'platforms;android-35' 'build-tools;35.0.0' emulator >/dev/null
export ANDROID_AVD_HOME="$RUNNER_TEMP/avds"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd -d pixel_5 -n mmj -k "$image" --force
if [ ! -f "$ANDROID_AVD_HOME/mmj.ini" ];then
 file=$(find "$HOME" "$RUNNER_TEMP" -name mmj.ini -print -quit)
 test -n "$file"
 export ANDROID_AVD_HOME="$(dirname "$file")"
fi
sudo chown "$(id -un)" /dev/kvm
"$ANDROID_HOME/emulator/emulator" -avd mmj -no-window -no-snapshot -no-audio -no-boot-anim -gpu off -feature -Vulkan -no-metrics > "$RUNNER_TEMP/emu.log" 2>&1 &
pid=$!
trap 'kill "$pid" || true' EXIT
# Test only a disposable copy, never inject sample data into release sources.
# Install the actual release preview before modifying the isolated smoke-test copy.
(
 cd native
 # Each hosted run has a fresh signing key. Isolate it from older previews.
 preview="cn.mimaji.personal.preview.r${GITHUB_RUN_ID:-0}a${GITHUB_RUN_ATTEMPT:-1}"
 gradle assembleRelease -PinstallPreview -PpreviewId="$preview" --max-workers=3
 apk="$RUNNER_TEMP/Mimaji-2.1.9-preview.apk"
 cp build/outputs/apk/release/*.apk "$apk"
 tools="$ANDROID_HOME/build-tools/35.0.0"
 "$tools/apksigner" verify --verbose --print-certs "$apk"
 "$tools/zipalign" -c 4 "$apk"
 adb wait-for-device
 for i in {1..90};do
  if adb shell getprop sys.boot_completed | grep -q 1;then break;fi
  sleep 2
 done
 adb install --no-incremental "$apk"
 adb shell am start -W -n "$preview/cn.mimaji.personal.Main" | tee "$RUNNER_TEMP/start.log"
 grep -q 'Status: ok' "$RUNNER_TEMP/start.log"
 sleep 3
 adb shell pidof "$preview"
 adb shell am force-stop "$preview"
)
mkdir "$RUNNER_TEMP/test-native"
cp -R native/src native/*.gradle native/gradle.properties "$RUNNER_TEMP/test-native/"
cp -R res "$RUNNER_TEMP/res"
cd "$RUNNER_TEMP/test-native"
mkdir -p "$RUNNER_TEMP/shots" src/main/assets
cp "$GITHUB_WORKSPACE/iOS/sample.json" src/main/assets/
python3 - <<'PY'
from pathlib import Path
p=Path('src/main/java/Main.kt')
s=p.read_text().replace('  setContent{','''  if(intent.getStringExtra("shot")=="baseline"){
   val control=android.widget.SeekBar(this).apply{
    max=5200
    contentDescription="baseline"
   }
   setContentView(android.widget.FrameLayout(this).apply{
    addView(control,android.widget.FrameLayout.LayoutParams(-1,150,android.view.Gravity.CENTER))
   })
   return
  }
  check(device.saveSession("sid=synthetic"))
  check(Device(this,host).restoreSession()=="sid=synthetic")
  check(Device(this,"https://other.invalid").restoreSession()==null)
  device.clearSession()
  check(device.saveDav("sample","demo"))
  check(Device(this,host).restoreDav("sample")=="demo")
  check(Device(this,host).restoreDav("other")==null)
  check(device.clearDav() && device.restoreDav("sample")==null)
  box=JSONObject(assets.open("sample.json").bufferedReader().use{it.readText()})
  host="https://nas.example.com";readOnly=false;quick=false
  when(intent.getStringExtra("shot")){
    "gate"->{host="";box=null}
    "unlock"->{}
    else->unlock("example-only")
  }
  setContent{''').replace('key=k;db=data;', '''check(data.rows().first().text("pass")=="test-only")
  android.util.Log.i("MMJ","DECRYPT_OK")
  val arr=JSONArray()
  listOf("Apple","微信","GitHub","Google","支付宝","阿里云","Docker","Microsoft").forEachIndexed{i,t->
   arr.put(fresh().put("platform",t).put("user","hello@example.com").put("link",if(i==0)"192.0.2.2:18787" else "").put("group",if(i%2==0)"个人" else "工作").put("pass","test-only").put("fav",i==0).put("totp",if(i<3)"JBSWY3DPEHPK3PXP" else ""))
  }
  data.put("rows",arr)
  if(intent.getStringExtra("shot")=="detail")selected=arr.getJSONObject(0).text("uid")
  if(intent.getStringExtra("shot")=="edit")editing=arr.getJSONObject(0)
  check(site("192.0.2.2:1234")?.scheme=="http")
  val testPassword=password(24)
  check(testPassword.length==24 && testPassword.any{it.isDigit()} && testPassword.any{!it.isLetterOrDigit()} && testPassword.any{it.isUpperCase()} && testPassword.any{it.isLowerCase()})
  check(otp("otpauth://totp/test?secret=JBSWY3DPEHPK3PXP&digits=7",0).isEmpty())
  check(tokenConfig("jbsw y3dp-ehpk3pxp")==tokenConfig("otpauth://totp/demo?secret=JBSWY3DPEHPK3PXP"))
  check(tokenConfig("JBSWY3DPEHPK3PXP")!=tokenConfig("otpauth://totp/demo?period=60&secret=JBSWY3DPEHPK3PXP"))
  check(tokenConfig("JBSWY3DPE")==null)
  check(site("192.0.2.10:8080")?.scheme=="http")
  check(site("example.com")?.scheme=="https")
  check(site("https://user:pass@example.com")==null)
  check(destination(JSONObject().put("platform","192.0.2.9：18787"))?.port==18787)
  key=k;db=data
  last=android.os.SystemClock.elapsedRealtime()-1801000L
  check(expired())
  last=android.os.SystemClock.elapsedRealtime()-1000L
  check(!expired());''')
# Only the isolated sample build permits screenshots.
s=s.replace('else if(!busy&&!needCode&&editing==null)runJob{sync()}','').replace('window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)','').replace('var tab by remember{mutableIntStateOf(0)}','var tab by remember{mutableIntStateOf(intent.getStringExtra("shot")?.toIntOrNull()?:0)}')
s=s.replace('host="https://nas.example.com";readOnly=false','host="https://nas.example.com";tag="synthetic";readOnly=false')
anchor='  val r=try{\n   request("/api/vault",payload,base)'
assert s.count(anchor)==1, "unexpected submit implementation"
s=s.replace(anchor,'  check(decrypt(next,k).rows().size==8);db=data;done();message="已保存";return\n'+anchor)
s=s.replace('   val page=if(more)', '''   if(shared && id==null){
    val a=JSONArray()
    for(i in 1..2)a.put(JSONObject().put("id",i).put("subject","登录验证码").put("from","Example").put("to","demo@example.org").put("code","123456"))
    return JSONObject().put("ok",true).put("configured",true).put("items",a)
   }
   val page=if(more)''')
p.write_text(s)
PY
gradle assembleDebug --max-workers=3
adb wait-for-device
for i in {1..60}; do
 if adb shell getprop sys.boot_completed | grep -q 1; then break;fi
 sleep 2
done
adb shell input keyevent 82
adb install --no-incremental build/outputs/apk/debug/*.apk
for i in 0 1 2 3 detail edit gate unlock;do
 adb shell am force-stop cn.mimaji.personal
 adb logcat -c
 adb shell am start -W -f 0x10200000 -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n cn.mimaji.personal/.Main --es shot "$i"
 if [[ "$i" != gate && "$i" != unlock ]];then
  for delay in {1..30};do
    if timeout 5 adb logcat -d -s MMJ:I | grep -q DECRYPT_OK; then break;fi
    sleep 1
  done
 fi
 sleep 4
 adb exec-out screencap -p > "$RUNNER_TEMP/shots/$i.png"
 if [ "$i" == 1 ];then
  python3 - <<'PY'
import subprocess,re,xml.etree.ElementTree as ET,time,os
def tap(text):
 subprocess.run(["adb","shell","uiautomator","dump","/sdcard/ui.xml"],check=True)
 tree=ET.fromstring(subprocess.check_output(["adb","exec-out","cat","/sdcard/ui.xml"]))
 el=next(n for n in tree.iter() if n.get("text")==text)
 x,y,r,b=map(int,re.findall(r"\d+",el.get("bounds")))
 subprocess.run(["adb","shell","input","tap",str((x+r)//2),str((y+b)//2)],check=True)
 time.sleep(2)
tap("邮箱收件")
tap("选择")
tap("全选已加载")
with open(os.path.join(os.environ["RUNNER_TEMP"],"shots","mail.png"),"wb") as f:
 subprocess.run(["adb","exec-out","screencap","-p"],stdout=f,check=True)
PY
 fi
 if [ "$i" == 0 ];then
  timeout 10 adb logcat -d -s MMJ:I AndroidRuntime:E | tee result.log
  grep -q DECRYPT_OK result.log
  adb shell uiautomator dump /sdcard/ui.xml
  adb exec-out cat /sdcard/ui.xml > page.xml
  grep -q Apple page.xml
  grep -q hello@example.com page.xml
  adb shell settings put secure show_ime_with_hard_keyboard 1
  python3 - <<'PY'
import re,subprocess,xml.etree.ElementTree as ET,time,os
def hit(label):
 nodes=[n for n in ET.parse('page.xml').iter() if n.get("content-desc")==label or n.get("text")==label]
 if not nodes:
  print([n.get("text") for n in ET.parse("page.xml").iter() if n.get("text")],flush=True)
 assert len(nodes)==1 or (label=="Apple" and nodes),label
 print("tap",label,flush=True)
 x,y,r,b=map(int,re.findall(r"\d+",nodes[0].get("bounds")))
 subprocess.run(["adb","shell","input","tap",str((x+r)//2),str((y+b)//2)],check=True)
def dump():
 time.sleep(.6)
 for _ in range(6):
  out=subprocess.run(["adb","shell","uiautomator","dump","/sdcard/ui.xml"],capture_output=True)
  if b"dumped to" in out.stdout:
   with open("page.xml","wb") as file:subprocess.run(["adb","exec-out","cat","/sdcard/ui.xml"],stdout=file,check=True)
   return open("page.xml").read()
  time.sleep(.7)
 raise AssertionError("failed to read UI")
def shot(name):
 with open(os.path.join(os.environ["RUNNER_TEMP"],"shots",name+".png"),"wb") as img:
  subprocess.run(["adb","exec-out","screencap","-p"],stdout=img,check=True)
node=next(n for n in ET.parse("page.xml").iter() if n.get("text")=="Apple")
x,y,r,b=map(int,re.findall(r"\d+",node.get("bounds")))
pos=[str((x+r)//2),str((y+b)//2)]
# Wait for launch animation before the first long press and confirm it on screen.
time.sleep(1)
subprocess.run(["adb","shell","input","swipe",*pos,*pos,"1100"],check=True)
for _ in range(3):
 if "多选" in dump():break
else:
 shot("longpress-failed")
 raise AssertionError("long press did not show selection")
shot("longpress")
hit("多选")
assert "已选 1" in dump()
hit("微信")
assert "已选 2" in dump()
shot("selection")
hit("移动分类")
assert "确认移动" in dump()
shot("move")
subprocess.run(["adb","shell","input","keyevent","4"],check=True)
assert "已选 2" in dump()
hit("返回")
assert "搜索账号" in dump()
print("LONG_PRESS_SELECTION_OK")
hit("Apple")
page=dump()
hit("编辑")
assert "编辑记录" in dump()
shot("save-top")
hit("分类")
assert "银行账户" in dump()
shot("category-grid")
hit("银行账户")
assert "银行名称" in dump()
shot("bank-template")
hit("分类")
assert "个人" in dump()
hit("个人")
assert "平台" in dump()
hit("保存")
page=dump()
assert "账号详情" in page
print("HEADER_SAVE_OK")
assert "打开网站" in page and "账号详情" in page
hit("返回")
assert "搜索账号" in dump()
print("LINKED_DETAIL_OK")
hit("隐藏全部")
assert "hello@example.com" not in dump()
hit("显示全部")
assert "hello@example.com" in dump()
hit("设置")
assert "自动锁定" in dump()
subprocess.run(["adb","shell","input","keyevent","3"],check=True)
time.sleep(1)
subprocess.run(["adb","shell","am","start","-W","-f","0x10200000","-a","android.intent.action.MAIN","-c","android.intent.category.LAUNCHER","-n","cn.mimaji.personal/.Main"],check=True)
restored=dump()
shot("resume")
assert "自动锁定" in restored,[n.get("text") for n in ET.parse("page.xml").iter() if n.get("text")]
print("SHORT_BACKGROUND_OK")
hit("分组管理")
assert "新增分组" in dump()
shot("groups")
hit("分组名称")
time.sleep(1.8)
time.sleep(1)
subprocess.run(["adb","shell","input","text","778899"],check=True)
time.sleep(1)
subprocess.run(["adb","shell","input","keyevent","66"],check=True)
entered=dump()
shot("group-entered")
assert "778899" in entered,[n.get("text") for n in ET.parse("page.xml").iter() if n.get("text")]
hit("新增分组")
assert "自动锁定" in dump()
hit("分组管理")
assert "778899" in dump()
hit("返回")
assert "自动锁定" in dump()
print("EMPTY_GROUP_OK")
hit("安全检查")
assert "重复使用" in dump()
hit("Apple")
assert "编辑记录" in dump()
hit("返回")
assert "安全检查" in dump()
hit("返回")
assert "自动锁定" in dump()
width,height=map(int,re.findall(r"(\d+)x(\d+)",subprocess.check_output(["adb","shell","wm","size"],text=True))[-1])
for _ in range(8):
 if 'text="回收站  ·  0"' in open("page.xml").read():break
 subprocess.run(["adb","shell","input","swipe",str(width//2),str(height*2//3),str(width//2),str(height//3),"1100"],check=True)
 dump()
hit("回收站  ·  0")
assert "回收站为空" in dump()
hit("返回")
assert "自动锁定" in dump()
print("REVIEW_EDIT_AND_RECYCLE_OK")
hit("隐藏全部")
assert "nas.example.com" not in dump()
hit("密码")
assert "hello@example.com" not in dump()
print("PRIVACY_AND_SETTINGS_OK")
def capture(name):
 with open(os.path.join(os.environ["RUNNER_TEMP"],"shots",name+".png"),"wb") as img:
  subprocess.run(["adb","exec-out","screencap","-p"],stdout=img,check=True)
hit("生成器")
assert "记录名称" in dump()
bar=next(n for n in ET.parse("page.xml").iter() if n.get("content-desc")=="密码长度滑杆")
left,top,right,bottom=map(int,re.findall(r"\d+",bar.get("bounds")))
y=str((top+bottom)//2)
def swipe(a,b):
 subprocess.run(["adb","shell","input","swipe",str(a),y,str(b),y,"950"],check=True)
swipe(left+15,right-5)
assert "64 位" in dump()
print("GENERATOR_SLIDER")
subprocess.run(["adb","shell","dumpsys","gfxinfo","cn.mimaji.personal","reset"],stdout=subprocess.DEVNULL)
for _ in range(3):
 swipe(right-5,left+5)
 swipe(left+5,right-5)
stats=subprocess.check_output(["adb","shell","dumpsys","gfxinfo","cn.mimaji.personal"],text=True)
print("\n".join(x for x in stats.splitlines() if "frames" in x or "percentile:" in x)[:600])
swipe(right-5,left+5)
assert "12 位" in dump()
capture("slider")
hit("记录名称（可选）")
time.sleep(2)
subprocess.run(["adb","shell","input","text","draft202"],check=True)
time.sleep(1)
assert "draft202" in dump()
capture("keyboard")
if 'text="设置"' not in open("page.xml").read():
 subprocess.run(["adb","shell","input","keyevent","4"],check=True)
 time.sleep(2)
 page=dump()
 assert 'text="设置"' in page and "draft202" in page
 capture("after-keyboard")
 print("KEYBOARD_BACK_OK")
else:
 print("IME_NOT_VISIBLE")
subprocess.run(["adb","shell","cmd","uimode","night","yes"],check=True)
time.sleep(7)
capture("dark")
subprocess.run(["adb","shell","cmd","uimode","night","no"],check=True)
time.sleep(4)
subprocess.run(["adb","shell","am","force-stop","cn.mimaji.personal"],check=True)
subprocess.run(["adb","shell","am","start","-W","-n","cn.mimaji.personal/.Main","--es","shot","baseline"],check=True)
assert 'baseline' in dump()
y=str(height//2)
swipe(left+15,right-5)
print("SYSTEM_SLIDER")
subprocess.run(["adb","shell","dumpsys","gfxinfo","cn.mimaji.personal","reset"],stdout=subprocess.DEVNULL)
for _ in range(3):
 swipe(right-5,left+5)
 swipe(left+5,right-5)
stats=subprocess.check_output(["adb","shell","dumpsys","gfxinfo","cn.mimaji.personal"],text=True)
print("\n".join(x for x in stats.splitlines() if "frames" in x or "percentile:" in x)[:600])
PY
 fi
done
echo COMPOSE_OK


