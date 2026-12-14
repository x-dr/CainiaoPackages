# 我的包裹（CainiaoPackages）

轻量原生 iOS 快递管理工具，通过 App 内 WebKit 登录自己的淘宝账号获取菜鸟包裹，无需手动复制 Cookie 或部署服务器。

## 功能

- 菜鸟包裹：待取件、运输中、已签收、亲友件、物流轨迹、取件码、归档隐藏。
- 手动运单查询及历史记录。
- 京东物流独立登录、包裹列表和轨迹入口（接口兼容性需真机验证）。
- WidgetKit 桌面及锁屏小组件：待取件列表和取件码，签名需支持 App Groups。
- 本地缓存、下拉刷新、系统调度后台刷新、到站与取件码变化本地通知。
- 驿站身份码为实验功能，接口未确认可用。

## 构建

最低 iOS 16.0；SwiftUI + WebKit + WidgetKit；无第三方运行时依赖。部分系统功能需实际设备验证。

### macOS

```bash
brew install xcodegen
xcodegen generate
open CainiaoPackages.xcodeproj
```

使用自己的开发者团队签名，主 App 与 Widget 的 Bundle ID、App Group 和后台任务标识必须一致配置。

### Windows / Linux

直接在 [GitHub Releases](https://github.com/x-dr/CainiaoPackages/releases/latest) 下载 CainiaoPackages-unsigned.ipa，使用支持该应用及扩展签名的工具安装；也可以从 [GitHub Actions](https://github.com/x-dr/CainiaoPackages/actions) 下载测试构建产物。

### 自动发布

- main 推送后运行 Swift 回归检查、Xcode 构建、IPA 打包及 SHA-256 校验，成功后自动发布到 Releases。
- PR 仅构建与上传 Actions Artifact，不发布；手动运行 Build and release IPA and TrollStore TIPA 时，main 上可通过 publish 开关控制发布。
- Release 标签取实际 IPA 版本、Build 号和 12 位提交 SHA（例如 `v1.24-build25-abcdef123456`），同一提交重跑不覆盖现有资产。
- Releases 附带普通 IPA、TrollStore TIPA 及各自 SHA-256 校验文件，自动生成变更记录。无需额外 PAT，发布任务使用 GITHUB_TOKEN 的 contents: write 权限。

免费签名通常需要周期性续签；App Groups、Widget 和后台任务在不同签名方式（包括 LiveContainer）下可能不可用。不能将未签名 IPA 直接当作已签名 App 安装。

## 使用

1. 打开 App，点「账号」，在淘宝网页完成登录，再点「登录完成」。
2. 下拉刷新，点击包裹查看轨迹；长按复制运单号或取件码。
3. 首次成功同步建立通知基线，之后刷新发现新增到站或取件码变化时发本地通知。
4. 京东入口独立登录；手动查询可保存查询历史。

## 隐私与限制

- 仅用于查询自己的账号。登录态保存在系统 WebKit 数据存储，不上传至自建服务器。
- 收件号码保留接口原值，不进行客户端二次脱敏；服务端已掩码的号码不会尝试还原。
- 本地包裹缓存包含个人物流信息；小组件使用 App Group 共享数据。锁屏和通知仍应根据个人隐私偏好配置系统权限。
- 菜鸟 MTOP 为非官方集成，可能随上游接口变化失效；解析失败时保留已有缓存。
- 后台刷新由 iOS 决定执行时间，不是实时推送，也不保证每 30 分钟运行。
- 签名、登录、接口返回、Widget 和后台通知需在真机上验证。

## 回归检查

在具备 Swift 编译器的环境运行：

```bash
swiftc App/Models.swift App/ParcelParser.swift App/ParcelFilter.swift Shared/WidgetData.swift Tests/main.swift -o /tmp/cainiao-model-tests
/tmp/cainiao-model-tests
```

当前检查覆盖签收状态、本地模型编解码以及脱敏接口结构解析。完整 IPA 仍由 GitHub Actions 的 Xcode 构建验证。

### 包裹列表展示
- 淘宝、天猫包裹展示接口提供的店铺名称，缺失时展示原始 sellerNick；支持店铺搜索。
- 分类栏支持横向滚动；运单号、收件信息分行展示，长按包裹卡片或详情字段复制。
- 暂时隐藏不可用的京东独立账号入口及身份码入口；菜鸟中的京东快递包裹和轨迹查询不受影响。

### 高级筛选
- 首页筛选按钮打开底部面板，支持包裹类型、所属、物流状态、交易状态、快递公司、来源、收件人；同组多选取并集，不同组取交集。
- 确定后返回全部分类；可继续使用搜索与快捷分类，重置或清除筛选不修改缓存。手动查询记录独立，不应用高级筛选。
- 寄件、停滞及交易状态仅按明确接口值匹配，未验证的字段不从物流签收推断。交易状态限淘宝、天猫、闲鱼渠道；完成交易和退款状态码仍需真实样本验证。

### 小组件待取件数量不一致

Build 37 使用 App Group 容器内原子 JSON 快照同步数据，待取件没有取件码也会计数。打开 App 并刷新首页，或者进入「账号 → 小组件同步 → 重新同步小组件」。小组件会显示最后一次快照的更新时间。若显示「共享权限不可用」，检查实际安装后主 App 与 Widget 扩展的 App Groups entitlement 是否均包含同一个已授权的 group（默认项目值为 group.com.example.cainiaopackages）。无签名 IPA 本身不授予此权限；安装工具必须支持签名 App 与 Widget，并保留/正确配置 App Group。若签名工具更改 group ID，代码及双方 entitlement 必须一致。WidgetKit 时间线刷新由系统调度，不能保证即时执行。测试验证筛选及文件读写，不替代真机共享权限验证。

### 使用自定义 App Group 签名（Build 38 起）

项目默认公开构建使用原来的 App Group。自定义组必须是签名描述文件明确授权且专供该 App 与 Widget 使用的组；不要使用其他应用正在使用的共享组，因为物流快照包含运单与取件信息。

在 GitHub Actions → Build and release IPA and TrollStore TIPA → Run workflow 填写可选 `app_group`，关闭 publish。自定义组构建仅上传 Actions artifact，不发布到 Releases（公开仓库的 Actions 与产物可能公开可见）。CI 检查两个目标 Info.plist 的组标识完全相同。实际签名仍必须对主 App 与 Widget 分别授权同一组。

也可以本地 XcodeGen 生成项目后用 Xcode build setting `CAINIAO_APP_GROUP` 覆盖默认值，主 App 与 Widget 同时使用此设置。自定义组不等于授予权限，重新签名后若权限不匹配仍不可用。

### TrollStore（巨魔）专用安装包（Build 39 起）

默认 App Group 构建自动同时生成 `CainiaoPackages-TrollStore.tipa` 与普通无签名 IPA。TIPA 复用同一 Xcode 构建产物，使用 Homebrew 的 ldid-procursus 分别签入主 App、Widget 的应用标识和同一个默认 App Group，并配置各自专用 Keychain access group。构建脚本回读校验 entitlements、检查 Widget 是否存在、验证压缩包及 SHA-256。项目使用固定的项目内签名标识，不需要真实开发者证书，不使用 LCSign 专属组，不增加无沙箱或系统级权限。自定义 app_group 构建仅生成普通 IPA artifact。

在 Releases 下载 TIPA，通过系统分享菜单在已安装且兼容的 TrollStore 中打开。官方支持范围与本项目 iOS 16 最低要求的交集为 iOS 16.0–16.6.1、16.7 RC (20H18)、17.0；以 [TrollStore 官方说明](https://github.com/opa334/TrollStore) 为准。首次从其他签名方式切换时，系统可能要求重新登录或重新添加 Widget；不要为此直接删除原 App 数据。安装、App Group 实际访问、Keychain 和 Widget 注册仍需真机验证，CI 不能证明这些运行时能力。
