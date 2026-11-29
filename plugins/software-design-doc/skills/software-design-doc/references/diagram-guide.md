# 图的选型与 Mermaid 骨架

## 选型决策表（先判断是否真的需要图）

| 你想表达什么 | 用什么图 | 不要用 |
|---|---|---|
| 谁在什么时候调用谁、跨对象/跨系统协作、有异步回调 | **时序图** | 用文字罗列调用步骤 |
| 一个业务的处理步骤、判断分支、异常路径 | **流程图** | 长段编号文字 |
| 对象/订单等有多种状态及迁移条件 | **状态图** | 用表格堆状态 |
| 系统的分层、模块/组件静态关系与依赖 | **架构图 / 组件图** | 一段话描述模块 |
| 数据实体之间的关系（1:N、N:M） | **ER 图** | 纯文字描述关系 |
| 字段定义、接口参数、权限矩阵、配置 | **表格** | 画成图 |

原则：
- 没有信息量的装饰图不要画。每张图都要能回答一个具体问题。
- 一张图只讲一件事；复杂流程拆成多张，不要塞成一张蜘蛛网。
- 补充设计只画**受影响部分**，并在图注里写"其余部分沿用现有设计"。
- 图后配一句"关键结论"文字，点出图想说明的东西——避免读者误读。

## Mermaid 骨架

### 流程图（业务步骤 + 分支）

```mermaid
flowchart TD
    A[开始] --> B{参数校验}
    B -- 失败 --> C[返回错误码]
    B -- 通过 --> D[核心处理]
    D --> E{结果判断}
    E -- 成功 --> F[写库 + 发消息]
    E -- 失败 --> G[回滚 + 告警]
    F --> H[结束]
    G --> H
```

### 时序图（跨对象协作，含异步与失败分支）

```mermaid
sequenceDiagram
    participant U as 用户
    participant A as 服务A
    participant B as 服务B
    participant M as 消息队列
    U->>A: 发起请求
    A->>A: 校验
    A->>B: 调用接口
    alt 成功
        B-->>A: 返回结果
        A->>M: 投递异步消息
        A-->>U: 成功
    else 失败/超时
        B-->>A: 错误
        A-->>U: 失败 + 错误码
    end
```

### 状态图

```mermaid
stateDiagram-v2
    [*] --> 草稿
    草稿 --> 待审批: 提交
    待审批 --> 已通过: 审批通过
    待审批 --> 已驳回: 审批驳回
    已驳回 --> 草稿: 修改重提
    已通过 --> [*]
```

### ER 图

```mermaid
erDiagram
    USER ||--o{ ORDER : places
    ORDER ||--|{ ORDER_ITEM : contains
    USER {
        bigint id PK
        string name
    }
    ORDER {
        bigint id PK
        bigint user_id FK
        decimal amount
    }
```

### 架构图 / 组件图（分层）

```mermaid
flowchart TB
    subgraph 接入层
        WEB[Web 端]
        APP[移动端]
    end
    subgraph 服务层
        API[API 网关]
        SVC[业务服务]
    end
    subgraph 数据层
        DB[(数据库)]
        CACHE[(缓存)]
    end
    WEB --> API
    APP --> API
    API --> SVC
    SVC --> DB
    SVC --> CACHE
```

> 补充设计局部图示例：在受影响的模块外框加 `虚线框` 或在图注中标红，注明"其余沿用现有架构"。
