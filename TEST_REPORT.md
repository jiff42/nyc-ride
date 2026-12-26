# NYC Ride v0.3 — 测试与验证报告（TEST_REPORT）

- **版本标签**：`good-v0.3-weather-time`（提交 `90f3236`）
- **引擎**：Godot `4.8.stable.official.6b1d9928d`（Mobile / Vulkan 1.4，Jolt Physics，开启遮挡剔除）
- **测试环境（云端虚拟机）**：Ubuntu 24.04 x86_64，4 核 CPU，15 GiB RAM，无独立 GPU（`llvmpipe` 软件渲染），Wine `11.0`
- **发布说明**：本文严格区分「云端自动化与软件渲染实测」与「尚未在真实 Windows / MX450 硬件验证」项目，不包含任何虚构帧率。

---

## 1. 自动化检查与构建结果

| 检查项 | 命令 | 结果 |
|---|---|---|
| Godot 无头项目导入 | `godot --headless --path game --import` | **通过**（退出码 0，0 脚本/解析错误） |
| 骑行物理回归测试（63 项） | `godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn` | **通过**（`RIDE TESTS: 0 failed`） |
| 资产清单与授权校验 | `python tools/assets/build_manifest.py` | **通过**（`20 assets, 5.9 MB, 0 errors`） |
| Godot 资产导入加载检查 | `GODOT="$(which godot)" sh tools/assets/check_godot.sh` | **通过**（`loaded { "glb": 20, "jpg": 9, "png": 19 } bad 0`） |
| 导出日志错误扫描 | `build/import.log` & `build/export.log` | **通过**（0 `SCRIPT ERROR` / `Parse Error` / `Failed to load` / `ERROR:`） |
| Windows 发布包完整性 | `unzip -t dist/NYC-Ride-Windows-x64.zip` | **通过**（150 MB，含 `NYC Ride.exe` 104 MB + `NYC Ride.pck` 122 MB） |
| 仓库体积与敏感路径检查 | `git ls-files` > 50 MB / 绝对用户名路径 grep | **通过**（全部文件 < 50 MB，0 泄漏路径） |

---

## 2. 原生 Linux Vulkan 1.4 Mobile（1280×720，软件渲染）指标

对比 `docs/contract.md` 中画质每帧预算：**≤ 1,500 Draw Calls、≤ 1,200,000 图元/三角面、≤ 1,200 MB 显存**。

### v0.3（多天气 / 多时段 / 传送 / 骑行展示）
| 截图 | 场景与状态 | Draw Calls | 图元数 | 显存 | 车灯 |
|---|---|---:|---:|---:|---|
| `v03_noon_clear.png` | 哥伦布圆环 10:30 · 晴天 | 74 | 660,647 | 217.5 MB | 关 |
| `v03_dusk_rain.png` | 哥伦布圆环 18:15 · 小雨 | 56 | 509,729 | 217.5 MB | 关 |
| `v03_night_times_sq.png` | 时代广场 21:30 · 晴天 | 62 | 407,737 | 226.1 MB | **自动开** |
| `v03_winter_snow.png` | 中央公园 72 街 11:00 · 小雪 | 57 | 499,943 | 222.9 MB | **自动关** |
| `v03_pause_menu.png` | 暂停菜单（940×610 无溢出） | 164 | 507,807 | 223.7 MB | 自动关 |
| `v03_tp_riding.png` | 哥伦布圆环第三人称骑行（16.1 km/h） | 79 | 526,810 | 217.5 MB | 关 |
| `v03_fp_riding.png` | 哥伦布圆环第一人称骑行（19.4 km/h） | 74 | 620,987 | 217.5 MB | 关 |
| `v03_bike_rider_closeup.png` | 自行车与骑手 3/4 侧面近景（21.2 km/h） | 77 | 593,059 | 217.5 MB | 关 |
| `v03_landmark_rockefeller.png` | 洛克菲勒中心 / 第五大道地标 | 60 | 388,523 | 221.6 MB | 关 |

### v0.2（56 个 Hero Route 分块 + 703 个 MultiMesh 道具实例）
*加载区实测：`lamp_cobra` 157、`lamp_park` 103、`hydrant` 61、`bench_park` 71、`tree_plane` 134、`tree_elm` 177。*

