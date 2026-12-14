# LicenseDemo：生成可自行签名的 IPA

这里是「带了注册码授权」的最小可运行工程，用来验证整套逻辑，也用来产出你要自己签名的 IPA。

## 一句话说明

**IPA 必须在这台机器之外生成**：编译 iOS 应用需要 macOS + Xcode，Windows 上没有 iOS SDK、没有 `xcodebuild`、没有 `codesign`，所以这一步只能在 Mac 上做。这里给的是可直接编译的工程和脚本，不是编译好的安装包。

## 方式一：没有 Mac —— 用 GitHub Actions 编译（推荐）

仓库里已经放好 `.github/workflows/build-ipa.yml`，GitHub 会分配一台 macOS 机器帮你编译，产出未签名 IPA。全程在 Windows 上操作。

1. 注册/登录 GitHub，新建一个仓库（Private 也行）。
2. 把 `app-license` 整个目录推上去（或用网页的 "upload files" 上传）。
3. 打开仓库的 **Actions** 标签页，左侧选 **Build unsigned IPA** → 右侧 **Run workflow**。
4. 等 3～5 分钟，进入这次运行记录，页面底部 **Artifacts** 里下载 `LicenseDemo-unsigned-ipa`。
5. 解压得到 `LicenseDemo-unsigned.ipa`，用 **Sideloadly** 或 **AltStore** 在你自己的 Windows 上签名安装。

几个要点：

- **免费额度**：私有仓库的 macOS runner 按 10 倍计费，免费账户约 2000 分钟/月，折算 macOS 约 200 分钟，够构建十几次。公开仓库的 macOS 分钟数完全免费。
- **别把密钥推上去**：`server/keys/` 和 `server/.env` 已经在 `.gitignore` 里，推之前再确认一次没被强制添加（`git status` 里不该出现它们）。
- **编译节点**：workflow 用的是 `macos-15`（Xcode 16）。如果报 SDK 版本问题，把 `runs-on` 改成 `macos-14`。
- 触发方式除了手动，推到 `ios/` 目录下也会自动触发。

## 方案二：有 Mac —— 本地编译

```bash
cd ios/LicenseDemo

# 1) 生成 Xcode 工程（二选一）
brew install xcodegen && xcodegen generate
#    或者：打开 Xcode 新建一个 App 工程，把 LicenseDemo/ 和 ../License/ 里的 .swift 拖进去

# 2) 编译并打包成未签名 IPA
chmod +x build-ipa.sh
./build-ipa.sh
```

产出 `LicenseDemo-unsigned.ipa`，把这个文件拿去签名即可。

## 签名方式对照

| 你有的东西 | 工具 | 限制 |
|---|---|---|
| 普通 Apple ID | Sideloadly / AltStore | 7 天到期需重签，最多 3 个 app，Bundle ID 不能和已装的冲突 |
| 付费开发者账号（$99/年） | Xcode 直接 Run，或 codesign | 证书一年，设备需在描述文件里 |
| 企业证书 | 重签 + OTA manifest | 苹果随时吊销，别用于公开分发 |
| TrollStore 设备 | 直接安装未签名 IPA | 只支持特定系统版本 |

### 其他没有 Mac 的路子

| 方式 | 成本 | 适用场景 |
|---|---|---|
| 云 Mac 租用（MacinCloud / MacStadium / AWS EC2 Mac） | 约 $1～2/小时 | 需要在 Xcode 图形界面里真机调试、改工程配置 |
| Codemagic / Bitrise / AppCircle | 免费额度 + 付费 | 网页绑定仓库，流程和 GitHub Actions 类似，签名配置更傻瓜 |
| Xcode Cloud | 需 $99 开发者账号 | 要上 TestFlight 或 App Store 时最省事，CI 直接在苹果侧跑 |

**两个常见误解**，别踩：

- **Sideloadly / AltStore 不能编译**。它们只做「拿现成 IPA → 重签 → 装机」，没有 IPA 时什么也做不了。所以顺序一定是先编译、后签名。
- **别用来路不明的"在线 IPA 打包"网站**。这类站点要么收了你的 Apple ID 和源码，要么塞了后门；能自己走 GitHub Actions 就别冒这个险。


重签命令参考（有证书时）：

```bash
unzip -q LicenseDemo-unsigned.ipa -d tmp
codesign -f -s "Apple Development: 你的名字 (TEAMID)" \
  --entitlements entitlements.plist \
  tmp/Payload/LicenseDemo.app
cd tmp && zip -qry ../LicenseDemo-signed.ipa Payload
```

## 接你自己的 app

1. 把 `../License/*.swift` 拖进你的工程 target。
2. `LicenseToken.swift` 的 `publicKeyBase64` 用你服务器的公钥。
3. `LicenseManager.swift` 的 `licenseBaseURL` 改成你的域名（HTTPS）。
4. 根视图用 `LicenseGate(manager:) { 你的主界面 }` 包一层。
5. 关键功能入口再补 `if license.isUnlocked { ... }`。

## 工程结构

```
LicenseDemo/
├─ project.yml              XcodeGen 配置（iOS 16+，关闭签名）
├─ build-ipa.sh             一键编译 + 打包未签名 IPA
└─ LicenseDemo/
   ├─ App.swift             入口，套 LicenseGate
   ├─ ContentView.swift     演示界面：状态展示 + 受控功能
   └─ Info.plist            由 project.yml 自动生成
```

## 常见报错

- `xcodebuild: error: scheme not found`：`project.yml` 里的 target 名和 `SCHEME` 不一致，改 `SCHEME=xxx ./build-ipa.sh`。
- `No signing certificate found`：本项目已设 `CODE_SIGNING_ALLOWED=NO`，若仍报错，说明你在 Xcode GUI 里点了 Run，改用脚本。
- 装机后闪退：多半是签名时没带正确的 entitlements，或证书和设备 UDID 不匹配。
