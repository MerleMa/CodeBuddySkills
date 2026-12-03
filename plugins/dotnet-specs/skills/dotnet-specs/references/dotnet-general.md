# .NET 项目通用开发规范

> 版本：v1.0　适用：基于 .NET 8/9 的桌面（WPF）、服务、控制台类项目
> 来源：结合一个真实工业上位机项目（.NET 8 + WPF + StyletIoC + FreeSql/MongoDB）的实践，并对照主流工程实践（Microsoft Framework Design Guidelines、Clean Architecture、.NET 官方 WPF/DI/异步指南）修订。
> 用语：**必须**（MUST，违反即打回）／**应当**（SHOULD，例外需在 PR 说明）／**建议**（MAY，可裁剪）。

---

## 0. 三条底层原则

| 编号 | 原则 | 说明 |
|---|---|---|
| P1 | **约定优于配置，单点优于散落** | 凡是全仓一致的设定（版本号、包版本、TFM、编码风格、日志格式），只允许存在一处定义。放错位置的一致性 = 未来的不一致。 |
| P2 | **边界优先于分层数量** | 分几层不重要，"谁能引用谁"必须是可机械校验的规则；跨层引用、反向引用一律视为架构缺陷。 |
| P3 | **可观测性前置** | 异常、日志、超时、重试、健康状态在设计阶段就要有位置，不能靠上线后加 `try/catch` 补。工业/现场类软件尤为如此：现场无人调试。 |

---

## 1. 解决方案与分层

### 1.1 项目划分

- **必须**按"一个程序集一个角色"划分，禁止把 UI、业务、数据访问塞进同一个 csproj。
- 推荐的最小集合（命名可替换为业务域，层级不可省）：

```
Xxx.sln
├─ Xxx.Main            // 唯一可执行宿主（WinExe/Exe），组合根
├─ Xxx.View            // XAML 视图 + 少量 chrome 代码（可选，UI 简单时可并入 Main）
├─ Xxx.ViewModel       // 视图模型、UI 状态、命令
├─ Xxx.Domain          // 业务规则、领域服务、流程编排（不含 UI、不含 SQL）
├─ Xxx.DAL             // 数据访问实现（仓储、实体映射）
├─ Xxx.Model           // 纯数据：DTO、实体、事件消息、枚举（零依赖）
├─ Xxx.Communication   // 硬件/协议/外部系统接入
├─ Xxx.Infrastructure  // 日志、配置、DI 扩展、AOP、常量、通用抽象
└─ Xxx.Utils           // 纯工具（叶子节点，无项目引用）
```

### 1.2 依赖方向（硬约束）

- **必须**保持单向依赖：`Main → ViewModel → Domain → DAL → Infrastructure → Utils`。
- **必须**保证 `Model` 不引用任何其他项目。**Model 反向引用 DAL 是设计缺陷**（曾见某项目出现 `Model → DAL`，导致实体被迫挂三种 ORM 注解，属于要避免的历史包袱）。
- **必须**保证 `Utils` 不引用业务程序集；通用库（`CommonLib.*`）**不得**引用应用壳（`Xxx.Infrastructure/Models`），否则"通用"名不副实、无法复用。
- **应当**启用分层校验：用 `Directory.Build.targets` 或架构测试（NetArchTest / ArchUnitNET）把上面两条变成 CI 失败，而不是靠 Review 记忆。

```xml
<!-- Directory.Build.targets 片段：禁止 Utils/Model 引用上层 -->
<Target Name="CheckLayer" BeforeTargets="Build">
  <Error Condition="'$(MSBuildProjectName)'=='Xxx.Model' AND @(ProjectReference->Count()) &gt; 0"
         Text="Model 层禁止引用其他项目。" />
</Target>
```

### 1.3 组合根唯一

- **必须**只有 `Xxx.Main` 允许 `new` 基础设施对象、读取配置文件、注册容器；其余项目只声明依赖。
- **必须**避免把 UI 逻辑放进 `Main` 的 code-behind；`Main` 只保留启动、异常兜底、窗口 chrome。

---

## 2. 构建与依赖治理

