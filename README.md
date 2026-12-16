<p align="center">
  <img src="assets/icon.png" width="80" alt="newclass 应用图标">
</p>
<h1 align="center">newclass</h1>
<p align="center">南京理工大学泰州科技学院 · Android 8.0+ · iOS 15+ 自签测试</p>
<p align="center">
  <a href="https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk"><strong>下载通用 APK</strong></a> ·
  <a href="https://v4.gh-proxy.org/https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk">加速下载</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

[官网](https://newclass.afsmc.cn/) · [iOS 自签测试版与校验文件](https://github.com/adnogpu/newclass/releases/tag/ios-unsigned)

**iOS 仅提供未签名 IPA，普通 iOS 用户暂时无法直接安装。** 仅供可自行签名的用户测试。未上架 App Store，没有 Apple 分发签名，每次更新都需要重新签名。尚未在真实 iPhone 上验证安装及校园服务。标准版 `newclass-unsigned.ipa` 只含主应用。增强版 `newclass-extended-unsigned.ipa` 还含桌面组件和分享扩展，需分别签名并在同一个开发团队下配置匹配的 App Group。自签工具不支持这些权限时请选标准版。

iOS 教务验证支持手动输入。系统决定后台刷新时间，通知采用静音方式。实时活动需要增强版、iOS 16.1 及以上和系统授权，灵动岛还需兼容机型。快捷取件能否直达取决于第三方应用。安卓专属的 APK 安装、系统磁贴和组件固定操作不适用于 iOS。

## 主要功能

- **课表**　每天自动尝试同步，学校夜间可能维护，21:00 至次日 06:00（北京时间）只使用本地课表。查看上下课倒计时和明日安排，添加日程、调课、写备注，导出周课表图片或学期日历。
- **宿舍电量**　查看剩余电量和 7 天、30 天变化趋势。学校读数可能延迟十几个小时，剩余天数仅供参考。
- **快递身份码**　从校园页、桌面或系统快捷设置打开拼多多和淘宝身份码，需安装对应应用。
- **外卖柜**　每批最多查询 5 单，可复制取件码、限时检查入柜状态，保留最近 10 条记录。仅支持查询。
- **自习与好友**　在校园总览查看离线校园地图，按楼层、座位和节次查空教室。扫码、选图或用文件交换课表，查看多人共同空闲时段。
- **学习与校历**　点底栏中间的「学习」查看待办和课程统计，查校历、调整作息、浏览学期存档或生成回顾长图。待办支持子任务、每周重复、图片及文档附件。今日页保留校园简报和全局搜索。
- **个性化**　今日页可调整模块顺序、与猫咪互动。支持六套明暗主题、自选背景和课表壁纸。Android 和 iOS 增强版提供八款桌面组件，Android 还支持逐个调整样式。
- **静音提醒**　支持实时课程、课前、课表变动、作业、低电量和外卖入柜提醒。增强展示由系统决定。若 Android 通知渠道开启声音、振动或重要性过高，应用将暂停发送。

## 首次使用

1. 填写本人教务账号、密码和宿舍房间号，点击「开始使用」。
2. 若课表为空，点击「同步课表」。Android 支持本机自动识别验证码，iOS 按提示手动输入。周次不对时，在「设置」中调整「开学日期」。
3. 在「设置」中修改账号和房间号，或点击「检查更新」获取新版。Android 可从设置中添加组件，iOS 增强版请从系统主屏幕添加。

Android 桌面课表默认显示上下课时刻和预计剩余时间。可在设置中开启「秒级倒计时」，若桌面计时异常请关闭该选项。开启后如未授权精确闹钟，最后 15 分钟内刷新时只显示具体时刻。系统省电策略可能延迟刷新。

「每日校园简报」只控制首页卡片。要接收通知，请在「设置 → 静音提醒」开启早间或晚间简报。Android 可在同一处查看下次提醒时间或点「试发静音简报」检查通知栏。

## 隐私与数据

教务账号、密码和登录凭据使用系统安全存储。Android 在本机识别验证码。课表和电费查询直连学校系统，外卖柜查询将订单号发送给 AIKS。应用没有自建服务器、广告或统计追踪。

好友课表只在本机导入和计算。分享前可选择隐藏课程名、教室和教师，仅在扫码时申请相机权限。空教室结果以学校排课数据为准，现场可能有人使用。

换机时，在「设置 → 备份与恢复」生成个人设置码。新设备首次设置时可扫码或选图恢复主题、首页布局、作息和提醒等偏好。课表需登录教务重新同步。手动课程、调课、好友课表、作业、附件和背景图片等记录留在原设备。

普通设置码未加密，默认不含教务账号和密码。主动勾选登录信息后，整张码会用独立口令加密，仅在首次设置时回填。请分开保管设置码与口令，口令遗忘后无法找回。

天气使用[Open-Meteo](https://open-meteo.com/) 的[署名许可数据](https://creativecommons.org/licenses/by/4.0/)，仅查询泰州校区固定坐标，上课建议在本机生成。[学校校历](https://www.nustti.edu.cn/56/list.htm)由独立工作流每周检查，调休以学校通知为准。

查询电费时，即使 `ykt.tzu.edu.cn` 的证书验证失败，应用仍会继续连接。更新使用 `gh-proxy.org` 及其 `v4`、`v6`、`cdn` 线路，默认优先 `v4`。Android 安装前校验文件大小、SHA-256、包名、版本和签名。iOS 跳转到发布页，请在自签前用 `SHA256SUMS` 核对原包。

<details>
<summary>本地开发与构建</summary>

使用 Flutter 3.50.1、JDK 17 和 Android SDK 36。

```bash
flutter pub get
flutter run
flutter build apk --release
```

Android 本地未配置签名时使用调试签名。正式 APK 由 [GitHub Actions](.github/workflows/build-apk.yml) 构建并签名。

iOS 需 macOS 和 Xcode 26，参见 [IPA 构建与测试流程](.github/workflows/build-ipa.yml)。增强版默认使用 `group.com.adnogpu.newclass`。如需换成自己团队注册的组，自签前在 `Runner.app` 及其 `PlugIns` 下两个 `.appex` 的 `Info.plist` 中都添加字符串 `NewClassAppGroup`，填入同一个组名。三者签名时都要使用包含这个组的权限和对应描述文件。

</details>

[MIT 许可证](LICENSE) · 本地验证码识别使用 [ddddocr 模型](third_party/ddddocr-LICENSE) 和 [ONNX Runtime](https://github.com/microsoft/onnxruntime)。
