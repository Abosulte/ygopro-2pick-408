# YGOPro 2Pick 408

[![构建与测试](https://github.com/Abosulte/ygopro-2pick-408/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/Abosulte/ygopro-2pick-408/actions/workflows/build.yml)
[![License](https://img.shields.io/badge/license-GPL--2.0-blue.svg)](LICENSE)

为 408 环境提供双人轮抽的 YGOPro 服务端。两名玩家在房间里各自选牌，服务器按禁限表整理牌组。单局和三局两胜共用一个端口，比赛只在首局轮抽。

[加入房间](#加入房间) · [快速部署](#快速部署) · [升级与回退](docs/operations.md) · [播放录像](#播放录像) · [维护卡池](docs/development.md)

## 加入房间

使用协议 **4962**（`0x1362`）的客户端，连接服主提供的地址和 TCP 端口（默认 **4082**）。两人输入完全相同的房间密码，示例中的 `111` 可换成约定的房名。

| 房间密码 | 模式 | 对局流程 |
| --- | --- | --- |
| `111` | 单局 | 猜拳后轮抽，组好牌直接开始 |
| `M#111` | 三局两胜 | 后续小局复用各自的主卡组和额外卡组，跳过换副卡组 |

候选只对本人可见。依次选择融合怪兽、主题包和主卡组卡片，再按提示整理牌组。需要四人双打时，请连接 [FTD 合服](https://github.com/Abosulte/ygopro-ftd)（默认 4088）。本服会拒绝 `T#`、`TAG#` 和指定双打的数字房规。

## 快速部署

两种方式任选一种。示例使用默认端口，对外开放 TCP 4082 即可。与合服同机运行时请分开实例目录和配置卷。

| 方式 | 适用环境 | 服务管理 |
| --- | --- | --- |
| [Docker Compose](#docker-compose) | Linux amd64，直接使用已测试的镜像 | [Docker 开机自启](#docker-开机自启) |
| [Linux 原生](#linux-原生) | Debian 12 amd64，按版本锁编译，可单独更新卡池 | [PM2 开机自启](#pm2-开机自启)（可自动安装 PM2） |

### Docker Compose

准备 Git、Docker Engine 和支持 `--wait` 的 Compose v2 插件。

```bash
git clone https://github.com/Abosulte/ygopro-2pick-408.git
cd ygopro-2pick-408
docker compose up -d --wait
docker compose ps draft
```

默认使用 `ghcr.io/abosulte/ygopro-2pick-408:main`。确认 `draft` 为 `healthy` 后实际入房。更改宿主机端口可在仓库根目录的 `.env` 设置 `PORT=2026`。配置、录像、卡组和日志保存在四个命名卷中。

#### Docker 开机自启

[Compose 配置](compose.yaml) 已为 `draft` 设置 `restart: unless-stopped`。使用系统级 Docker Engine 和 systemd 时，首次部署后执行以下命令。两服共用同一台主机时只需设置一次。

```bash
sudo systemctl enable --now docker.service containerd.service
systemctl is-enabled docker.service containerd.service
```

两项都应显示 `enabled`。主机重启后，在仓库根目录运行 `docker compose ps draft`，确认恢复为 `healthy`。手动停止或删除的容器不会随主机启动，需重新执行 `docker compose up -d --wait`。

[镜像升级、回滚和离线安装](docs/operations.md#docker-compose)

### Linux 原生

两套 408 服务统一用 **CMake 3.20+** 构建。旧版 2Pick 主机也请安装 CMake，已无需 Premake。原生默认逐项检测系统环境，缺少或不兼容时自动补齐，无需预装 Node.js、npm、PM2 或 Lua。

```bash
sudo apt-get update
sudo apt-get install -y build-essential cmake git python3 curl ca-certificates util-linux xz-utils
```

用同一个服务账号执行下列命令。已有实例请先看[从系统环境升级](docs/operations.md#从系统环境升级)。

```bash
git clone https://github.com/Abosulte/ygopro-2pick-408.git
cd ygopro-2pick-408
CHECK_ONLY=1 bash deploy.sh &&
  bash deploy.sh &&
  bash pm2.sh
```

预检会准备 Node.js 和 PM2，检查配置、端口及实例归属。完整部署会编译引擎，在临时目录试启动，切换后验证管理接口和真实入房。看到 `srvpro-2pick` 为 `online` 后，用两个客户端测试 `M#111`。

| 默认值 | 说明 |
| --- | --- |
| `~/ygopro-2pick` | 运行实例，保留配置、录像、卡组和日志 |
| `~/ygopro-2pick.runtime/` | 分版本保存运行工具与下载缓存，供部署、重启和回退使用 |
| `127.0.0.1:7924` | 管理 HTTP，实际端口以实例配置为准 |

在 [deploy.env](deploy.env.example) 中选择依赖模式。生产服建议固定 `DEPS_MODE=bundled`。预检和完整部署请保持相同设置。

| `DEPS_MODE` | 选择方式 |
| --- | --- |
| `auto`（默认） | 按组件检测，优先复用可用的系统依赖，仅补齐缺失或不兼容的部分 |
| `bundled` | 固定使用项目校验过的版本，适用于长期运行的服务器 |
| `system` | 全部使用系统提供的受管依赖，检测失败立即停止 |

已有 PM2 6.x 或 7.x 的主机可以用 `auto` 复用系统客户端。请保留原账号和 `PM2_HOME`，见[原生升级](docs/operations.md#从系统环境升级)。使用旧版 liblzma 的主机请用 `auto` 或 `bundled`。为保持录像兼容性，`system` 现在要求 LZMA1EXT。

预检打印选择结果。完整部署将版本和来源写入 `~/ygopro-2pick/dependencies.txt`。日常重启和规则更新沿用上次部署结果。首次构建仍需联网。

[依赖与配置](docs/operations.md#原生依赖与配置) · [PM2 管理与反代](docs/operations.md#日常管理与反代)

#### PM2 开机自启

`deploy.sh` 验收成功后已执行 `pm2 save` 保存进程列表。首次部署还需注册 [PM2 的 systemd 服务](https://pm2.keymetrics.io/docs/usage/startup/)。以下示例使用默认的 `PM2_HOME=$HOME/.pm2`。

1. 用原部署账号在仓库根目录执行下列命令。若该账号已有 PM2 开机服务，先用 `systemctl cat "pm2-$(id -un).service"` 核对用户、Node 路径和 `PM2_HOME`，配置匹配且已启用时直接跳到第 3 步。

   ```bash
   bash pm2.sh startup systemd
   ```

2. 普通账号按终端提示执行完整的 `sudo env ...` 命令，保留其中的 Node 路径、用户名和主目录。以 root 部署时，PM2 会直接注册服务。自定义 `PM2_HOME` 的实例请核对服务中的 `Environment=PM2_HOME` 和 `PIDFile` 都指向原目录。
3. 检查第一条命令输出 `enabled`，第二条显示 `srvpro-2pick` 为 `online`。

   ```bash
   systemctl is-enabled "pm2-$(id -un).service"
   bash pm2.sh
   ```

主机重启后，先运行 `systemctl is-active "pm2-$(id -un).service"` 确认输出 `active`，再用 `bash pm2.sh` 检查轮抽服状态并实际入房。

手动调整 PM2 进程列表后，先用 `bash pm2.sh list` 核对同账号的所有进程，再用 `bash pm2.sh save` 保存。更换 Node 或 PM2 路径后需重新核对开机服务。

## 升级与验收

等正在进行的对局结束，备份数据，再按变动范围选择操作。PM2 已停机时见[恢复停止的实例](docs/operations.md#恢复停止的实例)。旧备份默认保留，可先[预览清理范围](docs/operations.md#清理旧实例)。

| 使用场景 | 操作 |
| --- | --- |
| Docker 更新 | [拉取镜像并重建容器](docs/operations.md#docker-compose) |
| 原生首次迁移、网关、内核、基础卡库、禁限表、旧效果或部署工具变动 | [完整部署](docs/operations.md#从系统环境升级) |
| 原生只改轮抽候选、主题包、仪式、删卡逻辑或卡名 | [更新规则](docs/operations.md#只更新规则) |

验收时用两个客户端打满三局，检查候选私密性、选先后手、五张起手、牌组复用和每局录像。使用反代时，再从代理入口实测断线重连。

## 播放录像

4082 录像用 `0x4000` 标记禁用额外怪兽区，不启用 FTD 的 `0x8000` 先攻首抽。默认 MR5 录像的完整选项为 `0x54000`。升级前只带 `0x400` 的轮抽录像请使用旧版客户端补丁。

请按录制时的[版本锁](upstream.lock)和[资源清单](docs/development.md)配齐三项资源。

| 客户端资源 | 获取位置 |
| --- | --- |
| `cards.cdb` | [408 分支](https://github.com/Abosulte/ygopro-scripts/tree/408) 的 `408.cdb`，对应 `RESOURCES_SHA` |
| 基础卡片脚本 | [mycard/ygopro-scripts](https://github.com/mycard/ygopro-scripts)，对应 `SCRIPTS_SHA` |
| 旧效果扩展脚本 | [408yuanshu 分支](https://github.com/Abosulte/ygopro-scripts/tree/408yuanshu) 的 `c<卡号>.lua`，对应 `YUANSHU_SHA` |

1. 仅参考 [FTD 客户端指南](https://github.com/Abosulte/ygopro-ftd/blob/main/docs/clients.md) 选择与客户端 ABI 和位数一致的内核。卡库和脚本按上表安装，避免混用 TTT-MIX。选用 nanahira 内核时，跨内核精确重放仍需实测。
2. MDPro3 从 [mycard 内核](https://github.com/Abosulte/ygopro-core/releases)或 [nanahira 内核](https://github.com/Abosulte/ygopro-core-nanahira/releases)的同一发布版本下载 DLL 和 `MDPro3-FTD-Replay-Rule.ypk`。把整个 YPK 文件放进 `MDPro3.exe` 同级的 `Expansions/`，然后重启客户端。
3. 经典 YGOPro 和 YGOPro2 按指南安装[纯封区脚本](replay/expansions/script/special.lua)，经典版还需设置 `prefer_expansion_script = 1`。请勿安装服务端生成的轮抽脚本，否则回放可能再次触发选牌。

旧录像没有 `0x4000` 时，请使用录制时的配套内核和资源。

## 开发与贡献

[维护指南](docs/development.md) 说明卡池生成、规则模拟、上游来源和 CI。提交规则修改时请附普通与强制重抽的模拟结果。报告问题请提供版本、安装方式、房规和脱敏日志。

本项目基于 [mycard/srvpro](https://github.com/mycard/srvpro) 与 [mycard/ygopro](https://github.com/mycard/ygopro/tree/server)，上游提交见 [upstream.lock](upstream.lock)。项目许可证见 [GNU GPL v2](LICENSE)。
