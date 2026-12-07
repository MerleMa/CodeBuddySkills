---
name: dcs-log-analysis
description: 分析 DCS(HotInk)热烫/烫金产线导出的 log4net 日志文件,用于追踪任务流程与定位故障。当用户提供日志文件(Debug.log / Info.log / Error.log / Warn.log / Fatal.log 或整个日期目录)并询问"流程卡住不继续""某张图片(HotId)或某个版面(QRCode)走到哪一步""设备为什么暂停/不打印/不进片"时使用。Also use when the user pastes or attaches DCS log files and asks to trace a stuck task or explain why a unit stopped producing.
---

# DCS 日志分析(流程追踪与故障定位)

## 用途

把用户给出的 log4net 文本日志还原成"某张图/某个版此刻停在哪一步、为什么停"的结论。
核心方法:**先定位时间窗 → 再按模块建立时间线 → 用"阻塞点清单"反查唯一原因 → 输出带证据行的结论**。

## 输入约定(优先于一切)

**用户会直接给出日志文件的路径或把文件内容贴进来,不要自己去磁盘上找日志目录。**

1. **只读用户给的文件。** 禁止遍历磁盘、禁止猜安装目录、禁止用 `-Date latest` 之类的方式自动挑目录。
   用户没说文件在哪时,直接问:"请提供日志文件路径,或把文件拖进来"。
2. **支持三种给法**,`-Path` 都能接:
   - 单个文件:`D:\Users\xx\Desktop\Debug.log`(最常见:现场只导出了一个文件)
   - 多个文件:`-Path 'a\Debug.log','a\Error.log'` 或通配 `'a\*.log'`
   - 整个日期目录:`-Path 'a\2026-07-13'`(脚本自动取其中的 `*.log` / `*.log.N`)
3. **文件名可能被改过。** 级别优先取多行块内的 `[日志级别]`;单行文件按文件名推断(Debug/Info/Warn/Error/Fatal),推断不出时记为 `LOG`,此时"级别"字段不可信,只能靠消息文案判断。
4. **只给一个 `Debug.log` 也能干活。** `Debug.log` 承载全部业务轨迹(`AppendMsg` 全落这里),A/B/C 三个场景都能做;
   若同时没有 `Error.log`/`Warn.log`,要在结论里注明"无异常栈可核对",不要臆造异常。
5. `audit.db` / MongoDB / `crash.log` 属于**额外证据**,只有在用户主动提供时才用(见 `references/log-sources.md` 第 3~5 节)。

## 开始前必须知道的 4 个事实

1. **`Debug.log` 才是业务轨迹主日志**。流程内所有 `AppendMsg()` 都会转发为 `Logger.Debug()`,因此"收到打印任务/撕膜节点上报/打印机暂停成功"这类关键业务事件全部只出现在 `Debug.log`。
   `Error.log`/`Warn.log`/`Fatal.log` 是 `=====` 分隔的多行块,`Info.log`/`Debug.log` 是单行。
2. **`%logger`(即 `[类名]` 字段)恒为 `Default`**,无法靠它定位类。唯一例外是启动那几行 `UnhandledLogger`。判断来源只能看消息文案和 `[详情]` 堆栈。
3. **`AppendMsg(level: Error)` 也只写进 `Debug.log`**,不会进 `Error.log`。要找"红色错误",必须在 `Debug.log` 里按文案筛查。
4. **日志不自动清理**(`maxSizeRollBackups=-1`)。现场 `Fatal.log.1~9` 可能是十几个 200MB 的文件,`-Max` 会截断;
   看到脚本输出里的 `# WARNING: -Max ... reached` 就必须用 `-From/-To` 收窄窗口重扫,否则结论可能漏。

## 分析流程

### 第 1 步:锁定时间窗与证据范围

