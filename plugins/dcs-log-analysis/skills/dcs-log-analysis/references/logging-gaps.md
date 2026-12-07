# 现有日志的盲区与补充建议

分析结论的可靠性取决于日志能否**唯一确定**原因。当前实现有 7 个盲区,下面按"影响三个场景的程度"排序。
每条给出:现状 → 影响 → 补丁(可直接套用)→ 收益。

> 补丁遵循项目规范:4 空格缩进、Allman、`Logger` 基类属性、`$""` 插值、无 Nullable。
> 所有新增日志都要**节流**(状态未变化不重复写),否则会像 `设备XX离线` 一样把日志刷爆。

---

## 盲区 1:Tick 被门控静默跳过(影响:场景 1、3 —— 最严重)

### 现状

`src/DCS.Domain/Application/Impl/Flow/CommonFlowAppService.cs:193-231`

```csharp
if (ServiceForbidden) { Stop(); return; }
if (!InitStatus) continue;
if (await StepSkip()) continue;
await ActionBeforeMaintain();
if (!await MaintainValidate()) continue;
if (!ServiceCanUse) continue;
if (await HandleLineCommand()) continue;
await ExecuteTask();
```

每个 `continue` 都**没有任何日志**。于是"流程卡住"时最常见的情况是:`ExecuteTask()` 根本没被调用,而日志里什么都不剩。

### 影响

- 无法区分"卡在业务逻辑"还是"整轮被跳过"
- 维保、产线暂停、`StepSkip` 三条路径完全不可观测

### 补丁

在字段区增加两个字段:

```csharp
/// <summary>
/// 上一次 Tick 的阻塞原因，用于日志节流（原因未变化时不重复记录）
/// </summary>
private string _lastGateReason = string.Empty;

/// <summary>
/// 上一次记录阻塞原因的时间，用于兜底刷新
/// </summary>
private DateTime _lastGateLogTime = DateTime.MinValue;
```

新增私有方法:

```csharp
/// <summary>
/// 记录 Tick 阻塞原因（同一原因按 30 秒节流，避免刷屏）
/// </summary>
/// <param name="reason">阻塞原因描述</param>
private void LogGate(string reason)
{
    var changed = reason != _lastGateReason;
    if (!changed && (DateTime.Now - _lastGateLogTime).TotalSeconds < 30)
    {
        return;
    }

    _lastGateReason = reason;
    _lastGateLogTime = DateTime.Now;
    Logger.Debug($"[Gate] {GetType().Name} 设备:{DeviceSerialNumber} 阻塞:{reason}");
}
```

改写 TickLoop 的判断分支:

```csharp
if (!InitStatus)
{
    LogGate("InitStatus=false");
    continue;
}
if (await StepSkip())
{
    LogGate("StepSkip=true");
    continue;
}
await ActionBeforeMaintain();
if (!await MaintainValidate())
{
    LogGate("MaintainValidate=false");
    continue;
}
if (!ServiceCanUse)
{
    LogGate("ServiceCanUse=false");
    continue;
}
if (await HandleLineCommand())
{
    LogGate("HandleLineCommand=true");
    continue;
}
if (_lastGateReason.Length > 0)
{
    Logger.Info($"[Gate] {GetType().Name} 设备:{DeviceSerialNumber} 解除阻塞({_lastGateReason})，恢复执行");
    _lastGateReason = string.Empty;
}
await ExecuteTask();
```

### 收益

一条命令即可定位:

```powershell
… -Path '<Debug.log>' -Match '[Gate]' -From '<停摆时刻>'
# [Gate] PrintService 设备:P01 阻塞:MaintainValidate=false
# [Gate] V2_CuttingService 设备:C01 阻塞:StepSkip=true
```

**且阻塞解除时有明确的恢复时间点**,可直接给出停摆时长。

---

## 盲区 2:停印标志位变化无日志(影响:场景 3)

### 现状

`src/DCS.Domain/Global/GlobalVal.cs:125-152` 的 `CacheOutOfLimit`、`PrintLackHMA`、`StopByFilmToGroundTrigger`、`StopByFilmJamAlarm`、`StopByCacheOrShakePowder` 是普通自动属性,外部随意赋值。

`PrintService` 只在 `AddTaskAndPrint()` 里把 5 个值拼进一条 DEBUG 日志(`PrintService.cs:1242`),而这条路只有"要添加任务"时才会走到。**如果标志位置位时队列里没有待加任务,则完全无迹可寻。**

### 补丁(推荐,改动最小)

在 `PrintService.FlipOrCacheTriggerPrinter()`(`PrintService.cs:2122`)入口处,把 6 个标志位快照打一条日志:

```csharp
/// <summary>
/// 上一次停印标志快照，用于只在变化时记录
/// </summary>
private string _lastStopFlagSnapshot = string.Empty;

/// <summary>
/// 停印标志变化时记录，便于回答"为什么暂停了打印"
/// </summary>
/// <param name="snapshot">当前标志位快照</param>
private void LogStopFlagChange(string snapshot)
{
    if (snapshot == _lastStopFlagSnapshot)
    {
        return;
    }

    _lastStopFlagSnapshot = snapshot;
    Logger.Info($"[StopFlag] 设备:{PlcPrint?.PlcDeviceConfig?.SerialNumber} {snapshot}");
}
```

