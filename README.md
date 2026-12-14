<p align="center">
  <img src="assets/icon.png" width="80" alt="newclass 应用图标">
</p>
<h1 align="center">newclass</h1>
<p align="center">南京理工大学泰州科技学院 · Android 8.0 及以上</p>
<p align="center">
  <a href="https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk"><strong>下载通用 APK</strong></a> ·
  <a href="https://v4.gh-proxy.org/https://github.com/adnogpu/newclass/releases/download/latest/newclass.apk">加速下载</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

## 主要功能

- **课表**　每天自动尝试同步。查看上下课倒计时和明日安排，添加日程、调课、写备注，导出周课表图片或学期日历。
- **宿舍电量**　查看剩余电量和 7 天、30 天变化趋势。学校读数可能延迟十几个小时，剩余天数仅供参考。
- **快递身份码**　从校园页、桌面或系统快捷设置打开拼多多和淘宝身份码，需安装对应应用。
- **外卖柜**　每批最多查询 5 单，可复制取件码、限时检查入柜状态，保留最近 10 条记录。仅支持查询。
- **桌面组件**　可单独添加课表、电量或两者同屏的校园综合组件，支持配色与透明度调整。
- **静音提醒**　在设置中开启课前、低电量或外卖入柜提醒。若系统通知渠道开启声音或振动，应用将暂停发送。

## 首次使用

1. 填写本人教务账号、密码和宿舍房间号，点击「开始使用」。
2. 若课表为空，点击「同步课表」。验证码由手机自动识别。周次不对时，在「设置」中调整「开学日期」。
3. 在「设置」中可添加桌面组件、修改账号和房间号，或点击「检查更新」获取新版。

## 隐私与数据

教务账号、密码和登录凭据使用系统安全存储，验证码在本机识别。课表和电费查询直连学校系统，外卖柜查询将订单号发送给 AIKS。应用没有自建服务器、广告或统计追踪。

查询电费时，即使 `ykt.tzu.edu.cn` 的证书验证失败，应用仍会继续连接。更新包通过 `v4.gh-proxy.org` 或 GitHub 下载，安装前校验 SHA-256。

<details>
<summary>本地开发与构建</summary>

使用 Flutter 3.50.1、JDK 17 和 Android SDK 36。

```bash
flutter pub get
flutter run
flutter build apk --release
```

未配置签名时，本地构建使用调试签名。正式包由 [GitHub Actions](.github/workflows/build-apk.yml) 构建并签名。

</details>

[MIT 许可证](LICENSE) · 本地验证码识别使用 [ddddocr 模型](third_party/ddddocr-LICENSE) 和 [ONNX Runtime](https://github.com/microsoft/onnxruntime)。
