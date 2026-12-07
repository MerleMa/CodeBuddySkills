# 三大场景排查手册

每个 Playbook 都是可执行决策树。**任一步得出结论就停止,不要继续往下翻**。

---

# Playbook A:流程卡住,不继续

## A0. 先划清边界(必做,30 秒)

确认三件事,拿不到就先去拿:

1. **哪个设备不动了**(打印机 / 裁切机 / 机械手 / 压烫机 / 撕膜机)
2. **卡住前最后一个正常动作是什么**(出了最后一张?还是根本没开始?)
3. **卡住的时间点**(精确到分钟)

从用户描述反推:

| 用户描述 | 实际含义 | 首查 |
|---|---|---|
| "不打印了" | PrintService 未下发 | Playbook C-1 |
| "裁切机不进片/不动" | PLC 没发拍照请求,或队列空 | Playbook C-2 |
| "机械手不动" | 避障等待 / AGV 未到位 | 4.4、4.9 |
| "撕膜不动" | 等 PLC 结果 / 设备离线 | Playbook C-3 |
| "有版但不出货" | 某中间服务整轮未执行 | A2 的第 5 类原因 |
| "界面一直转/无反应" | 可能是进程已死 | 查 `crash.log`、`DCS Started` |

## A1. 建立时间线(必做)

```powershell
# 1) 最后一条业务日志是什么?高频重复的就是"卡点"
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<用户给的 Debug.log>' -Mode distinct -Normalize

# 2) 卡住前后 30 分钟的完整时间线(用户给了多个级别文件就一起传)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<Debug.log>,<Info.log>,<Warn.log>,<Error.log>' `
  -From '<卡住前20分>' -To '<卡住后20分>' -IncludeDetail

# 3) 静默区间(证明"真的不动了")
… -Mode gaps -GapMinutes 3 -Exclude '离线'
```

**判读要点**

- `distinct` 里出现 `设备XX离线` 上万条 → 先解决通讯,其余都是它的下游现象
- `distinct` 里出现 `Cut Waiting RequstCutPhoto Rolling Start` 高频 → 裁切在等 PLC 请求(不是 DCS 的问题)
- `distinct` 里出现 `打印机状态:...,CanStartPrint:False` 高频 → 打印机侧不满足条件
- 某服务**一条日志都没有** → 不是卡住,是根本没运行 → 跳到 A2

## A2. 按"整轮未执行"的 5 类共性原因排除

按这个顺序,命中即止:

### ① 通讯离线
检索:`设备` + `离线`,或 `Modbus连接失败`、`发生断线`
→ PLC/网络断,所有 Tick 在该设备读写处失败。**证据**:离线消息起止时间与停摆时间吻合。

### ② 产线暂停/停机指令
检索:`收到产线`、`流程暂停完成`、`流程停止完成`、`单元全部设备暂停完成`
→ 是 RCS 或人工下发。**证据**:停摆时刻前有对应指令。
→ 注意拒收分支(`拒收{pause}指令`),指令没生效但操作员以为已经暂停/恢复。

### ③ 维保中
检索:`单元所有设备处于维保状态`、`卡片提醒`、`维保`
→ `MaintainValidate()` 返回 false,整轮跳过。**证据**:该服务在此后完全没有业务日志,且 `NeedMaintain && Maintaining` 为真。

### ④ 初始化失败(`InitStatus=false`)
检索:启动期 `PLC配置出错`、`流程加载异常`、`DCS服务初始化失败`
→ 服务对象存在但永远不执行。**特征**:从启动到现在**一条该服务的业务日志都没有**,但设备状态上报里能看到它。

### ⑤ 测试模式(假执行)
检索:`Test Executing`、`转发维保任务通知`
→ `SkipPrint/SkipCutting/SkipTear/SkipPress/SkipStriker` 被打开,流程假装执行 10s。
**特征**:日志有"执行"记录,但设备无动作、无 PLC 通讯记录。

## A3. 按服务查具体阻塞点

见 `flow-model.md` 第 4 章。查表方法:

1. 找到最后一个**属于该服务**的日志
2. 在阻塞点清单里找"该日志之后的下一个门控"
3. 用那一行的判断条件作为结论

例:
```
最后一条: P0:添加打印任务成功！版号:QR123
下一条应有: P16/P18 同步状态 或 P20.1 报错
实际: 无 → 卡在 StartPrint 之后、状态同步之前 → 查 PrinterCanStartPrint / 打印机软件队列
```

## A4. 输出

```
现象: 2026-10-12 15:02 起裁切机不再进片,至 16:40 未恢复
时间线: 15:01:58 翻面结束 QR123 | 15:02:00 Cut Waiting ... Start(此后每 2s 重复) | 无 End
直接原因: V2_CuttingService 阻塞在 WaitUntilRequest,PLC 未发出拍照请求(requestPhoto=false 或 requestId 未变化)
根因: 15:01:30 起 Cut PLC 离线(设备C01离线,持续 98 分钟)
证据: 2026-10-12 15:01:31 设备C01离线 / 15:02:00 Cut Waiting RequstCutPhoto Rolling Start
建议: 检查裁切 PLC 网络与电源;恢复后无需人工干预,服务会自动继续
```

---

# Playbook B:图片/版面进度查询

## B0. 先分清三个 ID(最容易搞错)

| 叫法 | 字段 | 说明 |
|---|---|---|
| **版面号 / 版号 / QRCode** | `QrCode`、`LayoutNo`、`QRCode` | 一整版(一次排版/一次打印的单位),日志里最常见 |
| **图片ID / HotId** | `HotInkTaskID`、`HotIds` | 一张图的唯一 ID,投产时由 RCS 分配 |
| **PicId / 内部序号** | `TearPicId`、`PressPicId`、`PreTaskPicID` | **PLC 通讯用的短整型序号**,会在流程中被重排(`DCSMath.TryGetMaxID`),**不能跨设备追踪** |

用户问"某张图走到哪了"→ 用 HotId;"这个版"→ 用 QRCode。拿不准就问,或用 `-Match` 同时试两者。

## B1. 日志检索

```powershell
# HotId 全链路(跨天的日志要一起传进 -Path)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<Debug.log>' -Match '<HotId>' -IncludeDetail