调用处(`FlipOrCacheTriggerPrinter` 开头,`status`/`inEndplatePrint` 计算完成后):

```csharp
var snapshot = $"cacheOrShake={stopByCacheOrShakePowder},flipDisc={flipDisconnected},lackHMA={StopByLackHMA},cacheLimit={stopByCacheLimit},filmToGround={StopByFilmToGroundTrigger},filmJam={StopByFilmJamAlarm},endplate={inEndplatePrint}";
LogStopFlagChange(snapshot);
```

### 收益

```
2026-10-12 15:02:12 [StopFlag] 设备:P01 cacheOrShake=True,flipDisc=False,lackHMA=False,cacheLimit=False,filmToGround=False,filmJam=False,endplate=False
2026-10-12 15:31:40 [StopFlag] 设备:P01 cacheOrShake=False,...
```

停印起点、终点、原因一目了然,不用再靠 `打印需要维保|等待清洗|...` 那条只在特定路径出现的日志。

---

## 盲区 3:任务跨服务传递失败时静默丢弃(影响:场景 1、2 —— 最隐蔽)

### 现状

`CommonFlowAppService.cs:575-592`

```csharp
public virtual async void Handle(TaskReceiveEvent message)
{
    if (message.DeviceId == CurrentUnitDeviceId && message.DeviceType == ReceiveDeviceType && message.ServiceType == ServiceType)
    {
        // ... Receive
    }
}
```

三个条件任一不满足 → **直接返回,零日志**。任务"凭空消失"就是这么来的。

### 补丁

拆成"先按 ServiceType 快速过滤,再精确匹配并记录不符":

```csharp
public virtual async void Handle(TaskReceiveEvent message)
{
    // 不是发给本流程的，静默忽略，避免每个服务都刷一条
    if (message.ServiceType != ServiceType)
    {
        return;
    }

    if (message.DeviceId != CurrentUnitDeviceId || message.DeviceType != ReceiveDeviceType)
    {
        Logger.Warning(
            $"[Transfer] 任务类型匹配但目标不符，任务未接收。target(service={ServiceType},deviceType={ReceiveDeviceType},deviceId={CurrentUnitDeviceId}) "
            + $"source(deviceType={message.DeviceType},deviceId={message.DeviceId}) hotIds={string.Join(",", message.HotIds ?? new List<string>())}"
        );
        return;
    }

    try
    {
        await this.Receive(message.HotIds);
    }
    /* 原有 catch / finally 不变 */
}
```

同时给发送端补一条发送记录(`SendTaskToNextFlow`,`CommonFlowAppService.cs:549` 之前):

```csharp
Logger.Debug($"[Transfer] {GetType().Name} → {nextFlow} 单元:{deviceUnitType} hotIds={string.Join(",", hotIds ?? new List<string>())}");
```

### 收益

- 正常传递有 `[Transfer] A → B` 轨迹,可拼出完整链路
- 异常传递有 `[Transfer] 任务类型匹配但目标不符`,直接指出配置/绑定错误
- 明确区分"没发"和"发了没接"

---

## 盲区 4:队列长度不可观测(影响:场景 1、3)

### 现状

各服务用内存队列(`PrintService.CurrentTaskList`、`CuttingAppService.GetAllTasks()`、`_currentTearTaskLst` …),**运行期不输出长度**。判断"是不是没料"只能靠零散的 `切割区无任务`、`下料区剩余膜片数量` 等。

### 补丁(每个服务 10 行,以 PrintService 为例)

```csharp
/// <summary>
/// 上一次队列心跳时间，用于 30 秒节流
/// </summary>
private DateTime _lastQueueLogTime = DateTime.MinValue;

/// <summary>
/// 队列规模心跳，便于判断是否因队列为空而不动作
/// </summary>
private void LogQueueHeartbeat()
{
    if ((DateTime.Now - _lastQueueLogTime).TotalSeconds < 30)
    {
        return;
    }

    _lastQueueLogTime = DateTime.Now;
    var current = _currentPrintTask?.QrCode ?? "-";
    var toPrint = _toPrintTask?.QrCode ?? "-";
    Logger.Debug($"[Queue] PrintService 队列:{CurrentTaskList?.Count ?? 0} current:{current} toPrint:{toPrint}");
}
```

在 `ExecuteTask()` 开头调用 `LogQueueHeartbeat();`。

对 `V2_CuttingService`、`V2_CorrectionService`、`StrikerService`、`TearService`、`PressService` 同样加一行(`[Queue] TearService 队列:{_currentTearTaskLst.Count()}`)。

### 收益

```
2026-10-12 15:02:00 [Queue] V2_CuttingService 队列:0
2026-10-12 15:02:30 [Queue] V2_CuttingService 队列:0     ← 30 秒一次，能确定"真的没料"
```

