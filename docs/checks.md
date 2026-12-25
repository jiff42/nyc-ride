# NYC Ride 自动与人工检查清单

合入 `main` 前必须逐项通过。禁止通过放宽阈值、删除测试或替换参考图来获得通过。

## 1. Core：工程导入与骑行物理回归

```bash
godot --headless --path game --import
godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn
```

- 通过标准：退出码 `0`，输出 `RIDE TESTS: 0 failed`。
- 禁止修改 `game/core/tests/ride_tests.gd` 中的任何数值范围。

## 2. Assets：授权清单、预算与 Godot 导入验证

```bash
python3 tools/assets/build_manifest.py
GODOT="$(which godot)" sh tools/assets/check_godot.sh
```

- 通过标准：
  - `build_manifest.py` 退出码 `0`，`0 errors`（所有 `game/assets/` 文件均已登记、授权仅限 `CC0-1.0` / `CC-BY-3.0` / `CC-BY-4.0` / `PD`，无商标侵权素材）。
  - `check_godot.sh` 退出码 `0`，无脚本或加载错误。
  - 模型三角面与材质数符合 `docs/bike-rig.md` 与 `docs/world-asset-list.md`：
    - `bike_city.glb`：LOD0 ≤ 25k / LOD1 ≤ 8k / LOD2 ≤ 2k，材质 ≤ 5，独立 `Paint` 材质与前后轮节点。
    - `rider_default.glb`：LOD0 ≤ 25k / LOD1 ≤ 8k / LOD2 ≤ 2.5k，材质 ≤ 4，独立 `Head` 与 `Body`，骨骼名完全匹配 `docs/bike-rig.md`。
  - 使用 `tools/assets/render_glb.py` 渲染多角度预览并亲自打开检查。

## 3. World：地图分块与渲染验证

- 所有单文件体积 `< 50 MB`（GitHub 公开仓库硬性限制）。
- 通过 `tools/map/preview/setup.sh` + `tools/map/gd.sh` + `tools/map/preview/shot.gd` 渲染 Columbus Circle 及修改区域（至少白天 + 黄昏两个时段，街头 + 高空视角）。
- 亲自打开每张截图检查：无反转法线、无浮空/陷地、无标线漂浮/闪烁、无明显纯色灰盒或重复贴图拉伸。
- 检查 `World` 接口契约：`set_focus`, `is_ready_at`, `ground_height`, `surface_at`, `nearest_road_point`, `landmarks`, `chunk_loaded`。

## 4. 运行预算（Medium 画质统计门槛）

以 Godot `RenderingServer` 统计值核对（软件渲染仅作数量级与逻辑验证，**不得**当作 MX450 真实帧率）：

- Draw calls ≤ `1,500`
- 三角面（primitives）≤ `1,200,000`
- 总显存 ≤ `1,200 MB`（纹理 ≤ `700 MB`）
- 最终 Windows ZIP < `1,000 MB`

## 5. Windows 导出与离线中文路径冒烟测试

```bash
tools/build/build_windows.sh
```

- 通过标准：
  - `build/import.log` 与 `build/export.log` 无 `SCRIPT ERROR` / `Parse Error` / `Failed to load`。
  - 产出 `dist/NYC-Ride-Windows-x64.zip`。
  - `tools/build/smoke_wine.sh`（Wine 11 + `unshare -Un` 断网 + 含空格和中文路径 `我的 游戏`）退出码 `0`。
  - `build/smoke/out/report.json` 无报错，亲自打开 `build/smoke/out/screenshot.png` 确认画面正常且非空白。

## 6. 视觉人工核验清单（每次可见改动必做）

- [ ] 骑手双手稳握车把，双脚贴合踏板，第一人称隐藏头部后无穿模或空洞。
- [ ] 自行车、骑手、道路、建筑尺度比例自然。
- [ ] 无新增灰盒、悬空物、陷地物、拉伸贴图或过曝/过暗/发灰。
- [ ] 切换第一/第三人称保持位置、速度与骑行状态。
- [ ] HUD 文字清晰、无遮挡、简体中文显示正常。

## 7. 必须在真实硬件补测的项目（云端无法验证）

- Intel i5-1135G7 + NVIDIA GeForce MX450 2GB + Windows 10/11 x64 上的 720p / 900p / 1080p 真实帧率与帧时间稳定性。
- 实际音频听感（Wine 下音频输出尚未打通，云端仅能测采样率/时长/峰值）。
- `docs/HANDOVER.md` 中的五分钟实机试骑手感清单。