# QRCode(版号)全链路
… -Match '<QRCode>'
```

要整段时间的总量汇总(排版/打印各阶段版数与张数、哪些版卡在哪一步),直接跑 `-Mode summary`,再对可疑版号回 `-Match '<QR>' -IncludeDetail` 看明细。

日志总量大(>50MB 或多天目录)时,不要直接在原文件上反复 `-Match`:先 `-Mode extract -Match '<HotId 或 QRCode>'`,把该 ID 的所有记录(含堆栈块)抽成几十行的小文件,之后所有查询都在小文件上进行。

按阶段对照日志关键字,重建进度表:

| 阶段 | 该阶段"开始"的日志 | 该阶段"结束"的日志 |
|---|---|---|
| 排版/RIP | `拷贝文件准备RIP操作`、`{file}RIP开始` | `排版成功QRCode:` |
| 打印 | `收到打印任务：{qr},HotIds:` | `P0:` → `P20`/完成同步 / `打印手动废版` |
| 翻面 | `翻面机收到一组二维码信息，翻面开始：{qr}` | `翻面结束：{qr}` |
| 缓存确认 | `打印完成待缓存确认版数 +1` | `缓存枪已确认膜到达` |
| 裁切 | `发送给PLC的切割数据:{qr}` | `收到下料区数据：` |
| 下料区识别 | `1.算法识别下料区` | `3.更新状态，标记裁片结果` |
| 机械手取放 | `AGV取走裁片，释放图片缓存：{id}` | 同上 |
| 压烫 | `执行压烫到位任务{id}` | `压烫节点上报：{id}` |
| 撕膜 | `收到撕膜执行任务：{id}` | `撕膜节点上报：{id}` |

## B2. 权威进度(有数据库时)

日志只有"发生过什么",**当前状态**要看数据:

- **MongoDB `DCSHotInkTaskResultEntity`**(按 `HotInkTaskID` 查):`CurrentFlow.Flow` = 当前工序,`CurrentFlow` 里的时间字段即该阶段时间;`QRLocation.QRCode` = 版号;`PrintFilePath` / `FormattingFilePath` = 产物路径
- **MongoDB 各队列集合**(`PrintTaskEntity` / `CuttingTaskEntity` / `PressTaskEntity` / `TearTaskEntity` / `StrikeTaskEntity`):还在队列里 = 未完成
- **audit.db `DeviceTaskDetailEntity`**(按 `HotId` 或 `QrCode` 查):`MonitorTaskStatus`(Inprocess/Completed/NG)、`NgReason`、`NgPicPath`、`StartTime`、`FinishedTime` —— **回答"这张图在哪台设备 NG 了、为什么"最快的一张表**

`DCSHotInkTaskResultEntity` 的 `CurrentFlow` 为空 → 还没进入任何子流程;有值但时间不前进 → 卡在该节点。

## B3. 判定"卡住"还是"已完成"

- 最后一条日志是 `xx节点上报` / `AGV取走裁片` → 该节点已完成,**卡在下游**
- 最后一条日志是 `收到xx任务` 但无 `xx节点上报` → 卡在本节点
- 全链路都没有该 ID 的日志 → 任务没进 DCS:查 `拒收任务`、`设备状态不符合收任务要求`、`收到{n}个重复任务`

## B4. 输出

```
查询对象: QR123456(含 4 张图)
进度:
  排版  OK    10-12 14:20:31 RIP开始 → 14:22:10 排版成功
  打印  NG    10-12 14:31:02 收到打印任务 → 14:35:47 P20.1 打印过程中发生错误(版号QR123456)
              → 14:35:48 RetryOrFail(Error, PrintFailed)
  后续  无
