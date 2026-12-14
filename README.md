# App 注册码激活系统（Swift 客户端 + Node 服务端）

一套「注册码 → 联网激活 → 本地验签 → 定期续期」的授权方案。核心是 **Ed25519 非对称签名**：签发私钥只在服务端，客户端只编进 32 字节公钥，因此拿到 app 二进制也无法伪造授权或做注册机。

## 目录

```
app-license/
├─ docker-compose.yml          一条命令起服务（可选）
├─ Caddyfile                   HTTPS 反代 + 管理台 Basic Auth
├─ Makefile                    init / dev / codes / up / backup 等快捷命令
├─ .env.example                compose 变量（域名、证书邮箱、密码哈希）
├─ server/                     Node 服务端
│  ├─ Dockerfile               多阶段构建，非 root 运行
│  ├─ docker-entrypoint.sh     首次启动自动生成密钥并打印公钥
│  ├─ src/store.js             注册码生成、状态机、SQLite
│  ├─ src/license.js           Ed25519 签发 / 公钥导出
│  ├─ src/server.js            激活、续期、换机、吊销、管理接口
│  ├─ public/admin.html        卡密管理台（单文件网页）
│  ├─ scripts/init-keys.js     生成密钥对（只跑一次）
│  ├─ scripts/gen-codes.js     批量出码 + 导出 CSV
│  └─ .env.example
└─ ios/
   ├─ License/                  Swift 授权模块
   │  ├─ KeychainStore.swift      Keychain 读写
   │  ├─ DeviceIdentity.swift     设备指纹
   │  ├─ LicenseToken.swift       token 验签（公钥在这）
   │  ├─ LicenseManager.swift     校验状态机、激活、静默续期
   │  ├─ SecurityCheck.swift      越狱 / 注入 / 调试 / 包体自检
   │  └─ ActivationView.swift     激活页 + LicenseGate 门禁
   └─ LicenseDemo/              可编译的示例工程（生成未签名 IPA）
      ├─ project.yml             XcodeGen 配置
      ├─ build-ipa.sh            一键编译 + 打包
      └─ LicenseDemo/            App 入口与演示界面
```

## 零、当前状态（已经配好的部分）

这台机器上已经完成初始化，可以直接用：

| 项目 | 状态 |
|---|---|
| `server/.env` | 已生成，`ADMIN_TOKEN`、`CODE_CHECK_SECRET` 都是随机 48 位 |
| `server/keys/` | 已生成 Ed25519 密钥对，`private.pem` 权限 600 |
| `ios/License/LicenseToken.swift` | 公钥已写入，不用再手填 |
| `server/node_modules` | 已安装（104 个包） |
| `server/data/` | 空的，首次启动自动建库 |

直接启动本地服务：

```bash
cd server && npm start
# 或回到根目录：make dev
```

然后浏览器打开 `http://127.0.0.1:8787/admin-ui`，Token 从 `server/.env` 里取：

```powershell
Select-String -Path server\.env -Pattern ADMIN_TOKEN
```

**只有你自己能做的三件事**（我做不了）：

1. 域名解析：把域名 A 记录指到服务器（HTTPS 要靠它签证书）
2. 服务器上装 Docker（这台 Windows 上没装，所以镜像没实际构建过）
3. Apple 开发者证书：编译和签名你的 app

## 一、服务端跑起来（从零开始的情况）

```bash
cd server
npm install
npm run init-keys          # 生成 keys/private.pem 与 keys/public.raw（幂等，已存在则跳过）
cp .env.example .env       # 填 ADMIN_TOKEN、CODE_CHECK_SECRET
node --env-file=.env src/server.js
```

也可以用根目录的 Makefile 统一操作：

```bash
make init      # 补齐 .env 和密钥
make dev       # 本地起服务
make codes COUNT=100 DAYS=365 NOTE=首批
make pubkey    # 打印客户端公钥
```

启动时终端会打印两行关键信息：

- `public key (base64 raw ...)` —— 复制到 iOS 端 `LicenseToken.swift`
- 监听端口（默认 8787）

出码：

```bash
node --env-file=.env scripts/gen-codes.js --count 50 --plan pro --days 365 --note "首批"
```

会打印 50 张形如 `XXXXX-XXXXX-XXXXX-XXXXX` 的卡密，并在 `server/` 下生成 CSV。

## 一·五、管理台（网页）

服务启动后打开：

```
http://localhost:8787/admin-ui
```

首次进入输入 `.env` 里的 `ADMIN_TOKEN`，Token 只存在浏览器的 sessionStorage，关标签页即失效。页面提供：

