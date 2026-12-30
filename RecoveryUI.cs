using System;
using System.IO;
using System.Drawing;
using System.Diagnostics;
using System.Text;
using System.Windows.Forms;
using System.Threading.Tasks;
using System.Security.Cryptography;

class RecoveryUI : Form {
    ComboBox mode = new ComboBox();
    TextBox source = new TextBox(), target = new TextBox(), pass = new TextBox(), confirm = new TextBox();
    Label hint = new Label(), status = new Label();
    Button run = new Button(), dest = new Button();
    bool running;
    T Add<T>(T c, int x, int y, int w, int h, string text) where T:Control {
        c.SetBounds(x,y,w,h); c.Text=text; Controls.Add(c);return c;
    }
    RecoveryUI(){
        Text="密码集   /   离线灾备"; Font=new Font("Microsoft YaHei UI",10);
        StartPosition=FormStartPosition.CenterScreen;ClientSize=new Size(620,520);
        BackColor=Color.FromArgb(244,247,252);ForeColor=Color.FromArgb(26,43,65);
        FormBorderStyle=FormBorderStyle.FixedDialog;MaximizeBox=false;
        Add(new Label(),28,24,550,40,"密码集   离线灾备").Font=new Font(Font.FontFamily,17,FontStyle.Bold);
        Add(mode,30,78,560,32,"");mode.DropDownStyle=ComboBoxStyle.DropDownList;
        mode.Items.AddRange(new string[]{"校验归档","恢复到新目录","创建完整归档"});
        Add(hint,30,118,560,52,"");
        Add(source,30,178,430,32,"").ReadOnly=true;
        Add(new Button(),470,175,120,34,"选择来源").Click+=delegate{
            if(mode.SelectedIndex==2){ChooseDir(source);return;}
            using(var d=new OpenFileDialog{Filter="密码集归档|*.mmj"})if(d.ShowDialog()==DialogResult.OK)source.Text=d.FileName;
        };
        Add(target,30,222,430,32,"").ReadOnly=true;
        Add(dest,470,219,120,34,"输出位置").Click+=delegate{ChooseDir(target);};
        Add(new Label(),30,276,120,28,"灾备口令");
        Add(pass,153,273,437,30,"").UseSystemPasswordChar=true;
        Add(new Label(),30,315,120,28,"创建时确认");
        Add(confirm,153,312,437,30,"").UseSystemPasswordChar=true;
        Add(run,30,360,560,46,"");run.BackColor=Color.FromArgb(28,103,229);run.ForeColor=Color.White;run.FlatStyle=FlatStyle.Flat;
        Add(status,30,425,560,86,"");status.ForeColor=Color.FromArgb(61,84,112);
        mode.SelectedIndexChanged+=delegate{
            source.Clear();target.Clear();pass.Clear();confirm.Clear();status.Text="";
            target.Enabled=dest.Enabled=mode.SelectedIndex!=0;confirm.Enabled=mode.SelectedIndex==2;
            run.Text=mode.Text;
            hint.Text=new string[]{"选择 .mmj 文件，检查口令和归档完整性。不会解压文件。","先校验归档，再在输出位置创建独立文件夹。恢复后仍需原主密码，设备访问码与邮件配对需重新配置。","仅使用已停止服务的数据副本或一致性快照。请将归档保存至独立位置，并妥善保存至少 16 字节的独立口令。"}[mode.SelectedIndex];
        };
        run.Click+=async delegate{await Execute();};
        FormClosing+=(o,e)=>{e.Cancel=running;};
        mode.SelectedIndex=0;
    }
    void ChooseDir(TextBox field){
        using(var d=new FolderBrowserDialog())if(d.ShowDialog()==DialogResult.OK)field.Text=d.SelectedPath;
    }
    static string Quote(string path){return "\""+path.TrimEnd('\\')+ (path.EndsWith("\\")?"\\\\":"")+"\"";}
    async Task Execute(){
        if(running)return;
        int m=mode.SelectedIndex;string password=pass.Text;
        if(source.Text==""||(m!=0&&target.Text=="")){status.Text="请先选择所需路径。";return;}
        if(Encoding.UTF8.GetByteCount(password)<16||Encoding.UTF8.GetByteCount(password)>4096||(m==2&&password!=confirm.Text)){status.Text="检查口令长度及两次输入是否一致。";return;}
        string output=Path.Combine(target.Text,"Mimaji-"+DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N").Substring(0,6)+(m==2?".mmj":""));
        string args=new string[]{"verify ","restore ","backup "}[m]+Quote(source.Text)+(m==0?"":" "+Quote(output));
        pass.Clear();confirm.Clear();running=true;Enabled=false;status.Text="处理中，请保持窗口打开…";
        try{
            string bin=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"recovery.exe");
            string result=await Task.Run(()=>{
                using(var sha=SHA256.Create())using(var input=File.OpenRead(bin)){
                    if(BitConverter.ToString(sha.ComputeHash(input)).Replace("-","")!="ENGINE_SHA256")return "校验工具不匹配，请重新解压完整工具包。";
                }
                var info=new ProcessStartInfo(bin,args){CreateNoWindow=true,UseShellExecute=false,RedirectStandardInput=true,RedirectStandardError=true,RedirectStandardOutput=true};
                using(var p=Process.Start(info)){
                    byte[] data=Encoding.UTF8.GetBytes(password);
                    try{p.StandardInput.BaseStream.Write(data,0,data.Length);}finally{Array.Clear(data,0,data.Length);p.StandardInput.Close();}
                    var err=p.StandardError.ReadToEnd();p.WaitForExit();
                    if(p.ExitCode!=0 && (err.Contains("invalid archive") || err.Contains("unexpected entry")))return "归档格式不正确或文件损坏，请重新选择完整的灾备文件。";
                    if(p.ExitCode!=0 && err.Contains("missing inbox.key"))return "缺少邮件归档密钥，请检查数据卷快照是否完整。";
                    if(p.ExitCode!=0)return err.Contains("authentication failed")?"口令不正确或归档损坏。":"未完成，请核对来源、磁盘空间和读写权限。不要使用不完整的恢复目录。";
                    return m==0?"校验通过，未写入文件。":"已完成。输出位置 "+output;
                }
            });
            status.Text=result;
        }catch{status.Text="启动失败，请确认 recovery.exe 位于同一文件夹。";}
        finally{password=null;running=false;Enabled=true;}
    }
    [STAThread] static void Main(){Application.EnableVisualStyles();Application.Run(new RecoveryUI());}
}
