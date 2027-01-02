# 密码集 iOS 2.1.12 系统填充

普通 IPA 不含扩展。带 AutoFill 字样的 IPA 包含凭据提供器，需要能给扩展独立签名的工具，以及与 Apple 开发者账号对应的描述文件。两个包使用相同主应用标识，请选择其中一个安装。覆盖安装前建议导出加密备份。

## 签名

1. 在同一个开发团队为主程序和扩展分别注册标识。模板中主程序为 `cn.mimaji.personal`，扩展为 `cn.mimaji.personal.Passwords`。如果替换主程序标识，扩展也要使用对应前缀。
2. 两个标识都启用 AutoFill Credential Provider 和 App Groups，授权同一个组 `group.cn.mimaji.personal`。若无法注册这个组，需要在源码中同步替换 Vault.swift、Provider.swift 和 AutoFill.entitlements 里的组名再构建。
3. 分别创建描述文件，保留 PlugIns/Passwords.appex。使用各自描述文件和匹配的 entitlements 先签扩展再签主应用。[权限模板](AutoFill.entitlements)仅列出这两项能力，签名工具还需要填入团队和应用标识等信息。只修改权限文本不能赋予签名权限。
4. 请参考 [Apple 开发文档](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.authentication-services.autofill-credential-provider)。如果工具会删除扩展或无法提供权限，请使用普通版。

## 使用与边界

1. 主程序连接 NAS、解锁并同步，在应用设置中打开「系统自动填充 → 共享加密副本」。如果没有此项，请检查安装包、扩展和共享组签名。
2. 在 iOS 设置中搜索「自动填充」，在密码提供者中启用密码集。
3. 在支持的登录表单选择密码集，核对目标域名，再输入主密码，点选要填入的账号。只匹配 HTTPS 的同一主机和端口。请在记录的「网址」栏内填写网址。没有关联域名、不提供目标信息、仅提供 HTTP 或只有标题的记录不会被匹配。
4. 扩展读取最近一次由主程序写入的加密副本，无法自行同步 NAS。关闭开关会尝试移除共享副本。扩展不保存主密码，暂不支持静默填充、自动保存新密码或验证码填充。主程序的生物识别仅解锁主程序。
