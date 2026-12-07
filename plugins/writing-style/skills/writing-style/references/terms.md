# 术语替换总表

> 用途：所有文字产出统一使用"术语"列的写法；"旧说法（禁用）"列禁止使用。用词拿不准时查本表。
> 分工：本表管"该用哪个词"；AI 味自查（商业黑话、空心副词、升华叙事、模糊归因、句式模板、白名单、阈值）见 `ai-flavor.md`。两处重叠的条目，替换建议以 `ai-flavor.md` 为准。
> 判定原则：不逐词机械禁用——旧说法出现即改写；单次出现通常没问题，反复出现、脱离事实、句子空转才处理。
> 来源：项目实践整理 + 互联网黑话词表对照筛选（`justjavac/ali-words`，仅对照不收录词表本身）+ ASD-STE100 简化技术英语（英文部分）。

## 一、中文术语替换（151 条）

表格说明：术语 = 统一写法（中英对照 + 定义）；"旧说法"列禁止使用。

| 术语 | 英文 | 定义 | 旧说法（禁用） |
|---|---|---|---|
| 单一数据源 | Single Source of Truth | 同一份数据只由一个组件维护，其他位置均从它派生 | 权威源、单一事实源 |
| 派生 | Derive | 不直接写入，从数据源计算出展示或状态数据 | —（保留） |
| 唯一写入者 | Single Writer | 某类数据只有一个组件有权写入，避免多个写入者竞争 | 单写入者 |
| 幂等 / 幂等键 | Idempotent / Idempotency Key | 相同输入重复执行结果不变；幂等键 = 判定"是不是同一条"的字段组合（本项目告警为 4 字段复合键） | —（"四元组"按此理解） |
| 增量同步 | Incremental Sync | 只对变化部分做增删改，而非全量重建 | 差量同步 |
| 快照 | Snapshot | 某一时刻的完整状态副本，用于对比差异或恢复 | —（保留） |
| 集中定义 | Define Once | 同一信息全项目只定义一处（常量/枚举标注），各调用点只引用 | 单点定义、收口 |
| 一致 / 不一致 | Consistent / Inconsistent | 两处数据或代码语义相同 / 不同 | 漂移、对齐 |
| 对照 / 核对 | Cross-check | 逐项比对确认等价 | 对账、对一下 |
| 回滚 | Revert | 撤销已提交的变更，恢复到此前版本 | 回撤 |
| 临时修复 / 根本性修复 | Hotfix / Root Fix | 快速缓解问题的修改 / 消除问题根因的修改 | 止血、根治 |
| 技术债 | Technical Debt | 已知但暂未偿还的代码质量问题 | 尾巴、历史包袱 |
| 残留项 | Orphaned / Leftover Item | 源已消失但未被清理的数据项 | 孤儿项、幽灵项 |
| 重复代码 | Boilerplate | 多处重复的模板式代码 | 样板 |
| 手工填写 | Hand-written | 由人逐字段编写（与框架/扩展自动生成相对） | 手填 |
| 猜测 | Guess | 缺乏依据的判断 | 臆测 |
| 合并 / 统一 / 更新 | Unify / Update | 多处实现合并为一处 / 行为统一 / 数据刷新为最新 | 收敛 |
| 明确声明 | Declare Explicitly | 把隐含约定写成文字 | 显式声明 |
| 删除 / 移除 | Remove | 去掉不需要的代码或数据 | 拆除 |
| 实施 | Implement / Roll out | 把方案变成实际代码或上线 | 落地 |
| 梳理 | Review / Inventory | 全面检查并整理现状 | 盘点 |
| 从数据源重新读取 | Re-read from source | 不缓存中间状态，每次从数据源取最新值 | 回源 |
| 禁止静默失败 | Fail-loud | 失败必须留下可观测痕迹（日志/告警），不允许无声忽略 | 反脆弱、防静默失败 |
| 扩展点 / 预留参数 | Extension Point | 为将来变化预留的可插入位置或参数 | 口子 |
| 自动清除 | Auto-clear | 条件恢复后由程序自动移除告警或卡片项 | 自愈 |
| 主流程 | Main Path | 核心业务链路（与辅助逻辑相对） | 主链路 |
| 卡片同步 / 卡片同步器 | Card Synchronizer | 把告警数据源状态同步到维保卡片的机制/组件（本设计 `AlarmCardSynchronizer`） | 投影、投影器 |
| 减小报文体积 | Trim Payload | 通过去重等手段减小上报数据量 | 报文瘦身 |
| 保底措施 / 降级处理 | Fallback / Degradation | 主路径不可用时的备用处理 | 兜底 |
| 关联 / 引用 / 接入 | Associate / Reference / Integrate | 两处逻辑或配置之间的对应关系；引用某个定义；接入某个机制 | 挂钩 |
| 保存为文件 | Save to file | 把产物写入文件（与"只在聊天输出"相对） | 落盘 |
| 迁移 / 接管 | Migration / Takeover | 把手工代码分批换成框架机制（按服务推进） | 收编 |
| 暴露 | Expose | 同类缺陷在多个位置显现出来 | 显影 |
| 清单 / 总表 | List / Summary Table | 全部对象的登记列表 | 台账 |
| 同一数据源、同一粒度 | Same Source & Granularity | 卡片与告警一一对应（同一来源、同一划分粒度） | 同源同粒度、同源 |
| 无消费者的输入信号 / 未使用的枚举值 | Unconsumed Signal / Unused Enum | 读入后没有任何代码使用 | 死信号、死枚举 |
| 日志去重 | Log Dedup | 同类日志只输出一次 | 防刷 |
| 捕获并忽略异常 | Catch and Ignore | 异常不向上抛出，仅记录后忽略 | 自吞 |
| 结构性缺陷 | Structural Defect | 代码结构层面的问题 | 结构性缺口 |
| 人工确认 | Manual Confirmation | 由人触发的确认动作（UI 入口） | 反向确认 |
| 仅卡片 / 有告警记录 | Card-only / Record-backed | 无告警记录的纯卡片项 / 由告警记录派生的卡片项（正文用中文；代码标识符保留英文） | card-only、record-backed（正文） |
| 派生状态位 | Derived State Flag | 由告警派生出的停机状态位 | 派生位 |
| 调用路径 | Call Path | 调用经过的代码路径 | 链路（单指调用链时） |
| 最终形态 | Final State | 演进目标的最终形态 | 终局 |
| 多处写入 | Multi-write | 多处代码同时写同一处状态 | 双写、多写 |
| 静默返回 | Silent Return | 未命中时不写日志直接返回 | 静默 return |
| 事实性表述 | Factual Wording | 写明机制与数量，不用绝对化修饰 | 彻底、完全、天然、零（作修饰语时） |
| 设备类告警 / 耗材类告警 | Device / Consumable Alarm | 告警两大类（AlarmCategory=Device/Consumable） | — |
| warnCode | Warn Code | PLC 原始告警码（Flip/Cut/Hand/Press/Tear，资源 191 条） | — |
| 卡片（告警卡片项） | Alarm Card Item | 单元监控设备卡片上的告警/预警条目（MaintainInfoModel） | — |
| 同步 | Synchronization | 从单一数据源（活跃告警集合）派生卡片与停机状态的过程 | 投影 |
| 协调 / 串联 | Coordinate / Link up | 让各方一起协作推进 | 拉通 |
| 参照 / 比较 | Benchmark / Reference | 向某个标准或对象看齐 | 对标 |
| 总结回顾 | Retrospective / Review | 事后的系统性总结 | 复盘 |
| 切入点 | Entry Point | 入手的地方 | 抓手 |
| 基本原理 / 根本原因 | Underlying Principle / Root Cause | 问题背后的道理或最底层原因 | 底层逻辑、根因 |
| 详细程度 / 粒度 | Granularity | 划分的粗细程度 | 颗粒度 |
| 具体问题 | Specific Problem | 突出的难题 | 痛点 |
| 认知 / 印象 | Perception | 人脑中的印象 | 心智 |
| 积累 / 总结留存 | Accumulate / Document | 把经验保留下来 | 沉淀 |
| 一套做法 | Practice / Approach | 成体系的做法 | 方法论 |
| 完整流程 | Closed Loop | 有始有终的流程 | 闭环 |
| 支持 / 提供资源 | Enable / Support | 给支持、给工具 | 赋能 |
| 提高效率 | Improve Efficiency | — | 提效 |
| 降低成本、提高效率 | — | — | 降本增效 |
| 核心优势 | Core Advantage | 别人学不来的优势 | 护城河 |
| 领域 / 方向 | Domain | 行业方向 | 赛道 |
| 机会 / 热门方向 | Opportunity | — | 风口 |
| 做法 / 策略 | Approach / Strategy | 具体怎么做 | 打法 |
| 核心目标 | Key Objective | 最核心的目标 | 北极星指标 |
| 良性循环 | Virtuous Cycle | 自我强化的循环 | 飞轮 |
| 加快 / 提速 | Speed up | 催进度、提速 | 提拉 |
| 从…到…的完整流程 | End-to-end | — | 端到端 |
| 可行方案 / 经过验证的做法 | Proven Practice | — | 最佳实践 |
| 连接 / 集成 | Connect / Integrate | 让两处系统互通 | 打通 |
| （删除，不承载信息） | — | 空洞的领先宣称 | 业界领先、全球领先 |
| 通知 / 说明 | Notify / Explain | 把情况告诉相关人 | 同步（作沟通动词时） |
| 迫使 / 反向推动 | Force | 因外部压力不得不做 | 倒逼 |
| 支持 / 认可 | Endorse | 公开表示支持 | 背书 |
| 增强 / 支持 | Enhance | 加上额外支持 | 加持 |
| 深入分析 | Insight | 看清现象背后的原因 | 洞察 |
| 障碍 / 难点 | Blocker | 流程中被卡住的地方 | 卡点 |
| 接触 / 通知到 | Reach | 把消息传递给目标对象 | 触达 |
| 保持使用 | Retention | 用户持续使用 | 留存 |
| 获取客户 | Acquire Customer | 拉到新客户 | 获客 |
| 上限 | Ceiling | 能达到的最高值 | 天花板 |
| 走通完整流程 | Run Through | 全流程验证可行 | 跑通 |
| 从零开始 | Cold Start | 没有存量基础时开始 | 冷启动 |
| 成套措施 | Package of Measures | 配套使用的多个措施 | 组合拳 |
| 突破困境 | Breakthrough | 从困局中找到出路 | 破局 |
| 集中解决难点 | Tackle Hard Problems | 投入资源解决关键难题 | 攻坚 |
| 加强 / 加固 | Reinforce | 把基础做扎实 | 夯实 |
| 补充缺位 | Fill the Gap | 补上缺失的职能或位置 | 补位 |
| 统一到同一水平 | Level | 把各处状态拉到一致 | 拉齐水位 |
| 主动与上级沟通 | Manage Up | 主动沟通上级、管理其预期 | 向上管理 |
| 整体规划 | Top-level Design | 从全局出发的设计 | 顶层设计 |
| 直观感受 | User Perception | 直接的感受反馈 | 体感 |
| 反馈支持 | Feed Back | 把成果用于支持来源环节 | 反哺 |
| 提供 / 给出 | Provide | 把某物交给对方 | 给到 |
| 集中于 | Focus on | 把注意力放在一处 | 聚焦 |
| 重新设计 | Redesign | 从根本改掉原有设计 | 重塑 |
| 建设 / 开发 | Build | 从零做出系统或产品 | 打造 |
| 支持 / 帮助 | Support | 给帮助、给力量 | 助力 |
| 细化完善 | Refine | 对细节反复改进 | 打磨 |
| 突破 | Break Through | 越过关键界限 | 击穿 |
| 集中讨论 | Brainstorm | 多人一起提出想法 | 脑暴 |
| 触发点 | Trigger Point | 引发变化的关键点 | 引爆点 |
| 小批量快速推进 | Iterate in Small Steps | 每步做小、快速验证 | 小步快跑 |
| 以结果为准 | Result-oriented | 按结果评价，不按过程 | 结果导向 |
| 主力产品 | Flagship Product | 最重要的主打产品 | 拳头产品 |
| 门槛 / 障碍 | Barrier | 进入或推进的阻碍 | 壁垒 |
| 新手 | Beginner | 刚接触的人 | 小白 |
| 评审 | Review | 把方案逐段看过确认 | 过一下 |
| 讨论 | Discuss | 一起交换意见 | 碰一下 |
| 体现 | Show | 表现出来 | 彰显 |
| 给 / 让 | Give / Enable | 直接把动作说出来 | 赋予 |
| 为了 / 目的是 | To | 说明目的 | 旨在 |
| 基于 | Based on | 以…为基础 | 依托 |
| 符合 | Match | 与要求一致 | 契合 |
| 形成 / 建立 | Form / Build | 从无到有 | 塑造 |
| 承担 / 包含 | Carry | 承载职责或内容 | 承载 |
| 逐步影响 | Influence over time | 慢慢发生作用 | 潜移默化 |
| 相互配合 | Complement | 互相补充 | 相辅相成 |
| 充分 / 彻底 | Fully | 做到位 | 淋漓尽致 |
| 重要 | Important | 关键、要紧 | 举足轻重、至关重要 |
| 重复校验 | Duplicate Check | 判断输入是否与已有数据重复 | 判重、防重 |
| 重复校验键 | Dedup Key | 判定"是不是同一条"的字段或字段组合 | 判重键 |
| 校验条件 | Check Condition | 决定是否放行的条件表达式 | 漏项（写明漏查了什么） |
| 校验过程 | Check Sequence | 一次调用中按顺序执行的若干校验 | 校验链 |
| 校验位置 / 去重位置 | Check Site / Dedup Site | 执行校验或去重的那处代码 | 判重点、去重点、闸门、最后一道防线 |
| 时间差 | Timing Gap | 两件事发生的先后间隔（如检查早于写入） | 有窗口 |
| 误拦截 | False Block | 拦截了本不该拦截的数据 | 误伤、误杀 |
| 全部放行 | Pass Through | 未被拦截，全部进入后续流程 | 照单全收 |
| 覆盖 / 拦截 | Cover / Block | 校验能作用到该来源的数据 | 兜住 |
| 写入数据库 | Persist to DB | 把数据保存到数据库 | 落库 |
| 无记录的任务 | Task without Record | 来源记录已被清理或软删的任务 | 无主任务 |
| 遗留缺陷 | Latent Defect | 当前不触发、将来会触发的缺陷 | 埋雷 |
| 存在缺陷 | Has Defect | 代码或设计存在会引发问题的部分 | 有坑 |
| 遇到问题 | Hit an Issue | 实际碰到缺陷并处理 | 踩坑 |
| 消费消息 | Consume Message | 从队列取出并处理 | 吃掉消息 |
| 无响应 / 阻塞 | Hang / Block | 线程或进程长时间不返回 | 卡死 |
| 停止运行 | Stop Running | 进程退出或服务不可用 | 挂掉 |
| 偏离预期 | Diverge | 运行轨迹或数值超出预期范围 | 跑飞 |
| 数据清洗 | Data Cleaning | 修正脏数据 | 洗数据 |
| 忙等待 | Busy Wait | 循环检查但无实际处理 | 空转（作比喻时） |
| 承受 | Withstand | 承担负载或压力 | 扛住 |
| 无需说明 | Self-evident | 结论自明 | 不言而喻、毋庸置疑 |
| 误报 / 误报率 | False Positive / FP Rate | 把正常用法判成违规（的次数或比例） | 吵、太吵、不吵（作比喻时） |
| 输出噪声 | Output Noise | 扫描结果里无价值条目过多 | 淹没 |
| 扫描 | Scan | 对文件或目录执行检查 | 扫一遍、扫了、跑一遍 |
| 并入 / 收录 | Merge / Include | 把内容加进已有文件 | 装进、塞进 |

