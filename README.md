# 408 轮抽服部署

## Docker Compose

在安装了 Docker Engine 和 Compose 插件的 Linux amd64 主机上部署。默认镜像为 `ghcr.io/abosulte/ygopro-2pick-408:main`。ARM64 尚未发布预编译镜像。

```bash
git clone --branch main https://github.com/Abosulte/ygopro-2pick-408.git
cd ygopro-2pick-408
docker compose up -d --wait
```

默认游戏端口为 4082。设置 `PORT=2026 docker compose up -d --wait` 可改外部端口。云服务器需放行对应的 TCP 端口。配置、录像、卡组和日志由 Compose 卷保存。首次启动生成密码，后续复用同一份配置。升级前请等正在进行的对局结束。生产部署可通过 `DRAFT_IMAGE` 固定为 CI 发布的提交标签，回滚时切回旧标签。离线主机可从已联网主机使用 `docker save` 导出镜像，再用 `docker load` 导入。

### 更新与回滚

先等对局结束，再在原部署目录运行以下命令。如果已固定 `DRAFT_IMAGE`，先更新它的值。

```bash
git pull --ff-only
docker compose pull draft
docker compose up -d --no-deps --no-build --wait draft
docker compose ps draft
```

回滚时将 `DRAFT_IMAGE` 指向上一版镜像，再运行 pull 和 up。保留数据卷时避免 `docker compose down -v`。可执行 `docker compose logs --tail=100 draft` 查看日志。

### 本地构建与离线安装

GHCR 不可用时，联网的 Linux amd64 主机可以用 `DRAFT_IMAGE=draft408:local docker compose up -d --build --wait` 在本机一键构建并启动。离线主机可从通过构建及 Compose 测试的 Actions 运行下载 `draft408-linux-amd64`，解压下载的 ZIP 后执行。

```bash
sha256sum -c draft408-linux-amd64.tar.gz.sha256
docker load -i draft408-linux-amd64.tar.gz
DRAFT_IMAGE=draft408:ci docker compose up -d --wait
```

从旧 develop 部署迁移时，在原工作目录执行 `git fetch origin`、`git switch main` 和 `git pull --ff-only`。如果曾在 shell 或 `.env` 固定旧 `DRAFT_IMAGE`，请移除旧设置或改成所需的 main 镜像标签。保留原工作目录和数据卷。

## 源码部署与升级

### 环境准备

使用联网的 Linux amd64 主机。推荐使用与镜像构建环境一致的 Debian 12 和 Node.js 22。请先安装 Node.js 和 npm，并使用同一个 Linux 账号执行部署、查看日志和更新规则。该账号需要能写入实例目录。

在 Debian 或 Ubuntu 上安装编译和运行依赖。

```bash
sudo apt-get update
sudo apt-get install -y build-essential git python3 curl ca-certificates util-linux liblua5.4-dev libsqlite3-dev libevent-dev zlib1g-dev
npm install -g pm2
```

