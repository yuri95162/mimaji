[2.1.4 双端原生预览版使用和构建指南](Android/native/README.md)。以下移动端说明适用于 1.x 版本。

# 密码集 1.2.1 ｜ 个人版

> 测试分支，配套客户端为 2.1.4。CI 仅导出 mimaji-test:1.2.1，不推送镜像或修改正式版本。请用新的测试目录和独立端口，禁止两个容器同时写同一密码库。
>
> 收件箱新客户端首屏 30 封，后续通过版本号请求增量或按 ID 翻页。NAS 仅记录北京时间、事件类型和数量，保留最近 150 条。旧客户端仍可获取原有列表。新版 Worker 通过 X-Inbox-Scan 与新版 NAS 协作检查最新页并轮流复查历史页，未更新 Worker 时仍按旧模式拉取。已有归档升级时保留旧游标作为迁移边界，边界以下缺失记录可能已被删除，不会自动补回。请完整备份数据目录，保留 inbox.history 中的删除标记。

## 批量整理与云备份

在密码页点「选择」，按当前分组全选后可移到新分组或已有分组。移出分组不会删除账号。网页设置另有「管理分组」入口。编辑器支持修改原始说明、关联信息和自定义字段。主动清空网址后不再自动补回。

坚果云备份在用户手动确认后上传已保存的加密库，每次在 Mimaji 文件夹创建新文件，需使用第三方应用密码。原生客户端直连坚果云，网页由受信任的 NAS 经 HTTPS 转发，默认在备份成功后在当前设备记住凭据，支持关闭或清除。网页端使用密码库密钥加密，换主密码后需重新填写。测试请使用 compose.test.yaml 和独立端口 17893。iOS 通过系统文件导出面板选择 iCloud 云盘。备份包含密码库和回收站，不包含 NAS 邮件。可在网页「导入与备份」中选择下载的加密文件恢复。

密码集是一款在个人 NAS 上运行的网页密码管理器。电脑与手机共用一个加密库，支持 Linux AMD64，只需一个 Docker 容器。

## 使用 GitHub 自动构建

见 [GitHub Actions 发布和 NAS 拉取指南](GHCR.md)。在线部署使用 `compose.ghcr.yaml`，离线镜像仍使用 `compose.yaml`。

在线 Compose 使用 `latest` 标签。要让绿联 NAS 显示一键更新，请在 Docker「管理」中开启镜像更新检测并设置检测计划。

## 从源码构建

在仓库根目录执行以下命令。使用预制部署包时，请直接看下方导入镜像的步骤。

```sh
docker build --platform linux/amd64 -t mimaji:1.2.1 .
docker compose up -d
```

首次安装后按第 2、3 节设置 HTTPS 和设备访问码。更新已有实例时请先阅读下节。

## 手机客户端

本轮请从测试包获取 Android APK 与需自行签名的 iOS IPA。两端都直接连接密码集的 HTTPS 服务，首次验证使用数据目录内的 access.txt。NAS 继续使用原 Docker 项目。

- [Android 10+ 使用与构建](Android/README.md)
- [iOS 16+ 侧载与构建](iOS/README.md)

## 从旧版更新

1. 在「导入与备份」中下载当前加密备份，再从 NAS 单独备份原有数据。确认旧容器的 /data 使用哪个卷或主机目录。自定义挂载、证书、端口和访问码配置都要保留。
2. 在线更新可拉取原项目的 latest。离线更新时导入发布页的 tar，将原项目的 image 设为 `ghcr.io/yuri95162/mimaji:1.2.1`。若按下文为镜像添加了本地短标签，也可使用 `mimaji:1.2.1`。在原项目目录执行 docker compose up -d。图形管理器可在原项目内修改标签并重新创建容器。禁止同时启动两个写同一数据目录的实例。不要删除旧数据卷。
3. 重新连接时仍使用原有设备访问码和主密码。核对账号后再使用。新版本增加手动图标选择，若用早期版本重新保存数据，选择的图标可能会重置为自动。

## 手机端操作

