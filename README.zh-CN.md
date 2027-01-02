<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/logo_white_fg_black_bg_plus_text.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/logo/logo_black_fg_white_bg_plus_text.png">
    <img src="docs/logo/logo_black_fg_white_bg_plus_text.png" alt="Goosy" width="520">
  </picture>
</p>

# Goosy

[English](README.md) | [简体中文](README.zh-CN.md)

Goosy 由 **Simon Zheng** 创作并维护，是从 [Goose](https://github.com/aardappel/goose) 分岔出来的系统级语言项目。它保留了 Goose 的无堆数据栈内存模型与全程序 C 后端，并新增了**仅编译期生效的能力契约（capability contracts）、标量细化类型（scalar refinement types）、静态能力供给（static capability provision）与显式能力句柄（explicit capability handles）**。这些特性不分配内存、不增加运行时检查、不改变值布局，也不生成分派表：它们全部是前端的元数据与检查。

Goosy 的效应设计借鉴了 [Blood 编程语言](https://github.com/jkindrix/blood)。参见[受 Blood 启发](#受-blood-启发)，以及 [`test/blood-parity/`](test/blood-parity/README.md) 下可运行的对照样例。

这些特性也将以语言 PR 的形式提交到 Goose 官方主仓库。如果这些 PR 能被并入主线，我将非常乐意使用 official Goose。

## 特性总览

| 优先级 | 特性 | 语法 | 状态 |
|---|---|---|---|
| P0 | 具名能力与 `uses` 契约 | `cap Clock;` / `fn f() uses Clock` | 已实现 |
| P1 | 标量细化类型 | `type Month = u8 where self >= 1 && self <= 12;` | 已实现（仅编译期常量） |
| P2 | 静态能力供给 | `provide Clock = MockClock` | 已实现（词法静态重定向） |
| P3 | 显式能力句柄 | 泛型函数值参数 | 过渡方案；完整的效应集合多态推迟实现 |

### P0：能力与 `uses`

```goose
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn stamp() uses Clock -> u64 { return Clock::now(); }
fn save(v: u64) uses Fs, Clock -> u64 {
    return Fs::write(v) + Clock::now();
}
```

只有当调用方（或词法上外层包围的函数）在其 `uses` 中声明了该能力，或者由外层的 `provide` 作用域履行了该能力时，需要该能力的调用才会被接受。对使用能力在函数值上的调用，会在泛型被调用方实例化时检查。否则 Goosy 报编译期错误：

```text
call to Clock::now requires capability Clock, which is not declared in the
uses of main and not provided here
```

### P1：标量细化

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

let m: Month = 12;       // accepted
let bad: Month = 13;     // compile-time error: value 13 does not satisfy ...
```

细化只适用于标量基类型（整数、浮点数、布尔值），并在 `let`/`var`/`const`、赋值、实参、返回值、字段、数组元素与默认值适配等位置对编译期常量值进行检查。非常量值不经运行时检查直接接受。谓词可使用 `self`、字面量、算术、位运算、比较、移位以及短路逻辑运算符。

### P2：静态供给

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn pure_clock() provide Clock = MockClock -> u64 {
    return Clock::now();       // resolved at compile time to MockClock::now()
}
```

`provide` 是词法式、静态的。它允许提供函数函数体内需要该能力的调用，并把该作用域内的 `Cap::op(...)` 调用重定向到 `Impl::op(...)`。如果 `Impl` 缺少对应操作，类型检查直接失败，不会回退。不存在运行时 handler 帧或分派。

### P3：显式句柄

完整的效应多态尚未实现。当前的过渡模式是把普通的泛型函数值作为显式句柄传递：

```goose
fn read_with<Read>() uses Clock -> u64 {
    return Read();             // Clock is declared conservatively
}

fn read_without<Read>() -> u64 {
    return Read();             // only pure handles may be passed here
}
```

在 `main` 中，只要 `Clock` 在作用域内，`read_with(Clock::now)` 与 `read_with(MockClock::now)` 都被接受；而把 `Clock::now` 传给 `read_without` 会在实例化时被拒绝。

完整参考、谓词规则与诊断信息见 [`docs/goosy.md`](docs/goosy.md)。

## Goose 做不到或做得不够优雅的地方

Goosy 是对 Goose 现有合约机制（`requires`/`ensures`、claims、`checkfree`/`abortfree`）的补充，而非替代。它补上的是**能够在编译器前端完全擦除**的那类事实：

| 需求 | Goose 现状 | Goosy 做法 |
|---|---|---|
| 在签名中标明函数可能使用时钟或文件系统 | 只能靠约定、命名或代码审查；没有编译器强制的权限声明 | `fn f() uses Clock, Fs`；调用方必须声明或用 `provide` 消解该能力 |
| 用编译器证明某个辅助函数不接触外部权限 | 无法表达为可检查属性 | 缺少 `uses` 声明的能力调用即类型错误 |
| 在词法作用域内替换实现且无运行时分派 | 逐层传递函数值/结构体（污染签名），或用全局开关（运行时状态，易串扰） | `fn f() provide Clock = FixedClock`，编译期词法重定向 `Cap::op` |
| 阻止带能力要求的函数值传入纯高阶函数 | 函数值只携带类型，不携带能力需求 | 泛型被调用方实例化时检查 |
| 给标量领域概念一个可复用的名字与不变量 | 在每个使用点重复 `requires`/`ensures`、断言或校验 helper | `type Month = u8 where self >= 1 && self <= 12;`，在所有常量装配点检查 |
| 收窄已有领域类型 | 在每个使用点重复条件 | `type SmallMonth = Month where self <= 6;` |

概括起来，Goosy 补上了 Goose 契约语言的三处空白：**权限在签名中不可见**、**测试接线要么污染签名要么引入运行时状态**、**标量领域不变量散落各处**。数组边界、长度关系、`checkfree`/`abortfree` 保证以及运行时输入校验仍应使用 Goose 原有工具。

完整对照见中英文配套博客：[中文：在 Goose 的零运行时成本上，多得到的是什么](docs/blog-goosy-beyond-goose.md) /
[English: What You Gain on Top of Goose's Zero-Runtime-Cost Model](docs/blog-goosy-beyond-goose-en.md)，以及[详细对照文档](docs/goosy-beyond-goose.md)。

## 受 Blood 启发

Goosy 的效应相关设计直接对照 [`jkindrix/blood`](https://github.com/jkindrix/blood) 进行研究。Blood 是一门具备代数效应、handler、行多态、线性类型与多重分派的系统级语言。本版本所参考的 Blood 检出版本为 commit `3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2`（2026-12-12），其 `blood 0.2.0` 引导编译器基于 Rust 与 LLVM 18 在本机编译。

Goosy 从 Blood 借鉴了什么：

- **效应是函数契约的一部分。** Blood 写作 `fn f() -> T / {Effect}`，检查函数推断出的效应是否为所声明行的子集。Goosy 写作 `fn f() uses Eff -> T`，拒绝函数体中出现未声明的能力。
- **效应行具有方向性。** Blood 中 `pure <: effectful`，反之不成立。Goosy 同样接受纯函数值出现在期望「使用能力的句柄」的位置，而把有效应函数值传给未声明（或未供给）该能力的被调用方时予以拒绝。
- **handler 尽量在静态层面履行效应。** Blood 的 `with Handler handle { ... }` 为一个动态区域履行效应。Goosy 的 `provide Eff = Impl` 在编译期履行并重定向能力，没有运行时证据、continuation 或 handler 状态。
- **纯度/效应检查是类型层面的义务。** 两种语言都不允许有效应函数伪装成纯函数。

第二套对照套件针对另行安装的 `anomalyco/blood` 0.0.27 工具链（`~/.blood/bin/blood`），其 service 与 layer 模型更接近 Goosy 的静态能力。其中与 Goosy 相关的示例改编为样例 37–44，并与真实 Blood 0.0.27 编译器执行的确定性探针逐一比对；完整的检查表与非等价性说明见 [`test/blood-examples/README.md`](test/blood-examples/README.md)。该套件 10/10 项通过：8 组逐字节一致的输出配对，外加 Blood 的运行时细化陷阱（退出码 101）对照 Goosy 对同一非法常量的编译期拒绝。

Goosy 刻意**没有**实现的部分：

- **没有运行时代数效应 handler、`perform`、`resume`、可中止 handler 或 handler 返回子句。** Blood 中涉及可变 handler 状态、恢复 continuation 或返回子句变换的测试，在模拟实现里改写为词法式 `provide`、嵌套辅助函数与普通静态变量。这些改写保留了测试的可观察结果，但不是运行时区域语义。
- **没有行变量或限定效应路径。** Goosy 的 `uses` 集合是显式且非多态的；效应集合的并集/子集多态推迟实现（P3 目前使用显式函数值句柄）。
- **没有效应感知的多重分派或协程效应。** 依赖模块、限定行或按效应行分派的 Blood 测试不在当前 Goosy 子集范围内。

改编后的样例与 Blood-vs-Goosy 精确结果记录在 [`test/blood-parity/README.md`](test/blood-parity/README.md)。样例运行器检查 18 个改编用例（13 个正向程序、5 个拒绝程序），Goosy 全部 18 项通过。本机编译的 Blood 引导编译器在 12 个运行时正向用例中有 7 个与 golden 输出一致，按预期拒绝了 Blood 自身标记为 `COMPILE_FAIL` 的那一例，其余 5 例因该构建的 Blood 编译器错误而未能编译；这 5 例的 Goosy 预期输出来自 Blood 自身测试中的 `// EXPECT:` 标记。改编后的 `t03_effect_scope_leak_cross` 用例在 Blood 中有明确记录的 `COMPILE_FAIL`（其 GAP 3A）；Goosy 接受该用例，因为它的能力模型检查的是所供给的词法作用域，这是有意设计的差异，而非运行时 handler 等价。

## 仓库结构

- `src/` — 编译器前端、类型检查器、C 后端与 TinyCC 运行器。Goosy 扩展位于
  `src/ast.h`、`src/parser.h`、`src/resolve.h`、`src/goosy.h`、
  `src/typecheck_exprs.h`、`src/typecheck_calls.h` 与 `src/main.cpp`。
- `docs/goosy.md` — Goosy 特性参考与实现映射。
- `docs/tutorial-capabilities-en.md` / `docs/tutorial-capabilities-zh.md` —
  含高级规则与使用场景的中英文能力教程。
- `docs/goosy-in-y-minutes-en.md` / `docs/goosy-in-y-minutes-zh.md` —
  中英文精简版“Lean Goosy in Y minutes”导览。
- `docs/goosy-roadmap.md` — 路线图、里程碑、验收标准与明确非目标。
- `docs/goosy-compiler-tech-selection.md` 与
  `docs/goosy-compiler-semantic-contract.md` — 编译器架构选型、HIR/Core IR/
  Semantic Facts 计划与跨层语义契约。
- `docs/goosy-design-boundaries.md` /
  `docs/goosy-design-boundaries-zh.md` — Goose/Goosy 不适合的应用类型与领域
  （设计目标边界），以及其背后的内存模型现实。
- `docs/goosy-memory-bounds-assessment.md` — 内存上界评估与已实现的可选
  报告/水位/预算工作流（M-MEM-1/2 v1）；有界执行模式仍为 Proposed。
- `docs/goosy-memory-report-schema.md` — 静态内存报告 schema v2、三态分类、
  水位指标/JSON 与兼容策略。
- `docs/memreport-tool.md` — `tools/memreport.py` 的 static/run/check 预算门禁
  与 `budget-plan.json` v1 工作流。
- `docs/goosy-feature-candidates.md` — 当前内存模型与语言克制下的待实现
  候选评估（库/工具优先，语言特性需过接纳门槛）。
- `docs/goosy-m2-design.md` — M2 研究、可靠性边界、已交付的细化改进与推迟项。
- `docs/goosy-beyond-goose.md` — Goosy 能做到或强制约束而 Goose 不能的内容，含并排示例与限制。
- `docs/blog-scala-blood-goosy.md` — 关于 Goosy 能力与细化背后 Scala/Blood 思想的技术博客，以及刻意舍弃的部分。
- `docs/blog-goosy-beyond-goose-en.md` — 配套博客：新特性在 Goose 之上为 Goosy 带来的能力（英文）。
- `docs/blog-goosy-beyond-goose.md` — 配套博客：新特性在 Goose 之上为 Goosy 带来的能力（中文）。
- `docs/goosy-sync.md` — 上游 Goose 同步与合并操作手册。
- `test/typing/goosy_*.goose` — 3 个正向样例。
- `test/errors/goosy_*.goose` — 10 个解析/声明解析拒绝样例。
- `test/errors_tc/goosy_*.goose` — 11 个类型检查拒绝样例。
- `test/blood-parity/goosy/` — `jkindrix/blood 0.2.0` 效应系统测试的 18 个改编用例，以及 `run.sh` 与对照报告。
- `test/blood-examples/` — Blood 0.0.27 示例探针、Goosy 样例对照运行器（`run.sh`）与完整的检查/映射报告。
- `samples/36_goosy_contracts.goose` — 端到端的 Goosy 契约样例。
- `samples/37_blood_memfs_defer.goose` 至 `samples/44_blood_nested_layers.goose` — 已对照真实 Blood 输出验证的 Blood 0.0.27 示例改编。
- 上游 Goose 文档（`docs/tutorial.md`、`docs/reference.md`、`docs/goose_spec.md`、`docs/stdlib.md`、`bench/`、`stdlib/`）描述继承而来的语言部分。

## 前置条件

针对 Goosy 本身（已在 macOS arm64 + Apple Clang 上验证；上游构建也支持 Linux 与 C++20 编译器）：

- CMake 3.27 或更高版本
- 支持 C++20 的编译器（Clang、GCC 或 MSVC）
- Python 3（供 Goose 测试与样例运行器使用）
- Ninja 为可选项，下列命令中使用了它（`-G Ninja`）；不使用则采用平台默认生成器
- TinyCC 已内置于 `third_party/`，无需单独安装

Goosy 的核心构建不需要 LLVM、Rust 或 Blood。为对照参考而构建 Blood 是可选的，需要 Rust/Cargo、LLVM 18 与 C 编译器；具体命令见 Blood 报告。

## 构建

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
./build/goosy version
```

若没有 Ninja，改用默认生成器配置：

```bash
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

编译器会根据构建时的源码树定位 Goosy 标准库。本地运行无需安装步骤。

## 运行与测试

除非另有说明，以下所有命令均以仓库根目录为起始目录。

### 正向 Goosy 样例

```bash
./build/goosy run test/typing/goosy_capabilities.goose
# 100 106 19 7 7

./build/goosy run test/typing/goosy_refinements.goose
# 12 5 8 -4 6 0.5 true

./build/goosy run test/typing/goosy_explicit_handles.goose
# 10 20 20
```

与 `test/expected/goosy_*.out` 中的基准输出比对。

### 拒绝样例

`test/errors/` 中的样例在解析或声明解析阶段失败；`test/errors_tc/` 中的样例通过解析、在类型检查阶段失败。每个样例都包含一个必须出现在诊断信息中的 `// error:` 子串。

```bash
./build/goosy --check test/errors_tc/goosy_cap_missing_use.goose; echo $?   # 1
./build/goosy --check test/errors_tc/goosy_refine_literal_arg.goose; echo $? # 1
./build/goosy --check test/errors/goosy_cap_duplicate.goose; echo $?          # 1
```

完整样例运行器会检查每一个声明、dump/reparse 往返、类型检查拒绝、生成的 C 代码，以及在启用 C 生成时的预期输出。

### Blood 对照样例

```bash
test/blood-parity/run.sh
# blood parity: 18/18 passed
```

脚本默认使用 `build/goosy`；可将编译器路径作为参数传入，或设置 `GOOSE`。正向样例通过 `goosy run` 执行，并与各自的 `// EXPECT:` 行比对。拒绝样例通过 `goosy --check` 检查，所有 `// error:` 行都必须出现在诊断输出中。

### Blood 0.0.27 示例对照

需将 Blood 0.0.27 安装在 `~/.blood/bin/blood`（可用 `BLOOD` 覆盖，或将 Goosy 编译器路径作为第一个参数传入）。

样例到探针的映射：

| Blood 示例 | Goosy 程序 | Blood 对照探针 |
|---|---|---|
| `hello.blood`、`memfs.blood`、`defer.blood` | [`samples/37_blood_memfs_defer.goose`](samples/37_blood_memfs_defer.goose) | [`test/blood-examples/blood/b37_memfs_defer/main.blood`](test/blood-examples/blood/b37_memfs_defer/main.blood) |
| `top3.blood` | [`samples/38_blood_top3.goose`](samples/38_blood_top3.goose) | [`test/blood-examples/blood/b38_top3/main.blood`](test/blood-examples/blood/b38_top3/main.blood) |
| `cli/main.blood` | [`samples/39_blood_cli.goose`](samples/39_blood_cli.goose) | [`test/blood-examples/blood/b39_cli/main.blood`](test/blood-examples/blood/b39_cli/main.blood) |
| `concurrency.blood`、`par_bytes_tests.blood` | [`samples/40_blood_tasks.goose`](samples/40_blood_tasks.goose) | [`test/blood-examples/blood/b40_tasks/main.blood`](test/blood-examples/blood/b40_tasks/main.blood) |
| `kqueue_server.blood`、`io.blood` | [`samples/41_blood_kv_protocol.goose`](samples/41_blood_kv_protocol.goose) | [`test/blood-examples/blood/b41_kv_protocol/main.blood`](test/blood-examples/blood/b41_kv_protocol/main.blood) |
| `filter.blood`、`byte_keys.blood`、`bytes.blood` | [`samples/42_blood_text_filters.goose`](samples/42_blood_text_filters.goose) | [`test/blood-examples/blood/b42_text_filters/main.blood`](test/blood-examples/blood/b42_text_filters/main.blood) |
| Blood 指南中的 `Percent` 细化 | [`samples/43_blood_refinements.goose`](samples/43_blood_refinements.goose) | [`test/blood-examples/blood/b43_refinements/main.blood`](test/blood-examples/blood/b43_refinements/main.blood) |
| 独立的 `easyracer` / `llm-gateway` layer 模式 | [`samples/44_blood_nested_layers.goose`](samples/44_blood_nested_layers.goose) | [`test/blood-examples/blood/b44_nested_layers/main.blood`](test/blood-examples/blood/b44_nested_layers/main.blood) |

在仓库根目录下运行对照：

```text
$ test/blood-examples/run.sh
PASS b37_memfs_defer <-> 37_blood_memfs_defer.goose
PASS b38_top3 <-> 38_blood_top3.goose
PASS b39_cli <-> 39_blood_cli.goose
PASS b40_tasks <-> 40_blood_tasks.goose
PASS b41_kv_protocol <-> 41_blood_kv_protocol.goose
PASS b42_text_filters <-> 42_blood_text_filters.goose
PASS b43_refinements <-> 43_blood_refinements.goose
PASS b44_nested_layers <-> 44_blood_nested_layers.goose
--- refinement trap/check pair ---
PASS b43_trap (Blood runtime trap, exit 101)
PASS goosy/percent_trap.goose (compile-time rejection)
---
blood examples: 10/10 checks passed
```

每组对照都会用真实的 Blood CLI 运行改编后的 Blood 包，并与 `samples/37_...` 至 `samples/44_...` 中对应 Goosy 样例的标准输出逐字节比对。[`test/blood-examples/README.md`](test/blood-examples/README.md) 中的报告记录了每一个已检查的已安装及独立 Blood 示例、各自的 Goosy 映射，以及刻意保留的细化差异：Blood 在运行时对 `Percent(101)` 触发陷阱，而 Goosy 在编译期拒绝同一常量。

### 样例 36（JIT 与 C 后端）

```bash
./build/goosy run samples/36_goosy_contracts.goose
# month 12 small 6 quarter 2 ratio 0.5
# real 100 106 mock 19
# handle 100 7

./build/goosy build samples/36_goosy_contracts.goose -o /tmp/goosy36
/tmp/goosy36
rm -f /tmp/goosy36
```

Blood 0.0.27 改编样例 37–44 同样按普通样例运行：

```bash
./build/goosy run samples/37_blood_memfs_defer.goose
./build/goosy run samples/44_blood_nested_layers.goose
python3 samples/run_samples.py --exe build/goosy
```

### 格式化、往返与 dump

```bash
./build/goosy --roundtrip --check test/typing/goosy_capabilities.goose >/dev/null
./build/goosy format --verify test/typing/goosy_*.goose test/errors_tc/goosy_*.goose
```

`test/errors/` 中的解析错误样例无法通过解析，因此不能被格式化；`format --verify` 按设计跳过它们。

### 完整 Goose 回归套件

```bash
python3 test/run_tests.py --exe build/goosy --nocgen -j 4
```

`--nocgen` 只运行解析/声明解析/类型检查/往返检查，不编译生成的 C 代码。上游套件包含图形、音频、UI 与物理样例，在相关包未预构建时会通过 `~/.goose` 拉取外部包（`goose_gfx`、SDL、Nuklear/Box3D）；离线机器上这些测试可能卡在网络克隆上。Goosy 样例、Blood 对照程序、格式检查与样例 36 都是自包含的，不需要这些包。

## 测试矩阵

| 套件 | 数量 | 验证内容 |
|---|---:|---|
| `test/typing/goosy_*.goose` | 3 | 正向的能力、细化与显式句柄行为及预期输出 |
| `test/errors/goosy_*.goose` | 10 | 对畸形能力、供给与细化的解析/声明解析拒绝 |
| `test/errors_tc/goosy_*.goose` | 11 | 对缺失/重复能力、非法供给目标/操作与细化违规的类型检查拒绝 |
| `test/blood-parity/goosy/*.goose` | 18 | 改编到 Goosy 的 `jkindrix/blood 0.2.0` 效应系统用例（13 正向、5 拒绝） |
| `test/blood-examples/run.sh` | 10 项检查 | 8 组 Blood 0.0.27 探针与 Goosy 输出配对、Blood 运行时细化陷阱、Goosy 编译期拒绝 |
| `samples/36_goosy_contracts.goose` | 1 | 通过 JIT 与原生 C 后端运行的端到端 Goosy 契约程序 |
| `samples/37_*` 至 `samples/44_*` | 8 | 经样例运行器与 Blood 对照运行器执行、带预期输出的 Blood 0.0.27 示例改编 |
| `test/run_tests.py --nocgen` | 上游 | 完整 Goose 前端与往返套件（依赖包的测试可能需要网络） |

## 实现说明

所有 Goosy 行为均在编译器前端实现（路径相对仓库根目录）：

| 领域 | 文件 |
|---|---|
| AST 声明、子句、细化元数据 | `src/ast.h` |
| 解析器（上下文关键字 `cap`/`uses`/`provide`/`where`） | `src/parser.h` |
| 声明校验与细化别名链 | `src/resolve.h` |
| 细化谓词校验/求值器 | `src/goosy.h` |
| 值适配位置的细化检查 | `src/typecheck_exprs.h` |
| 能力检查与 `provide` 重定向 | `src/typecheck_calls.h` |
| dump/往返与遍历桩 | `src/dump.h`、`src/clone.h`、`src/optimize.h`、`src/codegen_nodes.h`、`src/typecheck_nodes.h` |
| 头文件接线 | `src/main.cpp` |

能力与细化程序生成的 C 代码中不含能力表、handler 帧、mock、细化检查或其他运行时支持。函数签名与数据布局与 Goose 完全一致。

## 上游同步

见 [`docs/goosy-sync.md`](docs/goosy-sync.md)。分岔基线为 Goose commit `7c8d016b`（标签 `sync/goose-2026-12-30`）；同步采用来自 `upstream` 的合并提交，并保留其中列出的 Goosy 前端钩子。

## 许可证

Goosy 在本分岔中的原创新增内容——编译器扩展、文档、测试、样例与对照样例——按
[`LICENSE-MITNA`](LICENSE-MITNA) 中的 **MIT No Anthropic License（MITNA）** 发布。
除标准 MIT 许可外，MITNA 不授予 Anthropic PBC 或其关联方/继承者使用、复制、修改、训练、评估或利用本软件或衍生作品的权利。

Goosy 是 Goose 的分岔，Goose 采用 Apache License 2.0。上游 Goose 源码及由其派生的文件仍受
Apache License 2.0 约束，见 [`LICENSE`](LICENSE)；Goosy 原创工作的 MITNA 文本保存在
[`LICENSE-MITNA`](LICENSE-MITNA)。再分发本检出时须保留两份声明并遵守 Apache-2.0。MITNA 条件仅适用于
Goosy 原创工作，并不意图对上游 Goose 代码附加限制。

`test/blood-examples/` 与 `samples/37_*` 至 `44_*` 下的 Blood 0.0.27 示例探针与 Goosy 改编源自
Blood 的 MIT 许可示例（`Copyright (c) 2026 Anomaly`），并保留该署名；完整的 Blood MIT 声明保存在
[`test/blood-examples/LICENSE-BLOOD-MIT.txt`](test/blood-examples/LICENSE-BLOOD-MIT.txt)。Goosy 的原创改编与
文档工作同样按 MITNA 发布。参见每个探针的头部注释与
[`test/blood-examples/README.md`](test/blood-examples/README.md)。

## 作者

**Simon Zheng** 是 Goosy 的作者与维护者：编译期能力与标量细化扩展、测试、样例、文档以及 Blood 对照工作。上游 Goose 由 Wouter van Oortmerssen 及贡献者创作，见 [upstream Goose](https://github.com/aardappel/goose)。

## 致谢

Goose 由 Wouter van Oortmerssen 及其上游贡献者创建。Blood 由 `jkindrix` 及其贡献者创建；`jkindrix/blood 0.2.0` 中的效应行与 handler 测试作为 Goosy 能力对照的参考。另行安装的 `anomalyco/blood` 0.0.27 示例及其 MIT 许可的 service/layer 模式作为样例 37–44 与 `test/blood-examples/` 的参考。