请确保 `pm2` 位于部署账号的 `PATH` 中。脚本可下载并校验默认的 [Premake 5.0.0](https://github.com/premake/premake-core/releases/tag/v5.0.0)，也接受通过 `PREMAKE_BIN` 指定已有的可执行文件。构建需要 SQLite 开发库，服务运行无需安装 `sqlite3` 命令行工具。

### 首次部署

```bash
git clone --branch main https://github.com/Abosulte/ygopro-2pick-408.git
cd ygopro-2pick-408
cp deploy.env.example deploy.env
CHECK_ONLY=1 bash deploy.sh
bash deploy.sh
```

`deploy.env` 可以省略。修改端口时，在其中设置 `PORT_4082`。指定端口被占用时部署报错。默认游戏端口为 TCP 4082，客户端协议版本为 4962，实例目录为 `$HOME/ygopro-2pick`，PM2 实例名为 `srvpro-2pick`。同一台主机部署多套实例时，可在各自的 `deploy.env` 中分别设置 `WORK_4082`、`NAME_4082` 和 `PORT_4082`。请在主机防火墙与云安全组放行对外游戏端口。

源码部署自动生成配置时，HTTP、已启用的 HTTPS 与 Neos 优先使用各自的默认监听端口。首次冲突时在默认端口上下各 128 个端口内按距离搜索，同距离优先较大的端口。升级优先沿用旧监听端口，冲突时再搜索。禁用模块和远程服务端口维持配置值。自备配置中的监听端口按指定值检查，冲突时直接报错。Compose 仍只改宿主机的游戏端口映射。

首次部署默认生成 `config/config.json` 并随机生成凭据。也可以在部署包的 `config/config.json` 自备完整配置。使用自备配置时，游戏端口以其中的 `port` 为准。请勿提交带凭据的配置文件。

### 源码和资源来源

部署脚本按 [upstream.lock](upstream.lock) 下载源码和资源，并核对内核和脚本子模块的提交。

| 来源 | 用途 |
|---|---|
| [`mycard/srvpro`](https://github.com/mycard/srvpro) | 房间与连接服务，版本由 `SRVPRO_COMMIT` 固定 |
| [`mycard/ygopro` 的 `server` 分支](https://github.com/mycard/ygopro/tree/server) | 决斗服务端源码与 `strings.conf`，版本由 `YGOPRO_SHA` 固定 |
| [`mycard/ygopro-core`](https://github.com/mycard/ygopro-core) | 决斗内核，YGOPro 子模块，版本由 `CORE_SHA` 核对 |
| [`mycard/ygopro-scripts`](https://github.com/mycard/ygopro-scripts) | 基础 Lua 脚本，YGOPro 子模块，版本由 `SCRIPTS_SHA` 核对 |
| [`Abosulte/ygopro-scripts` 的 `408` 分支](https://github.com/Abosulte/ygopro-scripts/tree/408) | 下载 `RESOURCES_SHA` 对应的资源，将 `408.cdb` 安装为 `cards.cdb`，并安装同一提交的 `lflist.conf` |
| [`Abosulte/ygopro-scripts` 的 `408yuanshu` 分支](https://github.com/Abosulte/ygopro-scripts/tree/408yuanshu) | 下载 `YUANSHU_SHA` 对应的卡片脚本并覆盖运行目录 `ygopro/expansions/script/` 的同名文件 |
| 本仓库的 `2pick/` | 轮抽候选和选卡规则。构建时生成 `expansions/script/special.lua` |

源码部署与 Docker 镜像构建共用下载步骤。已有容器通过拉取新镜像并重建来更新这些脚本。构建使用锁定提交，候选更新工作流会检查 `408yuanshu` 分支头。默认部署使用下载的 `c<卡号>.lua` 和生成的 `special.lua`。源码部署可通过 `EXPANSIONS_408` 另行提供本地覆写目录，遇到与下载脚本同名的文件时以下载版本为准。

### 升级、规则更新与验收

- **完整升级**。先等旧服对局结束，再执行 `git pull --ff-only` 和 `bash deploy.sh`。脚本先在独立目录编译，构建成功后才切换 PM2 实例。切换时保留卡组、录像和日志，归档旧实例目录为 `<实例目录>.bak-<时间戳>-<进程号>`。使用自动生成配置时，脚本从上一份配置保留模板中的随机凭据和有效的 `modules.trusted_proxies` 列表。手工配置应放在部署包的 `config/config.json`。
- **只更新轮抽规则**。已部署此版本时，可从同一部署包运行 `bash push-rules.sh`。脚本备份并替换运行目录中的 `special.lua`，然后重启实例。更新基础卡库、禁限表、旧效果脚本或内核时，执行完整升级。
- **验收**。执行 `pm2 logs srvpro-2pick --lines 120 --nostream` 检查启动日志。用两个客户端连到实际对外端口，建房完成轮抽并进入首次抽牌。比赛房还应验证后续局复用轮抽牌组，以及录像可正常回放。自定义 PM2 名称时，在日志命令中使用对应名称。

## GitHub Actions

main 的 push 和以 main 为目标的 PR 会构建并测试容器。镜像需已可由其他用户读取才可匿名部署。若 GHCR 软件包是私有的，请在 GitHub 将该软件包设为公开或向部署者授予读取权限。

上游更新工作流先验证候选镜像，再向 main 提交升级 PR。仓库可启用 Actions 创建 PR 权限。配置有仓库写权限的 `UPSTREAM_PR_TOKEN` 可让 PR 按常规触发后续检查。定时工作流从默认分支运行，也可在 Actions 页面手动触发。

容器测试覆盖构建、规则语法、TCP 就绪和 nginx stream 双客户端入房。部署后仍需用实际客户端验证猜拳后能进入首轮选卡、完成轮抽、M# 后续局及录像回放。Linux x86-64 引擎固定以 SSE2 为基线构建。
