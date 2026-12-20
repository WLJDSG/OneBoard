# 移动端交互测试

本目录默认通过 XCUITest 操作独立测试画面。使用测试专属的钥匙串服务和偏好域，常规构建不包含合成对端。

- [RemoteUITestCase.swift](RemoteUITestCase.swift) 启动应用，选择隔离测试进程的授权方式，输入测试配对码，等待真实 WebRTC 连接，核对拒绝和授权。
- [PairingFlowTests.swift](PairingFlowTests.swift) 从主屏幕点开 OneBoard，验证六位码输错后重试、仅本次连接、信任后保存并重启核对、三种待命结果及忘记设备。保留 32 位码、取消、超时、失败重试、退后台与旧版手动记住设备。
- [WorkspaceTests.swift](WorkspaceTests.swift) 包含 `VideoQualityTests` 和 `WorkspaceTests`。前者用两帧交替的高清合成画面核对接收端解码尺寸，后者验证小画面不放大，交替操作画面和触控板，用接收端计数核对单击、双击、长按、缩放平移后的坐标与只看权限。覆盖偏心捏合、旋转、全屏、键盘、演示、设置、应用打开确认与取消、撤权后保持只看、纯触控板横屏、速启键固定、数字组合键锁定与快捷搜索入口。iPad 模拟器还测试外接指针滚轮，并使用系统照片 App 作为分屏搭档。指针滚动由 XCUI 发送，不能代替双指同向滑动。
- [AttachmentTests.swift](AttachmentTests.swift) 核对附件移除、拒绝、重试、分片文稿和图片。模拟器走系统照片选择器并取消系统文件选择器。实体设备直接暂存合成文稿和内置图标。

- [LiveMacTests.swift](LiveMacTests.swift) 在本人在场的物理 iPhone 与同网 Mac 间扫码、验证连接即控、向测试文稿发送标记，分别核对本次连接、自动保存及重连。

## 运行方式

先按[移动主控说明](../README.md)准备 WebRTC、对应架构的 Rust 静态库和 XcodeGen。模拟器从仓库根目录运行 `python3 OneBoardMobile/test-interactions.py both`，也可选择 `iphone` 或 `ipad` 并追加 `RemoteUITests/WorkspaceTests` 等测试名。脚本在独立英文路径生成临时工程，只操作自行创建和记录的测试设备。结果保存在项目内 `.build-work/remote/`，不使用个人模拟器。

已授权的物理设备用同一套用例，先在 OneBoardMobile 下运行 `xcodegen generate`。在开发签名已准备好且设备已解锁、允许 UI 自动化后，指定该设备的 destination，使用 `RemoteInteraction` scheme、Debug 配置、`SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG ONEBOARD_REMOTE_UI_TESTS"` 和 `REMOTE_USE_CLOUD=NO` 构建测试包。仅运行该设备的 RemoteUITests，关闭并发执行和设备截屏留存。测试后用常规 OneBoardMobile scheme 覆盖安装，不保留测试入口。

授权和画面来自[测试对端](../../Plugins/com.oneboard.plugin.remote-desktop/Verification/MobileFixture.swift)。常规场景只发现应用内的两个回环端口，等待对端用 5 秒测试期限触发生产连接超时处理。六位码用例在专用测试进程中额外启动一个回环端口，用固定测试短码和每次新生成的随机邀请执行 OPAQUE 验证与 AES-GCM 解封，随后建立 TLS、WebRTC 和 H.264 画面通道。测试进程通过 `ONEBOARD_TEST_PAIRING_CHOICE` 选择仅本次或信任，信任模式对保存回执验签后，通过 `ONEBOARD_TEST_PAIRING_GRANTS` 模拟已保存未授权、观看或文稿授权。钥匙串仅使用测试服务，按新增设备条目执行忘记操作。

应用缓存中 OneBoardTestEvents.jsonl 只记录有界的测试事件和匹配结果。测试对端不采集屏幕，不向系统注入键鼠，不发送到云端。回环验证无法证明真实 Bonjour、跨设备控制、无人值守权限或系统身份认证可用。

## 真机与实际 Mac 联调

准备独立的多行测试文稿，在共享显示器中间打开，确保窗口完全在屏内，插入点在首行。关闭私人内容。沿用上面的设备签名与禁止截屏留存配置，将编译条件替换为 `DEBUG ONEBOARD_LIVE_MAC`，运行器环境变量 `ONEBOARD_TEST_DOCUMENT=ready` 仅在本人确认测试文稿就绪后设置。必须指定单个用例，不带合成对端编译条件。

1. `RemoteUITests/LiveMacTests/testScanAndOperate` 需要唯一同网邀请。本人对准二维码，Mac 点「仅本次连接」，按系统提示选屏，确保 Mac 使用美式输入法且测试文稿处于前台。核对文稿两行分别出现 OBLIVE 和 TEST。
2. 首次只做配对时选 `RemoteUITests/LiveMacTests/testScanAndRemember`，扫码后由 Mac 用户点「保存并信任」，核对授权范围并选屏。手机自动保存。确认手机断开后出现已记住的设备条目，在 Mac 首页点该设备核对「设备权限」。已保存的设备直接进入下一步，重连时不再创建临时邀请。
3. 在 Mac 为这台设备设置限时授权、选择屏幕及桌面控制，保持文稿在前台。仅当手机只记住该测试 Mac 时运行 `RemoteUITests/LiveMacTests/testTrustedMacAndOperate`，本人在手机验证身份。检查 OBRETURN 和 TEST实际落点，并在测试结束后收回测试授权。
4. 选用长宽比介于 4∶3 至 16∶9 且原始像素高度不少于 1080 的横向屏幕，让测试画面持续变化。运行 `RemoteUITests/LiveMacTests/testTrustedMacQuality`，切到另一档再恢复原选择，检查当前档位。若协商上限为 720p，记录受限。静止桌面需等下一次画面更新才能确认切换。

自动断言仅检查手机状态、接收画面尺寸和输入动作。必须另行核验 Mac 文稿及是否出现本机确认，锁屏另按[验收步骤](../../docs/架构与技术/远程桌面锁屏验收.md)操作。

非输入验证使用 `ONEBOARD_TEST_LAYOUT=ready`，单独运行 `RemoteUITests/LiveMacTests/testCurrentSessionLayout`。该用例在当前会话或唯一已保存 Mac 上检查控制状态、纯触控板自动横屏、返回画面、短暂后台、已绑定的速启键帽和快捷搜索的窗口回传。由本人验证身份及确认旧权限升级。可单独运行同类的 testSearchAndKeyboard 检查搜索窗口回传、电脑键盘和解码尺寸。禁止留存真机画面。
