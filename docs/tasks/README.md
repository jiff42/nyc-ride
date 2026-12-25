# NYC Ride 任务总表

每次新会话只领取一个任务。开始前确认依赖已完成，结束后更新状态、提交并推送。

图例：`[ ]` 待办 / `[~]` 进行中 / `[x]` 已完成并验证 / `[!]` 阻塞

## 阶段 0：环境、基线与分支同步（串行）

| 编号 | 分支 | 任务 | 依赖 | 验收标准 | 状态 |
|---|---|---|---|---|---|
| T0-1 | `main` | 安装云端开发环境并复验基线 | — | Godot 4.8、导出模板、Mesa Vulkan、Wine 11、Blender 4.5+MPFB、ffmpeg、Python venv 就绪；`ride_tests.tscn` 0 failed；`build_windows.sh` + `smoke_wine.sh` 通过 | [x] |
| T0-2 | `main` / `world` / `assets` / `core` | 补建公共文档与安全同步分支/worktree | T0-1 | 新增 `docs/tasks/README.md`、`docs/checks.md`、`docs/ROADMAP.md`、`docs/PROGRESS.md`；`world`/`assets` 合并 `origin/main` 且不破坏 `main` | [x] |

## 阶段 1：首个可玩版本（Vertical Slice — Columbus Circle）

| 编号 | 分支 | 任务 | 依赖 | 验收标准 | 状态 |
|---|---|---|---|---|---|
| T1-W1 | `world` | 修复 `buildings.py` 与 `chunks.py` 性能及崩溃 Bug | T0-2 | 移除无用 `road.buffer(14)`；修复 CityGML 环解包/内孔、水箱法线与 `MultiPolygon`、`col_solid`/`occ_v` 局部坐标、预分桶去重与单次解析；输出耗时分析 | [x] |
| T1-W2 | `world` | 烘焙并实渲 Columbus Circle 3×3 分块 + 补全 `World` 接口 | T1-W1 | `c_{-1..1}_{-1..1}.res` 与纹理数组生成；`world.gd` 挂 `col_solid`/`occluder`、LOD 可见距离、`surface_at`、`nearest_road_point`、`landmarks`；白天/黄昏多角度截图自查通过 | [x] |
| T1-A1 | `assets` | 制作并验证骑手模型 `rider_default.glb` | T0-2 | Blender 4.5 + MPFB 制作成人骑手（休闲城市装 + 头盔）；符合 `docs/bike-rig.md` 全部骨骼名（含手指）；拆 `Head`/`Body`；3 级 LOD ≤ 25k/8k/2.5k，≤ 4 材质；120° 屈膝/100° 屈髋渲染验证；`build_manifest.py` 与 `check_godot.sh` 0 错误 | [x] |
| T1-A2 | `assets` | 优化城市自行车 `bike_city.glb` 达标 | T0-2 | 3 级 LOD 压至 ≤ 25k/8k/2k（原 30,694/8,510/2,980）；低档 LOD 用降采样贴图；保留轮组分离、`Paint` 材质与全部节点轴向；多角度与第一人称视角截图自查；`build_manifest.py` 与 `check_godot.sh` 0 错误 | [x] |
| T1-C1 | `core` | 自行车与骑手可视化 + 程序化全身 IK | T0-2 | 驱动转向/车轮/曲柄/水平踏板/刹车拉杆/链条/码表/车灯；双脚锁踏板、双手握把、车身倾角联动、冲刺起身、刹车前倾、停车落脚；多姿态截图验证 | [x] |
| T1-C2 | `core` | 第一/第三人称无缝双视角系统 | T1-C1 | `V` 键切换保持位置速度；第一人称隐藏 `Head` 见双手/车把/码表，含防晕动设置；第三人称平滑跟随、防穿墙遮挡、鼠标环视、自动回正、滚轮调距、`X` 向后看 | [x] |
| T1-C3 | `core` | 基础骑行音效 + 最小可用中文 HUD 与暂停菜单 | T1-C1 | 真实素材优先、缺失处高质量合成回退（棘轮、链条、胎噪、换挡、刹车、铃铛、颠簸、风声）；中文 HUD（速度、挡位、里程、`H` 隐藏、`F3` 诊断）；`Esc` 暂停与真实可用设置/改键 | [x] |
| T1-INT | `integrate/v0.1-playable` -> `main` | 三线整合、实机巡航截图、Windows 打包与 Wine 冒烟 | T1-W2, T1-A1, T1-A2, T1-C2, T1-C3 | 全套检查 0 失败；Columbus Circle 实拍一/三人称截图自查通过；预算达标（39–63 draws / 426k–597k prims / 213 MB VRAM）；产出 120 MB `NYC-Ride-Windows-x64.zip` 通过离线中文路径 Wine OpenGL3 冒烟（Wine Vulkan exit=1 待实机核验）；合入 `main` 并打 `good-v0.1-playable` 标签 | [x] |

