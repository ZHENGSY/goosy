# Goosy：在 Goose 的零运行时成本上，多得到的是什么

**作者：** Simon Zheng

**日期：** 2026-12-30

**对象：** Goosy（Goose 的 `goosy/` 分支）与其上游 Goose

技术文档：[What Goosy can do that Goose cannot](goosy-beyond-goose.md)。

English edition: [Goosy: What You Gain on Top of Goose's Zero-Runtime-Cost Model](blog-goosy-beyond-goose-en.md).

## 0. 先说结论

Goosy 没有给 Goose 加堆、GC、运行时派发表或新的调用约定。它加的是一组**编译期契约**：

- `cap` + `uses`：把“这个函数需要调用哪些外部权限”写进签名，并由编译器检查；
- `provide { Cap = Impl }`：在词法作用域内把能力名静态重定向到实现命名空间；
- 显式能力句柄：把实现作为普通泛型函数值由调用者传入，同时保留纯度检查；
- `type T = Base where ...`：给标量一个可复用的领域类型名，并在所有常量装配点检查不变量。

换成更直白的话：**Goosy 让“这段代码能碰到什么外部世界”“测试时用哪个实现”“这个 `u8` 到底是不是月份”从注释和口头约定，变成了编译器会检查、但运行时完全擦除的事实。**

这补上了 Goose 之前没有直接表达手段的三类问题：

1. **权限不可见**：Goose 能检查数组边界、长度和合约，却不能从签名上禁止一个函数调用时钟或文件系统。
2. **测试接线污染签名或引入运行时状态**：Goose 可以传函数值或全局开关，但没有零开销的词法替换机制。
3. **标量领域不变量散落各处**：Goose 有函数级 `requires`/`ensures`，但没有一个能跟着值穿过参数、字段和数组元素的命名类型约束。

同时也要先说清楚：Goosy 不是 Goose 合约系统的替代品。数组边界、长度关系、`abortfree`/`checkfree`、`requires`/`ensures` 证明仍然应该用 Goose 原有工具。

## 1. 先看 Goose 已经有什么

Goose 本身并不弱。它已经有：

- `requires` / `ensures`：函数入口和出口的合约，能被编译器证明、在证明不了时插入检查，或在 `checkfree` 中要求必须证明；
- `claims` / BCE：检查证明边界、消除边界检查；
- 泛型函数值、重载、标签分发和全程序单态化；
- 无堆数据栈、`defer`、`return ... from`、线性句柄、协程和线程；
- 普通运行时校验代码 `if` / `assert`。

所以 Goosy 的问题不是“Goose 不能做契约”，而是“Goose 的契约语言不覆盖哪几类事实”。Goosy 恰好补上的是那些**可以完全在编译期擦除、不需要运行时表示**的事实。

## 2. 变化一：函数的权限出现在签名里

Goose 里写一个纯计算函数和一个会读时钟的函数，签名看起来可能完全一样。调用者只能读函数体、看命名约定，或者依赖代码审查。

Goosy 把权限变成函数契约的一部分：

```goose
cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

// 纯函数：这里调用 Clock::now 或 Fs::write 会直接编译失败
fn elapsed(start: u64, end: u64) -> u64 {
    return end - start;
}

fn stamp() -> u64 uses { Clock } {
    return Clock::now();
}

fn save(v: u64) -> u64 uses { Fs, Clock } {
    return Fs::write(v) + Clock::now();
}
```

如果 `main` 没有声明 `Clock`，也不在提供它的作用域里，编译器会拒绝：

```text
error: call to Clock::now requires capability Clock, which is not declared in
the uses of main and not provided here
```

这件事在 Goose 里做不到：

- **无法用编译器证明一个辅助函数是纯的。** 在 Goosy 里，没有 `uses` 的函数体内出现需要能力的调用就是类型错误。
- **重构会触发连锁提示。** 如果在深层 helper 里加了一句 `Clock::now()`，整条调用链要么在 `uses` 里声明 `Clock`，要么用 `provide` 消解；Goose 里同一处改动会静默通过。
- **权限按名字匹配。** `uses { Fs }` 不能糊弄一个要求 `Clock` 的调用。
- **泛型实例化时也检查。** 把带能力要求的函数值传进泛型参数，被调者实例化时会检查它是否声明了对应能力。

代价是 `uses` 是程序员写的上近似，不会自动推导最小效果集，也没有运行时表示。

## 3. 变化二：测试替换不需要运行时容器

在 Goose 里，想替换时钟或文件系统，通常有两条路：

1. 把函数值或装着函数值的结构体一路传下去——调用链上每个签名都要改；
2. 用全局状态或全局开关在运行时切换实现——实现更短，但会污染超出测试范围的代码，而且切换发生在运行时。

Goosy 的 `provide` 是函数体级的词法绑定：

```goose
cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn FixedClock::now() -> u64 { return 7; }
fn MemFs::write(v: u64) -> u64 { return v + 2; }

fn test_save(v: u64) -> u64 provide { Clock = FixedClock, Fs = MemFs } {
    return Fs::write(v) + Clock::now();   // 编译期重定向到假实现
}

fn nested_mock() -> u64 provide { Clock = FixedClock } {
    fn inner() -> u64 uses { Clock } {
        return Clock::now();              // 外层 provide 对内层函数生效
    }
    return inner();
}
```

`main` 仍然可以用真实实现调用 `save(5)`，而 `test_save(5)` 直接得到假实现的结果，不需要运行时开关。实现命名空间少写了操作，编译会报错，而不是悄悄退回真实实现。

把它和 Goose 的替代方案放在一起看：

| 做法 | 调用链签名 | 运行时开销 | 作用域 |
|---|---|---|---|
| 手动传函数值/结构体 | 每层都要加参数 | 有间接调用或单态化代码量 | 调用者控制 |
| 全局 mock 开关 | 不变 | 每次调用判断全局状态 | 全局，容易串扰 |
| Goosy `provide` | 不变 | 无，纯名字解析 | 当前函数体及其嵌套函数 |

限制也很重要：`provide` 不是动态依赖注入容器。它只重定向**当前词法作用域**里的 `Cap::op` 调用，不会改写已经单独检查过的顶层函数。需要“调用者可选实现”时，用下一节的显式句柄；需要把 helper 纳进提供范围时，把 helper 写成嵌套函数。

## 4. 变化三：调用者选实现，但纯度仍然可检查

Goosy 没有实现完整的效果集多态，但提供了一个中间的显式句柄模式：

```goose
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

fn read_with<Read>() -> u64 uses { Clock } { return Read(); }
fn read_without<Read>() -> u64 { return Read(); }

fn main() uses { Clock } {
    print(read_with(SystemClock::now), " ",
          read_with(MockClock::now), " ",
          read_without(MockClock::now), "\n");   // 10 20 20
}
```

Goose 早就可以传泛型函数值，但函数值只携带类型信息，不携带“这个函数体会用到哪些能力”。Goosy 补的正是这一点：

- 纯函数值可以传给需要能力句柄的调用者（`read_with(MockClock::now)` 合法）；
- 带能力要求的函数值不能传给纯函数值参数的被调者，在实例化时拒绝（`read_without(SystemClock::now)` 编译失败）；
- 实现由调用点显式选择，没有隐式搜索、字典或派发表。

保守之处也很明确：即使传入纯的 `MockClock::now`，`read_with` 仍要声明 `uses { Clock }`。完整效果多态会把效果集做成泛型参数并推导子集关系，这一版刻意推迟了。

## 5. 变化四：给标量一个名字和不变量

Goose 的 `requires`/`ensures` 擅长函数级的索引、长度和结果约束，也能证明或检查它们。但如果想把“月份只能是 1 到 12”做成一个跟着值走的名字，在参数、结构体字段、数组元素里反复使用，就得在每个函数上重复写条件或写运行时代码。

Goosy 允许给标量别名附加 `where` 谓词：

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

struct Date { month: Month }

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() {
    let m: Month = 12;
    let s: SmallMonth = 6;
    let d = Date { month: 3 };
    print(quarter(m), " ", quarter(5), " ", s, " ", d.month, "\n");
}
```

谓词在编译期常量绑定的所有位置检查：`let`/`var`/`const` 初始化、赋值、实参、返回值、结构体字段、数组元素和参数默认值。下面这些都会在类型检查阶段被拦住：

```text
error: value 0 does not satisfy the refinement of type Month
error: value 13 does not satisfy the refinement of type SmallMonth
```

链式 refinement 会同时检查两层：派生类型报派生名，通过派生条件但不满足基类型时报基类型名。布局、大小和类型身份仍然是基标量，谓词只是编译期元数据。

它带来的实际价值是：

- **领域词汇可复用。** `Month` 写在函数参数、结构体字段、数组元素上都生效，不需要把同一个条件抄到每个 `requires` 里。
- **坏常量不必等到运行。** 对比 Blood 0.0.27：`Percent(101)` 编译通过、运行时 trap；Goosy 在类型检查阶段直接拒绝同一个常量。
- **没有运行时检查代码。** 这是和运行时校验 helper 的本质区别。

但它也有清晰边界：**只检查编译期常量**。`let x: Month = runtime_value;` 不会 trap，也没有 `.check` 方法、SMT 求解或与 `match` 穷尽性联动。运行时输入仍然要写普通的 `if` 或验证函数。

## 6. 把这些组合起来

下面这段程序把权限、静态 mock、显式句柄和 refinement 放在一起：

```goose
import std;

cap Clock;
cap Fs;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }
fn FixedClock::now() -> u64 { return 7; }
fn MemFs::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) -> u64 uses { Fs, Clock } {
    return Fs::write(v) + Clock::now();
}

