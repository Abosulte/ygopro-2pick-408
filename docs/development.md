# 轮抽规则与开发指南

[返回首页](../README.md) · [更新线上规则](operations.md#只更新规则) · [版本锁](../upstream.lock)

## 维护轮抽数据

[2pick/pick.lua](../2pick/pick.lua) 定义选卡流程。[port_2pick.py](../port_2pick.py) 将数据、选卡逻辑和区域规则合成服务端 `expansions/script/special.lua`。请修改源文件，部署时会重新生成产物。

1. 将 [local-paths.example.json](../_dev/tools/local-paths.example.json) 复制成同目录的 `local-paths.json`，也可设置对应环境变量。
2. 准备 `YDK_DECK_DIR`（包含 `exclusive.ydk`）、`YDK_COMBO_DIR` 和独立的全量 `SRC_408_CDB`。若已有 `_dev/backup/_pool_backup/408-full-2386.cdb`，工具优先读这份快照。异画需配套的本地化卡库。
3. 在 Python 虚拟环境安装 `lupa`。运行 `python3 _dev/tools/update_rules.py` 或 Windows 的 `一键更新全部.bat`。工具在临时目录生成数据，检查卡名、限额、主题和仪式组合，通过两种模拟后才备份并替换。

只调整普通池排除名单时修改 `exclusive.ydk`。若要完全移除卡片，还要核对主题包、仪式配对和固定补卡。生成后检查 Git 差异，确认候选数量及卡名变化符合预期。

## 本地测试

在仓库根目录执行。两次模拟分别覆盖常规选牌与强制重抽。

```bash
python3 -m pip install lupa
python3 scripts/check-rules.py
python3 _dev/tools/sim_pick.py -n 300
python3 _dev/tools/sim_pick.py -n 300 --force-exile
python3 scripts/test-config.py
python3 scripts/test-updates.py
```

在有 `flock` 和 `luac5.4` 的 Linux 环境可运行 `bash scripts/test-operations.sh`，模拟 PM2 切换和更新失败时的恢复。真实入房、三局比赛和图形客户端回放仍需分别验收。

## 上游与资源覆盖

源码部署和镜像构建使用同一份 [upstream.lock](../upstream.lock)。构建检查引擎提交和两个子模块的版本。

两服共用 [srvpro 依赖补丁](../native/srvpro-deps.patch)，只修改上游 `package-lock.json`，在其声明范围内更新 ws、underscore、moment、jszip 及部分间接依赖。构建和生产均用同一份锁执行 `npm ci`。升级 srvpro 如遇补丁冲突，请对照新上游锁重新生成差异并同步两仓，复测构建、收包、入房及录像。PM2 有独立的 [npm 锁](../native/package-lock.json)，不随 srvpro 更新。

| 来源 | 版本键 | 用途 |
| --- | --- | --- |
| [mycard/srvpro](https://github.com/mycard/srvpro) | `SRVPRO_COMMIT` | 房间、连接、重连和录像服务 |
| [mycard/ygopro · server](https://github.com/mycard/ygopro/tree/server) | `YGOPRO_SHA` | 决斗进程、构建工程与 `strings.conf` |
| [mycard/ygopro-core](https://github.com/mycard/ygopro-core) | `CORE_SHA` | 决斗内核 |
| [mycard/ygopro-scripts](https://github.com/mycard/ygopro-scripts) | `SCRIPTS_SHA` | 基础卡片脚本 |
| [408](https://github.com/Abosulte/ygopro-scripts/tree/408) | `RESOURCES_SHA` | 将 `408.cdb` 安装为 `cards.cdb`，并安装同一提交的 `lflist.conf` |
| [408yuanshu](https://github.com/Abosulte/ygopro-scripts/tree/408yuanshu) | `YUANSHU_SHA` | 将旧效果脚本 `c<卡号>.lua` 安装到 `ygopro/expansions/script/` |

原生版可用 `RES_408` 指定含 `408.cdb` 和 `lflist.conf` 的目录。`EXPANSIONS_408` 可提供额外的本地覆写文件。同名文件以随后安装的旧效果脚本和最终生成的 `special.lua` 为准。

## 持续集成

- [构建与测试](../.github/workflows/build.yml) 覆盖 Node 22/24 容器、Debian 12 的自带、混合及系统依赖部署、Ubuntu 22.04 自动回退与旧库录像对照、PM2 停机恢复、规则更新、轮抽中断、分段收包、nginx stream、三局比赛和 YRP2 检查。[CMake 引擎配置](../native/engine.cmake)保持 Linux x86-64 的 SSE2 基线。离线运行 `bash native/test-deps.sh` 可检查模式选择和归档校验。
- [原生系统依赖测试](../scripts/ci-source.sh) 另装一份仅供回归用的 PM2 6.0.14，与锁定的 7.x 双向交叉连接。在服务在线时用两个客户端分别预检，核对自动选择、监听端口归属和 PID。升级 PM2 时保留旧客户端用例，复测 `start`、`stop`、`restart`、`delete`、`save` 和停机恢复。
- [共用文件检查](../.github/workflows/shared.yml) 每周或手动对照 FTD 主分支的依赖脚本、srvpro 依赖补丁、录像探针和引擎配置。跨仓库同步时请同时核对两边的改动。
- main 推送的各项检查通过后，发布作业向 GHCR 推送测试过的 Node 22 镜像，标签为 `main` 和提交完整 SHA。匿名拉取需要软件包公开可读。
- srvpro 在通用补丁之外，按源码是否包含 `https-worker-thread.coffee` 选择 `srvpro-worker.patch` 或 `srvpro-legacy.patch`，两份一起校验和应用。部署包不含可选的 Rust spawn-helper。提供该程序时才运行依赖它的两项测试，其余服务端测试照常运行。
- [上游更新](../.github/workflows/upstream.yml) 每天北京时间 01:23 或手动检查分支祖先、引擎锁定的子模块与资源。每次运行在 Actions 摘要中提供结果、候选差异（如有）和 PR 或失败步骤链接。候选镜像通过测试后，独立写入作业复核基线，只将版本锁更新提交为 PR。仓库需允许 Actions 创建 PR。要由 PR 触发常规检查，可配置 `UPSTREAM_PR_TOKEN`。
