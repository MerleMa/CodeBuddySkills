# 流程模型与阻塞点清单

分析"卡在哪"必须先把日志里的词映射到流程节点。本文件给出映射关系与每个服务的**所有 `return / 等待` 分支**,用于反查唯一原因。

## 1. 流程服务(Flow Service)一览

所有流程服务继承 `CommonFlowAppService`(`src/DCS.Domain/Application/Impl/Flow/CommonFlowAppService.cs`),
由 `FlowManagerService.Init()` 按 `Enum_UnitType` 创建设备:

| `Enum_UnitType` | 创建的 Flow Service |
|---|---|
| `PrinterUnit`(打印机单元) | `FormattingService`、`PrintService`、`FilmCacheService`、`FlipService`、`V2_CuttingService`、`ShakePowderService`、`StrikerService`、`V2_CorrectionService` |
| `Press`(烫画) | `PressService` |
| `Tear`(撕膜) | `TearService` |

| 服务 | 文件 | `ServiceType` | 主要绑定的 `Enum_PlcDeviceType` | 职责 |
|---|---|---|---|---|
| `FormattingService` | Flow/FormattingService.cs | `FormattingService` | — | 排版 + RIP,产出 prn |
| `PrintService` | Flow/PrintService.cs(3790 行) | `PrintService` | `Print`(打印)、`Flip`、`Print_Observer`、`ShakePowder` | 下发打印任务、打印中监控、暂停/恢复 |
| `ShakePowderService` | Flow/ShakePowderService.cs | `ShakePowderService` | `ShakePowder` | 抖粉机联动 |
| `FilmCacheService` | Flow/FilmCacheService.cs | `FilmCacheService` | `Scanner_TCP`(缓存扫码枪) | 缓存箱计数、堵膜告警 |
| `FlipService` | Flow/FlipService.cs | `FlipService` | `Flip` | 翻面、卡料告警、缓存/纠偏/膜拖地 请求启停 |
| `V2_CuttingService` | Flow/V2_CuttingService.cs | `CuttingService` | `Cutting`、`Flip` | 裁切:等拍照请求 → 识别 QR → 算路径 → 下发 PLC |
| `V2_CorrectionService` | Flow/V2_CorrectionService.cs | `CorrectionService` | `Cutting` 相机 | 下料区识别、跳板/过版处理、位置纠偏 |
| `StrikerService` | Flow/StrikerService.cs(2795 行) | `StrikerService` | `Hand`、相机 | 机械手取裁片到 AGV("贴画") |
| `PressService` | Flow/PressService.cs | `PressService` | `Press` | 压烫(复压) |
| `TearService` | Flow/TearService.cs | `TearService` | `Tear` | 撕膜(预发 + 到位两段) |

任务流转(以正常链路为例):

```
RCS 下发任务
  → FormattingService   排版/RIP        产出 QRCode(版号) + HotIds
  → PrintService        打印 prn        产出打印完成
  → FlipService / FilmCacheService      翻面 + 缓存扫码确认
  → V2_CuttingService   裁切
  → V2_CorrectionService 下料区识别
  → StrikerService      机械手取放 → AGV
  → (RCS 指令)PressService 压烫
  → (RCS 指令)TearService  撕膜
```

跨服务传递实现有两种,**日志表现不同**:

1. 事件驱动:`SendTaskToNextFlow()` → `TaskReceiveEvent` → 目标服务的 `Handle()` → `Receive()`
   匹配条件是 `DeviceId == CurrentUnitDeviceId && DeviceType == ReceiveDeviceType && ServiceType == 同值`。三者任一不符 → **任务静默丢失,日志无任何输出**(重要盲区)。
2. 共享队列:各 AppService 在内存/DB 维护自己的队列,由各自 Tick 主动取。排版→打印、翻面→裁切 属于此类,**看队列长度而不是看事件**。

## 2. 枚举速查

### `Enum_ServiceType`(流程名,日志里不会直接出现)
```
FormattingService, PrintService, ShakePowderService, FlipService, CuttingService,
CorrectionService, StrikerService, PressService, TearService, FilmCacheService
```

### `DCSHotInkTaskFlow`(大流程,值域固定)
```
FormattingTask=100  PrintTask=200  Cache=240  Flip=250  CuttingTask=300
GetPieceLocationTask=500  StrikerService=600  PressTask=700  TearTask=800
```

