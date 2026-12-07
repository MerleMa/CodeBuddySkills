# 日志与数据源地图

## 0. 输入约定(最重要)

**日志文件由用户提供,不要自己去磁盘上找。** 本文件回答的是"你手上这个文件是什么、字段怎么读",
不是"去哪里找文件"。用户没给路径就直接索取;禁止遍历磁盘、猜安装目录、按日期自动挑选最新目录。

用户可能给:单个 `Debug.log`、多个级别文件、被改过名的文件、或整个 `2026-10-12` 目录。
文件名不带级别时,脚本会把级别记为 `LOG`,此时级别字段不可信,只能靠消息文案判断。

分析前先确认手上有哪些数据源。**优先级:log4net 文本日志 > 运行日志窗口 > audit.db > MongoDB**。现场通常只能拿到第一项。

## 1. 文本日志(log4net)

### 1.1 文件命名与结构(用于识别拿到的文件)

```
<运行目录>/
├── log/
│   ├── 2026-10-12/
│   │   ├── Debug.log      单行,业务轨迹主日志(最重要)
│   │   ├── Info.log       单行,设备状态上报/通讯连接/断线
│   │   ├── Warn.log       多行块,无异常栈
│   │   ├── Error.log      多行块,含异常堆栈
│   │   └── Fatal.log      多行块,进程级未处理异常
│   └── 2026-10-13/ ...
├── DB/audit.db            SQLite 审计库
├── Config/DCSConfig.ini   连接串/开关
└── log4net.config         日志配置(可被现场修改!)
```

`File` 参数配的是**相对路径** `log`,`log4net` 按 `Environment.CurrentDirectory` 解析,项目内没有 `SetCurrentDirectory`,所以等于**exe 所在目录下的 `log\`**。

以上路径只用于在用户描述现场时对齐上下文,**不作为检索入口**。若用户说"我只有 Debug.log",就只分析这一个文件。

> 实测规模参考:某现场单日 `Debug.log` 34 934 条 / 1.7MB,`Fatal.log` 系列合计 1.9GB;
> 98.6% 的记录是 `设备XXX离线` 这类每 tick 复读的消息。先降噪再读时间线。

### 1.2 两种行格式(混读时必须分别解析)

单行(`Info.log` / `Debug.log`,`conversionPattern = "%n%date %t %logger %message"`):

```
2026-10-12 14:44:09,484 1 Default 流程加载异常
2026-10-12 14:45:35,829 24 Default Modbus:127.0.0.1:505发生断线
```

- `%date` → `yyyy-MM-dd HH:mm:ss,fff`(毫秒用**逗号**)
- `%t` → 托管线程 ID(纯数字)
- `%logger` → 恒为 `Default`(见 1.4)
- 每条记录前有一个空行(`%n` 在前)

多行块(`Warn.log` / `Error.log` / `Fatal.log`):

```
=====================================================================================================
[日志级别]ERROR
[记录时间]2026-10-12 14:44:16,104
[线程]1
[类名]Default
[描述]Modbus连接失败
[详情]System.TimeoutException: The operation has timed out.
   at DCS.Communication.ModbusClientV3.Connect() in D:\Project\HotInk\src\DCS.Communication\Modbus\ModbusClientV3.cs:line 286
   at DCS.Domain.Application.Impl.Common.DefaultModBusClientManager.ConnectAll() in ...\DefaultModBusClientManager.cs:line 142
```

- 字段顺序固定:`级别 / 记录时间 / 线程 / 类名 / 描述 / 详情`
- `Warn.log` **没有** `[详情]` 字段
- `[详情]` 是 .NET 原生堆栈,**含源码文件与行号**,可据此直接定位代码
- 每个字段行前有制表符缩进

### 1.3 滚动与容量

- `rollingStyle = Composite`,`maximumFileSize = 200MB`,`maxSizeRollBackups = -1`(**永不清理**)
- 同日超 200MB 会在同目录产生 `Debug.log.1`、`Debug.log.2` …
- 长期运行现场 `log\` 会持续增大,需要人工归档;先看目录大小再决定是否全量扫描

### 1.4 `%logger` 恒为 `Default` 的原因(重要)

`DCS.Infrastructure/Log/DCSLogger.cs`:

```csharp
protected virtual string LoggerName { get; set; } = "Default";
public DcsLogger() { logger = LogManager.GetLogger("NETCoreRepository", LoggerName); }  // 此时是 "Default"