| 入口 | 可以做什么 |
| --- | --- |
| 我的 → 安全检查 | 原地展开风险原因，点铅笔直接修改。点账号进入详情，再返回会保留展开位置。 |
| 编辑密码 → 分组 | 从下拉框选择已有分组，或选「新建分组」输入一次。保存后新分组会自动出现在分组列表。 |
| 我的 → 回收站 | 原地查看已删除记录，点「恢复」直接还原。展开回收站后可以清空全部记录，执行前会显示条数并要求确认。 |
| 我的 → 导入与备份、设置 | 在底部弹窗操作。左箭头返回上一步，右上角关闭整个弹窗。导入、设置保存后仍停在「我的」。 |
| 密码 → 选择 | 在当前搜索和筛选结果中多选、全选，统一分组、收藏或移至回收站。取消确认仍保留勾选。 |
| 密码 → 筛选与排序 | 按资料类型和排序方式筛选，点类型标签旁的 × 清除条件。账号列表支持左滑操作、长按复制、点右侧图标复制密码。 |
| 生成器 → 最近保存 → 全部 | 查看生成记录。可选填名字，只有按「保存记录」才入库。复制、切换长度和重新生成不会自动入库。 |
| 验证码 | 展示动态码和倒计时，点行尾按钮复制当前验证码。 |

各标签保留本次解锁中的搜索及滚动位置，锁定后清空界面状态。展开面板、详情和编辑弹窗均支持逐层返回。横屏使用紧凑布局，底部导航有独立空间。

编辑记录时可按名称或网站域名自动匹配图标，也可以手动选用 248 个本地品牌图标或 12 个文字标识。图标仅便于辨认，不代表网站可信。

清空回收站会从当前密码库永久移除记录，NAS 保存的历史备份可能仍包含旧数据。手机交互预览可直接在电脑浏览器体验。预览只使用虚构账号，刷新后会还原。真实数据请在 NAS 正式网页中录入。

## 快速预览

可在连接页点「浏览演示库」。其中只含虚构账号，刷新后还原。不要在演示模式输入真实凭据。

## 1　导入镜像

将发布页的 tar 放到源码中的 compose.yaml 旁。下面的命令针对首次离线安装，第二步为加载的镜像添加 compose.yaml 使用的短标签。在该目录打开终端，用有 Docker 权限的账号执行以下命令。

```sh
sha256sum -c SHA256SUMS.txt
docker load -i mimaji-1.2.1-linux-amd64.tar
docker tag ghcr.io/yuri95162/mimaji:1.2.1 mimaji:1.2.1
docker image inspect mimaji:1.2.1 --format '{{.Os}}/{{.Architecture}}'
docker compose up -d
docker compose ps
curl -fsS http://127.0.0.1:17890/healthz
```

应看到 linux/amd64 和 ok。若 NAS 没有 sha256sum，可使用管理界面的校验工具。若旧版 Compose 不支持 pull_policy，导入镜像后删除 YAML 中这一行再创建项目。

**图形界面**　先在 NAS 容器管理器的本地镜像页导入 tar，将 compose.yaml 的 image 改成 `ghcr.io/yuri95162/mimaji:1.2.1` 后再创建项目。选择“加载镜像”而非“从文件系统导入”。无需额外拉取基础镜像。界面不支持 Compose 时可使用下列等效命令，两种方式选一种。

```sh
docker volume create mimaji_data
docker run -d --name mimaji --restart unless-stopped --read-only --cap-drop ALL --security-opt no-new-privileges:true -p 127.0.0.1:17890:8080 -v mimaji_data:/data mimaji:1.2.1
```

镜像的运行用户为 10001:10001。默认命名卷 mimaji_data 挂载到 /data。若改成主机文件夹，请使用空的专用目录，将写权限授予该 UID 和 GID，勿对整个 NAS 目录递归改权限。一个目录只运行一个实例。不要把数据目录作为网页目录或公共共享目录。容器为最小化镜像，不含 shell、cat 或包管理器。

## 2　电脑和手机如何访问

默认配置只在 **NAS 本机** 监听 127.0.0.1 的 17890 端口。请使用 NAS 自带的反向代理配置单独的 HTTPS 站点。无需开放公网端口。

| 设置 | 值 |
|---|---|
| 来源 | HTTPS，端口 443，自选专用域名，域名解析到 NAS |
| 证书 | 域名匹配，电脑和手机均信任 |
| 目标 | HTTP，主机 127.0.0.1，端口 17890 |
| 路径 | 整个站点根路径 /，包括 /api/，不使用子目录 |
| 代理策略 | 禁用缓存，允许 GET、POST、PUT，保留 Cookie、ETag、If-Match、If-None-Match、X-Mimaji，请求体上限至少 16 MiB |

访问示例为 https://vault.example.com ，请替换成自己的域名。若反向代理本身也在容器中，请把它和密码集加入同一私有 Docker 网络，目标改为 http://mimaji:8080 ，不要在代理容器内部使用 127.0.0.1 指向其他容器。异地访问建议经 VPN 返回内网。