| 截图 | 地标 | Draw Calls | 图元数 | 显存 |
|---|---|---:|---:|---:|
| `01_columbus_props.png` | 哥伦布圆环 | 64 | 650,007 | 216.3 MB |
| `02_central_park_props.png` | 中央公园 72 街环线 | 44 | 310,936 | 212.7 MB |
| `03_times_sq_props.png` | 时代广场 | 29 | 211,917 | 214.5 MB |
| `04_bryant_park_props.png` | 布莱恩特公园 | 43 | 240,638 | 215.5 MB |
| `05_greenway_props.png` | 哈德逊河绿道 59 街 | 24 | 121,771 | 210.6 MB |

### v0.1（哥伦布圆环垂直切片基准）
- 场景截图（`01_tp_idle`、`01b_side_closeup`、`02_tp_ride`、`03_tp_turn`、`03b_ride_closeup`、`04_fp_cockpit`、`05_pause_menu`）：Draw Calls `39–63`（暂停菜单 `157`），图元数 `426,310–596,724`，显存 `213.4–214.1 MB`。
- IK 检查输出：`IK_CHECK sh_to_grip=0.482 hand_err=0.002 foot_r_err=0.09`。

全部实测数据均远低于中画质预算上限。

---

## 3. Windows 构建包与 Wine 11 冒烟测试

- **产物**：`NYC-Ride-Windows-x64.zip`（150 MB，`156,525,098` 字节）
- **Wine 11 离线中文路径冒烟测试（`--rendering-driver opengl3`）**：
  - 状态：**`SMOKE OK`**（退出码 `0`）
  - 报告字段：`os: "Windows"`、`driver: "opengl3"`、`method: "gl_compatibility"`、`audio_driver: "WASAPI"`、`draw_calls: 221`、`primitives: 684,383`、`video_mem_mb: 168.0 MB`
  - 截图校验：`v03_wine_smoke.png`（`109,148` 种颜色），建筑、树木阴影、骑手与车把、中文 HUD 与 `10:30 · 晴天` 状态胶囊均正常显示。
  - 注：`report.json` 中 `version` 字段读取自 `project.godot` 的 `config/version`（目前仍为 `0.1.0`），不影响实际 `good-v0.3-weather-time` 构建内容。
- **Wine 11 软件 Vulkan 测试情况（如实记录）**：在 v0.1 冒烟阶段，Wine 11 叠加软件 `llvmpipe` Vulkan 驱动在加载分块/着色器后以退出码 `1` 静默退出（无 SEH 崩溃、无着色器报错）；同一构建在原生 Linux Vulkan 1.4 Mobile 与 Wine 11 OpenGL3 下均正常运行。实机 Windows Vulkan 启动仍需用户本机验证。

---

## 4. 尚未验证项（需真实目标硬件）

由于云端环境无独立 GPU 且非真实 Windows 11 系统，以下项目**明确标记为尚未验证**：

1. **Intel i5-1135G7 + NVIDIA GeForce MX450 2GB** 在 720p / 900p / 1080p 下的真实帧率与帧时间稳定性。
2. **真实 Windows 11 物理机 Vulkan 驱动启动**（以及 D3D12 回退模式表现）。
3. **真实音频听感**（合成棘轮、胎噪、刹车、铃铛与环境风声在 Windows 扬声器/耳机下的音量平衡）。
4. **五分钟连续手工试骑**与长时间运行显存/内存泄漏测试。
5. **实机公网环境下 Open-Meteo 实时天气切换**（云端仅验证逻辑与离线静默回退）。

---

## 5. 已知待打磨项

- 骑手左手手掌在极近距离侧面特写时仍有轻微握把偏移，后续阶段继续精调 IK。
- 第一人称视角后续可略微后移/下俯，以在画面下沿展示车把与码表。
- 部分底层商铺招牌条带视觉偏细密；哥伦布圆环东侧路面有一处小灰色矩形补丁；柏油纵向磨损纹理对比度略高。
- 暂停菜单拖动「手动时刻」滑块后，时间下拉框可增加「自定义时刻」显示。
- `tools/build/build_windows.sh` 最后一行在 `--no-smoke` 模式下退出码为 `1`（不影响已生成的 ZIP 文件，待后续工具脚本整理时顺手改为 `if`）。
