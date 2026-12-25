# NYC Ride 开发进度日志（断点恢复文件）

最后更新：2026-12-25（**阶段 1 `v0.1-playable` 已完成并合入 `main`**，即将推进阶段 2）

## 1. 环境状态（已实测）

- 系统：Ubuntu 24.04 x86_64，4 核 CPU，15 GiB RAM，可用磁盘 ~74 GB，无独立 GPU（软件 Vulkan `llvmpipe`）
- `godot`：`4.8.stable.official.6b1d9928d` + Windows x86_64 导出模板已安装
- `wine`：`wine-11.0`（winehq-stable）已安装
- `blender`：`4.5.18 LTS`（软链 `/usr/local/bin/blender`）+ `MPFB 2.0.18` 扩展已安装
- `ffmpeg`：`6.1.1-3ubuntu5` 已安装
- Python venv：`~/.venv-nyc-ride`（Python 3.12，`numpy`, `scipy`, `shapely`, `pyproj`, `rasterio`, `pillow`, `requests`, `mapbox-earcut`, `scikit-image`, `fast-simplification`）
- MakeHuman 合法资产包缓存：`~/cache/nyc-ride/mh/`；Poly Haven HDRI：`~/cache/nyc-ride/ph/street.hdr`
- 地图原始数据与中间缓存：`~/cache/nyc-ride/map/` 与 `~/cache/nyc-ride/map_build/`

## 2. 已完成并验证（阶段 0 + 阶段 1）

- **T0-1 & T0-2**：环境搭建、基线复验、公共文档与 `world`/`assets`/`core` 独立 worktree 同步完成。
- **T1-W1 & T1-W2（`world` 分支 `e797c5e`）**：
  - 修复 `tools/map/buildings.py` 与 `chunks.py` 性能及崩溃 Bug（`buildings.pkl` 缓存构建 `17.88s`、工作进程加载 `1.42s`、9 个 Columbus Circle 区块生成 `63.39s`）。
  - 烘焙 `game/world/data/chunks/c_{-1..1}_{-1..1}.res`（6.3 MB，最大 877 KB）及 4 个 S3TC 纹理数组（共 ~60 MB，单文件最大 22 MB `< 50 MB`）。
  - 修复 `world.gd` `.pck` 导出兼容扫描（`ResourceLoader.list_directory()`）及 `facade.gdshader` 编译/法线/背面剔除问题。
  - Columbus Circle 日间/黄昏实渲（0 报错）：20–48 draws、426k–683k prims、179 MB VRAM。
- **T1-A1 & T1-A2（`assets` 分支 `b71695f`，并在 `T1-INT` 修复骑手骨骼对齐）**：
  - `bike_city.glb` (+ LOD1/2)：23,674 / 6,036 / 1,870 三角面（≤ 25k/8k/2k），5 材质。
  - `rider_default.glb` (+ LOD1/2)：23,500 / 7,199 / 2,132 三角面（≤ 25k/8k/2.5k），4 材质，52 骨骼；CC0 MPFB + CC BY 3.0 骑行鞋 + 程序化头盔。
  - **关键修复**：`build_rider.py` 烘焙身高形态键后补调 `RigService.refit_existing_armature()` 并将身高设为 `0.55`（头顶 `2.011 m → 1.814 m`，`LeftUpperArm` 比值 `1.091 → 1.005`，`LeftHand` 比值 `1.130 → 1.040`）。
  - `build_manifest.py`：`6 assets, 5.3 MB, 0 errors`；`check_godot.sh`：`loaded { "glb": 6, "jpg": 9, "png": 9 } bad 0`。
- **T1-C1 / T1-C2 / T1-C3（`core` 分支 `35cf810`）**：
  - `bike_visual.gd`、`rider_ik.gd`（实测 `IK_CHECK sh_to_grip=0.482 hand_err=0.002 foot_r_err=0.09`）、`bike_camera.gd`（切换即时对齐）、`settings.gd`、`bike_audio.gd`、`hud.{gd,tscn}`（左下横向按键提示，toast 上移避免遮挡）、`pause_menu.{gd,tscn}`。
- **T1-INT（`integrate/v0.1-playable` → `main`, 标签 `good-v0.1-playable`）**：
  - 三线零冲突合并；注册 `World` autoload 与 `nyc_lightmap` 全局参数（同步写入 `docs/contract.md`）；`smoke.gd` 等待 `World.is_settled()`；`main.tscn`/`main.gd` 接入真实 Columbus Circle（东侧朝北出生）。
  - 全量检查：`godot --import` 0 错误、`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）、`build_manifest.py` 0 错误、`check_godot.sh` `bad 0`。
  - 原生 Linux Vulkan 1.4 Mobile 实机截图（7 张全检）：`draws=39–63`（暂停菜单 `157`）、`prims=426k–597k`、`vram_mb=213.4 MB`，全部远低于 Medium 预算。
  - Windows 导出：`tools/build/build_windows.sh` 成功生成 `dist/NYC-Ride-Windows-x64.zip`（**120 MB**，`< 1 GB`），导入/导出 0 错误。
  - Wine 11 离线中文路径冒烟测试（`我的 游戏`）：
    - **OpenGL3 兼容模式（`--rendering-driver opengl3`）通过**：`GL_EXIT=0`、`Windows`、`WASAPI`、`draw_calls=130`、`primitives=589,447`、`video_mem_mb=164.8`，`screenshot.png` 已人工查看正常。
    - **Vulkan 模式在 Wine 11（`llvmpipe` + `sse4.1`）下**：加载完 `.pck` 区块与着色器后退出码 `1`（无 SEH 崩溃、无着色器报错，疑似 `winevulkan`+`llvmpipe` 兼容性问题）。原生 Linux Vulkan Mobile 已验证正常，**真实 Windows Vulkan 待实机确认**。

## 3. 已知待打磨与未验证项

- **未验证（云端无硬件）**：
  - Intel i5-1135G7 + NVIDIA GeForce MX450 2GB + Windows 10/11 上的 720p/900p/1080p 真实帧率。
  - Windows 实机 Vulkan 驱动启动验证（因 Wine 11 `llvmpipe` Vulkan 返回 1）。
  - 真实音频听感与五分钟手工试骑手感。
- **阶段 2 视觉打磨清单**：
  - 第一人称机位略微后移/下俯，使车把、双手与码表出现在画面底部 15%。
  - 底层商铺招牌条带在近景偏窄/偏杂；圆环东侧路面有一块矩形灰色表面补丁。
  - 柏油路面纵向磨损条纹对比度偏高，后续适当柔和。

## 4. 正在进行 / 下一步（阶段 2）

1. **T2-W1（`world`）**：计算并烘焙 Hero Route 沿线分块（Hudson River Greenway → 59th St → Columbus Circle → Central Park 72nd Loop → 5th Ave → Bryant Park → Times Square），逐个地标渲染截图自查。
2. **T2-A1（`assets`）**：制作并登记 `docs/world-asset-list.md` 优先街道道具（`lamp_cobra`、`lamp_park`、`hydrant`、`bench_park`、`tree_plane`、`tree_elm`）。