### `DCSHotInkTaskInnerFlow`(子节点,MongoDB `CurrentFlow.Flow` 的取值)
```
FormattingTask=100  待排版
RipTask=101         RIP
PrintTask=200       待打印
FlipTask=290        翻面
CuttingTask=300     裁切
GetPieceLocationTask=500   识别下料区裁片位置
TakeToChildCacheTask=600   送子缓存区(1.0 遗留)
CorrectionTask=610         纠偏
AlgorithmCacheLocationTask=620  算法算缓存区偏移
TakePieceToAGVTask=660     机械手取裁片到 AGV
PressTask=700       压烫
TearTask=800        撕膜
```

### `HotInkTaskResult`(单个节点的结果)
```
None       未使用/被跳过
Ready      就绪
Started    开始工作
Paused     暂停(等人工或流程自动恢复)
Interrupt  中断 —— 不可自动恢复,必须人工介入,出现即生产停运
Completed  完成
Cancled    取消/NG,无需人工处理
Erro       错误,需要人工处理
```

### `Enum_PrinterStatus`(打印机状态,日志 `打印机状态:{X}` 的取值)
```
Off=-1  Printing  Pause  Clean  Error  Idle  Init  Unknow
```

### `Enum_PlcTaskStatus`(PLC 单任务结果,日志 `撕膜任务{status}` 等)
```
None  Running  Finished  Error  Interrupt  Cancel  Suspend  RunningAndDone
```

### `Enum_MonitorTaskStatus`(audit.db `DeviceTaskDetail.MonitorTaskStatus`)
```
Inprocess  Completed  NG
```

## 3. Tick 门控链(卡住的第一现场)

`CommonFlowAppService.StartAsync()` 用 `PeriodicTimer(WorkMilliseconds)` 起循环,每个 Tick 依次:

```
ServiceForbidden        → Stop() 并退出循环           ← 服务被禁用,日志无输出
InitStatus == false     → continue                   ← 初始化失败,只有启动期一条异常
StepSkip() == true      → continue                   ← 子类跳过(测试模式/维保/队列空)
ActionBeforeMaintain()
MaintainValidate() == false → continue               ← 维保中
ServiceCanUse == false  → continue                   ← 例如 PlcPrint == null
HandleLineCommand() == true → continue               ← 收到产线暂停/停机
ExecuteTask()                                        ← ★真正的业务
finally: OnTickCleanup()
```

`TickLoopAsync` 里 `ExecuteTask()` 抛异常会被 `catch` 成一行 `任务执行异常`(ERROR)后继续下一个 Tick —— **不会停机**,所以"卡住"时 `Error.log` 往往只有一行甚至没有。

`WorkMilliseconds` 默认取 `GlobalConfig.DefaultFlowRollingTimeSpan`(秒),小于 0.1 时按 2000ms。

## 4. 各服务阻塞点清单(按"日志最后停在哪"反查)

### 4.1 通用(所有服务)
| 现象 | 原因 | 日志痕迹 |
|---|---|---|
| 完全无该服务的日志 | 服务未创建:设备未激活/未启用/无 PLC 配置 | 启动期 `DCS无已激活且已配置PLC信息的设备`、`服务已存在，跳过创建` |
| 服务存在但无业务日志 | `InitStatus=false`:初始化抛异常 | 启动期 `PLC配置出错,未找到裁切机配置或裁切机通讯失败` 等 |
| 周期出现 `设备{SN}离线` | PLC/Modbus 未连上 | 见 `message-catalog.md` |
| 什么都不做 | 收到产线暂停/停机 | `流程暂停完成` / `流程停止完成` |
| 什么都不做 | 维保中 | `单元所有设备处于维保状态` |

### 4.2 PrintService(不打印)
`ExecuteTask()` 顺序门控,任一处不通过就 `return`,**大概率没有任何新日志**(除下列重复消息):

1. `FlipOrCacheTriggerPrinter()` 返回 false
   - 触发暂停的条件(任一为真):`StopByCacheOrShakePowder`(缓存/抖粉限位)、`FlipDisconnected`(翻面机离线且未配缓存枪)、`StopByLackHMA`(缺粉)、`StopByCacheLimit`(缓存超限)、`StopByFilmToGroundTrigger`(膜拖地)、`StopByFilmJamAlarm`(堵膜告警)
   - 日志:`打印机暂停成功` / `打印机暂停失败或取消暂停` / `打印机恢复打印失败`
