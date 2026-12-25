# 文件互传

手机（安卓 + 苹果）与电脑（Windows）在同一 WiFi 下互传文件和文字。
一个 App 两种模式，启动页顶部切换：

- **电脑模式**：开启服务后显示二维码（内含局域网 IP、端口 8765、6 位配对码）；
  可选择文件共享给手机下载；手机上传的文件保存在应用文档目录的 `received` 文件夹；
  可收发文字消息。
- **手机模式**：扫码配对（或手动输入 IP:端口+配对码）；可发文字、选文件上传（带进度）、
  查看并下载电脑共享的文件。配对信息会被记住，下次自动连接。

第二版计划：异地中转（不在同一 WiFi 时经服务器转发）。

## 协议

局域网 HTTP REST，全部请求需带配对码（请求头 `x-token` 或 query 参数 `token`）：

| 接口 | 说明 |
| --- | --- |
| `GET /ping` | 连通性检查，返回电脑名 |
| `GET /messages` | 消息列表（手机轮询） |
| `POST /message` | 手机发文字 `{"text": "..."}` |
| `POST /upload` | 手机上传文件，文件名在 `x-filename` 头（URL 编码），body 为文件流 |
| `GET /files` | 电脑共享文件列表 |
| `GET /download?id=` | 下载电脑共享的文件 |

## 打包

推送到 `main` 分支后，GitHub Actions 自动打包：

- iOS：云端 Mac 编译未签名 IPA，发布到本仓库 Releases，需用 SideStore/AltStore
  以自己的 Apple ID 签名后侧载安装（免费账号 7 天有效，需续签）。
- Android：云端编译 APK，发布到 Releases，可直接安装。
- Web：发布到 GitHub Pages（网页版只能用手机模式发消息/上传，电脑模式需原生 App）。
- Windows：见 `WINDOWS_JOB.md`（待合并进 workflow）。

注：图标等二进制文件不存仓库，CI 里用 `flutter create` 自动重新生成。
