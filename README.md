# PhoneRemote — iPhone 遥控安卓手机

一个 iOS App，通过局域网 HTTP 控制 Termux 手机。云端只编译**未签名 IPA**，在 iPhone 上用 **LCSign** 配自己的证书签名安装。Bundle ID 默认 `com.inbb9.wxkn`（LCSign 里可改）。

## App 功能

- 查看手机状态：电池、充电、WiFi、IP、麦克风监听/短信转发运行状态
- 发短信、语音播报（TTS）、拨号
- 拍照、手电筒开关、震动、发系统通知
- 读写剪贴板
- 一键开始/停止麦克风监听，跳转到 Safari 实时收听页（HLS）

## 手机端依赖（已完成）

Termux 上运行 `~/phone_ctrl.py`（HTTPS 服务，端口 50123，Token 鉴权），音频服务 `~/mic_server.py` 用 50124，开机自启脚本 `~/.termux/boot/start-all.sh`。
iPhone 需与手机在同一 WiFi。

## 签名方式（LCSign）

云端**不签名**——`codemagic.yaml` 和 GitHub Actions 都产出未签名 IPA，不含任何证书或描述文件。签名在 iPhone 上用 LCSign 完成：

1. 在 iPhone 上安装 LCSign（官网 sign.lc）。
2. LCSign → 证书页 → 导入你的 **p12 证书**（含密码）+ 对应的 **描述文件**，设为默认。
3. LCSign → 项目页 → 导入 `PhoneRemote-unsigned.ipa`。
4. 签名配置：可按需改 App 名称 / Bundle ID；建议开启「移除 Watch 组件」。
5. 点「签名」→ 导出 IPA → 安装 → 到「设置 → 通用 → VPN与设备管理」信任证书。

> 免费 Apple ID 签名的 App 有 7 天有效期，到期需用 LCSign 重签。证书/描述文件有效期随你的证书而定。

## 编译

1. 把本目录（`ios-app/`）作为仓库推送到 GitHub。
2. **Codemagic（推荐）**：添加仓库后，Start new build 选 workflow `PhoneRemote Unsigned IPA (for LCSign)`，分支 `main`。构建完成下载 artifact。
3. 或 GitHub Actions：push 到 `main`/`master` 或手动 Run workflow，下载 artifact `PhoneRemote-unsigned`。
4. 产物是 `PhoneRemote-unsigned.ipa`，按上面 LCSign 流程签名安装。

## 安全说明

- 仓库、云端配置里都不含任何证书私钥或描述文件，编译全程无需签名密钥。
- 证书仅存在于你 iPhone 的 LCSign 里，不上传服务器。
- workflow 只在 push 和手动触发时运行，不启用 `pull_request_target`。

## 首次编译可能需要微调

因本机是 Windows，无法本地验证 Xcode 编译。若首次构建报错，把 Actions 日志贴回来，按报错调整（常见是 Xcode 版本或签名设置）。