向用户确认(或从描述中推断)三要素中的至少两个:**时间点**、**版面号 QRCode / 图片 ID HotId**、**设备或单元**。
缺时间点时,先跑一次去重排行,找出最后一条业务活动,把窗口缩小到"停摆前后 30 分钟"。

```powershell
# 高频重复消息排行:一眼看出卡在哪句日志上,同时暴露刷屏噪声
powershell -NoProfile -ExecutionPolicy Bypass -File `
  <skill>\scripts\Scan-DcsLog.ps1 -Path '<用户给的 Debug.log>' -Mode distinct -Normalize
```

### 第 2 步:建立时间线

```powershell
cd <skill>

# 单条任务/版面的全链路轨迹
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<用户给的日志文件>' -Match '<QRCode 或 HotId>' -IncludeDetail

# 按模块分组的时间线(用内置关键字组)
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<用户给的 Debug.log>' -MatchFile .\assets\keyword-groups.txt `
  -From '2026-07-13 14:30' -To '2026-07-13 15:10'
```

### 第 3 步:判定"卡住"还是"报错"

- `-Mode gaps` 找静默区间:某模块/某关键字超过 N 分钟没有任何记录,就是停摆点(注意先排除"每 tick 重复"的噪声消息)。
- 有 `Error.log` / `Warn.log` 时,看同一时间窗的异常堆栈;没有就说明这一点。
- 对照 `references/flow-model.md` 的**阻塞点清单**,逐个排除 —— 绝大多数"卡住"是某处 `return` 而非异常。

### 第 4 步:套用场景手册

| 场景 | 手册 |
|------|------|
| 流程卡住不继续 | `references/playbooks.md` → Playbook A |
| 查某张图/某版面走到哪一步 | `references/playbooks.md` → Playbook B |
| 设备为什么暂停/不打印/不进片 | `references/playbooks.md` → Playbook C |

### 第 5 步:输出结论

按 `assets/report-template.md` 输出:**现象 / 时间线 / 直接原因 / 根因 / 证据行 / 建议动作**。结论必须能对应到具体日志行(带时间戳),不能只给推测。

## 工具

| 脚本 | 用途 |
|------|------|
| `scripts/Scan-DcsLog.ps1` | 日志统一解析与检索。六种模式 `timeline` / `gaps` / `stats` / `distinct` / `summary` / `extract`;`-Match` 子串过滤;`-MatchFile` 关键字分组;`-Exclude` 排噪;`-Normalize` 把数字归一化 |
| `assets/keyword-groups.txt` | 预置关键字组(stall/print/cutting/tear/press/line-command/...),可直接 `-MatchFile` 使用,也可复制后裁剪 |

脚本只依赖 PowerShell 5.1(Windows 自带),不需要 Python、sqlite3、mongosh。
脚本文件以 **UTF-8 with BOM** 保存:Windows PowerShell 5.1 对无 BOM 的中文注释会按 GBK 解码并吞掉换行,导致语法错乱。修改脚本后请保持 BOM。

> 若运行环境没有 PowerShell:把脚本的 `-Path` 换成文本检索即可完成 `timeline`(按 `^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3}` 过滤);
> 但 `gaps`/`distinct`/`stats` 需要自己聚合,优先想办法跑脚本,结论更可靠。

```text
-Path <文件|目录|通配符,必填>   用户给的日志文件;多个用逗号或重复传参
-Match '子串'                    -MatchFile <UTF-8 关键字文件>
-From 'yyyy-MM-dd HH:mm'         -To 'yyyy-MM-dd HH:mm'
-Exclude '排噪子串'
-Mode timeline / gaps / stats / distinct / summary / levels(可逗号组合,见"输出纪律")
-Mode extract                    大日志先按关键字抽成小文件(见"大日志先 extract"),必须单独使用
-ContextLines 0                  extract 时额外保留命中记录前后各 N 条记录

-Timezone 'PST' / '洛杉矶' / '-07:00'   # 日志时区,涉及日期时先向用户确认,见"时区规则"

