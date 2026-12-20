# 续作与构建

## 先做一轮最小复现

1. 获取完整仓库。在一个可写目录保留 Blender/、Runtime/ 和 Tools/ 之间的位置关系。
2. 用 Blender 5.3.1 打开 Blender/ALFA_705_ship_source.blend，检查相对文件路径。模型以米为单位，游戏运行时以厘米为单位，艇长方向为 X，绑定设备时对 Y 取反。船头是局部负 X。外观属于原作者的图像已经内嵌，10 个外部槽使用原创替代纹理。可以从该目录运行 generate_standin_textures.py 重建它们。
3. 修改一个按钮名称，按 README 运行 Tools/test.py 和 Tools/build.py。测试脚本要求 Python 3.10+ 与 lupa 2.9，打包只需要 Python 标准库。测试会为每份 Lua 测试建立隔离的临时目录。
4. 在 Windows x64 使用带 clang、lld-link 和 llvm-dlltool 的 LLVM 目录运行输入桥构建脚本。它只查询当前游戏是否在前台和驾驶所需键的电平。项目不注入系统键鼠事件。不分发预编译的第三方加载器。

~~~powershell
./Tools/Build-FocusBridge.ps1 -LlvmBin "C:/Program Files/LLVM/bin"
python Tools/build.py --bridge Tools/build/alfa705_focus.dll
~~~

## 已经有兼容的 ALFA 资源时

将自己构建的 pak、utoc、ucas 放在同一目录。三件都应以 AlfaSubMod_SN2_P 或 pakchunk100-Windows 为文件名前缀。

~~~powershell
python Tools/build.py --bridge Tools/build/alfa705_focus.dll --content ./cooked
~~~

核对输出的 SHA256SUMS。使用与安装游戏版本匹配的 UE4SS，退出游戏、备份自己的存档和模组，再将 ZIP 里的 Subnautica2 子目录与 Steam 安装目录下的同名目录合并。启用 UE4SS Mods 列表中的 AlfaSubMod。第一次只用新的单人创造档。此工具不会下载依赖，也不会替换本地游戏文件。

## 运行时约定

- main.lua 绑定热键，推进、电力、交互和生物效果沿游戏线程更新。不要在异步线程访问游戏对象。
- hull_spawn.lua 创建候选艇，旧艇退休前保留工坊；世界切换后按原生世界重新确认身份。不要将旧 UObject 地址写成存档主键。
- C4 上层持建造器并站稳。第一次在艇侧需要净空以完成原生房间注册，然后把房间附到艇内。请把 Saved 目录下 ALFA705Workshop_*.state 和存档一起备份；不要删除这些标记来排除故障。此路径仅在单人创造档生效。
- C3 使用安装版的原生扫描站和其可用资源列表。蓝色地形线来自附加探测，未命中的格子保持空白。若新游戏版本没有目标类，先检查绑定日志。
- 稳定版默认关闭 QA。受控诊断只在隔离档中使用 -Alfa705QA，可在 Scripts 下创建不提交的 alfa_qa_private.lua，内容为 return "D:/your-qa-folder/"。不要在公共版本放自动执行标记、私人存档、dump、账号或登录配置。

## 做模型修改时

编辑 Blender 文件不会自动改变游戏资产。按原对象分组检查轮廓、UV、材质槽、枢轴及碰撞，再导入对应 Unreal 静态网格。涉及驾驶台时要同步 helm_panel_ui.lua 的物理屏坐标和 console_screens.lua 的文字坐标；涉及门叶时检查 door_motion.lua、压力区和人员碰撞。用游戏内截屏检查实际朝向。静态弹架不能用作飞行外观。

## 分发边界

本项目不提供原厂游戏、原版提取贴图、真实玩家存档、UE4SS 加载器或 Unreal Engine 安装文件。公开美术工程使用程序化替代素材，不保证与工作室本地使用的资源逐字节相同。请自行取得引擎、游戏及加载器，并遵守各自的使用条款。

## 没有旧版资源时

仓库包含 [独立 UE 5.7 工程](../UEProject/README.md)，可用它构建原版替代纹理的 Windows 资源容器。须先装 PowerShell 7、UE 5.7 和 LLVM，准备新的输出目录，路径尽量只使用 ASCII 字符。

~~~powershell
$build = Join-Path $PWD "out/clean-cook"
./UEProject/BuildTools/Cook-And-Pack.ps1 -EngineRoot "C:/Program Files/Epic Games/UE_5.7" -Output $build
./Tools/Build-FocusBridge.ps1 -LlvmBin "C:/Program Files/LLVM/bin"
python Tools/build.py --bridge Tools/build/alfa705_focus.dll --content "$build/candidate_chunk100"
~~~

在干净目录运行一次，核对 candidate-container-hashes.json 和输出包 SHA256SUMS。只修改 Lua 时可以复用自己上一次生成的三件容器。不要把游戏 Saved 目录放入工程或提交到版本库。
