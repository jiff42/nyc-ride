# NYC Ride 开发进度日志（断点恢复文件）

最后更新：2026-12-25（**阶段 1 `good-v0.1-playable`、阶段 2 核心 `good-v0.2-hero-props`、阶段 3 `good-v0.3-weather-time` 均已完成**）

## 1. 环境状态（已实测）

- 系统：Ubuntu 24.04 x86_64，4 核 CPU，15 GiB RAM，可用磁盘 ~74 GB，无独立 GPU（软件 Vulkan `llvmpipe`）
- `godot`：`4.8.stable.official.6b1d9928d` + Windows x86_64 导出模板已安装
- `wine`：`wine-11.0`（winehq-stable）已安装
- `blender`：`4.5.18 LTS`（软链 `/usr/local/bin/blender`）+ `MPFB 2.0.18` 扩展已安装
- `ffmpeg`：`6.1.1-3ubuntu5` 已安装
- Python venv：`~/.venv-nyc-ride`（Python 3.12，`numpy`, `scipy`, `shapely`, `pyproj`, `rasterio`, `pillow`, `requests`, `mapbox-earcut`, `scikit-image`, `fast-simplification`）
- MakeHuman 合法资产包缓存：`~/cache/nyc-ride/mh/`；Poly Haven HDRI：`~/cache/nyc-ride/ph/street.hdr`
- 地图原始数据与中间缓存：`~/cache/nyc-ride/map/` 与 `~/cache/nyc-ride/map_build/`

## 2. 已完成并验证（阶段 0 + 阶段 1 + 阶段 2 核心 + 阶段 3）

- **T0-1 & T0-2**：环境搭建、基线复验、公共文档与 `world`/`assets`/`core` 独立 worktree 同步完成。
- **阶段 1（`good-v0.1-playable`, `main` `3d47daf`）**：
  - `T1-W1` / `T1-W2`：修复 `buildings.py`/`chunks.py` 性能与崩溃 Bug，烘焙 Columbus Circle 3×3 区块 + 4 个 S3TC 纹理数组，补齐 `.pck`-safe `World` autoload 与 `RoadGraph`。
  - `T1-A1` / `T1-A2`：`bike_city.glb`（23,674 / 6,036 / 1,870 三角面）与 `rider_default.glb`（23,500 / 7,199 / 2,132 三角面，身高 `1.814 m`，`build_rider.py` 在烘焙形态键后补调 `RigService.refit_existing_armature()` 修复 18% 网格-骨骼偏移）。
  - `T1-C1` / `T1-C2` / `T1-C3` / `T1-INT`：`bike_visual.gd`、`rider_ik.gd`（`IK_CHECK sh_to_grip=0.482 hand_err=0.002 foot_r_err=0.09`）、`bike_camera.gd`、`settings.gd`、`bike_audio.gd`、中文 `hud`/`pause_menu`、真实 Columbus Circle `main.{tscn,gd}`。
  - 验证：`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）；原生 Linux Vulkan 1.4 Mobile 截图全检（39–63 draws / 426k–597k prims / 213 MB VRAM）；Windows ZIP 120 MB，Wine 11 OpenGL3 兼容模式离线中文路径冒烟通过（`GL_EXIT=0`, 130 draws, 589k prims, 165 MB VRAM）。
- **阶段 2 核心（`good-v0.2-hero-props`, `main` `4f9b62a`）**：
  - **`T2-W1`（`world` `00a03cb`）**：烘焙 **56 个连续 Hero Route 区块（36 MB，最大单块 1,018 KB）**，覆盖 Hudson River Greenway 59th → 59th St → Columbus Circle → Central Park South & 72nd Loop（含湖泊水面）→ Fifth Ave / Rockefeller → Bryant Park → Times Square；扩展 `World.LANDMARKS` 至 8 个地标。
  - **`T2-A1`（`assets` `6930aa6`）**：纯 `numpy` + Blender 4.5 参数化生成 6 类共 **14 个 CC0 街道道具与行道树 GLB**（全部严守预算）：`lamp_cobra` (212/62)、`lamp_park` (330/78)、`hydrant` (256/60)、`bench_park` (312/48)、`tree_plane` (586/185/4)、`tree_elm` (762/185/4)。`build_manifest.py` 20 assets / 5.9 MB / 0 errors，`check_godot.sh models/props` `bad 0`，6 张 Cycles 预览人工验收通过。
  - **`T2-W2`（`integrate/v0.2-hero-props`）**：新增 `game/world/chunk_props.gd` 每区块确定性 `MultiMeshInstance3D` 铺设（直接采样 `ChunkData.meshes["ground"]` 顶点色与法线 + Jolt 物理贴地/建筑避障），实测加载区 **703 个真实道具与树木实例**（`lamp_cobra` 157, `lamp_park` 103, `hydrant` 61, `bench_park` 71, `tree_plane` 134, `tree_elm` 177）仅增加 ~16 Draw Calls（全地标 24–64 draws / 122k–650k prims / 211–216 MB VRAM）。
- **阶段 3 核心（`good-v0.3-weather-time`）**：
  - **`SkyWeather`（`game/city/sky_weather.gd`）**：离线 `America/New_York` 精确夏令时实时时钟、5 个时间预设与手动时刻滑块、6 个天气预设（晴/多云/小雨/雾/小雪/纽约实时天气）、非阻塞 Open-Meteo 异步请求（4 s 超时 + `user://weather_cache.json` 缓存 + 静默离线回退）、`GPUParticles3D` 雨雪粒子、夜间自动开启车灯/回到白天自动关闭。
  - **共享天气与地标传送**：扩展 `game/core/weather.gd`（`wetness`/`snow`/`night`/`label`），修复 `rockefeller_plaza` 地标坐标贴合 Fifth Ave 路面，在 `main.gd` 实现 `teleport_to_landmark()`（`World.nearest_road_point()` + 分块等待 + Jolt 贴地）。
  - **UI 集成**：`hud.gd` 左上角新增 `时间 · 天气` 状态胶囊（0.5 s 刷新）；`pause_menu.gd`（940×610 卡片、左侧可滚动）新增「纽约世界」区块（**地点传送**、**时间预设**、**手动时刻滑块**、**天气预设即时预览**）。
  - **视觉打磨与验收**：调细雨丝（`0.008×0.55`, alpha `0.30`）、提升夜间城市天空/环境光（`0.62`）/月光（`0.34`）可读性、柔和尾灯 `LightRear`（energy `0.32`, range `1.6`）。原生 Linux Vulkan 1.4 Mobile 5 张截图全检通过：
    - `v03_noon_clear.png`：`74` draws, `660,647` prims, `217.5 MB` VRAM（10:30 晴天）
    - `v03_dusk_rain.png`：`56` draws, `509,729` prims, `217.5 MB` VRAM（18:15 小雨）
    - `v03_night_times_sq.png`：`62` draws, `407,737` prims, `226.1 MB` VRAM（21:30 时代广场，车灯自动开启）
    - `v03_winter_snow.png`：`57` draws, `499,943` prims, `222.9 MB` VRAM（11:00 中央公园 72 街雪景，车灯自动关闭）
    - `v03_pause_menu.png`：`164` draws, `507,807` prims, `223.7 MB` VRAM（暂停菜单无溢出）
  - 检查：`ride_tests.tscn` `0 failed`（63/63）、`build_manifest.py` `20 assets, 5.9 MB, 0 errors`、`check_godot.sh` `loaded { "glb": 20, "jpg": 9, "png": 19 } bad 0`。
  - **发布交付与环境恢复**：补齐 `README_中文.md`、`CREDITS.md`、`TEST_REPORT.md` 与 `SHA256SUMS.txt`；补充 4 张 `v0.3` 展示截图并打包 23 张引擎实机截图；升级 `tools/check/setup_linux.sh` 支持 `--check` / `--with-blender` / `--full` 一键环境检测与恢复；修复 `tools/build/build_windows.sh` `--no-smoke` 退出码。