public class DcsLogger<T> : DcsLogger, ILogger<T>
{
    public DcsLogger() : base() { base.LoggerName = typeof(T).Name; }  // 基类构造已解析完 logger,这里改属性无效
}
```

因此:
- 无法靠 logger 名区分模块,**只能看消息文案**
- 唯一的模块维度是"级别分文件" + 消息里的中文前缀(如 `P0:` / `撕膜` / `下料区`)

### 1.5 `AppendMsg` → `Debug.log` 链路

```
Flow/AppService.AppendMsg(msg, isRepeatMsg, level)          // 业务代码
  → IWorkLogApplication.AppendMsg()                          // 发布 WorkLogEvent
    → RunningLogViewModel.AppendMsgCommon()                  // UI 侧消费
        ├─ this.Logger.Debug(message)     → log/yyyy-MM-dd/Debug.log   ★
        └─ LogTextAll.Insert(0, ...)      → 内存列表(上限 200 条,不落库)
```

结论:**`level=Error` 的 `AppendMsg` 也只写进 `Debug.log`,不会进 `Error.log`**。要判断"红色错误",必须在 `Debug.log` 里按文案筛查。

`isRepeatMsg: true` 的消息进 UI 的去重列表(`LogTextRepeatAll`),但落盘并没有真正去重:
`AppendMsgRepeat` 只把本条与**列表第一条**比较,两种消息交替(如 T01 离线 / P01 离线)时比较必然不相等,
于是**每条都写进 `Debug.log`** —— 这是日志被刷爆的主因,分析时必须按"起止时间"看而不是按条数看。

### 1.6 配置可能被现场改坏

`src/DCS.Main/log4net.config`(源码)有 5 个 appender。但 `bin/Release/publish/log4net.config` 只有 4 个(**没有 `FatalLog`**),且 `<root>` 里并列写了 4 个 `<level>`,log4net 只取最后一个(`DEBUG`)。

结果:**这个发布版里 `Fatal` 级别日志被丢弃**(`log/yyyy-MM-dd/Fatal.log` 恒为 0 字节)。排查进程崩溃时不要只依赖 `Fatal.log`,要看 `crash.log` 与 `audit.db` 的 `ApplicationRuntimeAuditEntity`。

分析任何现场问题前,先 `Get-Content <运行目录>\log4net.config` 确认实际配置。

## 2. 运行日志窗口(内存,不持久化)

- 数据源:`IWorkLogApplication` → `WorkLogEvent` → `RunningLogViewModel`
- 两个集合:`LogTextAll`(全量)、`LogTextRepeatAll`(去重),**各上限 200 条**,超出删尾
- 显示格式:`yyyy-MM-dd HH:mm:ss|消息`,Error 红色
- 用途:现场人员看到的画面。让用户描述"最后一条红色日志是什么"是最快的初步定位
- **局限**:重启即丢,翻不到历史;要历史只能用 `Debug.log`

## 3. audit.db(SQLite,FreeSql)

- 路径:`<运行目录>\DB\audit.db`(`AppDomain.SetData("DataDirectory", ...)`)
- 连接串:`Data Source=|DataDirectory|audit.db;Journal Mode=WAL;Version=3;`
- 表名 = 实体类名(`UseAutoSyncStructure(true)` 自动建表);查询默认带软删过滤 `IsDelete = false`
- 无 `sqlite3.exe` 时可用 DB Browser for SQLite 打开;只读查询即可

| 表(实体) | 关键字段 | 分析用途 |
|---|---|---|
| `DeviceTaskDetailEntity` | `HotId, QrCode, PlcDeviceType, MonitorTaskStatus(Inprocess/Completed/NG), NgReason, NgPicPath, StartTime, FinishedTime, TearMode, SerialNumber` | **单张图/单版在各设备上的执行与 NG 原因** |
| `DeviceStatusDetailEntity` | `DeviceID, PlcType, DeviceStatus, Time, OperationNo` | 设备状态变化历史 → "为什么停" |
| `AppOperationAuditEntity` | `OperationDesc, OperationDetail, OperationType, EndTime, Target, TargetId` | 人工操作(手动NG/废版/改参数/维保) |
| `ApplicationRuntimeAuditEntity` | `Detail, Level` | 应用崩溃/未处理异常(由 `crash.log` 转入) |
| `AlarmRecordEntity` | `AlarmCategory, DeviceId, AlarmType, AlarmLevel, AlarmCount, TriggerTime, ClearTime, IsCleared, ProcessDuration` | 统一告警(设备/耗材),`AlarmCount` 是连续 NG 次数 |
| `DeviceMaintainDetailEntity` / `DeviceMaintainOperationEntity` | 维保记录 | 维保是否阻塞流程 |
| `ControlCommandDetailEntity` | RCS 产线指令 | 暂停/停机指令的受理与执行结果 |

保留策略:按 `GlobalConfig.DbRemainDays` 物理删除(见 `CleanDataAppService`)。

## 4. MongoDB(主业务数据)

- 连接串:`<运行目录>\Config\DCSConfig.ini` → `[Setting] DcsConnectString`
  例:`mongodb://<user>:<pwd>@<host>:27017/?authSource=dcs&...`
