# NYC Ride — 第三方素材、地理数据与授权署名（CREDITS）

适用版本：`good-v0.3-weather-time`（提交 `90f3236`）  
公开仓库：https://github.com/jiff42/nyc-ride

本项目仅使用允许公开再分发的授权资产与公开数据（CC0-1.0、CC BY 3.0/4.0、Public Domain、ODbL 1.0、SIL OFL 1.1、MIT）。不存在任何未授权的街景照片、受保护商业地图瓦片、提取自商业游戏的模型或真实商业品牌商标。

---

## 1. 原创内容（NYC Ride）

- **项目源代码、着色器、UI 布局与数据处理脚本**：`game/`、`tools/`（原创部分）。
- **程序化城市自行车模型**（`bike_city.glb`、`bike_city_lod1.glb`、`bike_city_lod2.glb`）：由 `tools/assets/bikes/bicycle.py` 与 `atlas.py` 生成，**CC0-1.0**。
- **程序化骑行头盔**：由 `tools/assets/riders/build_rider.py` 生成并合并至骑手 `Head` 网格，**CC0-1.0**。
- **程序化街道道具与行道树**（14 个 GLB：`lamp_cobra`、`lamp_park`、`hydrant`、`bench_park`、`tree_plane`、`tree_elm` 及各自 LOD1/LOD2）：由 `tools/assets/props/build_props.py` 与纯 `numpy` 纹理生成，**CC0-1.0**。
- **程序化虚拟商店招牌图集**（`game/world/textures/signs.png`）：全部店名均为虚构名称，无真实商标。
- **程序合成基础骑行音效**（`game/core/audio/bike_audio.gd`）：运行时通过 `AudioStreamWAV` 合成。

---

## 2. 第三方 3D 模型与角色素材

| 素材 | 作者 | 来源 | 许可 | 修改与使用说明 |
|---|---|---|---|---|
| MakeHuman System Assets（基础人体、`young_caucasian_male` 皮肤、`eyebrow001`、高模眼球、`short02` 发型、`male_casualsuit05` 服装） | MakeHuman Team (Data Collection AB, Joel Palmius, Jonas Hauquier) | https://files.makehumancommunity.org/asset_packs/makehuman_system_assets/makehuman_system_assets_cc0.zip | **CC0-1.0** | 经 Blender 4.5 + MPFB 2.0.18 构建，`game_engine` 骨架映射为 Godot Humanoid，拆分 `Head`/`Body`，贴图缩放至 ≤1024px/512px/256px，LOD0/1/2 减面后用于 `rider_default*.glb` |
| `punkduck_cycling_shoes`（来自 `shoes02_ccby`） | **punkduck** | https://files.makehumancommunity.org/asset_packs/shoes02/shoes02_ccby.zip | **CC BY 3.0**（https://creativecommons.org/licenses/by/3.0/） | 经 MPFB 适配脚型，贴图限制为 512px，合并入 `Body` 网格并随 LOD0/1/2 减面，用于 `rider_default.glb`、`rider_default_lod1.glb`、`rider_default_lod2.glb` |

完整机器可读资产清单见仓库内 `game/assets/manifest.json`（由 `tools/assets/build_manifest.py` 自动生成并校验）。

---

## 3. PBR 材质纹理（Baked into `game/world/textures/*.res`）

- **来源**：**ambientCG**（作者 Lennart Demes），https://ambientcg.com/
- **许可**：**CC0-1.0**
- **修改说明**：通过 `tools/map/textures.py` 下载 1K-JPG 源包并缩放到 1024×1024，调整目标色相与均值后打包为 S3TC `Texture2DArray`（`ground_albedo.res`、`ground_normal.res`、`facade_albedo.res`、`facade_normal.res`）。
- **使用的纹理 ID（共 31 套）**：
  - 地面（17）：`Road012C`、`Road013A`、`Granite005B`、`Concrete034`、`PavingStones130`、`Asphalt025C`、`Grass004`、`PavingStones128`、`Concrete047A`、`Ground103`、`Planks037A`、`Rock030`、`PavingStones070`、`Ground037`、`Road012B`、`Bricks108A`、`Gravel043`
  - 立面与屋顶（16，含与地面共用的 `Asphalt025C` / `Gravel043`）：`Bricks101`、`Bricks085`、`Bricks093`、`Bricks060`、`Plaster001`、`Concrete048`、`Bricks066`、`Granite005A`、`Concrete042A`、`Bricks103`、`Concrete030`、`Concrete036`、`Concrete045`、`RoofingTiles013A`

---

## 4. 地理空间与地图数据

