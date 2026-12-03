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
/reload-plugins
```

## 当前插件

| 插件 | 说明 | 版本 |
|---|---|---|
| `software-design-doc` | 概要设计(HLD)/详细设计(LLD)文档生成与评审，区分全新设计与补充设计，按需裁剪章节、生成 Mermaid 图表 | 1.0.0 |
| `dotnet-specs` | .NET 编码规范：内置通用规范全文与项目规范模板，可在项目内生成/更新 `.codebuddy/rules` 规则文件，也可在写码与评审时按红线核对 | 1.0.0 |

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