| 编号 | 规则 | 级别 |
|---|---|---|
| B1 | 全仓一个 `Directory.Build.props` 定义 `TargetFramework`、`RuntimeIdentifier`、`Nullable`、`ImplicitUsings`、版本号；csproj 内**禁止**重复定义 | 必须 |
| B2 | 统一包版本：`Directory.Packages.props` + `ManagePackageVersionsCentrally=true`；csproj 中 `PackageReference` **禁止**写 `Version` | 必须 |
| B3 | 版本号单点：`<Version>` 只在 `Directory.Build.props` 出现，`AssemblyVersion/FileVersion` 由变量派生；UI 显示的版本读 `AssemblyInformationalVersion` | 必须 |
| B4 | 新项目一律 `Nullable=enable`；存量 `disable` 的项目应新文件起步开启，不得继续扩散 `null` 隐患 | 应当 |
| B5 | 开启 `ImplicitUsings`；**不得**在已开启的文件中重复堆叠 `using System;` 之类默认导入 | 应当 |
| B6 | 依赖最小化：新增 NuGet 包须在 PR 说明"为何不能自研/不用已有包"，并写明体积与许可 | 应当 |
| B7 | Release 统一 `DebugType=none`、`Deterministic=true`；Debug 用 `portable` | 建议 |
| B8 | 编译警告分级：新项目 `TreatWarningsAsErrors=true`；存量项目先对新增目录生效 | 应当 |

**理由/反例**：示例项目 的 `Directory.Build.props`（TFM + RID + 版本变量）+ `Directory.Packages.props`（54 个包集中管理，全仓无散落 Version）是全仓最值得照抄的一条；而 4 个 `.sln` 并存、用 `<Compile Link>` 复制源码跨 TFM 复用，属于必须避免的构建反模式。

---

## 3. 依赖注入

### 3.1 注册方式

- **必须**通过 `Xxx.Extensions.BootstrapExtensions` 形式的**扩展方法**按"能力"装配，`ConfigureIoC` 里只保留一行一能力：

```csharp
builder
    .AddLogger()
    .AddMemCache()
    .AddDataAccess(connStr)     // 数据
    .AddCommunication()         // 通信
    .AddBusiness()              // 业务
    .AddViews();                // UI
```

- **应当**用"标记接口 + 约定扫描 + 特性声明生命周期"减少样板（示例项目 的 `[DcsInject]` + `GetImplClassInAssembly()` 是可行范式），但**生命周期必须在实现类上就近声明**，不要在组合根靠阅读代码推断。
- **必须**显式声明 `Scope`：
  - 无状态服务 → 瞬时（Transient）
  - 连接、缓存、缓存仓库、后台监控、Store → 单例（Singleton）
  - 每个请求/每个窗口的上下文 → Scoped（桌面端慎用）
- **必须**在 `Bootstrapper` 中注册 View/ViewModel 所在程序集（Stylet 场景：`builder.Assemblies.Add(...)` + `ViewManager.ViewAssemblies.Add(...)` 两处都要加），漏一处表现为"视图找不到"。

### 3.2 禁止项

- **禁止**服务定位器：`Container.Get<T>()` / 静态 `IocLocator.Instance.GetInstance` 不得出现在业务与 UI 代码中，只能存在于框架桥接（AOP、XAML 工厂）的一处。示例项目 的 `IocLocator` + 13 个 `new Lazy<T>(() => _container.Get<T>())` 是典型放大复杂度、破坏可测性的做法。
- **禁止**构造注入超过 **7** 个依赖。超过即说明该类承担了多个职责，应拆分（示例项目 `PrintService` 注入 20+ 依赖并实现 9 个 `IHandle<>`，3386 行）。
- **禁止**用静态单例（`Singleton<T>`、`GlobalConfig.Instance`）代替 DI；确需全局只读状态时，做成注入的 `IAppOptions` 快照。

---

## 4. 异常处理与日志

### 4.1 三层兜底（必须齐全）