2. `PrinterStatusIsReady()` 返回 false
   - 日志:`打印机状态:{X},CanStartPrint:False{, Error:...}`(**ERROR 级、每 tick 重复**)
   - 打印队列非空时直接 return
3. `PrintClean()`(清洗)
4. 任务分配:`_currentPrintTask == null` → `UpdateToDoTask()`;仍为 null → 等 1s return
5. `AddTaskAndPrint()` 内部拦截(仅 `CanInterceptTask` 的流程任务):
   - 日志:`打印需要维保|等待清洗|无膜|尾版暫停打印，延缓添加任务{qr},{prn}NeedMaintain:..,NeedClean:..,LinePause:..,LineStop:..,LackFilm..,PrinterAlarmLackFilm..`(**DEBUG,含全部标志位,排查第一优先**)
   - 低层原因:`NeedMaintain`、`NeedClean`、`LinePause/LineStop`、`PrinterAlarmLackFilm`(打印机报缺膜)、`CalLackFilm`(膜预警且尾版无余额)
6. 打印机软件侧:`打印机当前状态不满足打印条件，等待中...`、`P1/P2/P3` 前缀

其它关键阻塞: `CanAddTask()` 里 `NeedMaintain && IsRcsFlowTask && 无尾版` → 不加任务(无日志)。

### 4.3 V2_CuttingService(裁切机不进片)
`ExecuteTask()`:

1. `WaitUntilRequest(ActionsAlwaysExecute)` —— 等 PLC 的拍照请求(`PlcCut.RequstCutPhoto()`)
   - 日志:`Cut Waiting RequstCutPhoto Rolling Start` / `... End`(DEBUG,循环期间**每轮都写**)
   - 只有 `requestPhoto == true` **且** `requestId` 变化才继续;`requestId` 不变说明 PLC 侧没给新请求
   - `ActionsAlwaysExecute()` 中 `Maintaining || LinePause() || LineStop()` → 返回 false 退出等待
2. 队列空:`切割区无任务，通知裁切机可走`(然后 `StepInvalidTask`)
3. 拍照识别 QR:`RetryRecgonizeQR()`;失败 → `未识别到二维码，走版；此时裁切内存有如下数据：...`
4. `未找到QRCode:{qr}的裁切任务` → 走版
5. 跳板检测:`由于{qr}裁切区出现跳板，NG:QR:...PicId:...`
6. `StepGetCutPath` 失败 → `{qr}切割路径生成不符合返回数据...` 或 `{qr}裁切路径数量不足{n}条，已执行NG`
7. `StepExecuteCutting` → `发送给PLC的切割数据:{qr}{id},{count}`,然后 `WaitUntilTaskRunningUntilTimeOut` 等 PLC 回报

**"不进片"最常见**:PLC 没发拍照请求(设备侧没料/没触发),或裁切队列空(`切割区无任务`)。

### 4.4 V2_CorrectionService(下料区)
- 日志序号明确:`1.算法识别下料区` → `2.…返回成功` / `3.更新状态` / `4.…识别不一致` / `5.…未查询到识别任务` / `6.…重复识别次数过多，直接走版` / `7.下料区重复识别次数过多，直接走版` / `8.…识别异常，整版NG`
- 拍照:`下料区拍照，第{n}次`、`准备拍照:{picId}`、`等待机械手避障:{camera}{picId}`
- 等待机械手避障不前 → 说明 `StrikerService`/PLC 侧未让步
- 队列:`下料区剩余膜片数量:{n}`,`0` 且无新任务 → 上游(裁切/翻面)没送料

### 4.5 TearService(撕膜不动)
两段式:`AGVPreTear`(预发) → `AGVTear`(到位)。