**只想先在电脑上试运行**　如 NAS 已开启 SSH，可在电脑终端运行以下命令并保持窗口打开，将 USER 和 NAS_IP 换成真实值。然后用 Chrome 打开 http://localhost:17890 。手机正式使用仍需前述 HTTPS。

```sh
ssh -N -L 17890:127.0.0.1:17890 USER@NAS_IP
```

直接用 http://局域网IP 访问不满足 Web Crypto 的安全上下文要求。可选直接 TLS 模式支持 TLS_CERT 和 TLS_KEY 两个环境变量，值为容器内证书链和私钥的绝对路径。需自行只读挂载证书并授予运行用户读取权限，再将监听端口绑定到指定内网 IP，使用证书对应的 HTTPS 域名访问。启用直接 TLS 后 8080 端口改用 HTTPS。

## 3　首次连接

1. 首次启动会生成独立随机设备访问码。可从数据目录读取 access.txt，或在 NAS 终端将其复制到自己的私有目录查看。不要把这个文件发给他人或放在公共目录。
   
   ```sh
   docker cp mimaji:/data/access.txt ./access.txt
   ```
   
   查看后妥善收好临时副本。也可以预先通过 MIMAJI_ACCESS 环境变量提供随机访问码，至少 20 字节，此时不再生成 access.txt。不要使用主密码作为访问码。
2. 浏览器打开 HTTPS 站点，输入设备访问码，再创建独立长主密码，最少 12 个字符。访问码授权读取和写入密文，主密码用于在浏览器内解密。服务器不能重置主密码。
3. 手机上打开同一 HTTPS 地址，输入同一个访问码和主密码。连接会话最长 7 天，容器重启后需重新连接。可以添加到主屏幕作为网页快捷方式。
4. 先新增一条虚构账号，在另一台设备上确认。解锁时每 12 秒检查一次更新，切回前台也会检查。打开编辑弹窗期间暂停自动刷新。可点详情顶部的同步状态手动检查。应用需要联网访问 NAS，不支持脱机持续编辑。

## 4　从钥集迁移

1. 保留旧文件和原浏览器数据。用日常使用的浏览器打开旧版，核对最近修改的记录，选择「我的 → 保存最新加密网页」。旧 HTML 不会自动写回最新数据。
2. 密码集解锁后进入「导入与备份 → 导入加密文件」，选择刚导出的 HTML，输入**旧版**主密码或初始解锁码。手机从「我的」进入。只在浏览器内读取内嵌数据块，不运行旧文件脚本。
3. 核对条数和回收站，再确认导入。相同编号且内容一致的记录会跳过。同编号但不同内容可另存为独立记录。不同编号同名账号会分别保留。
4. 抽查账号、密码、自定义字段、TOTP 和关联信息。下载新库加密备份并保存在 NAS 之外。验证新库和备份后再决定如何处置旧库及解锁码。

也支持 UTF-8 CSV/TSV 带表头导入，5 MiB 以内。不提供明文整库导出。旧版明文 JSON、无表头文本不能直接导入。演示模式不接受个人文件。

## 5　备份、恢复与限制

- 浏览器端使用 Web Crypto、PBKDF2-SHA256 600,000 次及 AES-256-GCM，主密码不提交给 API。服务器保存加密整库、随机访问码及必要的版本信息。站点代码由 NAS 下发，应保护 NAS 管理权限和软件更新来源。请勿在不受信任的设备解锁。
- 当前库文件为 /data/vault.json，每次写入前保留一份 previous-时间戳.json，最多 10 份。它们与当前库在同一卷中，不能替代异机备份。加密请求体最大 16 MiB。每条记录保留最近 5 次被替换的旧密码。
- 每次重要变更后下载加密备份。主密码变更会重新加密当前库，旧备份仍须旧主密码。备份含回收站、历史和设置。只对当前记录执行永久删除不会自动擦除旧备份。
- 冲突时，先点「下载未保存的加密副本」，确认文件已保存，再重新加载并解锁。导入该文件，勾选另存内容不同的同编号记录，核对后再整理。当前版本不自动合并同一条密码。解锁页内的编辑草稿仅能在本标签页自动锁定后恢复，刷新和关闭前务必先保存。
- 正常恢复可在空库中导入加密备份。整个库损坏时，保留故障卷，使用另一个全新命名卷和独立端口启动空实例，再导入已验证的备份。可用 docker cp mimaji:/data/. ./private-recovery 复制旧卷内容到私有目录，其中包含访问码，请限制目录权限。不要执行 docker compose down -v 删除数据。
- 若设备遗失，停止服务，妥善备份数据后更换设备访问码并重启，所有会话失效。已被复制的内容无法远程抹除。密码复制可能保留在系统剪贴板历史中。
- 当前为个人试用版本。已验证合成数据、浏览器流程、TLS、Windows 本机同源服务、交叉编译的静态 Linux ELF 和镜像归档。尚未在真实 NAS Docker 引擎或实体手机上运行，也未经过独立安全审计。请先用测试数据完成恢复演练。

