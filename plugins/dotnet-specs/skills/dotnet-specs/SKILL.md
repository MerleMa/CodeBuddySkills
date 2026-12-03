---
name: dotnet-specs
description: 把 .NET 编码规范落到具体项目时使用。内置《.NET 通用开发规范》全文与项目规范模板，可在当前项目生成/更新 `.codebuddy/rules` 规则文件（安装器模式），也可在编写、评审 C#/.NET 代码时按红线与自检清单核对（执行模式）。当用户说"装规范/落地规范/初始化项目规范/生成规则文件/把规范拷到项目"，或在本项目中新增模块、写 ViewModel/Service/仓储、做代码评审、问"这样写合不合规"时触发。
---

# .NET 项目规范（安装 + 执行）

两件事：把规范**装进项目**（一次动作），以及写代码时**按规范办事**（常态）。

## 模式选择

| 用户意图 | 模式 |
|---|---|
| "装一下 .NET 规范" / "初始化项目规范" / "生成规则文件" / "把规范拷到项目" | **A 安装器** |
| "这样写合规吗" / "评审这段代码" / 新增模块、改 ViewModel/Service/仓储 / 评审 PR | **B 执行参考** |

判断不了就问一句，不要默认跳到 A（A 会写文件）。

---

## 模式 A：安装 / 更新（在项目内生成规则文件）

### 第 0 步：前置检查

只对 **.NET 项目**执行：当前工作区根或其 `src/` 下存在 `*.sln` / `*.csproj` / `Directory.Build.props`。

都不存在（且用户没有明确说"这是 .NET 项目，照样装"）→ **停止**，说明原因，不要创建空目录。

### 第 1 步：探测技术栈（只读，不要臆造）

按顺序读，能读到就填，读不到写 `未探测到`：

| 探测项 | 来源 |
|---|---|
| 目标框架 / RID / Nullable / ImplicitUsings / 版本变量 | `Directory.Build.props`，各 `*.csproj` |
| 集中包管理与关键包 | `Directory.Packages.props` + csproj 的 `PackageReference` |
| 分层与依赖方向 | 各 csproj 的 `ProjectReference` |
| DI 容器 | 包引用（StyletIoC / Microsoft.Extensions.DependencyInjection / Autofac…）+ 启动类 |
| MVVM 框架 | Stylet / Prism / CommunityToolkit.Mvvm / 无 |
| ORM 与数据库 | FreeSql / EF Core / SqlSugar / Dapper / LiteDB + 连接串类型 |
| 日志 | log4net / Serilog / NLog |
| 本地化 | resx + WPFLocalizeExtension / .resx 直读 / 无 |
| 测试项目 | 是否存在 `*.Tests` |

探测结果先列成一张表给用户看，这一步不写文件。

### 第 2 步：确定目标目录

- 默认 `.codebuddy/rules/`（相对工作区根），不存在则创建。
- 若项目已在用其它规则目录（存在 `.cursor/rules` 等）**不要**混用，仍用 `.codebuddy/rules/`，并在报告中说明。
- 目录与生成的文件**应当**提交进 git（团队共享）；报告中提醒一次。

### 第 3 步：生成两个文件

| 目标文件 | 来源 | 处理 |
|---|---|---|
| `.codebuddy/rules/dotnet-general.mdc` | `templates/dotnet-general.mdc` | 原样复制，仅刷新 `spec-version` 与 `updatedAt` |
| `.codebuddy/rules/project-spec.mdc` | `templates/project-spec.mdc` | 替换全部 `{{...}}` 占位符（见下） |

`project-spec.mdc` 占位符填充规则：

| 占位符 | 填什么 | 探测不到时 |
|---|---|---|
| `{{PROJECT_NAME}}` | 解决方案/仓库名 | 目录名 |
| `{{DATE}}` | 当天日期 `YYYY-MM-DD` | — |
| `{{TFM}}` `{{RID}}` `{{NULLABLE}}` | 来自 `Directory.Build.props` | `未探测到` |
| `{{TECH_TABLE}}` | 第 1 步探测表（Markdown 表格） | 保留空表 + 标注待补 |
| `{{DI_ENTRY}}` | 容器类型 + 服务注册所在文件路径 | `未探测到` |
| `{{LAYER_TABLE}}` | 项目 → 角色 → 允许引用谁 | 按 csproj 实际引用生成 |
| `{{FOUR_FILES}}` | 新增一个模块要动哪些文件（按项目目录推断） | 写"按现有目录结构推断，请人工确认" |
| `{{ENTITY_BASE}}` `{{MIGRATION}}` | 实体基类 / 建表迁移方式 | `未探测到` |
| `{{COMM_ENTRY}}` `{{LOG_ENTRY}}` `{{LOC_ENTRY}}` | 通信入口 / 日志门面 / 本地化入口 | `未探测到` |