- 预发:`收到撕膜预发任务：{id}` → `撕膜位移,X:..;Y:..` → 下发 PLC → 轮询 `PreTaskResult`
- 到位:`收到撕膜执行任务：{id}` → `执行撕膜到位任务：{id}` → `WaitUntilTaskRunningUntilTimeOut` → `WaitUntilTaskResponseWithLongWait`
- 阻塞/异常:
  - `撕膜设备{SN}离线`(ERROR)
  - `撕膜参数为空。`
  - `撕膜参数无效，NG:{id},{dis}`
  - `撕膜任务因撕膜设备没有正确接受任务ID,并且重试超时导致NG！`(重试 3 次)
  - `内存中的撕膜任务已经移除，可能已经手动上报或手动NG：{id}`
  - `撕膜任务{status}，可通行：{pass},已执行：{done}`
- 卡在 `WaitUntilTaskResponseWithLongWait` 且之后无日志 → PLC 未给结果,配合 `设备{SN}离线` 判断

### 4.6 PressService(压烫) / StrikerService(贴画)
与 Tear 同构:`收到重复压烫任务`、`执行压烫到位任务`、`压烫任务报错！`/`烫画任务中断！`、`压烫节点上报：{id}`。
Striker:`AGV识别异常，处理任务`、`DCS图片内存异常，NG`、`AGV到位，任务丢失：`、`缓存台中没有该id{picId}的图片`、`取放裁片到已离开的AGV，NG`、`AGV取走裁片，释放图片缓存：`。

### 4.7 FormattingService(不排版)
- `排版暂停：待排版任务超限（{n}）`(重复,`GlobalConfig.FormattingPool`)
- `排版暂停：磁盘空间不足`(ERROR) + `{盘符}盘空间不足，尝试清理...`
- `Rip目录不存在`
- `{fileName}RIP开始`,之后无下文 → RIP 卡死;`RIP超时：{qr},NG处理:{ids}`
- `排版算法计算超时重试5次失败{qr}，执行NG`
- `{item}文件下载未就绪，等待下载结束`

## 5. 产线指令(暂停/停机)

来源:RCS 下发 → `BusService` 解析 → `ILinePauseAppService` / `ILineStopAppService`。

日志链(判"是不是产线指令导致的停"):

```
收到产线暂停指令{json}
单元暂停失败消息上报 ...            (失败分支)
{PlcDeviceType} {id}:{key}流程暂停完成     ← 单设备执行完成
单元全部设备暂停完成，各单元状态改为暂停
因存在冲突指令，单元设备暂停失败，单元成功进入暂停
单元暂停上报返回成功/失败：{json}
```

拒收分支(指令没生效):`待{msg}设备全部不存在，拒收{msg}指令`、`下发的uuid重复，拒收{msg}指令`、`所有设备指令冲突，拒收{msg}指令并上报失败`、`指令内容不合法，拒收{msg}指令`、`单元所有设备处于维保状态，暂停指令直接上报成功`。

各服务收到后:`OnLinePause()`(默认空)/`HandleLineCommand()` 返回 true → 本 Tick 直接跳过。
`GlobalVal.PrintUnitPauseTime` / `PrintUnitStopTime` 记录 RCS 下发的暂停/停机时间,裁切侧据此在 `ShakePowderCauseObsoleteTime` 秒后废版(`{qr}因在抖粉机中超过{n}秒而被废版`)。

## 6. 停印标志位(GlobalVal.Instance)

`src/DCS.Domain/Global/GlobalVal.cs`,PrintService 直接读取:

| 属性 | 含义 | 置位来源 |
|---|---|---|
| `CacheOutOfLimit` | 缓存超限 | 缓存箱计数 |
| `StopByCacheOrShakePowder` | 缓存上限位置或纠偏机下限位置请求停印 | FlipService `缓存检测/纠偏机构请求一次启停动作` |
| `StopByFilmToGroundTrigger` | 膜拖地检测 | FlipService `膜拖地检测请求一次启停动作` |
| `StopByFilmJamAlarm` | 堵膜告警 | FilmCacheService `堵膜告警：积压版数达到 {n} 版仍未在缓存枪被读到` |
| `PrintLackHMA` | 缺粉 | 耗材 |
| `PlannedStop` | 计划停止 | 配置 |

这些标志**改变时不打日志**,只在 `AddTaskAndPrint` 的那条 `打印需要维保|等待清洗|无膜|尾版暫停打印` 里体现(DEBUG)。这是现有日志的主要盲区,补日志建议见 `logging-gaps.md`。
