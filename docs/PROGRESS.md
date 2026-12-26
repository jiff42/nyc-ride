# NYC Ride 开发进度日志（断点恢复文件）

最后更新：2026-12-26（**阶段 1–3 与 `v0.4` 曼哈顿垂直切片已在 `develop/v0.4-visual-overhaul` 完成并通过 10 机位对比与离线 Windows 冒烟，待主人视觉验收**）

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

- **v0.4-alpha1 街区建筑、道路、道具与光照重制（`develop/v0.4-visual-overhaul`）**：
  - **道路/标线/建筑着色器**：`marks.gdshader` 去除亮灰车道条带并柔化修补块；`ground.gdshader` 调整为中性暖灰沥青、裂纹细节与湿润水洼反射；`facade.gdshader` 重构为有深度的 3D 室内投影窗、窗台/过梁、百叶窗、Fresnel 天空反射、底层花岗岩基座与双门橱窗、柔和暖色夜间灯光（消除白天异常发光与夜间过曝）；重建零噪点 `game/world/textures/signs.png`（128 家虚构纽约店铺，`tools/assets/textures/build_signs.py`）并关闭 `signs.png.import` 的 `fix_alpha_border`、开启 mipmap。
  - **8 类新 NYC 街道道具与树冠升级**：`tools/assets/props/build_props.py` 升级树叶贴图至 512×512 锯齿状枝叶（`backlight_enabled=true`），新增 8 类共 16 个 CC0 模型（LOD0/LOD1）：`signal_mast` (340/102)、`trash_basket` (520/24)、`bus_shelter` (252/144)、`subway_entrance` (664/346)、`awning_store` (60/6)、`bike_rack` (242/84)、`muni_meter` (84/36)、`cafe_table` (336/160)。`build_manifest.py` `36 assets, 7.0 MB, 0 errors`，`check_godot.sh models/props` `30 glb, 14 png, bad 0`。
  - **空间布置与朝向修正**：`chunk_props.gd` 修复 glTF `+Z` 正面朝向（`atan2(dir.x, dir.z)`），接入 `RoadGraph` 信号灯路口自动摆设 `signal_mast`、层 2 建筑立面水平射线贴墙安装 `awning_store` 与 `cafe_table`。
  - **天空光照与反射**：`sky_weather.gd` 切换 `TONE_MAPPER_ACES`、微调对比/饱和与阴影参数，新增随玩家移动/天气/时间按需重烘焙的 `ReflectionProbe`（`UPDATE_ONCE`, `130×50×130`）。
  - **验证（软件 Vulkan `llvmpipe`）**：`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）；7 机位（`01/02/03/05/06/07/08`）实拍并逐张人工复核，draws `223–385`（预算 ≤1500）、prims `434k–767k`（预算 ≤1.2M）、VRAM `725–767 MB`（预算 ≤1.2GB）。注：云端 `capture_10shots.gd` 运行日志显示 `Forward+`（项目配置为 `mobile`），真实 MX450 性能仍待实机测试。

- **v0.4-alpha2 纽约真实交通、停放车辆、骑行者、行人及红绿灯（`develop/v0.4-visual-overhaul`）**：
  - **车辆与行人资产**：`tools/assets/traffic/build_vehicles.py`（5 类 CC0 车辆：`veh_taxi` 1016、`veh_sedan` 936、`veh_suv` 972、`veh_van` 688、`veh_bus` 872 面，已修正前后挡风玻璃倾角）与 `build_pedestrians.py`（可动关节 `ped_adult` 804 面）；`build_manifest.py` `42 assets, 7.2 MB, 0 errors`，`check_godot.sh models/traffic` `6 glb, bad 0`。
  - **路网扩展与城市生命力**：`RoadGraph` 完整加载 `roads.bin` 的车道、斑马线与步行图；新增 `TrafficSignals`（42 秒东西/南北错峰红绿灯）、`TrafficManager`（黄出租车/轿车/SUV/厢货/公交车、路边停放车、自行车道骑行者、跟车/红灯停车/避让玩家、共享发光材质、出生点 18 m 清场）与 `PedestrianManager`（最高 64 名多种肤色/服装/体型行人及慢跑者、红灯斑马线等候、摆臂迈腿动画与避让）。
  - **验证（软件 Vulkan `llvmpipe`）**：`01/03/05/07/09` 实拍人工复核通过，0 脚本报错；`01` 号 `823` draws / `788k` prims / `747 MB`，`09` 号拥挤圆环 `1,103` draws / `668k` prims / `756 MB`（均 ≤1,500 draws / ≤1.2M prims / ≤1.2GB VRAM 预算）。`ground.gdshader` 阴影沥青同步提亮至中性深灰。

- **v0.4-alpha3 独立 5 通道混音、原创背景音乐与空间城市音效（`develop/v0.4-visual-overhaul`）**：
  - **原创 CC0 音频资源（`tools/assets/audio/build_audio.py`, 总计 `724 KB`）**：生成 3 首无缝循环原创音乐（`bgm_day_lofi.ogg` 温暖 Rhodes+Lo-fi、`bgm_park_ambient.ogg` 中央公园清晨氛围、`bgm_night_jazz.ogg` 夜间/雨天轻爵士）、4 条环境声循环（城市底噪、公园微风鸟鸣、雨声、人行道轻语）和 3 条 3D 空间音效（车辆掠过呼啸、远处柔和双音喇叭）。`build_manifest.py` `52 assets, 0 errors`。
  - **5 通道音频总线与设置 UI**：`settings.gd` 自动创建并持久化 `Master` / `BGM`（含 `bgm_enabled` 开关）/ `Ambient` / `Bike` / `Traffic` 总线；`pause_menu.gd` 新增实时生效的音乐开关与 5 路音量滑块；`bike_audio.gd` 路由至 `Bike` 与 `Ambient` 总线并去除重复衰减。
  - **动态音乐与空间音频**：新增 `CityAudio`（`game/core/audio/city_audio.gd`），按地点（中央公园/商业街）、昼夜和降雨平滑 3 秒淡入淡出切换 BGM 与环境声，并监听 `TrafficManager.vehicle_passed` 触发 `AudioStreamPlayer3D` 空间声源。
  - **验证**：`test_audio_m4.gd` `AUDIO_TEST PASS buses=5 loaded=10/10 day=day_lofi park=park_ambient night=night_jazz rain=night_jazz`；`ride_tests.tscn` `RIDE TESTS: 0 failed`（63/63）。（注：云端无扬声器，实际听感需在玩家设备上试听微调。）

- **`v0.4` 集成收尾与验收（`develop/v0.4-visual-overhaul`）**：
  - **收尾修正**：`traffic_manager.gd` / `pedestrian_manager.gd` 按 `World.has_chunk_at(mid)` 过滤道路与步行边（边界路障外零车辆/行人）；停放车辆、AI 骑行者与行人肢体关闭阴影投射大幅降低 Draw Calls；AI 骑行者改为完整 `bike_city_lod1.glb` 场景实例化；`sky_weather.gd` `ReflectionProbe.intensity` 下调至 `0.45` 消除树冠绿光反光染色；`facade.gdshader` 招牌带跳过污渍；`signs.png.import` 设置 `detect_3d/compress_to=0`。
  - **资产、导入与物理回归**：`build_manifest.py` `52 assets, 8.0 MB, 0 errors`；`check_godot.sh` `loaded { "glb": 42, "jpg": 9, "png": 23, "ogg": 7, "wav": 3 } bad 0`；`ride_tests.tscn --fixed-fps 60` `RIDE TESTS: 0 failed`（63/63）。
  - **10 机位对比与暂停菜单（软件 Vulkan `llvmpipe`，1280×720）**：全部 10 张对比图与总览 `contact_sheet.png` 已核验，draws `298–1,220`（预算 ≤1,500），prims `456k–851k`（预算 ≤1.2M），VRAM `747–768 MB`（预算 ≤1.2GB）；`04/08/09/10` draws 压降至 `340 / 557 / 740 / 298`；`v04_pause_menu.png` 确认 5 路音频滑块与音乐开关排版清晰无裁切。
  - **Windows 测试包与 Wine 冒烟**：`dist/NYC-Ride-v0.4-Test-Windows-x64.zip`（`151 MB`，`unzip -t` 校验通过，SHA-256 `f6bb7018f2aafc0d108b131ec5ab326485eba481a5a89ed2465ab6f67cd63865`；未覆盖 `dist/NYC-Ride-Windows-x64.zip`、`main` 或已发布的 `v0.3` Release）。Wine 11 中文路径离线 OpenGL3 冒烟 `SMOKE OK`（`audio_driver: WASAPI`, `964` draws, `794,331` prims, `435.9 MB` VRAM, `111,939` colours, 0 错误；停驻时脚撑正确放下）。

## 3. 已知待打磨与未验证项

- **未验证（云端无硬件）**：
  - Intel i5-1135G7 + NVIDIA GeForce MX450 2GB + Windows 10/11 上的 720p/900p/1080p 真实帧率。
  - Windows 实机 Vulkan 启动验证与真实音频听感。
  - 实机运行视频（云端软件渲染 `llvmpipe` 每帧需 12–45 s，未录制实时视频）。
- **已记录的诚实待打磨项**：
  - `04` 号左侧边缘与 Wine 冒烟图右侧远处的 AI 骑行者使用简化胶囊躯干，略浮于车座上方（主角骑手与自行车正常）。
  - `03` 号亮色高对比招牌（如 `ASTER BOUTIQUE` / `BRYANT PRINT CO.`）受 mip/过滤影响有轻微颗粒感。
  - OpenGL3 兼容模式下路面偏白过曝（Windows 实机建议默认 **Vulkan**）。
  - `game/project.godot` 内的 `version` 字段仍为 `0.1.0`；10 条 CC0 音频当前为程序合成，待条件允许时升级为真人实录素材。

## 4. 下一步

1. 等待项目主人审阅 `v0.4` 10 机位对比报告与 Windows 测试包（`dist/NYC-Ride-v0.4-Test-Windows-x64.zip`）并确认视觉验收。
2. 验收通过后再决定是否将 `develop/v0.4-visual-overhaul` 合入 `main`、同步版本号至 `0.4.0` 并发布新版本 Release；同时可排期替换 AI 骑行者低模坐姿与继续优化招牌过滤颗粒。
