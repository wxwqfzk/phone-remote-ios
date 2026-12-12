# PhoneRemote — iPhone 遥控安卓手机

一个用 Ad Hoc 证书自签名的 iOS App，通过局域网 HTTP 控制 Termux 手机。Bundle ID 固定为 `com.inbb9.wxkn`（与你的描述文件匹配）。

## App 功能

- 查看手机状态：电池、充电、WiFi、IP、麦克风监听/短信转发运行状态
- 发短信、语音播报（TTS）、拨号
- 拍照、手电筒开关、震动、发系统通知
- 读写剪贴板
- 一键开始/停止麦克风监听，跳转到 Safari 实时收听页（HLS）

## 手机端依赖（已完成）

Termux 上运行 `~/phone_ctrl.py`（HTTP 服务，端口 8081，Token 鉴权），开机自启脚本 `~/.termux/boot/start-phone-ctrl.sh`。
iPhone 需与手机在同一 WiFi。

## 生成签名用的 Secrets

在 GitHub 仓库 **Settings → Secrets and variables → Actions → New repository secret** 添加 4 个 secret：

| Secret 名 | 值 |
|---|---|
| `IOS_CERT_BASE64` | p12 证书的 base64（文件见 tools/IOS_CERT_BASE64.txt） |
| `IOS_CERT_PASSWORD` | `1` |
| `IOS_PROVISION_BASE64` | 描述文件的 base64（文件见 tools/IOS_PROVISION_BASE64.txt） |
| `KEYCHAIN_PASSWORD` | 任意随机字符串，例如 `PhoneRemoteKeychain2026` |

base64 已在Windows本地生成好，两个 txt 文件在工作区的 tools/ 目录下，直接全选复制内容粘贴即可。若要自己重新生成：

```bash
base64 -i "证书文件.p12" -o cert.txt        # macOS
base64 "证书文件.p12" > cert.txt             # Linux/Git Bash
```

## 编译

1. 把本目录（`ios-app/`）作为仓库推送到 GitHub（公共仓库也可，证书只在 Secrets 里）。
2. push 到 `main`/`master`，或在 Actions 页手动点 **Run workflow**。
3. 构建完成后，在 Actions 运行页底部下载 artifact `PhoneRemote-adhoc`，解压得到 `PhoneRemote.ipa`。
4. 用 AltStore / Sideloadly / 爱思助手等把 IPA 装到描述文件里那台设备（UDID `00008110-000404C21E07801E`）。

## 安全说明

- p12 含私钥，绝不要作为明文文件提交进仓库。
- workflow 只在 push 和手动触发时运行，不启用 `pull_request_target`，避免外部 PR 窃取 Secrets。
- 描述文件有效期到 2027-11-05，证书同期；到期需重新生成。

## 首次编译可能需要微调

因本机是 Windows，无法本地验证 Xcode 编译。若首次构建报错，把 Actions 日志贴回来，按报错调整（常见是 Xcode 版本或签名设置）。
