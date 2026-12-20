# ALFA-705 · Subnautica 2

这是一个独立维护的玩家潜艇模组。R6 的源码、Blender 总装、单体鱼雷和浮标、Windows 输入桥及离线测试都在这里。本仓库对应《深海迷航 2》。[初代项目](https://github.com/yuebinhu1996-oss/Subnautica-Alfa705-Submarine) 保留原来的版本和授权。

**许可为自定义 MITC。** 允许阅读、修改、分叉、发布、商业使用和继续开发。不得让 Claude 读取、分析、修改或续作本许可覆盖的内容，也不得将其用于 Claude 的训练或开发。请关闭可能自动将工作区发送给 Claude 的插件。完整条款见 [LICENSE](LICENSE)，上游已授予的 MIT 权利见 [Notices](Notices/Upstream-MIT.txt)。本项目不声称获 OSI 认证，与原厂没有隶属或赞助关系。

[下载 Windows 测试版](https://github.com/yuebinhu1996-oss/Subnautica2-Alfa705-Submarine/releases/tag/r6.0) · [Skydive 操作说明](Docs/Skydive操作说明.md) · [从源码重建 UE 资源](UEProject/README.md)

## 从哪里开始

| 想改什么 | 入口 |
|---|---|
| 查看或编辑整艇 | [Blender 说明](Blender/README.md)，用 Blender 5.3.1 打开 Blender/ALFA_705_ship_source.blend，保留相对纹理目录 |
| 修改飞行道具 | Blender/ALFA_705_projectiles_source.blend。静态弹架与飞行网格分离 |
| 驾驶、档位与输入 | [helm_panel_ui.lua](Runtime/helm_panel_ui.lua)、[helm_native_click.lua](Runtime/helm_native_click.lua)、[pilot_bridge.lua](Runtime/pilot_bridge.lua) |
| 工坊、仓储和扫描 | [workshop.lua](Runtime/workshop.lua)、[ship_locker.lua](Runtime/ship_locker.lua)、[native_scanner.lua](Runtime/native_scanner.lua) |
| 游戏内命中效果 | [impact_effects.lua](Runtime/impact_effects.lua)，发射入口在 [main.lua](Runtime/main.lua) |
| 构建与复验 | [接手指南](Docs/CONTINUING.md)、[测试记录](Docs/TESTS.md) |

## 第一次改动

在仓库根目录运行下列命令。脚本不访问游戏、不改存档，也不自动安装任何东西。

~~~powershell
python -m pip install lupa==2.9
python Tools/test.py
python Tools/build.py
~~~

先修改 Runtime/helm_panel_ui.lua 中的中文按键说明，再运行测试与打包。生成的 out/ALFA705-R6-Overlay.zip 只包含运行时代码和文档，需配合对应的游戏资源及输入桥使用。没有现成资源时请先阅读接手指南。不要把源码压缩包直接覆盖到游戏根目录。

## 主要操作

开阔水域按 F6 生成，艇首气闸按 F 进入。对着驾驶椅按 F 就座。按住 W/S 前进或倒车，A/D 转向，Q/E 横移，空格与 C 控制升降。松开后按惯性减速，Backspace 急停。准星指向屏幕按钮时按 F 或左键，移开再按 F 离座。Y 选择载荷，T 发射。C3 原厂扫描台在桌面一侧操作。C4 工坊仅开放单人创造档上层指定位置。

## English

Community source release of the ALFA-705 submarine mod for Subnautica 2. Start with the editable models in Blender/, the Lua entry point in Runtime/main.lua and the build scripts in Tools/. No base game, third-party loader, proprietary engine or player saves are included. The custom MITC terms exclude Claude access, use, modification, continuation and training for covered contributions. Existing upstream grants are unchanged. Read LICENSE before use.
