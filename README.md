# FanControl

Mac mini / MacBook 温度监控 + 规则化风扇控制（Apple Silicon 与 Intel）。

- 读取 **CPU / GPU / SSD / 电池** 温度（SMC + IOHID 传感器）
- 规则：`当 X 温度超过 A 时风扇转到某转速，降到 B 为止才恢复`，条件支持 **或 (`any`) / 与 (`all`)** 任意嵌套
- 每 10 秒采样一次（可配置），在面板里画温度 + 风扇转速曲线，保留 24 小时
- 菜单栏风扇图标：显示 CPU 温度；规则生效时图标变橙色
- 关闭主窗口后 Dock 图标消失，只留菜单栏图标；后台服务（root）继续执行规则

## 组成

| 部件 | 位置 | 说明 |
| --- | --- | --- |
| `FanControl.app` | `/Applications` | 菜单栏 + 面板窗口（bundle id `xyz.nows.fancontrol`） |
| `fanctl` | `FanControl.app/Contents/MacOS/fanctl`，软链到 `/usr/local/bin/fanctl` | CLI 与后台控制循环 |
| 后台服务 | `/Library/LaunchDaemons/xyz.nows.fancontrol.privileged.plist` | 以 root 运行 `fanctl run`，写 SMC 需要 root |
| 配置 | `/Library/Application Support/FanControl/config.json` | admin 组可写，修改后自动生效 |
| 曲线数据 | `/Library/Application Support/FanControl/history.jsonl` | |
| 日志 | `/Library/Logs/FanControl.log` | |

面板地址：<http://127.0.0.1:9876/>（App 窗口里显示的就是它）。

## 安装

```sh
scripts/build.sh            # 生成 dist/FanControl.app 与 dist/FanControl-<version>.pkg
sudo installer -pkg dist/FanControl-0.1.0.pkg -target /
```

或双击 pkg。安装后服务立即启动，App 自动打开。

> **注意**：如果在用 Macs Fan Control / TG Pro 等工具，请先退出它们，否则两边会抢着改风扇。

卸载：`sudo sh /Applications/FanControl.app/Contents/Resources/uninstall.sh [--purge]`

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

### 实现说明

- 温度：SMC `Tp*`/`Te*`（CPU P/E 核）、`Tg*`（GPU）；SSD 来自 IOHID 的 `NAND CH0 temp`。
- 风扇：SMC `F{n}Md`（0 自动 / 1 手动）+ `F{n}Tg` 目标转速；M1–M3 若存在 `Ftst` 键会先解锁。若其它程序或系统把风扇改回去，下一个周期会重新写入。
