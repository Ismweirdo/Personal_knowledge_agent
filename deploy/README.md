# 知识库 CI 与生产边界

入口在 [.github/workflows/production.yml](../.github/workflows/production.yml)，调用 [共享平台](https://github.com/Ismweirdo/ci-cd-platform)。PR 和 main 均检查 Python、临时 PostgreSQL/Redis、前端构建与版本文件，再构建两份镜像并执行 smoke.sh。集成脚本只供 GitHub 的临时工作区使用。

目前 publish 为 false，包权限只读，不推镜像、不连接云主机。receive.sh 是尚未安装的接收器草案，不要在现网直接执行。现网依旧使用原先的 Compose 文件与本地镜像。

启用部署前需另行授权安装限定命令公钥和固定版本接收器，核验主机指纹、Compose 项目名和目录、镜像拉取权限及回滚。调用方需锁定平台提交，确认 production 审批及 main 限制，设置环境密钥，最后通过 PR 调整 packages 权限和 publish。生产数据库迁移需单独安排。
