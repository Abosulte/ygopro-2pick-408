# 408 轮抽服部署

两人使用协议 `4962` 的客户端连接 **4082**，填写相同房名。`111` 开单打，`M#111` 开比赛。首局猜拳后轮抽，后续小局复用各自的主卡组和额外卡组。双打请到 **4088**，本服会在建房前拒绝 `T#`、`TAG#` 和指定双打的数字房规。

[Docker 部署](#docker-compose) · [源码部署](#源码部署与升级) · [升级和验收](#升级规则更新与验收) · [维护规则](#维护轮抽数据) · [播放录像](#播放录像)

| 服务 | 原生默认监听 | Docker 宿主发布 |
|---|---|---|
| 游戏 | TCP 4082 | `PORT`，默认 4082 |
| 管理 HTTP | `127.0.0.1:7924` | 无 |
| HTTPS、Neos、本地 WindBot | 默认关闭，配置值依次为 7925、7978、2400 | 无 |
| 决斗子进程 | 本机回环，系统分配端口 | 无 |

同机运行合服时，源码部署会跳过 4088、7912、7922、7923、2399，即使合服正在维护。合服改端口后可在 `deploy.env` 用 `RESERVED_PORTS_4082` 追加。容器部署请分别设置宿主映射和项目名。两服分别构建，避免混用内核、卡库和配置卷。

使用四层代理时，在实例的 `config/config.json` 中把网关实际看到的代理地址加入 `modules.trusted_proxies`，只信任自己的代理。重启后从代理入口让两个客户端分别建房、断线再重连。测试转发真实地址时，核对服务端日志里的来源。共享出口上的异常连接仍会断开，手动封禁仍生效。普通直连与已转发的个人地址分别计分。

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

使用联网的 Linux amd64 主机。建议使用 Debian 12 和 Node.js 22 或 24。预检要求 Node.js 至少为 22，且能链接 Lua 5.4 的 C++ 库。请先安装 Node.js 和 npm，并使用同一个 Linux 账号执行部署、查看日志和更新规则。该账号需要能写入实例目录。

在 Debian 或 Ubuntu 上安装编译和运行依赖。

```bash
sudo apt-get update
sudo apt-get install -y build-essential git python3 curl ca-certificates util-linux lua5.4 liblua5.4-dev liblzma-dev libsqlite3-dev libevent-dev zlib1g-dev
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

首次迁移到这版请先完整部署一次，生成 `ygopro/rules.sha256`。维护窗口内等房间结束，先备份实例。以下操作适用于源码版，容器版请重新构建或拉取已发布的镜像。

用原部署账号进入源码仓库，在 `main` 分支执行完整升级。下面使用默认仓库位置和 PM2 名称，按实际安装位置调整。请沿用原来的 `deploy.env` 和 `WORK_4082`，以便脚本找到原实例的配置和代理列表。

```bash
cd ~/ygopro-2pick-408 &&
  git pull --ff-only &&
  CHECK_ONLY=1 bash deploy.sh &&
  bash deploy.sh &&
  pm2 status srvpro-2pick
```

脚本会自动切换 PM2 并验证入房。若本次只更新轮抽数据或卡名，在同一源码目录拉取更新后执行 `bash push-rules.sh` 即可。根据下表选择一种升级方式。

| 变动 | 操作 | 更新范围 |
|---|---|---|
| 网关、内核、基础卡库、禁限表、旧效果或部署工具 | `CHECK_ONLY=1 bash deploy.sh` 后执行 `bash deploy.sh` | 重新构建，隔离试启动，切换 PM2，检查 HTTP、游戏 TCP 和实际入房 |
| 候选、主题包、仪式、删卡逻辑或只改卡名 | `bash push-rules.sh` | 校验旧摘要和运行卡库，停服后一起替换 `expansions/script/special.lua`、`2pick/cardnames.txt` 和摘要，重启并验收入房 |

- 完整升级会继承 `config/`，包括 `admin_user.json` 里的管理账户，并保留录像、卡组和日志。自动模式合并旧设置，部署参数控制端口、协议和显式欢迎语，轮抽仍跳过卡组检查并关闭录像延迟。模板中 9 个随机模块凭据与管理账户分别保存。
- 自备 `config/config.json` 时以自备设置为准，默认仍保留原有模块凭据和有效的代理列表。仅在准备替换这些值时设置 `REPLACE_LOCAL_SECRETS=1`。该选项不重置管理账户。
- 切换失败会尝试恢复旧实例或旧规则并复查入房。完整备份位于实例同级的 `<实例目录>.bak-<时间戳>-<进程号>`，规则备份位于 `ygopro/rules.backup.*`。任一类超过 3 份或磁盘剩余不足 10% 时提示检查。先验证能恢复，再把旧备份移出运行盘。脚本不会自动删除这些备份。
- 验收时检查 `pm2 logs srvpro-2pick --lines 120 --nostream`，用两台客户端完成轮抽和三局比赛，核对候选私密、换先后手、起手和录像。仅排障时设置 `PICK_SYNC_TRACE=1` 并更新 PM2 环境，日志写到实例 `logs/2pick-sync.log`。

### 维护轮抽数据

`2pick/pick.lua` 是规则源文件。复制 `_dev/tools/local-paths.example.json` 为同目录的 `local-paths.json`，或设置对应环境变量。准备 `YDK_DECK_DIR`（含 `exclusive.ydk`）、`YDK_COMBO_DIR` 和独立的全量 `SRC_408_CDB`。已有 `_dev/backup/_pool_backup/408-full-2386.cdb` 时优先读这份快照。异画需要配套的本地化卡库。

`python _dev/tools/update_rules.py` 或 Windows 的 `一键更新全部.bat` 在临时目录重建数据，检查卡名、限额、主题和仪式组合，通过普通与强制重抽模拟后才备份并替换数据。单独修改时也可手动验收。

```bash
python3 -m pip install lupa
python3 scripts/check-rules.py
python3 _dev/tools/sim_pick.py -n 300
python3 _dev/tools/sim_pick.py -n 300 --force-exile
```

### 播放录像

新版 4082 YRP2 使用 `0x400` 禁用额外怪兽区，可使用 FTD 项目配套的回放内核。回放时请配齐录像对应版本的 408 卡库、基础脚本和 408 旧效果脚本。

1. 登录 GitHub，在对应项目的 Actions 选择 `ftd` 分支最近一次成功且有产物的运行，从运行页底部的 **Artifacts** 下载。经典 YGOPro 可下载对应架构的 `YGOPro-windows-*`。使用独立内核的客户端可下载 mycard 的 `ocgcore-windows`（x86/x64 DLL）或 `ocgcore-linux`（x64 SO）。客户端明确使用 nanahira ABI 时，选 Windows x64 的 `ocgcore-windows-ftd`，该内核精确回放 4082 录像的兼容性尚未验证。 [经典 YGOPro 产物](https://github.com/Abosulte/ygopro/actions) · [mycard 内核产物](https://github.com/Abosulte/ygopro-core/actions) · [nanahira 内核产物](https://github.com/Abosulte/ygopro-core-nanahira/actions)
2. MDPro3 关闭后，先备份原 DLL，再用与客户端 ABI 和位数匹配的 DLL 替换 `MDPro3_Data/Plugins/x86_64/ocgcore.dll`。其他客户端的安装路径与位数要求见 [FTD 客户端与回放指南](https://github.com/Abosulte/ygopro-ftd/blob/main/docs/clients.md)。
3. 下载 [4082 的纯区域规则](replay/expansions/script/special.lua)，也可从内核同次构建的 `ftd-replay-rule` 解出 `special.lua`。MDPro3 需要把包含该文件的整个 `expansions` 文件夹压缩成 ZIP，然后将 ZIP 改名为 `MDPro3-FTD-Replay-Rule.ypk`。打开压缩包确认内部路径恰好是小写的 `expansions/script/special.lua`。把 `.ypk` 放入 `MDPro3.exe` 同级的 `Expansions/`，重启客户端后打开录像。经典 YGOPro 和 YGOPro2 按 FTD 指南安装散文件，经典版还需设置 `prefer_expansion_script = 1`。

请勿将服务端生成的轮抽版 `special.lua` 装入回放客户端。没有 `0x400` 的历史录像使用当时的配套内核和资源。

## GitHub Actions

main 的 push 和以 main 为目标的 PR 会构建并测试容器。镜像需已可由其他用户读取才可匿名部署。若 GHCR 软件包是私有的，请在 GitHub 将该软件包设为公开或向部署者授予读取权限。

上游更新工作流从默认分支定时或手动执行。只读作业检查分支祖先、子模块和资源，候选变更通过测试后，由独立写入作业复核基线并只提交 `upstream.lock`。仓库需允许 Actions 创建 PR，若希望 PR 触发常规检查，可配置 `UPSTREAM_PR_TOKEN`。构建作业只读，只有 main 推送通过两个 Node 版本的测试后，发布作业才上传测试过的 Node 22 镜像。

主线工作流覆盖 Node 22/24 构建、Debian 12 原生 PM2 启动和规则更新、Lua 5.4 模拟、端口与回滚、分段收包、nginx stream 入房、轮抽中断、三局比赛与 YRP2 内容校验。图形客户端的实际回放和生产反代仍需独立验收。Linux x86-64 引擎固定以 SSE2 为基线构建。
