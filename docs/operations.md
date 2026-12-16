# 2Pick 部署与维护

[返回首页](../README.md) · [原生升级](#从系统环境升级) · [规则更新](#只更新规则) · [回退](#备份与回退) · [Docker](#docker-compose)

下文从仓库根目录执行命令。初次安装见[快速部署](../README.md#快速部署)。更新会重启服务，请等对局结束，再安排切换。

## 原生依赖与配置

自此版本起，原生和容器构建都使用 [CMake 工程](../CMakeLists.txt)，与 FTD 合服使用相同的[引擎配置](../native/engine.cmake)。旧版主机先安装 **CMake 3.20 或更高版本**。旧 `PREMAKE_BIN`、`PREMAKE_URL` 和 `PREMAKE_SHA256` 设置可移除。网络需能访问 GitHub、npm 及所需组件的上游下载站。

### 选择依赖模式

`DEPS_MODE=auto` 为默认值，按下表逐项检查。`system` 遇到不合格的组件即停止。`bundled` 直接使用固定版本，生产服建议在 `deploy.env` 中写入 `DEPS_MODE=bundled`。旧版 `RUNTIME_4082` 仍可用，优先级低于 `DEPS_MODE`。两者都只影响部署。切换模式需完整部署，日常重启无需重新指定。

| 组件 | 系统环境通过条件 | 自带版本 |
| --- | --- | --- |
| Node.js 和 npm | Node 22 或 24，npm 9 以上且报告的 Node 版本一致。任一不满足则整对替换 | Node 24.24.0 和配套 npm 11.21.3 |
| PM2 | 能从命令路径定位到 npm 安装的 PM2 6.x 或 7.x，能联系守护进程并读取进程列表 | [依赖锁](../native/package-lock.json) 中的 7.1.4 |
| Lua | 5.4 头文件、C++ 库，能创建和关闭 Lua 状态 | 5.4.8，按 C++ 编译 |
| Lua 语法检查器 | `luac5.4` 或 `luac` 版本为 5.4，可解析规则语法 | 5.4.8，独立编译 |
| liblzma | 要求 LZMA1EXT，试压缩、解压并逐字节核对，保持录像编码一致 | XZ 5.8.5 |
| SQLite | 能编译并打开内存数据库 | 3.55.0 |
| libevent | 可启用 pthreads 并创建事件循环 | 2.1.13 |

**旧主机升级**。Ubuntu 22.04 的 liblzma 5.2.5 只能使用旧编码路径。部分按已知长度解压的读取器会拒绝其带结束标记的录像。`auto` 仅对不兼容组件回退，`system` 在缺少 LZMA1EXT 时停止。旧录像请保留原件，读取失败时先核实读取器是否兼容带结束标记的数据流。

基础编译工具、CMake、Python、Git、解包工具和原生部署的 `timeout`（coreutils）仍取自主机，见[安装命令](../README.md#linux-原生)。仅构建时可执行 `BUILD_ONLY=1 WORK_4082="$HOME/draft-build" bash deploy.sh`。输出目录须不存在，此模式跳过 PM2 和实例切换。Docker 使用镜像内的 Node 及开发包，并明确指定 `system`，宿主无需安装这些依赖。

### 报告与缓存

`CHECK_ONLY=1 bash deploy.sh` 会准备 Node 与 PM2 并打印计划，完整部署把结果保存到实例的 `dependencies.txt`。例如 `node=system` 和 `pm2=bundled` 可以同时出现。命令和版本由[检测脚本](../native/deps.sh)和[运行环境脚本](../native/runtime.sh)管理。

- 首次从上游下载的归档按 SHA-256 存在 `<实例目录>.runtime/cache/`。缓存命中也会重新校验。引擎在新目录编译，npm 依赖使用各自锁文件。缓存不包含所有上游仓库，完整部署仍需联网。
- 已选的 Node 和 `luac` 复制到版本目录，系统 npm 与 PM2 使用解析后的具体路径。保留这些系统安装以及 PM2 守护进程和备份仍引用的目录。
- 自带库静态链接，系统提供的引擎动态库复制到 `ygopro/.libs/` 并检查加载路径。系统库更新后需完整部署，才能让新版本进入运行目录。

### 配置来源

首次可用 `cp deploy.env.example deploy.env`。该文件由 Bash 读取，已设置的值会覆盖同名命令行环境变量。升级请保留原文件。多实例各用一份 `DEPLOY_ENV`，配合独立目录、名称和游戏端口。

| 设置 | 默认值 | 作用 |
| --- | --- | --- |
| `WORK_4082` | `$HOME/ygopro-2pick` | 实例目录，建议使用绝对路径 |
| `NAME_4082` | `srvpro-2pick` | PM2 进程名 |
| `PORT_4082` | `4082` | 游戏 TCP 端口，冲突时停止部署 |
| `CLIENT_VERSION` | `4962` | 客户端协议版本 |
| `WELCOME` | 模板值 | 欢迎语，含空格时加引号 |
| `JOBS` | 自动，最多 4 | 编译并行度，内存紧张时可设为 1 |
| `RESERVED_PORTS_4082` | 无额外端口 | 逗号分隔，追加要避开的监听端口 |

自动配置模式首次随机生成模块凭据。升级会合并原设置，按部署参数更新游戏端口、协议和显式指定的欢迎语，保留轮抽所需的跳过卡组检查和关闭录像延迟。

也可在**源码仓库**放置自备的 `config/config.json`，其中的 `port` 和其他监听值优先生效。升级默认保留旧实例的模块凭据与有效代理列表。只有明确要替换它们时才设 `REPLACE_LOCAL_SECRETS=1`。管理账户独立保存在**运行实例**的 `config/admin_user.json`。请勿提交含凭据的文件。

### 监听端口

原生管理 HTTP 默认 `127.0.0.1:7924`。HTTPS、Neos 和本地 WindBot 默认关闭，预设端口依次为 7925、7978 和 2400。决斗子进程在回环地址使用临时端口。

自动配置优先沿用已启用的本地监听端口。HTTP、HTTPS、Neos 冲突时在默认值上下各 128 个端口内就近查找，同距离先试较大的端口。默认避开合服的 4088、7912、7922、7923、2399。自备配置发生冲突会报错。以预检输出和最终配置为准。

## 从系统环境升级

使用原部署账号、原仓库目录，保留 `deploy.env`、`WORK_4082`、`NAME_4082` 和原有 `PM2_HOME`。检查已安装 `xz-utils` 和 `cmake`。首次迁移要完整部署一次，新版会接管同一个 PM2 条目。原生常规升级也使用这组命令。

**已有 PM2 的主机**可先单独运行 `CHECK_ONLY=1 bash deploy.sh`。在原账号的 PATH 上已有可用的 PM2 7.1.4 时，`auto` 应报告 `pm2=system 7.1.4`。`bundled` 固定客户端，仍连接原守护进程。预检会写工具缓存，守护进程未运行时 PM2 可能启动它。预检不会停止、替换或保存现有进程。

PM2 的版本提示可能混入 `jlist` 或 `pid` 的输出。部署、规则更新和备份清理从选定的 [PM2 模块](../scripts/pm2-state.cjs) 读取列表。客户端和守护进程均在 6.x / 7.x 范围内时，版本差异会提示到标准错误。守护进程版本不受支持、列表读取超时或字段异常时停止当前操作。请先核对账号、`PM2_HOME`、`command -v pm2` 和实例路径，勿为消除提示直接执行 `pm2 update` 或 `pm2 kill`，以免影响同账号的其他服务。

```bash
cd ~/ygopro-2pick-408 &&
  git pull --ff-only &&
  CHECK_ONLY=1 bash deploy.sh &&
  bash deploy.sh &&
  bash pm2.sh
```

1. 预检准备版本化 Node 和 PM2，联系当前账号的 PM2 守护进程，检查端口及原进程归属。此时不会替换实例。
2. 在同级临时目录编译并试启动，测试单局入房和拒绝双打。
3. 停止原进程，迁移配置、录像、卡组和日志，备份旧目录。以选定的 Node 启动新版。检查 HTTP、游戏 TCP、入房、进程解释器，再复核线上规则摘要、卡库和禁限表。全部通过才执行 `pm2 save`。

CI 另用 [比赛测试](../scripts/test-match.cjs) 验证中途观战。轮抽完成后，观战者应收到每小局胜负、与玩家一致的三份录像和整场结束。选卡未完成就投降时，双方和观战者都应正常结束，不会生成占位录像。更新观战转发代码需完整部署，单独推送轮抽规则不会生效。

部署按锁定提交浅拉取源码，失败时可重试分支历史，仍须命中原提交。默认在试启动前移除本次构建的源码、编译目录和 Git 元数据。排查构建问题时可设 `KEEP_BUILD=1`。构建失败会清理当次暂存目录。切换失败、断电或强制终止可能留下 `.stage.*`，确认没有部署在运行、回退完成且数据不再需要后再处理。保留 `.deploy.lock` 供进程互斥使用。

### 恢复停止的实例

默认部署拒绝接管已停止或报错的同名 PM2 条目。先检查 `bash pm2.sh describe srvpro-2pick` 与日志，核实账号、工作目录和入口脚本。确认要用完整部署恢复服务时执行以下命令。

```bash
ALLOW_STOPPED=1 CHECK_ONLY=1 bash deploy.sh &&
  ALLOW_STOPPED=1 bash deploy.sh
```

此选项只放行归属唯一、无运行 PID 且处于 `stopped` 或 `errored` 的条目。切换时注销旧条目，PM2 内存状态会丢失。若失败，旧目录恢复后仍保持停机，需核对并手动恢复注册。上线验收和 `push-rules.sh` 始终要求进程在线。

迁移不会重装或重启该账号共享的 PM2 守护进程。若原开机服务指向 nvm 或系统 Node，请先核对启动项和同账号其他进程的依赖，再考虑清理旧环境。`pm2 save` 保存进程列表，首次部署需另行配置开机恢复。

## 日常管理与反代

在源码目录使用 `bash pm2.sh`，它会跟随当前实例的 `.runtime`。命令参数原样传给 PM2。以下示例使用默认名称和目录。

```bash
bash pm2.sh status srvpro-2pick
bash pm2.sh logs srvpro-2pick --lines 120 --nostream
(
  PACK=$PWD
  source scripts/instance.sh
  pid=$(python3 scripts/runtime.py owner "$BASE" "$NAME") && [[ $pid -gt 0 ]] || exit 1
  readlink -e "$BASE/.runtime/bin/node"
  readlink -e "/proc/$pid/exe"
)
```

最后两行应指向同一个 Node 可执行文件。排查选卡同步时，可临时设置 `PICK_SYNC_TRACE=1`，用 `bash pm2.sh restart srvpro-2pick --update-env` 重启，检查实例的 `logs/2pick-sync.log`。排查后设回 `0` 并再次更新进程环境。

四层代理需将服务端实际看到的可信代理地址写入实例 `config/config.json` 的 `modules.trusted_proxies`。重启后用两个客户端从代理端入房，核对日志来源并实测重连。多个玩家共用出口时，异常连接仍会断开，手动封禁仍生效。

## 只更新规则

仅适用于已完整部署且存在 `ygopro/rules.sha256` 的原生实例。先按[维护指南](development.md)验证新数据，等对局结束再执行。

```bash
git pull --ff-only && bash push-rules.sh
```

脚本核对旧摘要、运行卡库和禁限表，用已安装的 Lua 工具解析新脚本，再停服一起替换 `expansions/script/special.lua`、`2pick/cardnames.txt` 和 `rules.sha256`。重启后验证入房。此步骤复用运行环境，无需重新下载依赖。基础资源、引擎、网关和部署工具的变更需完整部署。

## 备份与回退

| 备份 | 位置 |
| --- | --- |
| 完整部署前的实例 | `<实例目录>.bak-<时间戳>-<进程号>` |
| 规则更新前的三个文件 | `<实例目录>/ygopro/rules.backup.*` |
| 各版 Node 和 PM2 | `<实例目录>.runtime/`，运行目录和备份通过 `.runtime` 链接使用 |

切换失败会尝试恢复旧目录和原解释器，或恢复旧规则，再验证入房。若自动恢复失败，先检查 PM2 状态、部署输出和备份。完整恢复时保留故障目录，把对应备份恢复至原绝对路径，确认 `.runtime` 指向的目录仍在，再按原进程名、工作目录和解释器启动。旧系统版需使用当时的 Node 路径。只恢复规则时先停服，成套还原三个文件并在 `ygopro/` 下执行 `sha256sum -c rules.sha256`。

任一类备份超过 3 份或磁盘剩余不足 10% 时脚本会提示。完成恢复测试后再归档。保留运行实例、PM2 守护进程、启动项和备份仍引用的依赖目录。

### 清理旧实例

默认不自动删除旧备份。先单独归档需要长期保存的配置、录像和卡组，再核对预览列表。下列命令保留最近 3 份完整备份。

```bash
bash prune-backups.sh --keep 3
# 核对后才执行删除
bash prune-backups.sh --keep 3 --apply
```

若要在每次完整部署成功后自动清理，可在 `deploy.env` 设置 `KEEP_BACKUPS=3`，最少保留 2 份。清理只匹配同实例的完整时间戳备份，跳过符号链接、挂载点和当前账号 PM2 仍引用的目录。读取 PM2 失败时中止清理。自动清理额外保护刚生成的上一版。不会处理暂存目录、规则备份、运行工具或下载缓存。

## Docker Compose

使用同一个 Compose 项目和四个命名卷。容器内游戏端口固定为 4082，只发布游戏端口。宿主端口用 `PORT` 设置。生产环境可在 `.env` 用 `DRAFT_IMAGE=ghcr.io/abosulte/ygopro-2pick-408:<提交完整 SHA>` 固定镜像，记录上一个可用标签。旧 `develop` 部署先在原目录执行 `git fetch origin` 和 `git switch main`，同时核对镜像设置。

### 升级与回滚

备份配置、录像、卡组和日志后，按需更新 `DRAFT_IMAGE` 并执行下列命令。

```bash
git pull --ff-only &&
  docker compose pull draft &&
  docker compose up -d --no-deps --no-build --wait draft
docker compose ps draft
docker compose logs --tail=100 draft
```

回滚时改回旧镜像标签并重新执行 `pull`、`up`。恢复镜像不会还原卷内数据。需要保留卷时使用 `docker compose down`，避免添加 `-v`。

### 本地构建和离线安装

[Dockerfile](../Dockerfile) 分别固定 Node 22 和 24 的构建、运行基础镜像摘要。维护者需定期用 `docker buildx imagetools inspect` 查询对应标签，成对更新摘要并重跑矩阵。APT 软件包仍随软件源变化。

镜像仓库不可用时，可在联网的 Linux amd64 主机上执行 `DRAFT_IMAGE=draft408:local docker compose up -d --build --wait`。私有镜像需先取得读取权限。

离线主机需准备仓库文件和镜像包。可以在联网主机用 `docker save` 导出，也可从 [Actions](https://github.com/Abosulte/ygopro-2pick-408/actions/workflows/build.yml) 下载成功的 main 构建产物 `draft408-linux-amd64`。将后者解压至仓库根目录后执行以下命令。

```bash
sha256sum -c draft408-linux-amd64.tar.gz.sha256 &&
  docker load -i draft408-linux-amd64.tar.gz &&
  DRAFT_IMAGE=draft408:ci docker compose up -d --no-build --pull never --wait
```

后续管理可将 `DRAFT_IMAGE=draft408:ci` 写入该目录的 `.env`。

## develop 测试注意事项

首次切换完整构建，单独使用测试端口和目录。只推规则会核对 rules408.lock，防止旧内核失去封区效果。新局使用 02，恢复局使用原始有效种子，后续小局沿用恢复出的房规。部署前归档旧录像及整套环境。回放仅使用开发分支配套内核，轮抽和选卡脚本只在服务端运行。
