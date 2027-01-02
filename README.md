<p align="center"><img src="public/logo.svg" width="84" alt="密码集图标"></p>

在手机「设置 → 检查更新」中直接读取 GitHub 公开发行版，无需 GitHub 令牌或 NAS 更新目录。旧版手机首次请手动安装对应文件。手机端版本取自附件名，NAS 版本取自发布标签。

- Android 下载 APK 后核对 SHA-256、应用标识、版本和原签名，交给系统确认安装。
- iOS 选择普通版或 AutoFill 版。IPA 未签名，请使用原账号和应用标识重新签名覆盖安装。
- NAS / 网页端沿用原有数据卷及部署配置。已运行 NAS 1.2.5 或 1.2.6 的用户无需为手机检查更新而升级 NAS。

升级前请备份加密库，勿卸载原应用。GitHub 不可用时仍可使用原 NAS 同步。
# 密码集 1.2.7 · Mimaji

把个人密码库放在自己的 NAS 上。在电脑浏览器里整理账号，在 Android 和 iPhone 上查看、生成和填充密码。三端同步同一份加密库，邮件收件箱可按需启用。

[![正式版](https://img.shields.io/github/v/release/yuri95162/mimaji?label=Release)](https://github.com/yuri95162/mimaji/releases/latest)
[![跨端回归](https://github.com/yuri95162/mimaji/actions/workflows/regression.yml/badge.svg?branch=main)](https://github.com/yuri95162/mimaji/actions/workflows/regression.yml)
[![Android 签名](https://github.com/yuri95162/mimaji/actions/workflows/android-release.yml/badge.svg)](https://github.com/yuri95162/mimaji/actions/workflows/android-release.yml)

**[下载正式版](https://github.com/yuri95162/mimaji/releases/latest) · [部署与恢复](GUIDE.md) · [手机端指南](Android/native/README.md) · [更新记录](CHANGELOG.md) · [安全说明](SECURITY.md)**

## 选择你的设备

| 平台 | 安装方式 | 首次使用 |
| --- | --- | --- |
| NAS · Linux AMD64 | [Docker Compose](compose.ghcr.yaml) | 保留数据卷，配置独立 HTTPS 地址 |
| Web | 浏览器打开 NAS 地址 | 先试用虚构数据演示库，或验证设备并创建密码库 |
| Android 10+ | [正式签名 APK](https://github.com/yuri95162/mimaji/releases/latest) | 保留旧应用，使用同签名版本覆盖安装 |
| iOS 16+ | [未签名 IPA](https://github.com/yuri95162/mimaji/releases/latest) | 普通版和 [自动填充版](iOS/AutoFill.md) 二选一，需自行签名 |

## 日常使用

- **分类登记**　按登录账号、银行账户、邮箱、API 或证件选择模板，也可以新建空分组，补充自定义字段。
- **登录与取码**　生成随机密码，查看 TOTP 动态口令。在手机系统中启用自动填充后，请核对目标应用和域名。
- **离线查看**　已在线解锁并生成缓存的手机可离线只读。短暂切后台会遮挡内容，超过空闲时间才需重新解锁。
- **整理与迁移**　网页支持导入加密备份和 CSV，整理重复记录。遇到同步冲突，先下载未保存的加密副本。
- **备份**　可下载加密库、设置 NAS 定时备份，或备份到坚果云。上传坚果云后会读回校验。iOS 还可选择 iCloud 云盘目录。

## 首次部署

在装有 Docker Compose 的 NAS 上新建项目目录，下载 [compose.ghcr.yaml](compose.ghcr.yaml) 后执行以下命令。默认跟踪 latest，需要固定版本时将 image 改为 `ghcr.io/yuri95162/mimaji:1.2.7`。

~~~sh
docker compose -f compose.ghcr.yaml pull
docker compose -f compose.ghcr.yaml up -d
curl -fsS http://127.0.0.1:17890/healthz
~~~

1. 在 NAS 本机确认返回 `ok`。默认端口仅供本机访问。将独立 HTTPS 域名反向代理到 `http://127.0.0.1:17890`，不要直接把 HTTP 端口开放到公网。
2. 在私有目录中执行 `docker cp mimaji:/data/access.txt ./access.txt`，妥善保管设备访问码。如果自行设置了 `MIMAJI_ACCESS`，请使用配置的值。
3. 打开 HTTPS 地址，验证设备并设置独立的主密码。**主密码无法找回**，请将恢复所需信息另存于安全位置。
4. 手机上填写同一 HTTPS 地址并配对。先用虚构记录验证双向同步，再迁移真实数据。

已有实例请先阅读 [升级与备份步骤](GUIDE.md)。请沿用原有挂载，不要让两个容器同时写入同一数据目录。

## 可选邮件功能

普通密码管理和 TOTP 不依赖邮件服务。要使用邮件验证码，先按 [收件箱指南](GUIDE.md#收件箱) 配置邮件域和 Worker，再到网页版「设置 → 邮件访问保护」启用自动配对。已有手动授权优先。手机同步密码库即可使用。

**升级提醒**　未完成授权时暂停收件，NAS 仍会清理超过 168 小时的邮件。邮件归档使用独立密钥，下载的密码库备份不包含邮件。

## 开发与维护

| 模块 | 入口 |
| --- | --- |
| NAS 与网页 | [Go 服务](main.go) · [前端资源](public/) · [镜像发布](GHCR.md) |
| 原生客户端 | [Android · Kotlin / Compose](Android/native/) · [iOS · SwiftUI](iOS/Native.swift) |
| 邮件与恢复 | [Worker](inbox.worker.mjs) · [恢复工具](recovery.go) |
| 质量检查 | [跨端回归](.github/workflows/regression.yml) · [Android 正式签名](.github/workflows/android-release.yml) |

欢迎通过 [Issues](https://github.com/yuri95162/mimaji/issues) 提交可复现的问题。请使用虚构数据，附上系统版本、应用版本、操作步骤及预期行为。涉及隐私请先阅读 [安全说明](SECURITY.md)。

第三方图标与商标归相应权利人所有，详见 [来源与许可](GUIDE.md#源码与许可)。仓库暂未声明项目整体的开源许可证。