-Mode 支持逗号组合,一次调用输出多段:如 -Mode 'levels,summary,distinct,gaps'
  其中 levels = 各文件各级别的条数(判断日志完整性的第一步)
-GapMinutes 5                    -Max 20000
-DefaultLevel LOG                文件名不含级别时的兜底级别
-IncludeDetail                   -Normalize        -OutFile result.txt
```

> `-Max` 是**每个文件**的读取上限。`# WARNING: -Max ... reached` 出现时,结论不完整,必须收窄窗口重扫。

### 大日志先 extract(最有效的提速手段)

**日志总量超过约 50MB(或多天目录)、且用户已给出具体 QRCode / HotId / 关键词时,不要直接在原文件上反复查,先把相关记录抽成一个小文件。**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<用户给的目录或大文件>' -Mode extract -Match 'QR12345678' `
  -OutFile '<工作目录>\qr12345678.log' -ContextLines 2
```

- 原生编译实现,单遍扫描约 **200 MB/s**。实测 14 个文件、1852 MB、2500 万行:**extract 9.5 秒**,而原解析路径同一任务 **78 秒**;之后每次查询 0.3 秒
- 按**记录边界**切分(`=====` 块 / 时间戳行),命中的整块(含多行堆栈)原样复制,不会切碎异常栈
- 输出为带 BOM 的 UTF-8,可直接 `Get-Content`/记事本查看,也可继续用 `-Path` 交给本脚本
- 首行给出 `records=` 与 `size: X MB -> Y KB`。命中率接近 100% 说明关键词太宽,换更精确的版号/图片 ID
- 小文件可**复用**:同一个 ID 的排版、下发、打印、异常四类问题都在这份文件上问,不必重复扫描原始日志
- 日志会追加:跨天或日志更新后重新 extract,不要拿过期的小文件下结论
- `-ContextLines 2` 额外保留命中记录前后各 2 条,用于回答"卡住前后发生了什么";只定位单个事件时用默认 0
- `-Exclude` 在 extract 中作用于**整条记录**(任一含该词则不抽取),比查询时更激进,谨慎使用

### 输出纪律(控制分析耗时,必须遵守)

**分析慢的根源是把大段日志灌进上下文,不是读文件慢**。纪律如下:

1. **禁止无过滤的全量 `timeline`**,也**不要为总览发起多次工具调用**。日志总量大(>50MB 或多天目录)且已有关键字时,**先 `-Mode extract` 抽小文件再查**(见上节),这一步的收益最大。总览用**一次组合调用**拿齐(每次工具调用都是一轮 LLM 思考,轮次是最大的耗时来源):
   - 首选 `-Mode 'levels,summary,distinct,gaps' -Normalize`:日志完整性 + 产量/阶段 + 消息排行 + 静默区间,一段输出全有
   - 之后只对可疑点做**第二次**窄窗调用:`-From/-To + -Match '<关键词或版号>' -Mode timeline`
   - "交叉对比"(按版号/时间关联各阶段)由脚本在内部完成并输出汇总,不要让 agent 读多份数据自己拼
2. `timeline` 会自动把**连续重复消息折叠**成一行并标注 `[xN, last at HH:mm:ss]`(如 3 万条"设备离线"只占一行),不要担心丢信息,需要原始节奏时用 `-Exclude` 反向排除噪声。
3. 输出超过 `-OutputLines`(默认 600 行)会被截断并提示;看到 `# OUTPUT TRUNCATED` 时**不要重跑全量**,改用更窄的过滤条件,或 `-OutFile result.txt` 落盘后按需分段读取。
4. `-Match`/`-Exclude` 在**读取期**就生效(不匹配的行不解析),大文件上先加过滤再跑,速度差一个数量级。
5. 每次只回答用户问的那个问题,不要"顺便"导出全量时间线。

### 时区规则(必须遵守)