- 顶部统计：总数 / 未使用 / 已激活 / 已吊销
- 批量生成：数量、套餐、天数、备注，生成后可一键复制全部或下载 CSV
- 列表：按状态筛选、按注册码/设备指纹/备注搜索、分页
- 单条操作：复制、延期（未激活的改“激活后有效天数”，已激活的改到期时间，支持负数缩短）、吊销
- 导出当前页 CSV

页面文件本身在 `server/public/admin.html`，不含任何密钥；所有数据请求仍走 `/admin/*` 并用 `x-admin-token` 校验。**部署到公网时**，建议给 `/admin-ui` 和 `/admin` 一起加一层 Nginx Basic Auth 或 IP 白名单。

## 二、iOS 端接进去

1. 把 `ios/License/*.swift` 拖进工程（勾选 target）。
2. 改两处常量：
   - `LicenseToken.swift` → `publicKeyBase64`（服务端启动打印的那串）
   - `LicenseManager.swift` → `licenseBaseURL`（你的 HTTPS 域名）
3. 根视图套门禁：

```swift
@main
struct MyApp: App {
    @StateObject private var license = LicenseManager()
    var body: some Scene {
        WindowGroup {
            LicenseGate(manager: license) { ContentView() }   // 未激活时只会看到激活页
        }
    }
}
```

4. 需要收费的功能入口再加一次 `if license.isUnlocked { ... }`，别只靠根视图一处（便于以后做「免费版 + 内购解锁」）。
5. `Info.plist` 里如果用到 `UIApplication.canOpenURL` 的越狱检测，在 `LSApplicationQueriesSchemes` 加上 `cydia`。

## 二·五、生成 IPA（不需要 Mac）

Windows 上编译不出 iOS 安装包——没有 iOS SDK、`xcodebuild`、`codesign`，这不是配置问题。但**没有 Mac 也能出 IPA**：仓库里带了一个 GitHub Actions 工作流，让 GitHub 的 macOS 机器替你编译。

最省事的路径（全程 Windows）：

1. 把 `app-license` 推到 GitHub（私有仓库也可以）
2. 仓库 → **Actions** → **Build unsigned IPA** → **Run workflow**
3. 3～5 分钟后在运行记录的 **Artifacts** 里下载 `LicenseDemo-unsigned-ipa`
4. 解压得到未签名 IPA，用 **Sideloadly** 在 Windows 上签名装机

有 Mac 的话，本地一条命令即可（`ios/LicenseDemo/` 是可直接编译的最小工程）：

```bash
cd ios/LicenseDemo
brew install xcodegen && xcodegen generate
./build-ipa.sh
```

签名对照：

| 你有的东西 | 工具 | 限制 |
|---|---|---|
| 普通 Apple ID | Sideloadly / AltStore | 7 天到期、最多 3 个 app |
| 付费开发者账号 | Xcode 或 `codesign` | 证书一年，设备需在描述文件里 |
| 企业证书 | 重签 + OTA manifest | 随时可能被吊销 |

注意：**Sideloadly / AltStore 只签名不编译**，必须先有 IPA。细节见 `ios/LicenseDemo/README.md`。

## 三、校验逻辑（LicenseManager 的状态机）

启动顺序：

1. 环境自检（越狱 / 动态库注入 / 调试器 / 包体完整性）→ 异常则清本地授权，要求重激活。
2. 读 Keychain 中的 token → 用内置公钥验签 → 失败即判定被篡改。
3. 比对 token 里的 `device` 与本机指纹 → 不一致进「换机解绑」流程。
4. 时钟回拨检测（上次校验时间存在 Keychain，回拨超过 5 分钟即视为异常）。
5. `now < exp` → 已激活；距到期小于 3 天时后台静默续期。
6. `now > exp` → 先问服务端：服务端说 expired 就锁死；网络不通才进 7 天离线宽限。

## 四、必改清单（上线前逐项确认）

| 位置 | 内容 |
|---|---|
| `LicenseToken.swift` | `publicKeyBase64` 换成真实公钥 |
| `LicenseManager.swift` | `licenseBaseURL` 换成你的域名，必须 HTTPS |
| `server/.env` | `ADMIN_TOKEN`、`CODE_CHECK_SECRET` 都要长随机串 |
| 服务器 | `keys/` 目录权限 600，禁止进 git、禁止进任何客户端包 |
| 反向代理 | 只暴露 `/v1/*` 与 `/healthz`；`/admin` 建议只对内网或加 IP 白名单 |
| 数据库 | `data/license.db` 定期备份，丢了等于所有码失效 |

## 五、自测清单

