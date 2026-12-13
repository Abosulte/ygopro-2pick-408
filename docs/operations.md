# 2Pick 部署与维护

[返回首页](../README.md) · [原生升级](#从系统环境升级) · [规则更新](#只更新规则) · [回退](#备份与回退) · [Docker](#docker-compose)

下文从仓库根目录执行命令。初次安装见[快速部署](../README.md#快速部署)。更新会重启服务，请等对局结束，再安排切换。

## 原生依赖与配置

默认模式 `RUNTIME_4082=bundled`。首次安装及完整重建需要访问 GitHub、nodejs.org、npm、lua.org 和 sqlite.org。基础工具见[安装命令](../README.md#linux-原生)。

| 组件 | 管理方式 |
| --- | --- |
| Node.js 24.22.3 和随附的 npm | 从官方发行包安装，先核对 SHA-256。按架构和 PM2 依赖锁区分目录 |
| PM2 6.0.14 | 使用独立的 [npm 锁](../native/package-lock.json) 执行 `npm ci`，不写全局包目录 |
| Lua 5.4.8 | 引擎以 C++ 编译 Lua，另将规则语法检查器安装到实例的 `.tools/luac5.4` |
| XZ 5.8.5、SQLite 3.53.3、libevent 2.1.13 | 校验源码包，使用上游 Premake 工程静态链接。编译后检查引擎的动态库依赖 |
| Premake 5.0.0 | 默认下载校验 Linux x64 版。可用 `PREMAKE_BIN` 指定兼容版本，镜像下载需同时设置 `PREMAKE_URL` 和 `PREMAKE_SHA256` |

版本与摘要见 [native/runtime.sh](../native/runtime.sh) 和 [deploy.sh](../deploy.sh)。CI 使用 Debian 12 amd64。Linux aarch64 有对应的 Node 包，需另备适配的 Premake，尚未纳入 CI。仅构建时可用 `BUILD_ONLY=1 WORK_4082="$HOME/draft-build" bash deploy.sh`，输出目录须不存在。此模式在输出目录放置 Node 和 npm，跳过 PM2 与切换。

如需手动管理依赖，设置 `RUNTIME_4082=system`，准备 Node.js 22 或 24、npm、PM2、`luac5.4`、Lua 5.4 C++ 库以及 liblzma、SQLite、libevent 开发包。Docker 在镜像内部使用这一模式构建，宿主无需准备上述软件。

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

使用原部署账号、原仓库目录，保留 `deploy.env`、`WORK_4082`、`NAME_4082` 和原有 `PM2_HOME`。检查已安装 `xz-utils`。首次迁移要完整部署一次，新版会接管同一个 PM2 条目。原生常规升级也使用这组命令。

```bash
cd ~/ygopro-2pick-408 &&
  git pull --ff-only &&
  CHECK_ONLY=1 bash deploy.sh &&
  bash deploy.sh &&
  bash pm2.sh
```

1. 预检准备版本化 Node 和 PM2，联系当前账号的 PM2 守护进程，检查端口及原进程归属。此时不会替换实例。
2. 在同级临时目录编译并试启动，测试单局入房和拒绝双打。
3. 停止原进程，迁移配置、录像、卡组和日志，备份旧目录。以明确的 Node 路径启动新版，检查 HTTP、游戏 TCP、入房和实际进程的解释器，通过后执行 `pm2 save`。

迁移不会重装或重启该账号共享的 PM2 守护进程。若原开机服务指向 nvm 或系统 Node，请先核对启动项和同账号其他进程的依赖，再考虑清理旧环境。`pm2 save` 保存进程列表，首次部署需另行配置开机恢复。

## 日常管理与反代

在源码目录使用 `bash pm2.sh`，它会跟随当前实例的 `.runtime`。命令参数原样传给 PM2。以下示例使用默认名称和目录。

```bash
bash pm2.sh status srvpro-2pick
bash pm2.sh logs srvpro-2pick --lines 120 --nostream
readlink -f ~/ygopro-2pick/.runtime
readlink -f "/proc/$(bash pm2.sh pid srvpro-2pick)/exe"
```

最后一行应指向上一行目录内的 `bin/node`。排查选卡同步时，可临时设置 `PICK_SYNC_TRACE=1`，用 `bash pm2.sh restart srvpro-2pick --update-env` 重启，检查实例的 `logs/2pick-sync.log`。排查后设回 `0` 并再次更新进程环境。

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

镜像仓库不可用时，可在联网的 Linux amd64 主机上执行 `DRAFT_IMAGE=draft408:local docker compose up -d --build --wait`。私有镜像需先取得读取权限。

离线主机需准备仓库文件和镜像包。可以在联网主机用 `docker save` 导出，也可从 [Actions](https://github.com/Abosulte/ygopro-2pick-408/actions/workflows/build.yml) 下载成功的 main 构建产物 `draft408-linux-amd64`。将后者解压至仓库根目录后执行以下命令。

```bash
sha256sum -c draft408-linux-amd64.tar.gz.sha256 &&
  docker load -i draft408-linux-amd64.tar.gz &&
  DRAFT_IMAGE=draft408:ci docker compose up -d --no-build --pull never --wait
```

后续管理可将 `DRAFT_IMAGE=draft408:ci` 写入该目录的 `.env`。
