# 我的包裹（CainiaoPackages）

轻量原生 iOS 快递管理工具，通过 App 内 WebKit 登录自己的淘宝账号获取菜鸟包裹，无需手动复制 Cookie 或部署服务器。

## 功能

- 菜鸟包裹：待取件、运输中、已签收、亲友件、物流轨迹、取件码、归档隐藏。
- 手动运单查询及历史记录。
- 中通、圆通独立登录，收件与寄件同步。
- 本地缓存、下拉刷新、系统调度后台刷新、到站与取件码变化本地通知。

## 构建

最低 iOS 16.0；SwiftUI + WebKit；无第三方运行时依赖。部分系统功能需实际设备验证。

### macOS

```bash
brew install xcodegen
xcodegen generate
open CainiaoPackages.xcodeproj
```

使用自己的开发者团队签名，主 App 的 Bundle ID 和后台任务标识须正确配置。

### Windows / Linux

直接在 [GitHub Releases](https://github.com/x-dr/CainiaoPackages/releases/latest) 下载 CainiaoPackages-unsigned.ipa，使用支持该应用签名的工具安装；也可以从 [GitHub Actions](https://github.com/x-dr/CainiaoPackages/actions) 下载测试构建产物。

### 自动发布

- main 推送后运行 Swift 回归检查、Xcode 构建、IPA 打包及 SHA-256 校验，成功后自动发布到 Releases。
- PR 仅构建与上传 Actions Artifact，不发布；手动运行 Build and release IPA and TrollStore TIPA 时，main 上可通过 publish 开关控制发布。
- Release 标签取实际 IPA 版本（例如 `v1.35`），同一提交重跑不覆盖现有资产，版本标签冲突时拒绝覆盖。
- Releases 附带普通 IPA、TrollStore TIPA 及各自 SHA-256 校验文件，自动生成变更记录。无需额外 PAT，发布任务使用 GITHUB_TOKEN 的 contents: write 权限。

免费签名通常需要周期性续签；后台任务在不同签名方式（包括 LiveContainer）下可能不可用。不能将未签名 IPA 直接当作已签名 App 安装。

## 使用

1. 打开 App，点「账号」，在淘宝网页完成登录，再点「登录完成」。
2. 下拉刷新，点击包裹查看轨迹；长按复制运单号或取件码。
3. 首次成功同步建立通知基线，之后刷新发现新增到站或取件码变化时发本地通知。
4. 中通、圆通可独立登录；未登录的渠道跳过列表同步；手动查询可保存查询历史。

## 隐私与限制

- 仅用于查询自己的账号。登录态保存在系统 WebKit 数据存储，不上传至自建服务器。
- 收件号码保留接口原值，不进行客户端二次脱敏；服务端已掩码的号码不会尝试还原。
- 本地包裹缓存包含个人物流信息。锁屏和通知仍应根据个人隐私偏好配置系统权限。
- 菜鸟 MTOP 为非官方集成，可能随上游接口变化失效；解析失败时保留已有缓存。
- 后台刷新由 iOS 决定执行时间，不是实时推送，也不保证每 30 分钟运行。
- 签名、登录、接口返回和后台通知需在真机上验证。

## 回归检查

在具备 Swift 编译器的环境运行：

```bash
swiftc App/Models.swift App/ParcelParser.swift App/ParcelFilter.swift App/AccountSyncState.swift Tests/main.swift -o /tmp/cainiao-model-tests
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

### 账号状态（Build 40）
未登录、待验证、同步成功、登录过期和同步失败分别显示。只有当前账号的成功同步才验证凭据；账号切换不会继承其他账号的验证结果。无凭据或本次运行已确认过期的平台不会发起列表同步请求；重新登录后恢复。已有缓存保留，网络失败不清空历史。状态为本次进程的验证结果，重启后重新验证。

### TrollStore（巨魔）专用安装包
Build 40 移除桌面及锁屏小组件、共享快照和 App Group 依赖。普通 IPA 与 TIPA 继续发布。TIPA 仅签主 App，保留原 application-identifier、team identifier 和 Keychain access group，校验签名 entitlement 和 SHA-256。安装与后台刷新仍需真机验证。

Build 40 / v1.35：中通 S208/S209 与 HTTP 401、圆通明确认证失效会暂停该渠道同步，首页直接提供对应平台重新登录入口，缓存保留。

### 批量复制运单号
首页工具栏多选按钮或长按包裹进入多选，可跨渠道、分类及手动查询累积勾选；全选仅当前列表（含搜索与筛选条件），取消全选不会清除其他分类的选择。复制按勾选顺序去重，每行一个运单号，不包含其他字段。
