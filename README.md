# PureLive for HarmonyOS (纯粹直播鸿蒙原生版)

> **Fork / 原版仓库声明**：本项目为 HarmonyOS NEXT (API 20) 原生 ArkTS / ArkUI 第三方直播聚合播放器，全面移植并复刻自原版开源仓库 [**`wzgrx/PureLive`**](https://github.com/wzgrx/PureLive)（v6.0）。

## 已复刻的完整能力矩阵

### 1. 19 大国内外直播平台 + IPTV（共 20 平台）
- **国内平台（12）**：哔哩哔哩（WBI 签名 / `buvid3`）、斗鱼（H5 `getEncryption` 迭代 MD5）、虎牙（AntiCode MD5 + 32 位旋转）、抖音（SM3 + RC4 `a_bogus` / `X-Bogus`）、快手、网易 CC、YY、AcFun、微博直播、映客、百度直播（MD5 Feed 签名）、猫耳 FM（语音直播）
- **海外平台（7）**：Twitch（GraphQL + Usher HLS）、YouTube Live（InnerTube）、CHZZK、SOOP（AfreecaTV）、Kick（IVS HLS）、TwitCasting、SHOWROOM
- **全量链接与短链导入**：支持剪贴板原生安全粘贴控件（`PasteButton`，免权限弹窗）与多行批量粘贴，自动剥离中文分享口令并解析 19 平台直链与短链（`b23.tv`、`v.douyin.com`、斗鱼/虎牙字母别名）

### 2. 首页「我的关注」与 PureLive v6 UI
- 默认首页为「关注」，顶栏 `≡` 悬浮菜单 + `已开播 / 录播 / 未开播` 实时计数分栏 + `🔍` 跨平台搜索
- 自定义关注分组标签（筛选/新建/批量归组）、置顶主播、平台筛选、热度/时间排序、并发状态刷新、多选批量管理
- **开播系统通知提醒**：基于 `@kit.NotificationKit` (`notificationManager`)，状态从未开播转为直播中时自动发系统通知
- 悬浮大圆角药丸底栏（`关注 / 热门 / 分区 / 录制中心`），平板/折叠屏自动适配左侧栏；纸白浅色 / 剧场深色 / OLED 纯黑 / 跟随系统四态主题

### 3. 直播间全功能与原生系统能力
- **原生画中画小窗**：基于 `@kit.ArkUI` `PiPWindow`（`VIDEO_LIVE` 模板），支持一键小窗与切后台自动小窗
- **多画面同看 (`MultiViewPage`)**：双画面 / 四画面同步拉流，独立 `AvPlayerEngine`，单击切换主声道与一键放大全屏
- **纯 ArkTS 直播录制中心 (`LiveRecordService`)**：无需 FFmpeg，FLV 走 `http.requestInStream` 直录、HLS 走 `.m3u8` 分片拉流拼装保存至本地 `.flv` / `.ts` 文件，支持在「录制中心」管理并直接通过 `fd://` 本地回放
- **DLNA 局域网投屏 (`DlnaCastService`)**：基于 `@kit.NetworkKit` UDP Socket 发送 SSDP `M-SEARCH` 发现电视设备，通过 UPnP `AVTransport` SOAP 投屏与停止
- **观影交互**：左滑调屏亮（`setWindowBrightness`）、右滑调音量、定时关闭（15–120 分钟）、锁屏防误触、仅听声音模式、画面适应/铺满/水平镜像、自动线路容灾切换、`AVSession` 后台播控与屏幕常亮

### 4. 弹幕引擎与智能过滤
- **6 平台实时 WebSocket 弹幕**：B站（16 字节头 + `@ohos.zlib`）、斗鱼（小端 STT）、虎牙（Tars 二进制）、抖音（Protobuf + gzip + ack）、Twitch（IRC WS）、Kick（Pusher WS）
- **高级弹幕过滤 (`DanmakuFilterEngine`)**：关键词与 `/regex/` 正则屏蔽、`★` 关键词金色标星高亮、滑动窗口重复弹幕去重、Dice 相似度折叠、3 套一键外观预设（精简/舒适/密集）+ Canvas 多轨道防碰撞渲染

### 5. 账号、IPTV EPG 与云同步
- **ArkWeb 9 平台官方登录 (`WebLoginPage`)**：支持 B站、斗鱼、虎牙、抖音、快手、YY、网易 CC、Twitch、SOOP 内置浏览器登录并直接通过 `WebCookieManager` 抓取保存 Cookie
- **IPTV + XMLTV EPG (`IptvPage` / `IptvEpgService`)**：M3U/M3U8（含请求头指令与 `x-tvg-url`）与 TXT 解析、频道搜索、自动加载 XMLTV 节目单并展示当前正在播出的节目
- **WebDAV 云同步 + 本地 JSON 备份**：兼容坚果云 / Nextcloud / Alist，支持测试连接、上传云端与从云端恢复关注

### 6. 鸿蒙平台边界说明（需 C++ NAPI 或纯桌面特有项）
- **未含桌面端特有能力**：Windows 托盘/注册表、macOS 菜单栏、Android TV 10 英尺遥控界面、WebRTC 局域网屏幕镜像
- **播放与录制内核边界**：当前采用鸿蒙原生 `AVPlayer` + 纯 ArkTS FLV/HLS 录制（零 C++ NDK 依赖），抽象接口 `LivePlayerEngine` 已预留后续接入自编译 OHOS `ijkplayer` / `libmpv` NAPI（通吃全格式硬软解、Bigo TS XOR 解密与 FFmpeg MP4 封装）的扩展点

## 本地构建与测试

```powershell
# 1. 运行核心协议、弹幕过滤、链接解析与 EPG 单元测试（10 项）
node --test .\test\core-protocols.test.mjs

# 2. 编译无签名调试 HAP（输出至 dist\purelive-harmony-unsigned.hap）
powershell -ExecutionPolicy Bypass -File .\scripts\build-unsigned-hap.ps1

# 3. 真机签名安装（需配置 build-profile.local.json5 或在 DevEco Studio 签名）
powershell -ExecutionPolicy Bypass -File .\scripts\build-and-install.ps1
```

## 许可

参照上游项目 [`wzgrx/PureLive`](https://github.com/wzgrx/PureLive)，采用 [AGPL-3.0](https://www.gnu.org/licenses/agpl-3.0.html)。