fn test_save(v: u64) -> u64 provide { Clock = FixedClock, Fs = MemFs } {
    return Fs::write(v) + Clock::now();
}

fn read_with<Read>() -> u64 uses { Clock } { return Read(); }
fn read_without<Read>() -> u64 { return Read(); }

type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() uses { Clock, Fs } {
    let m: Month = 12;
    let s: SmallMonth = 6;
    print("real ", save(5), " mock ", test_save(5), "\n");
    print("handle ", read_with(Clock::now), " ",
          read_with(FixedClock::now), " ",
          read_without(FixedClock::now), "\n");
    print("values ", m, " ", s, " ", quarter(5), "\n");
}
```

输出：

```text
real 106 mock 14
handle 100 7 7
values 12 6 2
```

生成出来的 C 里没有能力表、mock 容器、handler 帧或 refinement 检查；函数布局和调用方式仍是 Goose 的样子。

## 7. 边界：什么时候用 Goose 原有工具

| 需求 | 更适合的工具 |
|---|---|
| 数组索引、长度、范围的入口/出口条件 | Goose `requires` / `ensures` |
| 消除边界检查、`abortfree` / `checkfree` 证明 | Goose `checkfree`、`abortfree`、`--claims` |
| 标出调用树需要哪些外部权限 | Goosy `cap` + `uses` |
| 在词法作用域里零开销替换实现 | Goosy `provide` |
| 调用者选择实现，同时禁止效应句柄流入纯代码 | Goosy 显式句柄 + `uses` |
| 给标量领域概念命名并拦截坏常量 | Goosy `type ... where` |
| 校验运行时输入、复杂关系或可变数据 | 普通 Goose 代码 / `requires`；refinement 只查常量 |

其余仍然不做的部分：独立于泛型函数值的自由 effect-row 变量与效果多态函数类型、运行时 refinement 检查、代数效应 handler 与 continuation、有状态 layer 生命周期。这些要么需要运行时表示，要么需要更大的语义/类型系统扩展；Goosy 只采纳了能静态擦除的部分。

## 8. 复现

在 `goosy/` 下：

```bash
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build