1. 出 1 张码，激活 → 应拿到 token，杀进程重启仍为已激活。
2. 同一张码在另一台设备激活 → 应返回 409 `device_mismatch`。
3. 手动把 Keychain 里 token 改一个字符 → 重启应回到激活页（验签失败）。
4. 手动把系统时间调到 2 年后 → 应触发时钟回拨/过期逻辑。
5. 后台调 `/admin/codes/:code/revoke` → app 下次续期时被锁。
6. 断网 + 把 token 的 exp 调成昨天 → 应进入 7 天宽限期。

## 六、Docker 部署（一条命令起服务）

`app-license/docker-compose.yml` 已经配好：镜像基于 `node:22-bookworm-slim`，两个命名卷分别存数据库和密钥，容器重建不会丢。

```bash
cd app-license
cp server/.env.example server/.env     # 必须先做，填 ADMIN_TOKEN / CODE_CHECK_SECRET
docker compose up -d --build
docker compose logs -f license         # 首次启动会打印客户端要用的公钥
```

首次启动会自动生成 Ed25519 密钥对并存进 `app-license-keys` 卷，之后重启直接复用。

常用操作：

| 目的 | 命令 |
|---|---|
| 查看公钥 | `docker compose exec license node -e "process.stdout.write(require('./src/license').publicKeyRawBase64())"` |
| 看日志 | `docker compose logs -f --tail 100 license` |
| 备份数据库 | `docker run --rm -v app-license-data:/data -v ${PWD}:/backup alpine cp /data/license.db /backup/license.db` |
| 升级 | `docker compose up -d --build` |
| 停止 | `docker compose down` |

**两条硬性注意**：

1. **不要用 `docker compose down -v`**。`-v` 会连同卷一起删掉，等于删库 + 删私钥，所有已签发的 license 立即全部失效（客户端公钥对不上了）。
2. **容器只监听 8787 明文**。公网部署必须用 Nginx / Caddy 反代加 HTTPS，并给 `/admin` 和 `/admin-ui` 加 Basic Auth 或 IP 白名单，不要直接把 8787 暴露出去。

排错：如果 `up` 报 `env file ... not found`，就是漏了第 2 行的 `cp`；如果 8787 被占用，改 compose 里的 `ports` 左侧端口即可。

## 六·五、HTTPS 反代（Caddy，自动证书）

`Caddyfile` 已配好：自动申请 Let's Encrypt 证书、`/admin` 与 `/admin-ui` 加 Basic Auth、其余路径反代到应用。只有加 `--profile tls` 才会启动 Caddy。

```bash
cd app-license
cp .env.example .env          # 填 DOMAIN / ACME_EMAIL / ADMIN_USER / ADMIN_HASH
# 生成密码哈希（把 "你的密码" 换成实际密码）：
docker run --rm caddy:2-alpine caddy hash-password --plaintext '你的密码'
# 把输出的 $2a$14$... 填到 .env 的 ADMIN_HASH

docker compose --profile tls up -d --build
```

前置条件只有两条：域名 A/AAAA 记录已经指向这台服务器；服务器的 80、443 端口放通（Let's Encrypt 验证要用 80）。

装好之后：

| 地址 | 用途 | 鉴权 |
|---|---|---|
| `https://你的域名/v1/*` | 客户端激活、续期 | 无（靠设备指纹 + 签名） |
| `https://你的域名/admin-ui` | 卡密管理台 | Basic Auth + ADMIN_TOKEN |
| `https://你的域名/admin/*` | 管理接口 | Basic Auth + ADMIN_TOKEN |
| `https://你的域名/healthz` | 健康检查 | 无 |

几点说明：

- 应用容器现在**只绑 `127.0.0.1:8787`**，外网无法绕过 Caddy 直连，这是有意为之。本地调试直接开 `http://127.0.0.1:8787/admin-ui`。
- `ADMIN_HASH` 留空会让 Caddy 启动失败并报 `basic_auth: invalid hash`，这是保护，不是 bug。
- 证书、账户密钥存在 `app-license-caddy-data` 卷里，重建容器不会重复申请，避免触发 Let's Encrypt 频率限制。
- 想先本地验证配置，用 `local_certs` 全局指令（Caddyfile 里已注释），走本地 CA。
- 老版本 Caddy（< 2.8）把 `basic_auth` 改成 `basicauth`，其余不变。

## 七、这套方案挡得住什么、挡不住什么

挡得住：改本地标志位、换 token、卸载重装重复试用、一码多机、简单重签分发（包体自检 + 服务端绑定）。

挡不住：越狱设备上内存级 hook（Frida 改 `isUnlocked` 返回值）。对抗它的正确做法不是把校验写得更复杂，而是 **把关键能力放服务端**——例如云端处理、账号数据、持续更新的内容，客户端只做展示。