- 库名:`[Setting] DbName`(默认 `dcs`)
- **集合名 = 实体类名**

| 集合 | 分析用途 |
|---|---|
| `DCSHotInkTaskResultEntity` | **图片维度的进度权威源**:`HotInkTaskID`(HotId)、`PicId`、`QrCode`(=`QRLocation.QRCode`)、`CurrentFlow`(当前工序与时间)、`FormattingFilePath`、`PrintFilePath`、`PreLayoutQRCode` |
| `DCSHotInkTaskEntity` | 任务批次(含 `TaskHotId`、`TaskInfo`、`ReceiveTime`) |
| `PrintTaskEntity` | 打印队列(`QrCode`、`HotIds`、`PrintIndex`、`PrnPath`、`TaskSource`) |
| `CuttingTaskEntity` | 裁切队列(`CuttingInput.QRCode`、`HotIds`、`CuttingOutput.CutPath`) |
| `PressTaskEntity` | 压烫队列(`HotInkTaskID`、`PressPicId`、`PressCount`、`ExecutePressCount`) |
| `TearTaskEntity` | 撕膜队列(`HotInkTaskID`、`TearPicId`、`TaskType`=AGVPreTear/AGVTear、`TearMode`、`TearFlowData`) |
| `FormattingTaskEntity` | 排版队列(`Para.QRCode`、`HotIds`) |
| `StrikeTaskEntity` | 机械手取放料队列 |
| `TodoNgEntitiy` | **NG 待处理**(`NGHotTaskId`、`ExceptionsCode/Info`、`ExceptionsNode`、`RetryCount`、`ExtraParams`),7 天 |
| `TodoAckEntity` | RCS 上报待确认 |

`CurrentFlow` 是 `{ Flow, IsEnd, ... }` 结构,`Flow` 是 `DCSHotInkTaskInnerFlow` 的字符串值,见 `flow-model.md`。

## 5. crash.log(看门狗)

- 路径:`<运行目录>\crash.log`,由 `DCSDeamon` 写入
- 格式:`yyyy-MM-dd HH:mm:ss|Crashed`
- 应用下次启动时 `AuditAppService.TryLogAppCrashInfo()` 逐行转入 `ApplicationRuntimeAuditEntity(Critical)` 并删除文件
- 用途:应用突然消失、日志无异常结尾时,先看这里

## 6. 其它

- `bin/.../app.log`:第三方相机/算法库的数值 dump,**不是本项目日志**,与故障分析无关
- `StoreLogData`(Modbus 遗留):`filename` 从未赋值,`Store()` 直接 return,**不写任何文件**,不要去找它产生的日志
- 飞书通知(`FeishuNotifier`):外部通道,日志里看到"飞书"字样说明有告警已外发
