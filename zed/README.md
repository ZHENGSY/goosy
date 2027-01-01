# Goosy for Zed

Zed 对 [Goosy](https://github.com/ZHENGSY/goosy) 语言的支持。Goosy 是 Goose 的分支，在无堆数据栈和全程序 C 后端之上增加了**编译期能力契约**（`cap` / `uses` / `provide`）与**标量细化类型**（`where`）。

这个扩展提供 Goosy 的 tree-sitter 语法、高亮、括号/缩进、大纲、代码片段、运行任务，并启动 Goosy 编译器自带的语言服务器（`goosy lsp`）提供诊断、悬停、跳转定义、引用、重命名、文档/工作区符号、补全、签名帮助、内联提示、折叠与格式化。

## Goosy 语言特性支持

tree-sitter 语法位于 Goosy 仓库的 `tree-sitter/`，本扩展直接使用它；`languages/goosy/` 里是适配 Zed 的高亮/大纲等查询。

| 特性 | 语法 | 支持 |
|---|---|---|
| 能力声明 | `cap Clock;` | 解析、高亮、大纲 |
| 能力包（effect set） | `cap Io = { Clock, Fs };`、空包 `cap Pure = {};` | 解析、高亮 |
| 能力接口与操作签名 | `cap Clock { fn now() -> u64; fn pair() -> (u64, bool); }`，参数名可省略 | 解析、高亮、大纲 |
| 函数 `uses` 契约 | `fn f() uses Clock, Fs -> u64 { ... }`（`uses` 在结果类型之前，无花括号） | 解析、高亮 |
| 函数头 `provide` 子句 | `fn f() provide Clock = MockClock uses Clock -> u64 { ... }`，位于 `uses` 与结果类型之前，多绑定逗号分隔 | 解析、高亮、大纲（函数项） |
| 局部 `provide` 块 | `provide { Clock = MockClock } { ... }`（花括号保留为词法作用域） | 解析、高亮、文本对象 |
| 标量细化类型 | `type Month = u8 where self >= 1 && self <= 12;`，别名链 | 解析、高亮、大纲 |
| 函数类型 `uses` | `F: fn() uses Clock -> u64` | 解析、高亮 |
| 上下文能力上界 | `fn apply<F: fn() uses Clock -> u64>() uses F -> u64` | 解析、高亮 |
| 上下文关键字 | `cap`、`uses`、`provide`、`where` 作为普通标识符仍可解析 | 解析（错误样例已覆盖） |

同时完整继承 Goosy 当前（Goose v2026.7 基线）的全部语法：coroutine `coro fn` / `yield` / `resume`、`linear`、`const if` / `const for` / `const assert`、`slot_pool` / `slice_pool`、`root struct`、`extern "lib" { ... }`、命名空间别名、`numeric separators` 等。

语法高亮包括：能力名、能力接口操作、`uses` 列表、`provide` 绑定（能力与实现命名空间）、细化谓词里的 `self`、新增关键字 `cap` / `uses` / `provide` / `where`。

## 代码片段

`snippets/goosy.json` 在原有 Goose 片段之外新增：

- `cap`：能力声明
- `capbundle`：能力包
- `capiface`：能力接口
- `capop`：能力接口里的操作签名
- `fnuses`：带 `uses` 的函数
- `fnprovide`：带函数头 `provide Cap = Impl` 的函数
- `provide`：局部 `provide` 块
- `fneffect`：效应多态函数（`uses F -> T`）
- `fnbound`：带能力上界的泛型函数（`<F: fn() uses Clock -> u64>`）
- `refine`：带 `where` 的细化类型别名
- `capcall`：`Cap::op(...)` 调用

## 要求与编译器查找顺序

需要一个带 `lsp` 子命令的 Goosy 编译器（`goosy lsp --help` 可验证）。扩展按以下顺序查找：

1. Zed 设置里的 `lsp.goosy.binary.path`；
2. `$PATH` 上的 `goosy`；
3. 当前工作区内构建好的 Goosy（从工作区根目录向上最多查 4 层，兼容打开 `goosy-lang` 工作区、打开 `goosy` 源码目录、或只打开单个 `.goose` 文件的情况）：
   - `<dir>/goosy/build/goosy`
   - `<dir>/build/goosy`

Goosy 没有发布 GitHub Release 资产，因此本扩展不会尝试下载编译器；找不到时会提示构建或设置路径。

## 安装（开发扩展）

1. 已安装 Rust（`rustc` / `cargo`），以及 wasm32-wasip2 目标（Zed 首次构建会自动添加）。
2. 在 Zed 命令面板执行 **zed: install dev extension**，选择本目录：
   `/path/to/goosy/zed`
3. 打开一个 `.goose` 文件。Goosy 语言服务器会自动启动。

> 注意：Goosy 与 Goose 都使用 `.goose` 后缀。如果同时安装了 Goose 扩展，Zed 可能把文件识别成 Goose；请卸载/停用 Goose 扩展，或在窗口右下角语言选择器里选择 **Goosy**。

### 关于 grammar 缓存

`.gitignore` 忽略了 `/grammars/`、`/extension.wasm`、`/target/`。本地开发测试时可生成：

- `grammars/goosy/tree-sitter/`：按 `extension.toml` 的 rev 检出的 Goosy `tree-sitter/`；
- `grammars/goosy.wasm`：本地编译的 grammar；
- `extension.wasm`：本地编译的 Rust 适配器。

`extension.toml` 的 grammar 指向 Goosy 仓库 main 上包含当前 `tree-sitter/` 的 commit：

```toml
[grammars.goosy]
repository = "https://github.com/ZHENGSY/goosy"
rev = "a59c3ee33d80fcaaa4c5000f2f32b25e8cb80520"
path = "tree-sitter"
```

Goosy 的 grammar 已命名为 `goosy`（`tree-sitter.json` 的 name/scope 与 `scanner.c` 中的 `tree_sitter_goosy_*` 符号），解析器导出 `tree_sitter_goosy`，与 `[grammars.goosy]` 对应，不与 Goose 扩展的 grammar id 冲突。

## 设置

所有配置在 Zed 的 `settings.json` 里放在 `lsp.goosy` 下：

```jsonc
{
  "lsp": {
    "goosy": {
      "binary": {
        // 可选：不在 PATH 上、也不在工作区 build 目录时手动指定。
        "path": "/Users/me/goosy/build/goosy",
        // 可选：默认 ["lsp"]；替换时必须把 "lsp" 放第一个参数。
        "arguments": ["lsp", "--stdlib", "/path/to/goosy/stdlib"],
        "env": { "GOOSE_STDLIB": "/path/to/goosy/stdlib" }
      },
      // 可选：把若干入口文件作为程序根分析；文件里的 import 模块随之共享诊断。
      "initialization_options": {
        "entryFiles": ["/Users/me/project/main.goose"]
      }
    }
  },
  "languages": {
    "Goosy": {
      "tab_size": 4
    }
  }
}
```

## 任务

`languages/goosy/tasks.json` 提供：

- `goosy run`（同时是 `fn main` 上方的运行按钮）
- `goosy check`
- `goosy build`

任务在 `$PATH` 找 `goosy`，找不到则尝试当前工作区的 `./goosy/build/goosy` 或 `./build/goosy`；也可以用环境变量 `GOOSY_BIN` 指定编译器。

## Grammar 与查询维护

- 语法源文件是 Goosy 仓库的 `tree-sitter/grammar.js` 与手写外部扫描器 `tree-sitter/src/scanner.c`。
  - `provide` 是上下文关键字：扫描器在函数头后面跟能力绑定名时返回 header keyword token，在局部块后面跟 `{` 时返回 local keyword token，所以名为 `provide` 的变量/函数/调用仍是普通标识符。
  - `uses` 位于参数列表之后、`->` 结果类型之前，能力列表以逗号分隔且不带花括号；`cap`、`uses`、`where` 只在对应语法位置作为关键字匹配，其他位置仍是标识符。
  - `cap` 接口里 `-> (T)` 与 `-> (T, U)` 的括号歧义通过给 `capability_operation` 提升 precedence 解决。
- 修改 grammar 后，在 `goosy/tree-sitter/` 下运行 `python3 build.py --check`（会重新生成 parser、跑 corpus 并解析仓库里所有 `.goose` 文件）。
- 修改 `goosy/tree-sitter/queries/highlights.scm` 后，同步本扩展的 `languages/goosy/highlights.scm`（Zed 的捕获名适配：`@module → @namespace`、`@variable.builtin → @variable.special`、`@character → @string`、`@escape → @string.escape`，并保留调用/内置函数规则）。
- Zed 的 `brackets.scm`、`indents.scm`、`outline.scm`、`overrides.scm`、`runnables.scm`、`textobjects.scm` 是 Zed 专用查询，没有上游对应文件。
- 升级 grammar 时先在 Goosy 仓库提交新的 grammar 版本，再把 `extension.toml` 的 `rev` 指向新提交，并删除 `grammars/goosy/` 让它重新克隆。

## 验证记录

- Goosy `tree-sitter/build.py --check`：corpus 39/39 通过，全仓库 4372 个 `.goose` 文件解析（含 Goosy 新 `uses`/`provide` 语法、HIR fixture 与全部错误样例）。
- grammar 更新到 Goosy `main` 的 `656e167cdf3814c120df9d3a13eb472e697482d9`（tree-sitter 目录）；用本机 Zed 自带 wasi-sdk 编译 `grammars/goosy.wasm`。
- `languages/goosy/*.scm` 全部通过 `tree-sitter query` 编译，并在 Goosy 样例上验证了 `cap` / `uses` / `provide` / `where` 的捕获结果。
- `cargo build --release --target wasm32-wasip2` 成功生成 `extension.wasm`。
- 在本机 Zed 中注册为 dev extension（`~/Library/Application Support/Zed/extensions/installed/goosy` 符号链接到 `goosy/zed`）后重新加载并启动 Goosy 样例验证：打开 `samples/48_goosy_capkit_mocks.goose`，Zed 识别语言 Goosy、加载 `grammars/goosy.wasm`（导出 `tree_sitter_goosy`），并在日志中出现 `starting language server process. binary path: ".../goosy/build/goosy", args: ["lsp"]`，无语法或 LSP 启动错误（单文件打开时对 import 的其它包会有 `no worktree found for path` 警告，打开整个 `goosy` 或 `goosy-lang` 目录即可消除）。
- 用 `goosy lsp` 打开 `samples/36_goosy_contracts.goose`：无诊断错误，`documentSymbol` 返回全部函数与细化类型（当前 Goosy 编译器的语言服务器尚未把 `cap` 声明纳入语义 token/符号表，这部分高亮与大纲由 tree-sitter 提供）。

## 限制

- Goosy 编译器的 LSP 仍基于 Goose 上游实现；`cap` 声明、能力操作、`provide` 绑定在语义 token / 文档符号 / 跳转定义中尚未索引；这些结构暂由 tree-sitter 高亮与大纲显示。
- 语言服务器 code-lens 命令已更新为 `goosy.run` 和 `goosy.showInstantiations`。
- 不支持 DAP 调试（Goosy 服务器未实现 DAP）。
