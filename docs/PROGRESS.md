# NYC Ride 开发进度日志（断点恢复文件）

最后更新：2026-12-25（**阶段 1 `good-v0.1-playable` 与阶段 2 核心 `good-v0.2-hero-props` 均已完成**）

## 1. 环境状态（已实测）

- 系统：Ubuntu 24.04 x86_64，4 核 CPU，15 GiB RAM，可用磁盘 ~74 GB，无独立 GPU（软件 Vulkan `llvmpipe`）
- `godot`：`4.8.stable.official.6b1d9928d` + Windows x86_64 导出模板已安装
- `wine`：`wine-11.0`（winehq-stable）已安装
- `blender`：`4.5.18 LTS`（软链 `/usr/local/bin/blender`）+ `MPFB 2.0.18` 扩展已安装
- `ffmpeg`：`6.1.1-3ubuntu5` 已安装
- Python venv：`~/.venv-nyc-ride`（Python 3.12，`numpy`, `scipy`, `shapely`, `pyproj`, `rasterio`, `pillow`, `requests`, `mapbox-earcut`, `scikit-image`, `fast-simplification`）
- MakeHuman 合法资产包缓存：`~/cache/nyc-ride/mh/`；Poly Haven HDRI：`~/cache/nyc-ride/ph/street.hdr`
- 地图原始数据与中间缓存：`~/cache/nyc-ride/map/` 与 `~/cache/nyc-ride/map_build/`

## 2. 已完成并验证（阶段 0 + 阶段 1 + 阶段 2 核心）

- **T0-1 & T0-2**：环境搭建、基线复验、公共文档与 `world`/`assets`/`core` 独立 worktree 同步完成。
- **阶段 1（`good-v0.1-playable`, `main` `3d47daf`）**：
  - `T1-W1` / `T1-W2`：修复 `buildings.py`/`chunks.py` 性能与崩溃 Bug，烘焙 Columbus Circle 3×3 区块 + 4 个 S3TC 纹理数组，补齐 `.pck`-safe `World` autoload 与 `RoadGraph`。
  - `T1-A1` / `T1-A2`：`bike_city.glb`（23,674 / 6,036 / 1,870 三角面）与 `rider_default.glb`（23,500 / 7,199 / 2,132 三角面，身高 `1.814 m`，`build_rider.py` 在烘焙形态键后补调 `RigService.refit_existing_armature()` 修复 18% 网格-骨骼偏移）。
  - `T1-C1` / `T1-C2` / `T1-C3` / `T1-INT`：`bike_visual.gd`、`rider_ik.gd`（`IK_CHECK sh_to_grip=0.482 hand_err=0.002 foot_r_err=0.09`）、`bike_camera.gd`、`settings.gd`、`bike_audio.gd`、中文 `hud`/`pause_menu`、真实 Columbus Circle `main.{tscn,gd}`。
  - 验证：`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）；原生 Linux Vulkan 1.4 Mobile 截图全检（39–63 draws / 426k–597k prims / 213 MB VRAM）；Windows ZIP 120 MB，Wine 11 OpenGL3 兼容模式离线中文路径冒烟通过（`GL_EXIT=0`, 130 draws, 589k prims, 165 MB VRAM）。
- **阶段 2 核心（`good-v0.2-hero-props`）**：
  - **`T2-W1`（`world` `00a03cb`）**：烘焙 **56 个连续 Hero Route 区块（36 MB，最大单块 1,018 KB）**，覆盖 Hudson River Greenway 59th → 59th St → Columbus Circle → Central Park South & 72nd Loop（含湖泊水面）→ Fifth Ave / Rockefeller → Bryant Park → Times Square；扩展 `World.LANDMARKS` 至 8 个地标。
  - **`T2-A1`（`assets` `6930aa6`）**：纯 `numpy` + Blender 4.5 参数化生成 6 类共 **14 个 CC0 街道道具与行道树 GLB**（全部严守预算）：`lamp_cobra` (212/62)、`lamp_park` (330/78)、`hydrant` (256/60)、`bench_park` (312/48)、`tree_plane` (586/185/4)、`tree_elm` (762/185/4)。`build_manifest.py` 20 assets / 5.9 MB / 0 errors，`check_godot.sh models/props` `bad 0`，6 张 Cycles 预览人工验收通过。
  - **`T2-W2`（`integrate/v0.2-hero-props`）**：新增 `game/world/chunk_props.gd` 每区块确定性 `MultiMeshInstance3D` 铺设（直接采样 `ChunkData.meshes["ground"]` 顶点色与法线 + Jolt 物理贴地/建筑避障），实测加载区 **703 个真实道具与树木实例**（`lamp_cobra` 157, `lamp_park` 103, `hydrant` 61, `bench_park` 71, `tree_plane` 134, `tree_elm` 177）仅增加 ~16 Draw Calls：
    - `Columbus Circle`：`64` draws, `650,007` prims, `216.3 MB` VRAM
    - `Central Park 72nd`：`44` draws, `310,936` prims, `212.7 MB` VRAM
    - `Times Square`：`29` draws, `211,917` prims, `214.5 MB` VRAM
    - `Bryant Park`：`43` draws, `240,638` prims, `215.5 MB` VRAM
    - `Hudson River Greenway`：`24` draws, `121,771` prims, `210.6 MB` VRAM
    - 5 张实机地标截图全部经 `view_file` 人工核验通过（树影斑驳、无透明方框、无浮空/陷地）。

## 3. 已知待打磨与未验证项

- **未验证（云端无硬件）**：
  - Intel i5-1135G7 + NVIDIA GeForce MX450 2GB + Windows 10/11 上的 720p/900p/1080p 真实帧率。
  - Windows 实机 Vulkan 驱动启动验证（Wine 11 `llvmpipe` Vulkan 退出码 `1`，无 SEH/着色器错误，原生 Linux Vulkan 与 Wine 11 OpenGL3 均正常）。
  - 真实音频听感与五分钟手工试骑手感。
- **后续打磨清单**：
  - 第一人称机位略微后移/下俯露出车把与码表；底层商铺招牌条带与圆环东侧灰色小补丁优化；柏油纵向磨损对比度柔和；`rockefeller_plaza` 地标坐标贴合 Fifth Ave 路面。

## 4. 下一步（阶段 2 收尾 → 阶段 3）

1. **T2-A2**：补充停放车辆（`car_sedan_a`, `taxi`）与更多街边道具（`trash_basket`, `signal_mast`, `street_sign_pole`）及真实骑行录音素材。
2. **阶段 3**：真实 `America/New_York` 昼夜循环 + Open-Meteo 异步真实天气（离线降级）、湿滑路面反光、路灯夜间发光与窗灯。
3. **阶段 4/5**：基于 `roads.bin` 的本地交通/行人/红绿灯、可缩放地图与导航、任务与多车型外观。
