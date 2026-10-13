# EconomistAgent 使用说明

`EconomistAgent` 是一个轻量全栈 Demo：前端使用 React + Vite，后端使用 FastAPI，运行数据保存在本机 SQLite 和 `backend/storage/` 中。

## 前置环境

- Python 3.11（可由 `uv` 自动安装）
- `uv`
- Node.js 20+
- npm
- GNU Make 4.0+（不支持 Windows 的 NMake）

Linux 需要 Bash 和 curl，例如 Ubuntu 可执行 `sudo apt install make bash curl`。

macOS 执行 `brew install make` 后可用 `gmake`。若系统的 `make --version` 仍显示旧版本，可将 GNU Make 放到 PATH 前面：

```bash
export PATH="$(brew --prefix make)/libexec/gnubin:$PATH"
make --version
```

原生 Windows 需要 GNU Make 4.0+ 和系统 Windows PowerShell，例如已安装 Chocolatey 时可执行 `choco install make --yes`，然后在新终端检查 `make --version`。不需要 Git Bash。Windows 的后台部署请使用 WSL，并在 WSL 内安装 Linux 版 uv、Node.js、npm、Make、Bash 和 curl。

Makefile 根据 GNU Make 自身的运行平台选择 Bash 或 PowerShell；WSL 内使用 Linux Make 时走 Linux 分支，不受 `OS=Windows_NT` 环境变量影响。iPhone/iPad 可以通过浏览器访问已部署的网站，不在设备上运行服务。

| 环境 | 开发 | 后台部署、停止、状态、日志 |
| --- | --- | --- |
| Linux / macOS | 支持 | 支持 |
| 原生 Windows | 支持 | 请使用 WSL |
| WSL | 支持 | 支持 |

## 统一命令

在仓库根目录执行；也可以使用 `make -C "/项目目录" <命令>`。macOS 若使用 `gmake`，将下列命令的 `make` 换成 `gmake`。

| 命令 | 用途 |
| --- | --- |
| `make` / `make help` | 查看命令与当前平台 |
| `make install` | 创建缺失的环境文件，执行 `uv sync` 和 `npm ci` |
| `make build` | 构建静态前端 |
| `make dev` | 前台运行开发模式 |
| `make deploy` | 构建前端并后台启动部署 |
| `make stop` | 停止后台部署，可重复执行 |
| `make status` | 检查部署进程和 HTTP 健康状态，全部健康时退出码为 0 |
| `make logs` | 查看两个部署日志最后 100 行 |

首次使用建议执行：

```bash
make install
```

启动命令只在 `.env` 缺失时从 `.env.example` 创建文件，不覆盖已有配置；前端依赖目录缺失时自动执行 `npm ci`。命令依赖 PATH 中的 uv、Node.js 和 npm；特殊安装位置可通过 `UV`、`NODE`、`NPM` 指定可执行文件。

## 方式一：个人开发与使用

Linux、macOS 和原生 Windows 使用相同入口：

```bash
make dev
```

前后端都启用热更新，日志显示在当前终端。后端健康后才启动前端；按一次 `Ctrl+C` 会清理两个服务及子进程。服务启动失败或运行中异常退出也会清理本次启动的进程。该模式不创建 PID 文件，访问地址固定为：

- 前端：http://127.0.0.1:3000
- 后端健康检查：http://127.0.0.1:8000/health

## 方式二：部署上线

适合 Linux/macOS 服务器和当前校园网展示环境，也支持在 WSL 内运行。每次部署都重新构建前端，后端使用无热更新的服务；前后端在后台运行，Make 命令退出或断开 SSH 后仍会继续。

```bash
make deploy
```

默认访问地址：

- 本机前端：http://127.0.0.1:8081
- 校园网前端：http://202.120.22.16:18181
- 本机后端健康检查：http://127.0.0.1:8000/health

停止部署：

```bash
make stop
```

检查状态和日志：

```bash
make status
make logs
```

