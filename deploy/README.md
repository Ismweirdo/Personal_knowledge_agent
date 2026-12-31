# 知识库的 CI、发布演练与线上验收

## 先区分两个结果

**CI 通过**说明某个提交生成的候选版本在临时环境中通过了检查。**生产验收通过**还需要从外网确认线上实际运行的版本和依赖。当前 [项目工作流](../.github/workflows/production.yml) 使用 `publish: false` 和只读包权限。它不会推送镜像、连接云主机或升级生产数据库。

```mermaid
flowchart TD
    A[PR 或 main 提交] --> B[Python 静态检查与单测]
    A --> C[pgvector 和 Redis 集成测试]
    A --> D[Node 构建与版本文件]
    B --> E[同一运行器构建后端与前端镜像]
    C --> E
    D --> E
    E --> F[临时生产模式验收]
    F --> G[业务写入和查询]
    G --> H[双依赖逐个故障与恢复]
    H --> I[数据复查和环境回收]
    I -.发布关闭.-> J[GHCR 镜像仓库]
    J -.-> K[production 审批]
    K -.-> L[腾讯云切换和回滚]
    L -.-> M[公网只读验收]
```

## 1. 工作流如何分工

项目仓库负责事件、测试命令、部署目标和权限。[共享平台](https://github.com/Ismweirdo/ci-cd-platform) 用 `workflow_call` 暴露可复用作业。调用方在 job 级别用 `uses` 指向版本标签，`with` 填参数。公共工作流内的 checkout 取得调用方项目，因此 `deploy/rehearse.sh` 来自知识库仓库。PR 的 GITHUB_SHA 通常指向模拟合并提交，main 再跑时对应真正合并后的 SHA。

- **backend** 使用 [Python v1](https://github.com/Ismweirdo/ci-cd-platform/blob/v1/.github/workflows/python-ci.yml)，在 backend 下安装开发依赖，执行 Ruff 和非集成用例。
- **integration** 运行 [test-integration.sh](test-integration.sh)，在独立的临时 PostgreSQL/pgvector 和 Redis 上迁移并验证真实 SQL 与缓存行为。此时 Python 代码直接运行在 runner 上。与后面的整栈验收不共享数据库。
- **frontend** 使用 [前端 v1](https://github.com/Ismweirdo/ci-cd-platform/blob/v1/.github/workflows/frontend-ci.yml)，运行 npm ci 和 Vite。当前 package.json 未定义 test，`--if-present` 会跳过该命令。工作流还会比较 release.json 的源文件与构建结果。该文件是静态标记，不能单独证明部署了哪个提交。
- **images** 用 `needs` 等待前三项全部成功。不同 job 的运行器彼此独立，镜像从当前提交的 Dockerfile 重新构建。前端 [Dockerfile](../frontend/Dockerfile) 将 REVISION 写进 revision.txt。后端 [Dockerfile](../backend/Dockerfile) 将迁移与应用代码打入镜像。

## 2. 镜像间如何进行验收

[Docker 平台 v1.1.0](https://github.com/Ismweirdo/ci-cd-platform/blob/v1.1.0/.github/workflows/docker-deploy.yml) 先逐个运行 [smoke.sh](smoke.sh)，再在同一台运行器把 BACKEND_IMAGE 和 FRONTEND_IMAGE 传给 [rehearse.sh](rehearse.sh)。两份应用镜像的 pull_policy 皆为 never。验证期间使用的就是刚才构建的镜像，不需要先上传到 GHCR。仅当明确开启发布时，后续步骤才推送这些镜像并记录 digest。

[临时 Compose](compose.rehearsal.yml) 单独创建项目、运行时口令和网络。外部只绑定运行器的 127.0.0.1 随机端口。运行器通过 [生产网关规则](nginx.conf) 转发请求。后端启用 production 配置校验及 Redis 限流，停用后台任务，不连接真实大模型、向量模型和外部存储。仅使用临时库，依次执行 Alembic 升级及版本校验。

```mermaid
sequenceDiagram
    participant T as verify-stack.py
    participant N as 入口 Nginx
    participant F as 前端 Nginx
    participant B as FastAPI
    participant P as PostgreSQL
    participant R as Redis
    T->>N: GET / 和静态资源
    N->>F: 首页、JS、revision.txt
    T->>N: GET /health/ready
    N->>B: 就绪请求
    B->>P: SELECT 1
    B->>R: PING
    B-->>T: 200 ready 或 503 not_ready
    T->>N: 临时管理员登录、写入、查询
    N->>B: /api/v1/...
    B->>P: INSERT 和 SELECT
```

## 3. 如何判断测试真的有效

在 Actions 打开 images 作业，关注 Rehearse release with local images 和 Job summary。[verify-stack.py](verify-stack.py) 只连接本机，不跟随跳转。以下断言任一失败都会返回非零退出码。脚本常规退出时通过 EXIT trap 执行限定于当前演练项目的清理。

| 阶段 | 验收条件 |
| --- | --- |
| baseline | 首页挂载点、JS 类型与内容、提交号、版本 JSON、网关隐藏 metrics、数据库与 Redis 均 up |
| business | 匿名请求返回 401，临时管理员登录后可创建及读取未发布知识库 |
| redis-down | 临时 Redis 停止，存活仍为 200，就绪为 503，只有 redis 为 down |
| redis-restored | Redis 重启后两个探针恢复 up |
| postgres-down | 临时 PostgreSQL 停止，存活仍为 200，就绪为 503，只有 database 为 down |
| postgres-restored | PostgreSQL 重启后两个探针恢复 up |
| persisted | 再次登录，读到故障前写入的同一条测试记录 |

失败时先看阶段名。startup 通常需要查容器健康或网络。baseline 要对照网关路径和响应类型。故障阶段若意外得到 200，应检查 [探针注册](../backend/app/infrastructure/health.py) 及 [就绪路由](../backend/app/api/router.py)。不要在真实生产服务器执行故障演练脚本。

## 4. 如何单独检查线上

在项目根目录用 Python 3 执行 [check-live.py](check-live.py)。它只发送 HTTPS GET，不登录、不写入。检查首页、存活、就绪与版本标记。真实发布后再传入本次已批准部署的 40 位完整提交号，额外验证 revision.txt。

```powershell
python deploy/check-live.py
# 仅当本地 HEAD 就是预期上线版本时使用下一行
python deploy/check-live.py --revision (git rev-parse HEAD)
```

[四项离线回归测试](test_live.py) 在镜像检查时用模拟 HTTP 响应运行同一脚本，覆盖正常发布、探针缺失或异常、错误版本号和 HTML 回退。可在根目录执行 `python deploy/test_live.py -v`。

只看到 ready 且 checks 为空时，当前接口没有提供两个依赖的验证证据。检查正在运行的后端版本与 APP_ENV。切换生产模式前须验证 JWT、模型和限流配置。不要直接打印整个环境变量文件。

## 5. 后续生产发布的边界

[receive.sh](receive.sh) 是尚未安装的主机接收器草案。启用前须另行确认受限公钥、主机指纹、审批规则、固定版本脚本、镜像拉取与回滚演练。主机需将同一经审查版本的 check-live.py 与 receive.sh 一起安装到 ~/.laylight/。若旧环境的依赖探针为空，切换前会停止，需要先解决生产配置。平台发布步骤需要调用方授权 packages: write 及 publish。生产密钥只应由 production 环境提供。主机在切换前检查依赖、镜像 revision 和数据库迁移版本，迁移不一致时停止。切换后主机检查失败会尝试恢复旧镜像。公网独立复查失败仅标红，不能替代主机回滚。

当前演练不能验证 TLS 证书、云网络、大模型回答质量、真实备份恢复、浏览器交互或生产回滚。真实数据库迁移须独立评审。