```csharp
// 1) UI 线程
protected override void OnUnhandledException(DispatcherUnhandledExceptionEventArgs e) { ... e.Handled = true; }
// 2) 非 UI 线程
AppDomain.CurrentDomain.UnhandledException += ...;
// 3) 未观察的 Task
TaskScheduler.UnobservedTaskException += (s, e) => { e.SetObserved(); ... };
```

- **必须**在启动最早期注册这三个钩子，并写入独立的 `unhandled.log`。
- **必须**在启动阶段（主窗口显示前）异常时弹框并 `Shutdown`，运行期异常记录后继续运行——两者处理策略不同，代码里要区分（用 `applicationStarted` 标志）。

### 4.2 日志规则

| 编号 | 规则 |
|---|---|
| L1 | 业务代码统一注入 `ILogger<T>`；静态工具类才允许用静态 `Logger` 门面（由启动时 `SetLogger` 注入） |
| L2 | 按级别分文件（Fatal/Error/Warn/Info/Debug），文件按日期目录滚动，单文件上限 + 不设回滚数上限（现场排障优先） |
| L3 | 多进程写同一日志目录时使用 `FileAppender+MinimalLock` |
| L4 | 日志必须包含：时间、线程、业务主键（任务号/单据号/设备号）、异常全文；禁止只打 `ex.Message` |
| L5 | 禁止 `catch { }` 空捕获；禁止 `catch (Exception) { throw ex; }`（丢失栈） |
| L6 | 禁止把日志当日志库用：高频循环内（>10 次/秒）不得打 Info 以上级别 |

### 4.3 AOP 兜底

- **建议**引入编译期织入（Rougamo/Fody `[RunSafe]`）给"事件处理器 / 定时任务入口 / 命令入口"统一加 try-catch+耗时日志。
- **必须**保证 AOP 不吞掉业务异常语义：需要上抛的场景显式配置 `ReturnDefaultOnError=false`。

---

## 5. 异步与并发

| 编号 | 规则 | 级别 |
|---|---|---|
| A1 | 异步方法以 `Async` 结尾，返回 `Task`/`Task<T>`/`ValueTask`，**禁止** `async void`（框架钩子 `OnInitialActivate` 等除外，且必须内部 try/catch） | 必须 |
| A2 | `CancellationToken ct = default` 作为最后一个参数，从入口一路贯通到 I/O；**不得**在中间层丢弃 | 必须 |
| A3 | 类库代码 `ConfigureAwait(false)`；UI 项目入口层不写 | 应当 |
| A4 | 禁止 `.Result` / `.Wait()` / `Thread.Sleep`；确需等待用 `await` 或 `AsyncManualResetEvent` | 必须 |
| A5 | 禁止 `while(true)` 无退出条件；后台循环必须用 `CancellationToken` + `PeriodicTimer`/`Task.Delay(ct)` | 必须 |
| A6 | 跨 `await` 的临界区用 `SemaphoreSlim` 或 `AsyncLock`，不用 `lock` | 必须 |
| A7 | 生产者-消费者统一用 `Channel<T>`（`BoundedChannel` + `FullMode.Wait` 形成背压），按业务主题分区串行化 | 应当 |
| A8 | 并发写共享存储（数据库/文件）必须串行化：单队列 + 超时 + 指数退避重试，禁止散落 `lock` 打补丁 | 必须 |
| A9 | UI 线程切换集中封装（`IUiDispatcher` 或框架 `Execute.OnUIThread`），业务层不直接引用 `Dispatcher`；禁止每个页面各自 `CheckAccess()` 兜底 | 应当 |
| A10 | 后台长任务抛出的异常必须被观察：`SafeFireAndForget` 或显式 `try/catch` | 必须 |

**理由**：示例项目 的 `ChannelService`（每 topic 一个消费循环，`BoundedChannel(5000)+Wait`）与 `SqliteWriteQueue`（10s 超时、3 次重试、1/2/4s 退避、`TaskCompletionSource` 回传结果）把"并发写冲突"上升为架构问题，是值得沿用的范式。

---

## 6. 数据访问

