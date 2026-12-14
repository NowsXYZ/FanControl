# FanControl

Mac mini / MacBook 温度监控 + 规则化风扇控制（Apple Silicon 与 Intel）。

- 读取 **CPU / GPU / SSD / 电池** 温度（SMC + IOHID 传感器）
- 规则：`当 X 温度超过 A 时风扇转到某转速，降到 B 为止才恢复`，条件支持 **或 (`any`) / 与 (`all`)** 任意嵌套
- 每 10 秒采样一次（可配置），在面板里画温度 + 风扇转速曲线，保留 24 小时；可只看选中的设备，也能把任意单个传感器加进图表
- 面板分“图表 / 规则”两个页签，规则可以直接在页面里编辑（或/与 条件组、开始/恢复温度、转速），保存即生效
- 中文 / English，默认跟随系统，可在菜单栏 Language / 语言 切换
- 菜单栏风扇图标：显示 CPU 温度；规则生效时图标变橙色
- 关闭主窗口后 Dock 图标消失，只留菜单栏图标；后台服务（root）继续执行规则
- 从 GitHub Releases 自动更新

## 安装

1. 从 [Releases](https://github.com/NowsXYZ/FanControl/releases/latest) 下载 `FanControl-x.y.z.dmg`，把 FanControl 拖入“应用程序”并打开。
2. 首次运行会打开 **系统设置 › 通用 › 登录项与扩展**，在“允许在后台”里打开 FanControl（风扇控制服务需要 root）。
3. 完成。之后的版本自动更新（见下）。

> 如果在用 Macs Fan Control / TG Pro 等工具，请先退出它们，否则两边会抢着改风扇。

| 部件 | 位置 | 说明 |
| --- | --- | --- |
| `FanControl.app` | `/Applications` | 菜单栏 + 面板窗口（bundle id `xyz.nows.fancontrol`） |
| 后台服务 | App 内 `Contents/MacOS/fanctl`，用 `SMAppService` 注册为 `xyz.nows.fancontrol.privileged` | 以 root 运行 `fanctl run`，写 SMC 需要 root |
| 配置 | `/Library/Application Support/FanControl/config.json` | 首次启动自动生成；admin 组可写，修改后自动生效 |
| 曲线数据 | `/Library/Application Support/FanControl/history.jsonl` | |
| 日志 | `/Library/Logs/FanControl.log` | |
| CLI | `/usr/local/bin/fanctl` → App 内的 `fanctl` | 服务首次运行时创建 |

App 窗口是原生界面（SwiftUI + Swift Charts）。它通过后台服务在本机 `127.0.0.1:9876` 上提供的 JSON 接口（`/api/status`、`/api/history`、`/api/config`）读取数据、保存规则；这个接口只监听本机，没有网页。

卸载：菜单栏图标 › 停用后台服务…，再把 App 拖进废纸篓。（App 已删除时可用仓库里的 `sudo sh packaging/uninstall.sh [--purge]`。）

## 自动更新

与 OpenConnectGUI 相同的机制：App 每 6 小时查询 GitHub Releases 的最新版本（tag `main-vX.Y.Z`），在后台下载 dmg，
校验它是同一个 App、对应版本、且由**同一开发团队的 Developer ID** 签名后，在主窗口关闭时（或退出 App 时）替换自身并重启。
后台服务的二进制在 App 包内：App 更新后它发现自身文件变化会自动退出，由 launchd 拉起新版本，无需再次授权。
菜单栏里可以关闭“自动更新”，或手动“检查更新…”。

## 发布

1. 修改 `Sources/FanControlCore/Version.swift` 里的版本号并提交。
2. 打 tag 并推送：`git tag main-v0.3.0 && git push origin main-v0.3.0`。
3. GitHub Actions（`.github/workflows/release.yml`）用 Developer ID 签名、生成 dmg、公证并创建 Release。需要仓库 secrets：
   `APPLE_SIGN_P12`（Developer ID Application 证书 p12 的 base64）、`APPLE_SIGN_PASSWORD`、
   `APPLE_NOTARY_KEY`（App Store Connect API `.p8` 内容或其 base64）、`APPLE_NOTARY_KEY_ID`、`APPLE_NOTARY_ISSUER`。

本地打包：`scripts/build.sh` 自动使用钥匙串里的 Developer ID Application 证书签名；配置了公证凭据
（`xcrun notarytool store-credentials notary ...` 保存的 profile，或上面的 `APPLE_NOTARY_*` 环境变量）时会同时公证。

## 规则配置

```json
{
  "interval": 10,
  "historyHours": 24,
  "idle": "auto",
  "web": { "enabled": true, "host": "127.0.0.1", "port": 9876 },
  "rules": [
    {
      "name": "CPU 或 GPU 高温",
      "when": { "any": [
        { "sensor": "cpu", "above": 88, "until": 72 },
        { "sensor": "gpu", "above": 80, "until": 65 }
      ] },
      "fan": { "percent": 55 }
    },
    {
      "name": "SSD 与 CPU 同时过热",
      "when": { "all": [
        { "sensor": "ssd", "above": 60, "until": 50 },
        { "sensor": "cpu_avg", "above": 75, "until": 65 }
      ] },
      "fan": { "rpm": 3000 }
    }
  ]
}
```

- **触发 / 恢复**：规则在条件按 `above` 阈值成立时开启，此后改用 `until` 阈值判断，直到不成立才关闭（迟滞，避免风扇来回跳）。省略 `until` 则等于 `above`。
- **或 / 与**：`{"any": [...]}` 任一成立；`{"all": [...]}` 全部成立；可任意嵌套。
- **传感器名**：`cpu`、`gpu`（各传感器最高值）、`cpu_avg`、`gpu_avg`、`ssd`、`battery`，或 `fanctl sensors --all` 列出的原始 id（如 `smc:Tp01`、`hid:NAND CH0 temp`）。读不到的传感器，其条件视为不成立。
- **风扇**：`{"rpm": 3000}` 或 `{"percent": 60}`（风扇 min–max 范围的百分比）；`"fans": [0]` 只控制指定风扇。多条规则同时生效取最高转速。
- **idle**：没有规则生效时的行为，`"auto"` = 交还 macOS，或 `{"rpm": 1500}` 固定转速。
- 后台服务退出时会把风扇交还给 macOS；读不到任何温度时也会交还（fail-safe）。

改完后可以先校验：`fanctl check`（会用当前温度试算每条规则会不会触发）。

## CLI

```
fanctl sensors [--all] [--json]     # 温度
fanctl fans                         # 风扇状态
sudo fanctl set 3000 | 60%          # 手动转速
sudo fanctl auto                    # 交还给系统
fanctl check [--config path]
fanctl run [--config path] [--dry-run] [--port n]   # --dry-run 只监控不写风扇，无需 root
```

## 开发

```sh
swift build && swift test
.build/debug/fanctl run --config config/config.example.json --dry-run   # 不装服务直接看面板
.build/debug/FanControlApp --render-preview /tmp/icon.png                # 预览图标
```

App 图标与菜单栏图标都由 `Sources/FanControlApp/FanGlyph.swift` 用代码绘制，`scripts/build.sh` 构建时生成 `AppIcon.icns`。

注意：后台服务（SMAppService）与自动更新都要求 Developer ID 签名；ad-hoc 构建只能用 `fanctl run --dry-run` 或 `sudo fanctl run` 手动测试。

### 实现说明

- 温度：SMC `Tp*`/`Te*`（CPU P/E 核）、`Tg*`（GPU）；SSD 来自 IOHID 的 `NAND CH0 temp`。
- 风扇：SMC `F{n}Md`（0 自动 / 1 手动）+ `F{n}Tg` 目标转速；M1–M3 若存在 `Ftst` 键会先解锁。若其它程序或系统把风扇改回去，下一个周期会重新写入。