## 二、英文 AI 腔替换（34 条）

> 用于代码注释、提交信息、英文文档。判定原则：按词频审查，不逐词机械禁用；**不承载事实的修饰直接删除，而不是替换**。来源：ASD-STE100 简化技术英语（SimpleEnglish 项目）、维基百科《Signs of AI writing》、`aismells.com`。

| AI 腔写法 | 替换为 / 处理 | 说明 |
|---|---|---|
| leverage / utilize / harness | use | 直接换成 use |
| in order to | to | 删掉两个无用词 |
| prior to | before | 正式腔改常用词 |
| ensure | make sure | 表述完整、可执行 |
| facilitate | help | 拉丁词根改平实词 |
| demonstrate | show | |
| delve into / dive into | read / examine（或删除） | 比喻腔 |
| when it comes to | for | 砍掉 4 个词 |
| in the event that | if | 法律腔改条件句 |
| due to the fact that | because | |
| plethora / myriad | many | 大词改小词 |
| however | but | |
| therefore | so / as a result | |
| furthermore / moreover / additionally | （删除，或 and） | 连接填充词 |
| it is worth noting that / it's important to note | （删除） | 删除后字数减少 20%～30%，信息无损失 |
| simply / just / easily / seamlessly / effortlessly | （删除） | 零信息量填充词 |
| robust / powerful / comprehensive / performant | （删除，或给出可测量指标） | 空洞形容词 |
| innovative / groundbreaking / transformative | （删除，或写具体变化） | 夸大修辞 |
| tapestry / landscape / realm / paradigm | 换成具体名词 | 抽象宏大名词 |
| serves as / acts as / stands as | is | 系动词替代 |
| enables you to / allows you to | you can | |
| is designed to / aims to | （删除，直接说它做什么） | |
| functionality | function / feature | |
| perform | do | |
| since（=因为） | because | 一词多义改明确 |
| e.g. / i.e. / etc. | for example / that is /（列全） | 拉丁缩写 |
| and/or | X, or Y, or both | 消除歧义 |
| as needed | （写明具体条件） | 模糊条件要落地 |
| out of the box | by default | |
| under the hood | internally | |
| state-of-the-art / blazingly fast | 具体数字，或删除 | 营销腔改数据 |
| streamline | make simpler / make faster | |
| addresses the issue / tackles | corrects the fault / removes the error | 动词具体化 |
| gracefully handles | （说清具体行为，如"重试 3 次后停止"） | 优雅腔改事实 |