| 编号 | 规则 | 级别 |
|---|---|---|
| D1 | **一个项目只允许一种主 ORM**。禁止 FreeSql/LiteDB/MongoDB/Dapper 混用在同一个聚合上 | 必须 |
| D2 | 实体不得同时挂多个 ORM 的映射特性（`[Column]`+`[BsonId]`+`[BsonId]`）；换库应通过映射配置层隔离 | 必须 |
| D3 | 统一 `EntityBase`：雪花 ID 主键、`CreatedAt/UpdatedAt`、`IsDeleted`（软删）、`Version`（乐观锁）；`Id == 0` 表示未入库 | 必须 |
| D4 | 软删除过滤必须由**全局过滤器**实现，禁止每条查询手写 `!x.IsDeleted` | 必须 |
| D5 | 仓储接口只暴露业务需要的方法（`Get/Query/Insert/Update/Delete`），禁止把 ORM 的 `IQueryable`/`ISqlSugarClient` 泄漏到 Domain | 应当 |
| D6 | 多表写入必须走 `IUnitOfWork` 事务；禁止在循环里逐条提交 | 必须 |
| D7 | 建表/升级用 CodeFirst 幂等建表 + 显式版本表；**新增实体必须登记到实体清单**，否则不建表 | 必须 |
| D8 | SQL 拼接禁止字符串插值拼参数；确需拼接时只允许拼接已校验的 `long/int` 主键，并注明原因 | 必须 |
| D9 | 数据库文件/连接串路径统一由 `WorkPath` 常量提供，禁止散落硬编码 | 必须 |

---

## 7. 设备通信与外部集成

- **必须**在 `Xxx.Communication` 中只做"链路 + 协议编解码"，业务语义（如某设备动作的含义）留在 `Domain`。
- **必须**每个协议一个接口：`IModbusClient`、`ISerialProtocolClient`、`ITcpClient`；上层只依赖接口（便于注入假实现）。
- **必须**内置：连接超时、读超时、心跳/在线判定、断线重连（指数退避）、重试上限、可观测状态事件（`StatusChanged`/`HealthCheck`）。
- **必须**用 Polly 组合策略表达"网络不通重试 N 次 / 掉线无限重试并重连"，禁止手写 `for + catch + Sleep`。
- **必须**协议帧统一用 `ProtocolFrame` + 十六进制字符串记录，收发帧写入 `FrameLogged` 日志钩子，便于现场回放。
- **应当**把"帧解析器/信号处理器"设计成可替换策略接口（换协议/算法版本只改 DI 绑定）。

**反例**：串口断线只发事件、重连依赖用户点按钮；无退出条件的 `while(true)` 重连。

---

## 8. 配置与路径

| 编号 | 规则 |
|---|---|
| C1 | 配置必须强类型化（`IOptions<T>` / 不可变 Options 快照），禁止在业务代码里直接读 ini/json/注册表 |
| C2 | 配置分两类：**部署配置**（连接串、设备地址，随环境变化）与**业务参数**（阈值、工艺参数，随业务变化，宜入库）；不得混放 |
| C3 | 路径单点：程序目录 / `%ProgramData%` / `%AppData%` 的用途须显式分工，并由 `WorkPath` 常量提供 |
| C4 | 配置/数据库/日志**不得**写入安装目录下的可变文件后再被安装包覆盖；安装脚本对 `Config\*`、`DB\*` 使用 `uninsneveruninstall onlyifdoesntexist` 保护现场 |
| C5 | 密钥/连接串不得明文入库；至少 DPAPI 加密，并在 PR 中说明 |
| C6 | 配置读取失败必须在启动期暴露（弹框或日志 Fatal），禁止静默使用默认值继续跑 |

---

## 9. UI 与 MVVM