./build/goosy run samples/36_goosy_contracts.goose
./build/goosy run test/typing/goosy_capabilities.goose
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose

./build/goosy --check test/errors_tc/goosy_cap_missing_use.goose
./build/goosy --check test/errors_tc/goosy_cap_handle_missing_use.goose
./build/goosy --check test/errors_tc/goosy_refine_field.goose
./build/goosy --check test/errors_tc/goosy_refine_alias_chain.goose
```

完整规则见 [`goosy.md`](goosy.md)，更详细的 Goose/Goosy 对照见 [`goosy-beyond-goose.md`](goosy-beyond-goose.md)，设计来源与取舍见 [`blog-scala-blood-goosy.md`](blog-scala-blood-goosy.md)。

## 9. 结语

Goose 的价值是“无堆、可预测、零成本抽象”；Goosy 没有破坏这个根基，而是把三类原本靠约定维持的事实变成了可擦除的编译期检查：

> **权限写进签名，实现由边界静态接线，领域不变量挂在类型名上。**

对于使用者的直接收益是：代码审查能立刻看到权限边界；测试替换不必污染签名或改写全局状态；错误常量在编译期就被拦住。而对于运行时成本，所有这些都停在编译器前端。

## 更新：现在 Goosy 能做到 Goose 2026.6 做不到或做起来不够优雅的事情

能力系统已经从最初的三项演示继续扩展，新特性仍然保持“编译期可擦除、前端元数据”的边界：

- **能力接口显式操作签名。** Goose 2026.6 有 `requires`/`ensures` 和 claims 来描述值与 abort 性质，但没有“声明一次能力接口，所有实现必须提供匹配操作”的静态接口契约。Goosy 现在支持 `cap Clock { fn now() -> u64; }`，即使 `provide` 目标从未被调用，也会检查每个操作是否存在且签名兼容。
- **能力契约 refinement。** `type Port = u32 where ...` 可以出现在接口操作参数与返回值上；实现若写成普通 `u32`，就弱化了 `Port` 契约而被拒绝；通过默认或 `provide` 实现调用时仍保留 refinement 检查。Goose 的 `requires`/`ensures` 不能把可复用的命名标量契约挂到每个接口实现上。
- **局部词法 `provide` 与命名效果集合。** `provide { Clock = Mock } { ... }` 把静态替换限制在块作用域，嵌套函数继承绑定；`cap Io = { Clock, Fs };` 定义可复用能力束，`provide { Io = MockIo }` 用同一实现命名空间绑定整个束并检查所有成员。Goose 2026.6 只能手传函数值或使用运行时开关，签名污染或运行时状态难以避免。
- **效果多态泛型句柄。** `uses { F }` 在每次实例化时展开为 `F` 所绑定函数的能力集：纯函数可以直接调用 `apply(MockClock::now)`，而 `apply(SystemClock::now)` 需要 `Clock`。Goose 的泛型函数值携带类型，不携带能力需求。
- **上下文函数约束。** `F: fn() -> u64 uses { Clock }` 给泛型函数参数加上能力上界，实例化时拒绝超出上界的函数值。由于 Goose 函数值是编译期实体，“上下文函数类型”在 Goose 里以这种零运行时、可检查的形式落地。
- **能力审计接入 `--claims`。** Goosy 在现有 Goose `--claims` / `--claims-json` 报告中增加 `uses`、`provide`、能力调用与重定向信息，而不是另起报告。Goose 2026.6 的 `effects` 报告运行时效果（打印/线程/C 调用），无法回答“这个函数声明需要哪些权限、某个调用由哪次 `provide` 解析”。
- **refinement 常量传播与诊断。** 不可变局部变量和常量表达式会传播到 refinement fit site；保守范围/布尔分析拒绝明显不可满足谓词，并对冗余/恒真谓词告警。Goose 的证明器处理 `requires`/`ensures` 与数组/abort 事实，不提供这种可复用标量领域别名。

这些新特性同样没有引入堆、运行时字典、vtable、分派表、handler 帧、ABI 变更或运行时 refinement trap。Goosy 的强项是**静态能力/上下文契约与标量领域契约**；Goose 仍然更强于数组边界、长度与 abort 证明（`requires`/`ensures`、claims、`abortfree`/`checkfree`）。自由 effect-row 变量、能力代数/投影、能力图来源追踪与保守能力推断已列入 M6–M9 计划。

教程见 [中文](tutorial-capabilities-zh.md) / [English](tutorial-capabilities-en.md)，能力系统语义与研究综述见 [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md)。
