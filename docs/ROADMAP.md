# NYC Ride 开发路线图

产品最高依据：[docs/brief.md](brief.md)。技术契约：[docs/contract.md](contract.md)。任务清单：[docs/tasks/README.md](tasks/README.md)。

按 `docs/brief.md` 第 16 节优先级推进：**双击即玩 → 骑行手感 → 稳定性能 → 真实纽约街道 → 双视角 → 声音 → 动态城市 → 导航 → 任务 → 扩展地图**。

## 阶段 0：环境搭建、基线复验与工程规范（已完成）
- 搭建 Linux 云端开发与跨平台导出环境（Godot 4.8、导出模板、Mesa Vulkan、Wine 11、Blender 4.5 + MPFB、ffmpeg、Python 3.12 依赖）。
- 复验既有骑行物理测试与 Windows 打包链路。
- 补齐 `docs/tasks/README.md`、`docs/checks.md`、`docs/ROADMAP.md`、`docs/PROGRESS.md`，建立独立 worktree 并安全同步 `world` 与 `assets` 分支。

## 阶段 1：首个真正可玩版本 — Columbus Circle 垂直切片（已完成，`good-v0.1-playable`）
- 修复 `tools/map/buildings.py` 与 `chunks.py` 的性能瓶颈与数据解包/法线/坐标 Bug，烘焙并实渲 Columbus Circle 3×3 真实街区（含建筑碰撞、遮挡体与完整 `World` 接口）。
- 制作符合 `docs/bike-rig.md` 的骑手模型 `rider_default.glb`（骨骼、头盔、衣服、3 级 LOD、屈膝/屈髋变形验证、`refit_existing_armature` 对齐）与达标城市车 `bike_city.glb`。
- 实现自行车/骑手程序化 IK、第一/第三人称无缝双视角、基础动态骑行音效、简体中文轻量 HUD 与真实可用暂停菜单。
- 合并至 `main`，打出 `good-v0.1-playable` 标签，生成 `NYC-Ride-Windows-x64.zip`（120 MB，Wine 11 OpenGL3 兼容模式冒烟通过；Wine Vulkan exit=1 待 Windows 实机核验）。

## 阶段 2：曼哈顿首版完整区域与 Hero Route（核心已完成，`good-v0.2-hero-props`）
- 已烘焙 56 个连续 Hero Route 区块（36 MB，绿道 → 59 街 → 哥伦布圆环 → 中央公园 72 街环线 → 第五大道 → 布莱恩特公园 → 时代广场）与 8 个地标。
- 已接入 6 类 14 个 CC0 街道道具/行道树 GLB（`lamp_cobra`, `lamp_park`, `hydrant`, `bench_park`, `tree_plane`, `tree_elm`），通过 `chunk_props.gd` 的 `MultiMesh` 确定性铺设 703 个实例（+16 Draw Calls）。停放车辆与更多道具待后续补充。

## 阶段 3：视觉品质、昼夜循环与真实天气（核心已完成，`good-v0.3-weather-time`）
- 已实现真实纽约时间（`America/New_York` 含精确夏令时）与手动时刻/预设切换。
- 已实现异步免密钥天气（Open-Meteo + `user://weather_cache.json` 离线降级），驱动晴/多云/小雨/雾天/小雪、湿润路面反光、积雪着色、雨雪粒子、建筑窗灯与自行车灯夜间自动开关。
- 暂停菜单已接入「纽约世界」地标传送、时间与天气控制，HUD 左上角显示 `时间 · 天气` 状态胶囊。

## 阶段 4：城市生命力与沉浸音效
- 基于 `roads.bin` 的本地交通（轿车、纽约黄出租、公交、货车、其他骑行者）、行人、红绿灯与避让机制。
- 调研接入 NYC DOT 公开速度数据（仅映射拥堵与均速）。
- 采集/整理合法真实自行车与城市环境录音，完善空间音频与区域混合。

## 阶段 5：游戏玩法、导航与长期体验
- 可缩放城市地图、地标搜索、真实路网导航与偏航重算。
- 主菜单与本地存档；可选任务（外卖、快递、计时、打卡、风景路线、比赛、载客）；多车型与外观配色。

## 阶段 6：MX450 优化、稳定性与最终交付
- 画质预设与显存/Draw Call 优化、长时间运行无泄漏检查。
- 最终交付 `NYC-Ride-Windows-x64.zip`（< 1 GB）、`NYC-Ride-Source.zip`、`README_中文.md`、`CREDITS.md`、`TEST_REPORT.md` 与多时间/多天气/多视角截图集。