### OpenStreetMap（ODbL 1.0）
- **署名**：`© OpenStreetMap contributors`
- **版权与许可**：https://www.openstreetmap.org/copyright ｜ **Open Database License (ODbL) 1.0**（https://opendatacommons.org/licenses/odbl/1-0/）
- **使用说明**：通过 Overpass API 提取道路/设施线面、公园/水体/土地利用、建筑补充信息与街边节点（`osm_ways.json`、`osm_areas.json`、`osm_buildings.json`、`osm_nodes.json`、`osm_nj.json`）。
  - 烘焙后的 3D 区块网格 `game/world/data/chunks/*.res` 属于 ODbL 定义的 **Produced Work**。
  - 提取后的路网衍生数据库 `game/world/data/roads.bin` 及其全部公开重建脚本（`tools/map/`）均已在公开仓库 https://github.com/jiff42/nyc-ride 中以 **ODbL 1.0** 方式开放共享。

### NYC Open Data（纽约市开放数据）
- **来源**：City of New York（OTI / DoITT / DCP / DPR / DOT / DEP），https://opendata.cityofnewyork.us/
- **使用的数据集 ID**：
  - Planimetrics（roadbed `i36f-5ih7`, sidewalk `52n9-sdep`, median `ees7-4ufv`, curb `5xvt-8cbk`, pavement_edge `vs44-rznx`, retaining_wall `s2pi-ccum`, transport_structure `r9cu-9r7b`, shoreline `59xk-wagz`, park `y6ja-fw4f`, openspace `b7j8-z8a7`, parking_lot `7cgt-uhhz`, plaza `ue2e-9jm2`, hydro `pjs3-c3z5`, hydro_structure `6hbv-tek4`）
  - CSCL Centerline（`inkn-q76z`）、NYC Bike Routes（`mzxg-pwib`）
  - Building Footprints（`5zhs-2jue`）、PLUTO（`64uk-42ks`）
  - Street Tree Census（`hn5i-inap`）、NYC Fire Hydrants（`5bgh-vtsn`）
  - NYC 3D Building Model（CityGML `DA_WISE_GML.zip`, https://s-media.nyc.gov/agencies/oti/DA_WISE_GML.zip）
- **许可与免责声明**：纽约市公开开放数据（允许公众免费使用与再分发，需注明来源且不暗示纽约市政府背书）。相关数据按“现状”（AS IS）提供，不作准确性或适用性担保。

### USGS 3DEP 1m DEM（Public Domain）
- **来源**：U.S. Geological Survey — `NY_CMPG_2013` 1 米数字高程模型（`USGS_one_meter_x58y452_NY_CMPG_2013.tif`、`USGS_one_meter_x58y451_NY_CMPG_2013.tif`）
- **许可**：**Public Domain**（美国联邦政府作品，无版权限制）。

---

## 5. 运行时在线天气服务（可选，默认离线可用）

- **服务**：**Open-Meteo**（https://open-meteo.com/）
- **署名**：`Weather data by Open-Meteo.com`
- **许可**：**CC BY 4.0**（免费版接口适用于非商业开源/个人预览用途；如未来进行商业发行，需改用 Open-Meteo 商业许可或替换为其他授权天气数据源）。
- **隐私与离线说明**：仅在玩家主动选择「纽约实时天气」时发起无密钥 HTTP GET 请求（纽约坐标 `40.768, -73.982`），不上传任何个人身份信息；断网时自动静默回退至本地缓存或晴天预设。

---

## 6. 字体

- **Noto Sans SC**（`game/ui/fonts/NotoSansSC-Regular.otf`、`NotoSansSC-Bold.otf`）：Google / Adobe 联合发布，由系统 `fonts-noto-cjk` 子集化生成，**SIL Open Font License 1.1**。
- **虚拟招牌渲染字体**：`tools/map/signs.py` 在构建期从 Google Fonts 仓库读取 17 款 **SIL OFL 1.1** 字体（Bebas Neue, Anton, Abril Fatface, Lobster, Pacifico, Alfa Slab One, Archivo Black, Righteous, DM Serif Display, Poiret One, Playball, Limelight, Staatliches, Yeseva One, Russo One, Secular One, Krona One）；发行包中**仅包含栅格化后的像素图集 `signs.png`**，不含字体文件。

---

## 7. 游戏引擎与随包分发组件

- **Godot Engine 4.8 Stable**（https://godotengine.org/）：**MIT License**，Copyright (c) 2014–present Godot Engine contributors, Copyright (c) 2007–2014 Juan Linietsky, Ariel Manzur.
- **Jolt Physics**（Godot 4.8 内置物理后端）：**MIT License**，Copyright (c) 2021 Jorrit Rouwe.

---

## 8. 仅构建期使用工具（不包含于 Windows 运行包中）

- **Blender 4.5.18 LTS**（GPL-3.0-or-later）与 **MPFB 2.0.18**（GPL-3.0-or-later）：仅在离线开发机上用于构建与导出骑手、街道道具 GLB 文件。所导出 GLB 模型资产的授权均以第 1、2 节为准。
- **Wine 11.0**、**ffmpeg**、Python 3.12 地理数据处理依赖：仅用于云端自动化构建、预处理与冒烟验证。