- **v0.3.1 关键问题修复（`develop/v0.4-visual-overhaul`）**：
  - **独立可收起脚撑**：重构 `tools/assets/bikes/bicycle.py` `kickstand()` 为独立 `Kickstand` 子节点（默认收起贴合左后下叉），重导 `bike_city*.glb`（`23,674 / 6,096 / 1,870` 面，`build_manifest.py` 0 errors，`check_godot.sh` `bad 0`）；`bike_visual.gd` 在骑行时完全收起、仅停驻时平滑展开。
  - **握把 IK 与第一人称机位**：`rider_ik.gd` 手腕目标向后/向下微调贴合车把；`bike_camera.gd` 第一人称机位前移/上移消除肩领穿帮（后续 M2 进一步拉出车把与码表构图）。
  - **防掉出地图与边界封闭**：`world.gd` 新增 `ChunkState`（`LOADED`/`LOADING`/`MISSING`/`FAILED`）、`is_active()`（保护独立测试场景）、速度前瞻预加载、`nearest_playable_road_point()`、14 km 地平线地形衬底 + 190 座远景轮廓环（1 draw call）、以及全部缺失分块边缘内缩 `5.5 m` 处的物理阻挡墙与 NYC 橙白条纹施工路障 + 交通锥（`MultiMesh`）；`bike.gd` 接入安全恢复与边界中文提示。
  - **验证**：`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）；无头全速撞边界压测 `BOUNDARY_TEST PASS pos=(-11.1, 24.46, -249.16) speed=0.00 boundary_events=2 recover_events=0`；10 机位 `01/02/04/10` 实拍人工复核通过。

## 3. 已知待打磨与未验证项

- **未验证（云端无硬件）**：
  - Intel i5-1135G7 + NVIDIA GeForce MX450 2GB + Windows 10/11 上的 720p/900p/1080p 真实帧率。
  - Windows 实机 Vulkan 驱动启动验证（Wine 11 `llvmpipe` Vulkan 退出码 `1`，无 SEH/着色器错误，原生 Linux Vulkan 与 Wine 11 OpenGL3 均正常）。
  - 真实音频听感与五分钟手工试骑手感。
- **后续打磨清单**：
  - 第一人称机位略微后移/下俯露出车把与码表；底层商铺招牌条带与圆环东侧灰色小补丁优化；柏油纵向磨损对比度柔和；暂停菜单拖动手动时刻后可在时间下拉显示「自定义」。

## 4. 下一步（阶段 2 扩展 → 阶段 4/5/6）

1. **T2-A2**：补充停放车辆（`car_sedan_a`, `taxi`）与更多街边道具（`trash_basket`, `signal_mast`, `street_sign_pole`）及真实骑行录音素材。
2. **阶段 4**：基于 `roads.bin` 的本地交通/行人/红绿灯、NYC DOT 公开速度映射与空间环境音。
3. **阶段 5/6**：可缩放地图与导航、任务与多车型外观、MX450 实机调优与长跑泄漏测试。
