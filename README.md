# CodeBuddySkills

个人 CodeBuddy 插件市场。仓库根目录即市场源，CodeBuddy 中添加本仓库地址即可浏览/安装下面的插件。

## 安装（CodeBuddy 用户）

在 CodeBuddy IDE 的插件页点顶部 `+` → "添加插件源"，填入：

```
https://github.com/MerleMa/CodeBuddySkills.git
```

提交后在"发现"标签页找到插件，点 `+` 安装。

命令行等价：
```
/plugin marketplace add MerleMa/CodeBuddySkills
/plugin install software-design-doc@merle-codebuddy-skills
/plugin install dcs-log-analysis@merle-codebuddy-skills
/plugin install writing-style@merle-codebuddy-skills
/reload-plugins
```

## 当前插件

| 插件 | 说明 | 版本 |
|---|---|---|
| `software-design-doc` | 概要设计(HLD)、详细设计(LLD)与提测文档生成与评审，区分全新设计与补充设计，按需裁剪章节、生成 Mermaid 图表 | 1.0.2 |
| `dotnet-specs` | .NET 编码规范：内置通用规范全文与项目规范模板，可在项目内生成/更新 `.codebuddy/rules` 规则文件，也可在写码与评审时按红线核对 | 1.0.0 |
| `dcs-log-analysis` | DCS(HotInk) 日志分析：按 HotId/QRCode 追踪任务流程，定位流程卡住、设备暂停、不打印、不进片的原因 | 1.0.0 |
| `writing-style` | 写作规范：术语统一、去 AI 腔、直白表达，覆盖设计文档、评审报告与对话回复 | 1.0.0 |

## software-design-doc 用法

```
帮我写这份需求的设计文档
```

```
把最近改动写到提测文档
```

触发后先判断文档类型（概设/详设/提测文档）与场景（全新/补充），再按对应模板填充。补充设计不写菜单与全量架构，只写变更点、影响面、兼容性与回归范围；提测文档按改动项列测试分支、上线分支、改动文件、关联影响和重点测试。

产出文件命名：

- 概设：`[项目名]-概要设计.md`
- 详设：`[项目名]-详细设计.md`
- 补充设计：`[项目名]-[特性]-补充设计.md`
- 提测文档：`[项目名]-[特性名]-提测文档.md`

## dotnet-specs 用法

安装后**不会自动执行**，需要在一个 .NET 项目里触发一次：

```
装一下 .NET 规范
```

技能会：探测技术栈（TFM/DI/MVVM/ORM/日志/本地化/测试）→ 在项目里生成两个规则文件：

```
.codebuddy/rules/dotnet-general.mdc    # 通用红线 + 自检（≤200 行）
.codebuddy/rules/project-spec.mdc      # 项目专属规范（占位符已按探测结果填充）
```

约定：

- 只覆盖 frontmatter 含 `spec-source: MerleMa/CodeBuddySkills` 的文件，**不会动你手写的规则**；
- 技术栈探测不到时写 `未探测到`，需要你补，不会瞎猜；
- 规则文件应提交进 git，团队共享；
- 规范正文建议放项目 `docs/`，规则文件只留红线和指针，避免漂移；
- 更新规范：改本仓库 → `marketplace update` → 在项目里再触发一次即可覆盖。

## dcs-log-analysis 用法

装上后在对话里直接给出日志文件路径，或把内容贴进来：

```
D:\logs\2026-07-13\Debug.log 里，任务 20260713143012001 为什么停在撕膜节点没往下走？
```

技能先锁定时间窗，再按模块建立时间线，对照阻塞点清单排除原因，输出带日志行号与结论的报告。

- 只读用户给的文件，不自行遍历磁盘找日志目录；
- 支持单个文件、多个文件、整个日期目录三种给法；
- `Debug.log` 承载全部业务轨迹（`AppendMsg` 全部落在这里），只有一个 `Debug.log` 也能分析；
- `audit.db`、MongoDB、`crash.log` 只在用户主动提供时作为补充证据。

## writing-style 用法

作为默认写作约束使用，不需要显式触发。产出或评审中文/英文文字内容时自动生效：

| 场景 | 参考文件 |
|---|---|
| 用词拿不准 | `references/terms.md` |
| 自查 AI 腔、黑话、翻译腔 | `references/ai-flavor.md` |
| 写文档、报告、长文本 | `references/sentences.md` |
| 对话、评审口述、短文本 | `references/voice.md` |

交付前可用脚本扫描用词：

```powershell
powershell -ExecutionPolicy Bypass -File <skill目录>\scripts\check-writing.ps1 -Path <产物文件或目录>
```

## 仓库结构（一个仓库维护多个插件）

```
CodeBuddySkills/                       ← 仓库根 = 市场源
├── .codebuddy-plugin/
│   └── marketplace.json               ← 市场清单，plugins[] 列所有插件
├── README.md
└── plugins/                           ← 每个插件独立目录
    └── software-design-doc/           ← 插件 1
        ├── .codebuddy-plugin/
        │   └── plugin.json            ← 插件清单
        └── skills/
            └── software-design-doc/   ← 插件内的 skill（可多个）
                ├── SKILL.md
                └── references/
```

## 新增插件（给维护者）

1. 建目录：`plugins/<插件名>/.codebuddy-plugin/` 和 `plugins/<插件名>/skills/<技能名>/`。
2. 写 `plugin.json`（`name` 必填，kebab-case）；把 skill 放到 `skills/<技能名>/SKILL.md`，有资源放 `references/`。
3. 在根目录 `.codebuddy-plugin/marketplace.json` 的 `plugins[]` 里追加一条：

```json
{
  "name": "新插件名",
  "source": "./plugins/新插件名",
  "description": "一句话说明",
  "version": "1.0.0"
}
```

4. 提交并 push。用户执行 `/plugin marketplace update merle-codebuddy-skills` 刷新即可看到新插件。

> 一个插件目录可含多个 skill（`skills/` 下多文件夹），但**安装粒度是插件**：用户在插件页按插件整包安装，不能单独勾某个 skill。要让用户逐个选，就拆成多个插件条目。

## 更新版本

改对应插件的 `plugin.json` 和 `marketplace.json` 中的 `version`（语义化版本），push 后用户刷新市场即可。
