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

- **课表**　查看整周课表或今日课程，支持单双周、调课和冲突课程并排显示。每天自动尝试同步一次。
- **寝室电费**　按房间号查询剩余电量，下拉即可刷新，离线时可查看上次读数。
- **快递身份码**　在「校园」中一键打开拼多多或淘宝的身份码，需要先安装对应应用。
- **外卖柜**　用订单号查询柜门和取件码，一键复制取件码。保留最近 10 条记录，仅支持查询。
- **桌面组件**　在桌面查看今日尚未结束的课程和寝室剩余电量。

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