| 编号 | 规则 | 级别 |
|---|---|---|
| U1 | View **只做**布局与绑定；禁止业务判断、禁止直接访问数据库/串口/容器 | 必须 |
| U2 | ViewModel **禁止**引用 DAL；需要数据时依赖 Domain/Business 服务接口 | 必须 |
| U3 | 属性通知方式全项目统一（`SetAndNotify` 手写 **或** `PropertyChanged.Fody` 二选一），禁止两套并存 | 必须 |
| U4 | 命令统一写法：Stylet 用 `{s:Action MethodName}` + `CanXxx` 守卫；其它框架用 `RelayCommand`。禁止混写 | 应当 |
| U5 | 任何用户可见文本必须走资源键，**禁止**硬编码中英文（含 VM 内拼接的消息、MessageBox 文案） | 必须 |
| U6 | 样式与主题集中：颜色/字体/间距/按钮样式定义为全局资源字典，禁止每个 View 内复制粘贴 Style | 应当 |
| U7 | ViewModel 不得暴露第三方 UI 类型（如 `PackIconKind`）；用自有枚举/字符串映射 | 建议 |
| U8 | 长耗时操作必须给 UI 反馈（`IsBusy` + 禁用按钮），禁止界面假死 | 必须 |
| U9 | 一屏一个 VM；VM 超过 800 行应拆分子 VM 或抽出交互服务 | 应当 |

---

## 10. 命名与代码风格

| 项 | 规则 |
|---|---|
| 类型/方法/属性/事件 | `PascalCase` |
| 私有字段 | `_camelCase`，**禁止** `m_` 前缀 |
| 局部变量/参数 | `camelCase` |
| 接口 | `I` + 名词（`IRepository<T>`） |
| 异步方法 | `XxxAsync` |
| 布尔成员 | `Is/Has/Can/Need` 前缀 |
| 枚举 | 单数名词；位标志加 `[Flags]` 与复数名；**禁止** `Enum_` 前缀（示例项目 混用 `Enum_TaskSource`/无前缀，须统一） |
| 常量 | `PascalCase`（`const`）；配置键字符串必须收敛到常量类 |
| 文件 | 一个文件一个公共类型；文件名 = 类型名 |
| 命名空间 | 与目录一致；**禁止**"程序集即命名空间"的平铺（所有子目录共用一个命名空间会让导航失效） |
| 大括号 | 必加（`csharp_prefer_braces = true`） |
| `var` | 按仓库 `.editorconfig` 统一；无约定时允许"类型从右侧明显可见"的场景 |
| 行宽 | ≤ 120（`max_line_length` 非标准键，IDE 未必生效，靠 EditorConfig + `dotnet format` 保证） |
| 空行/换行 | `crlf`（Windows 项目）、UTF-8 with BOM（含中文源文件必须 BOM，否则旧编译器/工具乱码） |

- **必须**提交 `.editorconfig`（`dotnet_diagnostic` 分级 + 命名规则 severity 至少 `warning`），示例项目 的命名规则是 `suggestion`，等于没有约束。
- **建议**接入 `dotnet format --verify-no-changes` 到 CI。

---

## 11. 注释与文档

- **必须**：公共类型/公共方法写中文 XML 文档注释（`<summary>` + 关键 `<param>`/`<remarks>`）。注释解释"为什么"，不解释"是什么"。
- **禁止**：把 TODO 长期留在主干。TODO 必须带负责人/单号/期限，否则删除并立 issue。
- **必须**：`docs/` 下维护设计文档（概要设计 + 详细设计 + 变更设计），与代码同仓、同版本演进；**不得**把 `docs/` 写进 `.gitignore`。
- **必须**：复杂规则（状态机、计费、配额、协议时序）用图（流程图/状态图/时序图）表达，而不是用 3000 行代码表达。
- **建议**：`README.md` 至少包含：一句话定位、环境要求、构建命令、运行前置（数据库/串口/虚拟设备）、目录地图、常见问题。

---

## 12. 测试与质量闸门

| 编号 | 规则 | 级别 |
|---|---|---|
| T1 | 纯逻辑必须有单元测试：领域服务、算法、编解码、状态机、仓储乐观锁 | 必须 |
| T2 | 硬件相关通过接口注入假实现（`MockDevice`/`MockProtocolSender`）做集成测试，**不得**把"没有硬件"作为不写测试的理由 | 应当 |
| T3 | CI 至少：`restore → build(warnaserror) → test → format verify` | 应当 |
| T4 | 一个"可运行的控制台联调脚本"不能替代单元测试 | 必须 |
| T5 | 缺陷修复必须先补一个能复现的测试，再改代码 | 建议 |