## 阶段 2：曼哈顿首版完整区域与 Hero Route（33～75 街）

| 编号 | 分支 | 任务 | 依赖 | 验收标准 | 状态 |
|---|---|---|---|---|---|
| T2-W1 | `world` | 烘焙 Hero Route 全线分块并自动化巡航检查 | T1-INT | **56 个连续区块（36 MB）**覆盖 Greenway → 59th St → Columbus Circle → Central Park 72nd Loop → 5th Ave → Bryant Park → Times Square；全部地标 `shot.gd` 渲染通过（9–39 draws / 170–182 MB VRAM） | [x] |
| T2-A1 | `assets` | 首批优先地面/立面材质与街道道具 | T1-INT | 完成 6 类 14 个 CC0 参数化街道道具/行道树 GLB（`lamp_cobra`, `lamp_park`, `hydrant`, `bench_park`, `tree_plane`, `tree_elm`），严守三角面预算；`build_manifest.py` 20 assets / 0 errors、`check_godot.sh` bad 0、6 张 Cycles 预览自查通过（停放车辆与更多材质待后续补齐） | [x] |
| T2-W2 | `world` | 接入 `MultiMesh` 街道道具与天际线/遮挡优化 | T2-W1, T2-A1 | `game/world/chunk_props.gd` 每区块采样 `meshes["ground"]` + 物理贴地/避障铺设 6 类 `MultiMeshInstance3D`（实测 703 个实例仅 +16 draw calls）；全地标 24–64 draws / 122k–650k prims / 211–216 MB VRAM | [x] |

## 阶段 3：昼夜循环、真实天气与地标传送（核心已完成，`good-v0.3-weather-time`）

| 编号 | 分支 | 任务 | 依赖 | 验收标准 | 状态 |
|---|---|---|---|---|---|
| T3-C1 | `integrate/v0.3-weather-time` -> `main` | 纽约实时昼夜、天气系统与地标传送 | T2-W2 | `SkyWeather`（离线 `America/New_York` 夏令时、Open-Meteo 异步+缓存离线降级、雨雪粒子、车灯夜间自动开关）、`Weather` 全局着色器同步、HUD `时间 · 天气` 胶囊、暂停菜单「纽约世界」传送/时间/天气即时预览；5 张多时段/多天气 Vulkan Mobile 截图通过（56–74 draws / 164 暂停，408k–661k prims，217.5–226.1 MB VRAM） | [x] |

## 阶段 4～6（后续里程碑，详见 `docs/ROADMAP.md`）

- 阶段 2 扩展（T2-A2）：补充停放车辆（`car_sedan_a`, `taxi`）与更多街边道具及真实骑行录音素材
- 阶段 4：本地交通、行人、红绿灯、NYC DOT 公开速度映射、真实录音素材替换与空间环境音
- 阶段 5：可缩放地图、路网导航与偏航重算、可选任务（配送/计时/打卡/风景/比赛）、主菜单、存档与多车型外观
- 阶段 6：MX450 专项性能调优、长跑泄漏测试、最终双压缩包与交付文档