结论: 停在第 2 步打印,已按 PrintFailed(40201) NG,不会自动继续;需人工重打或换版
```

---

# Playbook C:设备为什么暂停/不工作

## C0. 先把"停"分类(这是唯一正确的起点)

DCS 里"设备停了"有 5 种完全不同的成因,日志特征互不重叠:

| 类型 | 特征日志 | 谁做的决定 |
|---|---|---|
| ① 产线指令暂停/停机 | `收到产线暂停指令` + `流程暂停完成` | RCS / 操作员 |
| ② 停印标志位 | `打印机暂停成功`、`打印需要维保\|等待清洗\|...` | 缓存/抖粉/缺粉/堵膜 等上游 |
| ③ 设备自身报错 | `打印机报错：{err}`、`{X}离线`、PLC 任务 `Error/Interrupt` | 设备 |
| ④ 等上游没料 | `切割区无任务`、`下料区剩余膜片数量:0`、`缓存台中没有该id` | 上游队列空 |
| ⑤ 等人工 | 维保卡片、`NG` 待处理、`ExecutePressCount` 等 | 需要人 |

## C1. 打印机不打印(最高频)

按顺序查,**每步只看一条日志**:

1. **`打印机状态:{X},CanStartPrint:False`** → 打印机侧不满足条件
   `X` 含义:`Off`离线 / `Pause`暂停 / `Clean`清洗中 / `Error`错误 / `Init`初始化 / `Unknow`未知。
   - `Pause` → 查上一步是否 `打印机暂停成功`(标志位)或操作员手按
   - `Error` → 同一行后面有 `Error:{err}`;若 `ErrorInfo` 为空则 `打印机报错但没有给异常信息`
   - `Off`/`Unknow` → 打印机软件未连上(`打印机离线`)
2. **`打印需要维保|等待清洗|无膜|尾版暫停打印`**(DEBUG) → 这一行把 5 个标志位全列出来了,**直接读**:
   `NeedMaintain` / `NeedClean` / `LinePause` / `LineStop` / `LackFilm` / `PrinterAlarmLackFilm`
3. **`打印机暂停成功`** 且之后没 `打印机恢复打印失败` → 是标志位②驱动,去查置位源:

| 标志位 | 置位源日志 |
|---|---|
| `StopByCacheOrShakePowder` | `缓存检测请求一次启停动作：True` / `纠偏机构请求一次启停动作：True` |
| `StopByFilmToGroundTrigger` | `膜拖地检测请求一次启停动作：True` |
| `StopByFilmJamAlarm` | `堵膜告警：积压版数达到 {n} 版仍未在缓存枪被读到` |
| `StopByCacheLimit` | 缓存箱计数超限(无直接日志,看 `打印完成待缓存确认版数 +1` 的累计值) |
| `PrintLackHMA` | 缺粉耗材告警 |
| `FlipDisconnected` | `设备{翻面机SN}离线`(且未配 `Scanner_TCP` 缓存枪) |

4. **没有任何上述日志** → 队列里没任务:`UpdateToDoTask()` 未找到 → 查上游是否 `排版成功`、`收到打印任务`
5. **`P2`/`P3` 反复出现** → 打印机软件侧受理失败,查打印机软件本身与 prn 文件是否存在(`CheckPrnExist`)
6. **`打印机离线`** → 打印机 TCP 通道断

典型结论串:
```
15:02:11 打印机暂停成功
15:02:12 缓存检测请求一次启停动作：True
→ 缓存箱满/纠偏机下限,PrintService 主动暂停;缓存清空后自动恢复,无需人工
```

## C2. 裁切机不进片

1. `Cut Waiting RequstCutPhoto Rolling Start` 之后没有 `End`(或高频重复) → **在等 PLC 拍照请求**
   - 说明物料没到位/PLC 未触发,属设备侧;DCS 无动作
2. `切割区无任务，通知裁切机可走` → 队列空:**上游(翻面/打印)没送料**,不是裁切的问题
3. `未识别到二维码，走版` → 相机/识别问题,查 `{Name}Camera打开:False`
4. `未找到QRCode:{qr}的裁切任务` → 翻面送来的 QR 与队列不一致,查 `翻面结束：{qr}` 与 `收到下料区数据`
5. `由于{qr}裁切区出现跳板` → 队列中有更早的版未裁,系统主动 NG 前序
6. 有 `发送给PLC的切割数据` 但无后续 → 等 PLC 回报,查 `设备{SN}离线`、PLC 任务状态
7. 收到产线暂停 → `流程暂停完成`(查 C0 类型①)

## C3. 撕膜机不动

1. `撕膜设备{SN}离线` → 通讯
2. `收到撕膜执行任务` 有,但无 `执行撕膜到位任务` → 卡在 `ServiceIdle()`:PLC `CanPass` 不为真 → 设备在等可通行
3. `撕膜任务因撕膜设备没有正确接受任务ID,并且重试超时导致NG！` → PLC 未接受任务 ID(设备状态非 `Auto_Running`)
4. `撕膜参数为空。` → 上游未给 `TearFlowData`
5. 有 `撕膜位移,...` 后长时间无 `撕膜节点上报` → 卡在 `WaitUntilTaskResponseWithLongWait`,等 PLC 结果,或 `PassStatus != 1`
6. `内存中的撕膜任务已经移除` → 内存与 PLC 不一致,任务被人工处理过

## C4. 压烫机 / 机械手

- 压烫:`执行压烫到位任务` 后无 `压烫节点上报` → 等 PLC;`压烫任务中断，可通行:{pass},已执行:{done},膜翘曲:{v}` 一行给全归因(`膜翘曲` 为真 → 膜起皱,设备拒绝执行)
- 机械手:`等待机械手避障:{camera}{picId}` 高频 → 机械手不让位,卡在下料区识别;`AGV到位，任务丢失` → RCS 与本地队列不一致

## C5. 通用兜底

按此顺序,命中即止:

1. `设备{SN}离线` → 通讯
2. `收到产线暂停/停机指令` → 产线指令
3. 维保相关 → 等人工
4. `CanStartPrint:False` / 设备状态非自动 → 设备侧
5. 队列空类消息 → 上游没料
6. 都没有 → 回到 Playbook A

---

# 根因对照表(症状 → 关键字 → 处置)

| 症状 | 关键检索词 | 常见根因 | 处置 |
|---|---|---|---|
| 全线不动,日志刷屏 | `离线` | 某 PLC/网线断 | 恢复网络;DCS 自动重连续跑 |
| 打印机反复暂停/恢复 | `打印机暂停成功` + `请求一次启停动作` | 缓存满 / 纠偏下限 / 堵膜 | 清缓存箱、检查断膜 |
| 打印机长时间 `Pause` | `CanStartPrint:False` | 操作员手按暂停 / 标志位未复位 | 界面点继续;检查标志位置位源 |
| 打印任务加不进 | `P2:`、`P3:` | 打印机软件异常 / prn 缺失 / 队列满 | 查打印机软件、`PrintListRemainPrnCount` |
| 排版不动 | `排版暂停` | 待排版超限 / 磁盘不足 | 清 `RipDir` 磁盘 |
| 整版被 NG | `跳板` | 前序版未裁/未识别 | 查被 NG 的 QR 卡在哪 |
| 有日志无动作 | `Test Executing` | 测试开关未关 | 关闭 `Skip*` 开关 |
| 某服务彻底没日志 | 启动期 `PLC配置出错` | 初始化异常 | 修配置后重启 |
| 任务凭空消失 | 无 | `ReceiveDeviceType`/`ServiceType` 不匹配 | 见 `flow-model.md` 第 1 章第 2 点 |
| 进程消失、日志断尾 | 无 | 崩溃 | 查 `crash.log` + `audit.db` `ApplicationRuntimeAuditEntity` |