再配合盲区 1 的 `[Gate]`,即可回答"是没料、还是被拦住、还是在等设备"。

---

## 盲区 5:`Fatal` 日志在发布版被丢弃(影响:崩溃分析)

### 现状

`src/DCS.Main/log4net.config` 有 5 个 appender;但 `bin/Release/publish/log4net.config` 只有 4 个,**没有 `FatalLog`**,且 `<root>` 下并列写了 4 个 `<level>`(log4net 只取最后一个 `DEBUG`)。

`Bootstrapper.cs` 的三处兜底(`Dispatcher` 未处理异常 / `AppDomain` 未处理异常 / `TaskScheduler` 未观察异常)全部写 `Fatal`,在这份配置下**一条都不会落盘**。实证:`log/yyyy-MM-dd/Fatal.log` 恒为 0 字节。

### 补丁

在发布版 `log4net.config` 中补回 FatalLog appender,并修正 root:

```xml
<root>
  <level value="ALL"/>
  <appender-ref ref="FatalLog"/>
  <appender-ref ref="ErrorLog"/>
  <appender-ref ref="WarnLog"/>
  <appender-ref ref="InfoLog"/>
  <appender-ref ref="DebugLog"/>
</root>
```

```xml
<appender name="FatalLog" type="log4net.Appender.RollingFileAppender">
  <param name="File" value="log"/>
  <param name="DatePattern" value="/yyyy-MM-dd/&quot;Fatal.log&quot;"/>
  <appendToFile value="true"/>
  <encoding value="UTF-8"/>
  <lockingModel type="log4net.Appender.FileAppender+MinimalLock"/>
  <rollingStyle value="Composite"/>
  <staticLogFileName value="false"/>
  <maximumFileSize value="200MB"/>
  <maxSizeRollBackups value="-1"/>
  <layout type="log4net.Layout.PatternLayout">
    <conversionPattern value="%n=====================================================================================================
    %n[日志级别]%-5level
    %n[记录时间]%date
    %n[线程]%t
    %n[类名]%logger
    %n[描述]%message
    %n[详情]%exception"/>
  </layout>
  <filter type="log4net.Filter.LevelRangeFilter">
    <param name="LevelMin" value="FATAL"/>
    <param name="LevelMax" value="FATAL"/>
  </filter>
</appender>
```

### 收益

崩溃有据可查,不必只依赖 `crash.log`。

---

## 盲区 6:`%logger` 恒为 `Default`(影响:所有场景的检索效率)

### 现状

`src/DCS.Infrastructure/Log/DCSLogger.cs:82-89`,基类构造已用 `"Default"` 完成 `LogManager.GetLogger`,派生类再改 `LoggerName` 不生效。

### 补丁

```csharp
public class DcsLogger<T> : DcsLogger, ILogger<T>
{
    public DcsLogger()
    {
        LoggerName = typeof(T).Name;
        logger = LogManager.GetLogger("NETCoreRepository", LoggerName);
    }
}
```

### 收益

- `Error.log` 的 `[类名]` 变成真实类名,`Warn/Error` 可直接按类过滤
- 单行日志可按类聚合,不必靠中文文案猜归属
- 需注意:历史日志仍是 `Default`,分析旧日志时不要依赖此字段

---

## 盲区 7:异常被 `RunSafe` 吞掉(影响:场景 1)

### 现状

`src/DCS.Infrastructure/Attribute/Aop/RunSafeAttribute.cs:53-104`:对 `void` 方法强制吞异常(`HandledException`),`ReturnDefaultOnError = true` 时对 Task/非 void 也吞掉并返回默认值。日志只有一行 `[RunSafe] {methodName} 异步处理异常: {Type}: {Message}`(ERROR)。

### 影响

调用方看到的是"什么都没发生",而实际有异常,只是被降级成一行 ERROR;`Message` 为空的自定义异常(`DCSException(string Msg)` 重载会丢 message)连原因都没有。

### 补丁

1. 修复 `DCSException(string Msg)` 重载:`base(Msg)`(当前直接 `{ }`,message 丢失)
2. `LogException` 里补上 `ex.StackTrace` 之外的关键上下文(方法参数不入日志,但建议记录 `GetType().Name` + 目标对象标识)

### 收益

缩小"静默失败"的范围。

---

## 落地顺序建议

| 优先级 | 盲区 | 理由 |
|---|---|---|
| P0 | 1(Tick 门控)、3(传递失败) | 直接决定"卡住"能否被解释 |
| P1 | 2(停印标志)、4(队列心跳) | 直接决定"为什么暂停"能否被解释 |
| P2 | 5(Fatal 配置) | 纯配置,零风险,崩溃分析刚需 |
| P3 | 6(logger 名) | 只改善检索体验,不影响结论 |
| P3 | 7(RunSafe) | 面广,需单独评估 |

改完后,现有 Playbook 的 A2/A3 步骤会从"靠排除法推断"变成"读一行日志确认"。
