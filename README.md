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