## 版本管理与发布

运行 `python version.py` 检查版本。要发布下一版，执行一次 `python version.py --next`，然后检查改动并重新构建镜像。脚本需要 Python 3.10 或更高版本，仅维护源码时使用。末位每次加一，满十进一，例如 1.2.1 升到 1.2.1。Git 标签使用 `v` 加版本号，镜像使用 `mimaji:` 加版本号。

仅将干净的源码目录提交到 GitHub 仓库。Git 忽略规则不会过滤网页拖入的文件，也不会保护已跟踪文件。数据卷、个人配置、密钥、备份、旧版离线网页和解锁码都应放在仓库外。发布包可作为 GitHub Release 附件单独上传。

新增前端文件时请同步检查 `.gitignore`、`.dockerignore` 和 `main.go` 的嵌入清单。

## 源码与许可

预制镜像运行时无需联网拉取依赖。图标来自 Lucide，许可见 public/lucide-license.txt。部分常见网站标识使用 [Simple Icons](https://github.com/simple-icons/simple-icons) 13.21.0（CC0）和 [Lobe Icons](https://github.com/lobehub/lobe-icons) 1.107.0（MIT，见 public/lobe-license.txt），相关商标归各自权利人所有。图标均随应用本地提供，不访问第三方图标服务。

另见 [Docker 镜像加载](https://docs.docker.com/reference/cli/docker/image/load/) 和 [Web Crypto 安全上下文要求](https://developer.mozilla.org/en-US/docs/Web/API/SubtleCrypto)。

### 收件箱

将 `inbox.mjs` 中的 mimajiInbox 函数放入已有 Cloud-Mail Worker，复用其 checkRate、extractCode、stripTags。在 fetch 解析 URL 后加入 `if(url.pathname==='/api/mimaji-inbox')return mimajiInbox(request,env)`。该接口独立校验 NAS 的服务凭据，不能放在公共缓存中。

- 推荐为 /run/mimaji-private 挂载独立 Docker 命名卷并设置 MIMAJI_INBOX_PAIR=1，服务首次启动自动生成随机密钥，仅在启动日志中提供 Inbox verifier 对应的 MIMAJI_KEY_HASH。保留该卷供后续升级使用。
- 也可以为 NAS 设置 `MIMAJI_INBOX_TOKEN`（32 字节随机值的小写十六进制表示）及 `MIMAJI_MAIL_DOMAIN`。Worker 设置 `MIMAJI_KEY_HASH`（对前述 64 字符令牌本身计算 SHA-256，输出小写十六进制）及 `MIMAJI_DOMAIN`（须在 ALLOW_DOMAINS 中）。不要把令牌放进 URL、前端或版本库。
- NAS 从该域 mail 子域的 /api/mimaji-inbox 自动补收历史邮件和增量邮件，仅接收所配置域的收件地址。每批 10 封，按 ID 递增去重，每封正文保留前 48000 字符。无附件。使用原有 CM_API_BASE 和 CM_PUBLIC_TOKEN，不需要设置 D1。
- 邮件归档与主密码库分开，使用 NAS 数据目录内独立的 AES-GCM 密钥加密。已授权的设备会话可读取和删除归档。保护整个数据目录，备份应包含 inbox.key、inbox.cursor 和 inbox-*.bin。删除仅影响 NAS 归档，不删除原邮箱邮件和备份。修改域名或重建队列前需要迁移归档与游标。

## 测试版 1.2.1 离线灾备

仅在已停止服务的数据副本或只读一致性快照上运行。使用独立备份口令，建议密码管理器生成并异地保存。命令从标准输入读取口令，不要把密码写进命令行。Linux 上将口令放在仅本人可读且位于数据卷外的文件中。输出目录必须允许 UID 10001 写入。

~~~sh
docker run --rm -i --network none --read-only --cap-drop ALL --entrypoint /recovery -v /path/to/snapshot:/data:ro -v /path/to/private-output:/out mimaji-test:1.2.1 backup /data /out/review.mmj < /path/to/private-key-file
docker run --rm -i --network none --read-only --cap-drop ALL --entrypoint /recovery -v /path/to/private-output:/out mimaji-test:1.2.1 restore /out/review.mmj /out/new-restore < /path/to/private-key-file
~~~

归档含 vault.json、历史快照及已有的邮件、归档密钥、日志、游标、删除记录。不含 access.txt、外部 Worker 配对令牌和环境配置。恢复只支持新目录，测试库仍需原主密码，邮件另配相同域名及收件授权。先在隔离环境核对实际可读性。单包上限 256 MiB，使用内存处理，建议至少留出 1 GiB 内存。此格式和网页 JSON 不通用，云盘备份仍只保存密码库。

### 邮件访问保护（可选）

先升级三端。网页设置中点击邮件访问保护，生成并保存后重新打开，复制 MIMAJI_MAIL_GRANT_SHA256 环境变量到 NAS 配置，使用原数据卷重建并让各设备同步。未配置时保持原设备会话授权模式。授权码只保存在加密库内，应用解锁后通过 HTTPS 请求头提交。不要在代理日志中记录请求头。此授权码是长期凭据，不是每次解锁的密码证明。恢复更早的库或旧客户端覆盖保存可能丢失授权码，应先备份当前库并保留恢复渠道。更换库后需重新配置。后台收件独立运行。

## 1.2.1 测试配置

本版单地址取码和详情要求 NAS 已配对，缺少 64 位十六进制服务令牌返回 503。不要把令牌放在网页、查询参数或日志。Worker 需要同步集成 inbox.mjs 的 requireMailAccess，在原有交互式路由前执行下列检查，并覆盖所有别名。仅安装 NAS 镜像无法保护独立的 Worker 网址。

~~~js
if (['/api/code','/api/mail'].includes(url.pathname)) {
  const denied=await requireMailAccess(request,env)
  if (denied) return denied
}
~~~

保留原有域名和限速检查。此配置会阻止原公开网页匿名取码。若要保留独立网页，应先接入受信任的登录会话，切勿向浏览器下发 NAS 的服务令牌。用独立测试 Worker、模拟邮件检查未认证请求返回 403，然后检查已授权请求。此处与可选的库内邮件保护相互独立。

登录失败限制按 TCP 对端统计，每分钟同一来源 10 次，所有来源合计 100 次。反向代理后的设备可能共用限额，不直接信任转发请求头。网页复制后约 45 秒在前台、已获读取权限且剪贴板仍为相同纯文本时尝试清除，后台和权限受限时无法保证。Android 回到应用时复查本次复制标识。Android 填充只提供所声明域名完全匹配且没有自定义端口的账号，仍需核实应用身份。

正式发布流程仅接受与默认分支当前提交一致的源码。正式部署示例不适用于本轮测试。测试请使用 compose.test.yaml 和 127.0.0.1:17893。

## 独立邮件服务测试

此版本附带可独立使用的 inbox.worker.mjs 和 wrangler.test.toml 模板。仅用于隔离测试域，模板未绑定真实域名。不要覆盖现有 Worker。修改模板的 MIMAJI_DOMAIN、ALLOW_DOMAINS、CM_API_BASE，使用单独的测试 Cloud-Mail 实例。将测试域的 mail 子域指向独立 Worker，确保使用 HTTPS。Worker 上通过 Secret 配置 CM_PUBLIC_TOKEN 与 MIMAJI_KEY_HASH。后者来自下述测试容器的 Inbox verifier。绝不要将真实令牌写到模板或版本库。

在测试目录中设置 MIMAJI_MAIL_DOMAIN 为同一测试域，再运行以下命令。留存配对卷，重建容器后核对 verifier 未改变。

~~~sh
docker compose -p mimaji-review-121 -f compose.test.yaml -f compose.mail.test.yaml up -d
~~~

独立入口只处理三条受保护的邮件接口，不提供公开网页。单地址只显示最近 50 封，详情也限定在这 50 封之内。仅识别部分带关键词的数字验证码，完整邮件正文按纯文本显示。全域归档仅包含所配置的根域。收件测试须验证 Cloud-Mail 上游支持按收件地址查询。旧站点接口仍需单独接入鉴权或停用。本轮没有修改线上路由。