**日志时间戳是产线本机的本地时间,不一定是分析机的时区**(例如产线在美国洛杉矶,日志为洛杉矶时间,且夏季为 PDT、冬季为 PST)。因此:

1. **凡涉及日期/时间的输出,先向用户确认日志时区**,再决定是否换算。典型场景:`-From/-To` 过滤、按日期选文件、跨天 `summary` 统计、时间线上"几点几分发生了什么"的判读。日志文本本身**不含时区信息**,不要假设。
2. 用户指定后用 `-Timezone` 传入,支持三种写法:
   - 别名:`PST` / `LA` / `洛杉矶` / `CST` / `北京时间` / `UTC`(夏令时自动处理)
   - Windows 时区 id:`Pacific Standard Time` / `China Standard Time`
   - 固定偏移:`-07:00` / `+08:00`
3. 指定后脚本把所有时间换算成**运行脚本的机器的本地时间**再显示和过滤,输出末尾会标注 `# timezone: ...`;未指定时输出 `# timezone: NOT specified`,此时**报告里必须注明"时间为日志原始时间,时区未知"**,并且不要与用户的北京时间对话做绝对换算。
4. 用户拒绝或无法提供时区时,不要猜。给出结论时保留原始时间,并在报告的"数据可信度"一节标注该限制。

用户问"今天打了多少张""哪些版排版了/排版完成/打印完成"时用:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Scan-DcsLog.ps1 `
  -Path '<用户给的 Debug.log>' -Mode summary
```

输出两部分:总量指标(排版成功/失败版数、打印下发版数与张数、打印完成版数与张数、进行中、失败、手动废版、非流程打印)+ 按版号明细(排版状态、打印状态、张数、起止时间)。

统计口径(源自源码文案,全角/半角标点均兼容):
`排版成功QRCode:{qr},HotinkTaskID:{ids}` → 排版完成;`收到打印任务：{qr},HotIds:{ids}` → 打印下发;
`P8：打印完成！版号：{qr},HotIds:{ids}` → 打印完成;`P20.x/P2/P3/P12` → 打印失败;`打印手动废版` → 废版;
**张数 = HotIds 个数**。RIP 开始与版号无稳定映射,只计次。
注意:跨天统计要把多天的 `Debug.log` 一起传进 `-Path`;只统计日志里出现过的事件,口径与 audit.db/Mongo 可能有差异,重要数字建议用 Playbook B2 的数据库交叉核对。

## 参考资料

| 文件 | 内容 |
|------|------|
| `references/log-sources.md` | 日志格式与字段、`AppendMsg` 落盘链路、`audit.db`/Mongo 可选证据源、各类坑 |
| `references/flow-model.md` | 流程模型:服务枚举、任务流程节点、任务状态、流转机制、Tick 门控、阻塞点清单 |
| `references/message-catalog.md` | 关键日志消息字典(按模块),含原文关键字与含义、下一步动作 |
| `references/playbooks.md` | 三个场景的完整排查决策树 + 常见根因对照表 |
| `references/logging-gaps.md` | 现有日志的 7 个盲区,以及建议补充的日志(含可直接套用的补丁片段与落地优先级) |

## 分析纪律

- **不要只看 `Error.log`**。绝大多数卡住不报异常,`Error.log` 是空的。
- **区分"重复消息"与"新事件"**。`设备XXX离线`、`打印机状态:...,CanStartPrint:False` 是每 tick 重复写的,一次停摆能刷上万条(实测某天 `Debug.log` 的 98.6% 都是这类);它们出现的**起止时间**才是信息,条数不是。
- **先 `-Mode distinct -Normalize` 再读时间线**。不先看清噪声,时间线会被淹掉。
- **一次只回答一个问题**。先说"停在哪一步",再说"为什么",不要在一次输出里堆所有日志。
- **不确定时明确说不确定**,并给出下一步可采集的证据(例如让现场再导出 `Error.log`、打开"运行日志"窗口截屏)。