已有部署运行时，重复部署会报错。先 `make stop`，再单独执行 `make deploy`；不支持在一次调用中混合 `dev`、`deploy`、`stop`。Makefile 禁用任务并行，`make -j` 不会并行启动前后端。

部署状态保存在被 Git 忽略的 `.run/`：

```text
.run/
├── backend.pid
├── frontend.pid
├── backend.health-url
├── frontend.health-url
└── logs/
    ├── backend.log
    └── frontend.log
```

健康地址文件让 `make status` 自动使用部署时的端口。旧脚本生成的 PID 文件仍可由 `make stop` 停止；旧部署若用了自定义端口，执行 `make status` 时需传入原端口配置。停止时先请求进程树退出，最多等待 5 秒后强制结束，删除 PID 和健康地址文件，保留日志。

### 自定义部署地址

部署入口支持环境变量或 Make 命令行赋值；命令行赋值优先。以下默认值与旧脚本相同：

| 变量 | 默认值 | 用途 |
| --- | --- | --- |
| `DEPLOY_FRONTEND_HOST` | `0.0.0.0` | 前端监听地址 |
| `DEPLOY_FRONTEND_PORT` | `8081` | 前端监听端口 |
| `DEPLOY_BACKEND_HOST` | `127.0.0.1` | 后端监听地址 |
| `DEPLOY_BACKEND_PORT` | `8000` | 后端监听端口 |
| `DEPLOY_PUBLIC_URL` | `http://202.120.22.16:18181` | 启动完成后显示的公网或校园网地址 |

例如：

```bash
make deploy DEPLOY_FRONTEND_PORT=9000 DEPLOY_PUBLIC_URL=http://example.test:9000
```

等待每个服务就绪的默认时间为 60 秒，健康检查直接访问服务，不经过 HTTP 代理。需要调整等待时间时可设置 `STARTUP_TIMEOUT`，例如 `make deploy STARTUP_TIMEOUT=90`。部署启动失败会清理本次启动的进程；构建失败不会启动服务。

迁移到 Makefile 统一了操作入口，应用运行性能不变；当前仍每次构建，不使用增量构建。

## 环境配置

需要调用模型时，在 `backend/.env` 中配置：

```env
DEEPSEEK_API_KEY=你的密钥
```

服务可以在没有模型密钥的情况下启动，但创建需要模型的任务时会返回 `422 INVALID_ARGUMENT`。

后端接口认证默认为关闭。内置前端不会发送 `X-API-Key`，使用内置前端时请保持 `backend/.env` 中的 `API_KEY` 为空；模型密钥只在服务端配置。

## 后台任务说明

任务由后端进程中的单线程执行器顺序处理，API 会先返回 `job_id`，前端通过轮询显示进度。该设计适合 Demo、个人使用和轻量部署：

- 同一时间只执行一个流水线任务，避免 SQLite 并发写入冲突。
- 停止应用时，尚未开始的任务会停止，并标记为失败以供重试。
- 异常退出遗留的 `queued` 或 `running` 任务会在下次启动时标记为失败，可以在界面或 API 中重试。
- 不适合多实例或大规模并发部署。

## 常见问题

- `Port ... is already in use`：已有程序占用了 3000、8000 或 8081；先停止旧服务再启动。
- 开发模式启动失败：错误直接显示在终端，检查 uv、Node.js、npm 和 Make 版本。
- 部署模式启动失败：查看 `.run/logs/backend.log` 和 `.run/logs/frontend.log`。
- 修改 `backend/.env` 或部署变量后：停止并重新启动对应模式。

## 启动逻辑验证

无需后端依赖，使用临时目录和模拟 Node 服务验证真实 Makefile：

```bash
python -B tests/test_makefile.py
```

macOS 可使用 `MAKE_EXE=gmake python -B tests/test_makefile.py`。测试不调用模型、不读取项目运行数据；CI 在 Linux、macOS 和原生 Windows 上执行隔离测试及真实前端构建。Windows 的进程清理自动测试覆盖服务失败；终端 Ctrl+C 需在原生 Windows 环境检查。
