# NYC Ride 开发进度日志（断点恢复文件）

最后更新：2026-12-25（阶段 0 即将收尾）

## 1. 环境状态（已实测）

- 系统：Ubuntu 24.04 x86_64，4 核 CPU，15 GiB RAM，可用磁盘 ~85 GB，无独立 GPU（软件 Vulkan `llvmpipe`）
- `godot`：`4.8.stable.official.6b1d9928d` + Windows x86_64 导出模板已安装
- `wine`：`wine-11.0`（winehq-stable）已安装
- `blender`：`4.5.18 LTS`（`~/opt/blender`，软链至 `/usr/local/bin/blender`）+ `MPFB 2.0.18` 扩展已安装
- `ffmpeg`：`6.1.1-3ubuntu5` 已安装
- Python venv：`~/.venv-nyc-ride`（Python 3.12.16，已装 `numpy 2.5.5`, `scipy`, `shapely 2.2.0`, `pyproj`, `rasterio 1.5.2`, `pillow`, `requests`, `mapbox-earcut 2.1.0`, `scikit-image`, `fast-simplification`）
- 预览 HDRI：`~/cache/nyc-ride/ph/street.hdr`（Poly Haven `wide_street_01_1k.hdr`）
- MakeHuman 合法资产包缓存：`~/cache/nyc-ride/mh/`（830 MB，已解压核心 CC0 包与 `shoes02_ccby` 至 MPFB 数据目录）

### 网络连通性实测

- 可直连（200）：`github.com`、`download.blender.org`、`extensions.blender.org`、`data.cityofnewyork.us` API、`files.makehumancommunity.org`、`ambientcg.com`、`dl.polyhaven.org`、`pypi.org`、`dl.winehq.org`
- Overpass 镜像：`overpass-api.de` 不可达（`000ERR`）；`overpass.kumi.systems`、`overpass.private.coffee`、`maps.mail.ru` 均返回 `200`（`fetch.py` 需更新镜像列表）

## 2. 已完成并验证

- **T0-1（已完成）**：
  - 全套工具与依赖安装完成。
  - 基线物理测试：`godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn` → `RIDE TESTS: 0 failed`（66 项检查全通过）。
  - 基线 Windows 导出 + Wine 11 离线中文路径冒烟测试：`tools/build/build_windows.sh` → 产出 `dist/NYC-Ride-Windows-x64.zip`（46 MB），`smoke_wine.sh` 输出 `SMOKE OK`（`llvmpipe`, `vulkan`, `mobile`, `Windows`, `draw_calls: 4`, `primitives: 120`, `video_mem_mb: 51.1`）。已打开 `build/smoke/out/screenshot.png` 核验（原占位灰盒场景）。

## 3. 正在进行

- **T0-2**：公共文档（`docs/tasks/README.md`, `docs/checks.md`, `docs/ROADMAP.md`, `docs/PROGRESS.md`）已提交并同步至 `main`、`world`、`assets`、`core`，独立 worktree 位于 `~/wt/{world,assets,core}`。

## 4. 下一步（阶段 1 并行推进）

1. **World (`T1-W1` → `T1-W2`)**：修复 `tools/map/buildings.py` 与 `chunks.py` 性能瓶颈与崩溃 Bug，更新 `fetch.py` Overpass 镜像，烘焙并实渲 Columbus Circle 3×3 分块，补齐 `world.gd` 契约接口。
2. **Assets (`T1-A1` → `T1-A2`)**：用 Blender 4.5 + MPFB 制作 `rider_default.glb`（3 级 LOD、骨骼、头盔、衣服、120°屈膝/100°屈髋验证），再优化 `bike_city.glb` 至 ≤ 25k/8k/2k 预算。
3. **Core (`T1-C1` → `T1-C3`)**：实现自行车/骑手程序化 IK、第一/第三人称无缝双视角、基础骑行音效、简体中文 HUD 与暂停菜单。
4. **集成 (`T1-INT`)**：三线合入 `integrate/v0.1-playable`，全检 + 实拍截图 + Windows 导出 + Wine 冒烟 → 合入 `main` 并打 `good-v0.1-playable` 标签。

## 5. 阻塞 / 未验证项

- 真实 Windows 10/11 + Intel i5-1135G7 + NVIDIA GeForce MX450 2GB 上的 720p/900p/1080p 真实帧率：云端无此硬件，**未验证**。
- 实际音频听感：Wine 音频输出未在云端听测，**未验证**。
- `makehuman` 缓存提醒：`cortu_cargo_pants` 旧 `.obj` 文件头标注 `AGPL3`，后续角色服装只选用明确 `CC0`（如 `male_casualsuit01..06`）或明确 `CC-BY`（如 `punkduck_cycling_shoes`）条目。
