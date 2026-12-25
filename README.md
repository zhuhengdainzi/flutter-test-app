# Flutter 测试程序

用 Flutter 写的一个测试 App，一套代码跑 iPhone 和安卓。

- 首页：计数器（带动画）
- 功能页：开关、滑杆、列表增删、弹窗
- 关于页：版本信息

## 打包

推送到 `main` 分支后，GitHub Actions 自动打包：

- iOS：云端 Mac 编译未签名 IPA，发布到本仓库 Releases（`test-app-unsigned.ipa`），需用 SideStore/AltStore 以自己的 Apple ID 签名后侧载安装（免费账号 7 天有效，需续签）。
- Android：云端编译 APK，在 Actions 的 artifacts 里下载。

注：图标等二进制文件不存仓库，CI 里用 `flutter create` 自动重新生成。
