# 知识库 PR 人工复核指南

[公共开发手册与 DeepSeek 配置](https://github.com/Ismweirdo/ci-cd-platform/blob/4805e10/docs/AI开发与审查手册.md) · [项目测试与生产演练](../deploy/README.md) · [PR 模板](../.github/pull_request_template.md)

## 用一次知识库修改练习

假设要改“删除知识库”。先约定谁有权限、关联文件和向量如何处理、后台任务是否仍会写入、失败后如何恢复。让开发助手给出方案并先写回归用例。开 PR 后，独立审查、自动检查与人工阅读分别提供不同证据。

```mermaid
flowchart TD
    A[本人非草稿 PR] --> B[Review request]
    B --> C[main 上的独立审查]
    C --> D{可用密钥和合格补丁}
    D -->|是| E[调用 DeepSeek 并校验行号]
    D -->|否| F[评论标记 AI 未运行]
    A --> G[Python 和前端测试]
    G --> H[镜像与真实依赖故障演练]
    A --> I[Bandit 与 npm audit]
    E --> J[人工核对提交号和需求]
    F --> J
    H --> J
    I --> J
    J -->|发现问题| K[补失败用例后修复]
    K --> A
    J -->|确认可合并| L[main 复验 · 不发布]
```

1. 先看 Files changed 中的 API 入口，再读 [业务层](../backend/app/knowledge_base/service.py) 如何查询当前用户的资源、提交事务和处理异常。
2. 在评论核对最新提交号。若 AI 报告权限问题，先用两个不同的测试用户验证授权范围。要求用例在修复前失败、修复后通过。在临时库执行，禁止向正式站点写入演练数据。
3. 在 Checks 看 Python 单测、独立集成任务、前端构建、镜像演练和 PR 安全扫描。扫描工作流与构建工作流并行，任何一条失败都需单独处置。AI 评论不具备批准权。绿色 signal 仅说明触发任务完成。
4. 若没有审查评论，去 Actions 查看 Independent PR review 的运行记录。首个安装 PR 尚未将工作流写入 main，安装完成后的 PR 才能触发第二段。未配置密钥、纯文档改动或缺少补丁都可能不调用模型。
5. 真正合并前复核调用链、数据迁移、授权边界和回滚方案。按项目规则，生产发布保持关闭。

## 读取覆盖率，不把覆盖率当成正确率

在 [Actions](https://github.com/Ismweirdo/Personal_knowledge_agent/actions) 打开相应的 Knowledge Agent CI 运行，在 Artifacts 下载 backend-coverage，解压得到 coverage.xml。平台默认保留 7 天。统计只覆盖非集成 pytest 运行中的 backend/app。

[首次基线](https://github.com/Ismweirdo/Personal_knowledge_agent/actions/runs/53102196262) 记录 1,888/2,432 行、252/512 个分支被执行，分别为 77.63% 和 49.22%。暂不设覆盖率硬阈值。优先看本次修改区域里未经验证的异常路径，例如数据源导入、权限和知识库删除。不能仅凭覆盖率判定缺陷。

```powershell
[xml]$report = Get-Content .\coverage.xml -Raw
$report.coverage.packages.package.classes.class |
  Where-Object { $_.lines.line.branch -contains 'true' } |
  Sort-Object { [double]$_.'branch-rate' } |
  Select-Object -First 10 filename, line-rate, branch-rate
```

## 什么会阻止你批准 PR

- **安全检查**。Bandit 检查 backend/app 中高严重性问题。npm audit 审计前端锁定的非开发依赖，高危及以上失败。当前没有对所有 Python 依赖执行漏洞扫描。高风险 PR 需要人工补审。
- **业务验证**。检查 401、数据库与 Redis 故障时的 503、恢复后数据和实际提交号。模型服务质量和浏览器完整交互不在本演练范围内。
- **有争议的 AI 结果**。不要按模型结论盲改。记录复现步骤、测试链接、修复提交或误报理由，交由人决策。
