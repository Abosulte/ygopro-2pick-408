# 408 轮抽服 develop 部署

## Docker Compose

本分支的 CI 构建并发布 Linux amd64 镜像。使用能访问镜像仓库的 Docker 主机。

```bash
git clone --branch develop https://github.com/Abosulte/ygopro-2pick-408.git
cd ygopro-2pick-408
docker compose up -d --wait
```

默认游戏端口为 4082。设置 `PORT=2026 docker compose up -d --wait` 可改外部端口。云服务器需放行对应的 TCP 端口。配置、录像、卡组和日志由 Compose 卷保存。首次启动生成密码，后续复用同一份配置。升级前请等正在进行的对局结束。生产部署可通过 `DRAFT_IMAGE` 固定为 CI 发布的提交标签，回滚时切回旧标签。离线主机可从已联网主机使用 `docker save` 导出镜像，再用 `docker load` 导入。ARM64 尚需实机构建验证。

GHCR 不可用时，联网的 Linux amd64 主机可以用 `DRAFT_IMAGE=draft408:local docker compose up -d --build --wait` 在本机一键构建并启动。离线主机可从通过构建及 Compose 测试的 Actions 运行下载 `draft408-linux-amd64`，解压下载的 ZIP 后执行。

```bash
sha256sum -c draft408-linux-amd64.tar.gz.sha256
docker load -i draft408-linux-amd64.tar.gz
DRAFT_IMAGE=draft408:ci docker compose up -d --wait
```

## 源码部署与升级

`bash deploy.sh` 使用 upstream.lock 构建候选目录，再切换指定 PM2 实例。候选构建失败时旧实例仍可运行。升级会重启实例，请先排空房间。规则热更新入口为 `bash push-rules.sh`，会打包并原子替换 special.lua，随后重启。

游戏数据库和禁限表取自指定的 408 资源提交，其 408.cdb 安装为 cards.cdb。轮抽候选仍由本项目的 2pick/408.cdb 生成。ygopro-core 和 ygopro-scripts 跟随 YGOPro server 提交的配对子模块，构建时逐个核对提交。Lua 规则在构建时打包，部署无须 sqlite3 CLI。

## GitHub Actions

develop 的 push 和以 develop 为目标的 PR 会构建并测试容器。镜像需已可由其他用户读取才可匿名部署。若 GHCR 软件包是私有的，请在 GitHub 将该软件包设为公开或向部署者授予读取权限。

上游更新工作流先验证候选镜像，再向 develop 提交升级 PR。仓库可启用 Actions 创建 PR 权限。配置有仓库写权限的 `UPSTREAM_PR_TOKEN` 可让 PR 按常规触发后续检查。GitHub 要求定时工作流定义存在于默认分支，单独的 develop 分支无法启用内置 cron。原默认分支保留时，可在有 Linux、Docker 和仓库凭据的外部调度器中检出 develop，运行 scripts/update-lock.sh，并构建通过后向 develop 提交 PR。若以后允许将工作流定义加入默认分支，或将 develop 设为默认分支，GitHub Actions 就能直接调度。

容器测试覆盖构建、规则语法和 TCP 就绪。发布前仍需联机验证轮抽、M# 和录像。

<details>
<summary>上一版源码部署参考</summary>

# 408 环境 · 2pick 轮抽服

玩家建房后现场轮抽组卡、再进入决斗的独立服务端。本项目不是任何上游仓库的副本，而是一套「补丁生成器 + 部署编排 + 规则数据」：部署时按固定版本拉取开源项目、打内核补丁并编译，再铺上 408 环境的规则数据，并启动一个独立的 srvpro 实例。

## 引用 / 参考的开源项目

全部按固定 commit 拉取，不跟随上游更新：

| 项目 | 版本 | 用途 | 许可证 |
|---|---|---|---|
| `mycard/srvpro` | `193ab4c` | 房间 / 大厅服务（Node.js） | AGPL-3.0 |
| `mycard/ygopro`（`server` 分支） | `176fc60c` | 服务端源码；仓库根自带 `cards.cdb` / `lflist.conf` / `strings.conf` | GPL-2.0 |
| └ 子模块 `mycard/ygopro-core` | `3209cd86` | 决斗内核 | MIT |
| └ 子模块 `mycard/ygopro-scripts` | `b83db1cc` | 13575 个现代卡片效果脚本 | GPL-2.0 |
| `mycard/ygopro-2pick` | 快照见 `_dev/data/_upstream/pick.lua` | 轮抽规则 `2pick/pick.lua` 的原始基线（参考，非 fork） | GPL-2.0 |
| `premake/premake-core` | `5.0.0` | 编译用 premake5 | BSD-3-Clause |

许可证全文见 `LICENSE`。

## 部署

### 环境

Linux x86_64；`git` `g++` `make` `python3` `curl`、Lua 5.3 / 5.4 开发头文件、Node.js ≥ 16 与 `npm` / `pm2`；能访问 github.com；主端口 4082 及内部端口空闲；408 环境客户端版本 4962。**无需自备卡库或脚本资源**。

依赖默认只检查不安装；root 下 `INSTALL_DEPS=1 bash deploy.sh` 可自动装系统依赖与 pm2，Node.js / npm 需自备。

### 步骤

```bash
git clone https://github.com/Abosulte/ygopro-2pick-408.git /root/2pick-408
cd /root/2pick-408
cp deploy.env.example deploy.env      # 可选：改端口 / 欢迎语 / 编译并行度；不填用默认值
CHECK_ONLY=1 bash deploy.sh           # 只读预检，不改任何东西
bash deploy.sh                        # 一键部署
```

`deploy.sh` 依次执行：停旧实例并归档 → clone srvpro + `npm ci` → 部署期生成 `config.json`（凭据随机、不进仓库）→ 铺 `2pick/` 规则与 `expansions/` 覆写层 → clone ygopro 及子模块 → `port_2pick.py` 打内核补丁并生成 `special.lua` → premake + make 编译 → badip 补丁 → `pm2 start` + 端口验收。

脚本只操作 `srvpro-2pick` 进程与 `$HOME/ygopro-2pick`，不影响其它已存在的服；不会自动改防火墙，需自行放行 TCP 4082。中途失败可直接重跑（fresh-only）。

### 验收

客户端连 4082 建房，完整走 ①额外融合 2 轮 → ②combo → ③主卡 4 轮 → ④combo → ⑤补卡 → ⑥整理 → ⑦删卡 → 开局抽 5 张。`pm2 logs srvpro-2pick --lines 120 --nostream` 中不应出现 `YGOPRO Debug:`。

只改 Lua / 卡池数据时 `bash push-rules.sh` 热更新（不重编）；改过 C++ 补丁或部署参数则重跑 `deploy.sh`。

</details>