**反例**：把回归验证堆在一个几百行的控制台 `Program.cs` 里、没有任何 `*.Tests` 项目——回归完全靠人肉，属于最高优先级补齐项。

---

## 13. 变更与发布

- **必须**：`Publish.ps1` 一键出包（publish → 拷贝原生依赖 → 打安装包），脚本中的路径全部相对化，禁止写机器专属绝对路径。
- **必须**：安装包版本号从程序集读取，不手填。
- **必须**：安装/升级不得覆盖现场数据目录（`Config/`、`DB/`、`Logs/`）。
- **应当**：发布产物目录结构固定（`/Config`、`/Logs`、`/DB`、`/Resources`），并在文档中固化。
- **建议**：为每台现场机器保留可回滚的上一个版本包。

---

## 14. 反模式清单（出现即需在评审中提出）

1. **上帝类**：单类 > 1500 行，或构造注入 > 7 个依赖，或实现 ≥ 3 个 `IHandle<>`。
2. **死代码靠构建排除**：用 `<Compile Remove>` 雪藏 200KB 废弃文件，而不是删除（历史由 VCS 保存）。
3. **多 ORM / 多序列化框架并存**在同一读写路径上。
4. **反向依赖**：Model→DAL、通用库→应用壳、Infrastructure→UI。
5. **静态单例 + 服务定位器 + 41KB 配置类** 三件套。
6. **魔法值**：机器专属路径、端口、错误码（`9901`）、topic 字符串（`"orm"`）硬编码。
7. **控制流黑魔法**：`goto start`、无退出条件 `while(true)`、空 `catch` 忙等、`async void` 无兜底。
8. **两套并存**：两套属性通知、两套日志门面、两套数据访问、两套配置体系（ini + appsettings + 注册表 + 库表）。
9. **注释与实现漂移**：注释说"由 AOP 自动生成"，代码其实手工赋值。
10. **跨线程访问 UI 靠各页面自觉** `CheckAccess()`，没有统一上下文切换。

---

## 附录 A：新项目脚手架清单（逐项打勾）

- [ ] `Directory.Build.props`（TFM/RID/Nullable/ImplicitUsings/Version）
- [ ] `Directory.Packages.props`（集中包管理）
- [ ] `.editorconfig`（命名 severity ≥ warning、`dotnet format` 可验证）
- [ ] `src/` + `tests/`（至少一个 `*.Tests` 项目）
- [ ] 分层项目骨架 + 依赖校验 Target/架构测试
- [ ] 组合根：`Bootstrapper` + `AddXxx()` 扩展方法
- [ ] 日志：`log4net.config`（分级 + 按日 + 多进程安全）+ `ILogger<T>`
- [ ] 异常：三处全局钩子 + `unhandled.log`
- [ ] 配置：强类型 Options + `WorkPath` 路径常量
- [ ] 数据：`EntityBase` + 全局软删过滤器 + CodeFirst 幂等迁移 + `IUnitOfWork`
- [ ] 通信：接口 + 超时 + 心跳 + 重连 + Polly
- [ ] i18n：资源文件 + 键常量类 + XAML `{lex:Loc}` 接入
- [ ] `docs/`：概要设计、详细设计、README（**不进 .gitignore**）
- [ ] `Publish.ps1` + 安装脚本（不覆盖现场数据）

## 附录 B：PR 自检清单

1. 是否新增了跨层/反向引用？
2. 新增的配置项、路径、错误码是否收敛到常量，而不是散落魔法值？
3. 新增的公开类型/方法是否有中文 XML 注释？注释与实现是否一致？
4. 是否新增了 `async void` / `.Result` / `catch {}` / 无 `ct` 的异步方法？
5. 跨线程写 UI 是否走统一入口？
6. 用户可见文本是否全部来自资源键？
7. 新增实体是否登记到 CodeFirst 实体清单？
8. 新增依赖（NuGet/项目）是否在描述里说明理由？
9. 是否补充了可复现缺陷的测试？
10. 设计文档是否同步更新（含图示）？