**禁止**把 `references/dotnet-general.md` 的全文粘进 `.mdc`。规则文件必须 ≤ 200 行，正文只保留红线、编号与自检清单。

### 第 4 步：冲突处理（幂等）

- 目标文件已存在且 frontmatter 含 `spec-source: MerleMa/CodeBuddySkills` → 视为本插件生成，可覆盖；覆盖前若有差异，**先展示 diff 摘要再写**。
- 目标文件存在但**没有**该标记 → 视为用户手写，**不覆盖**；改为写 `dotnet-general.spec.mdc` / `project-spec.spec.mdc`，并提示用户自行合并。
- 重复执行必须结果一致，不得重复追加段落、不得产生第 3 个文件。

### 第 5 步：回报

必须给出：
1. 生成了哪些文件（绝对路径）、各自多少行；
2. 探测到的技术栈表，以及哪些字段是 `未探测到`（明确让用户补）；
3. 后续如何更新：重跑本技能 → 只覆盖带标记的文件；
4. 建议把完整规范正文放到仓库 `docs/`（rule 里只留指针），这样能随代码评审同步。

---

## 模式 B：执行参考

### 红线速查（先看这 12 条）

1. 依赖单向：UI → ViewModel → Domain/Business → Data → Infrastructure → Utils；Model 零引用。
2. 一个仓库一种 ORM，实体不挂多套映射特性。
3. DI 只走 `AddXxx()` 扩展方法装配，生命周期显式声明；禁止服务定位器。
4. 构造注入 > 7 个依赖即拆分；单类 > 1500 行即拆分。
5. 三处全局异常钩子齐全；禁止空 `catch`、禁止 `throw ex`。
6. 日志注 `ILogger<T>`，必须含业务主键与异常全文。
7. 异步：`XxxAsync` + `CancellationToken` 贯通；禁 `async void`（框架钩子除外）、`.Result`、`.Wait()`、无退出条件的 `while(true)`。
8. 并发写共享存储必须串行化（Channel 队列 + 超时 + 退避），不要散落 `lock`。
9. 实体统一基类（雪花 ID + 软删 + 乐观锁）；软删过滤全局化；多表写入走事务。
10. 配置强类型化，路径/错误码/协议常量收敛到常量类，禁止魔法值。
11. 用户可见文本零硬编码，全部走资源键。
12. 新依赖、新抽象必须有理由；没有测试的纯逻辑不允许合入。

### 详细条款

需要具体条文（理由、反例、代码样例）时读 `references/dotnet-general.md`，按章节引用（如"第 5 章 A5"），**不要整篇复述**。

### 评审输出格式

按「问题清单」输出，不要写空泛评价：

```
[P0] 5.4 异步纪律  src/Xxx/YyyService.cs:88  缺少 CancellationToken；用 .Result 阻塞
[P1] 9.2 分层      src/Xxx/ZzzViewModel.cs:12  VM 直接引用 DAL 仓储
```

P0=必须改，P1=应当改，P2=建议。

---

## 与项目已有体系的关系

- 项目若已有 `.editorconfig` / Analyzer / 架构测试：规范文本与机器约束是**两层**，不要用 rule 替代可执行检查；发现冲突（如 rule 说禁 `var`、editorconfig 允许）**以项目现状为准**并在报告中指出。
- 项目若已有 `docs/` 设计文档：规范正文放 `docs/`，rule 只放红线；不要两份正文各写一遍。

## 禁止事项

1. 不把 `references/` 全文写入 `.mdc`。
2. 不覆盖没有 `spec-source` 标记的既有规则文件。
3. 不臆造技术栈、模块清单、目录结构；探测不到就标 `未探测到`。
4. 不在规则文件里写本机绝对路径（`C:\...`、`E:\...`）。
5. 不在未获确认前顺手改写项目现有代码（本技能只产规则文件）。
6. 不在非 .NET 项目里执行模式 A。

## 文件说明

```
skills/dotnet-specs/
├── SKILL.md                        # 本文件
├── templates/
│   ├── dotnet-general.mdc          # 通用规范执行版（红线 + 自检，≤200 行）
│   └── project-spec.mdc            # 项目规范模板（{{占位符}}）
└── references/
    └── dotnet-general.md           # 《.NET 通用开发规范》全文（按需读取）
```
