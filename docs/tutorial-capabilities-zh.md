# Goosy 能力系统教程（中文）

本教程介绍 Goosy 的编译期能力契约、精化类型、能力接口、效果集合、效果多态句柄和上下文函数约束。所有机制都只存在于编译期：生成的 C 中不包含能力字典、分派表、handler 帧或运行时 refinement 检查。

在 `goosy/` 目录下用 `./build/goosy run file.goose` 运行示例。

## 该用哪种机制

| 需求 | 机制 | 最有价值的场景 |
|---|---|---|
| 声明外部权限边界 | `cap`、`uses`、能力接口 | 让宿主/IO/数据库/网络权限在 API 边界显式、可审计 |
| 为测试或局部作用域替换实现 | 函数头 `provide Cap = Impl`、局部 `provide { ... } { ... }` | 确定性 mock、分层测试接线、无运行时分派表的静态适配器 |
| 复用能力需求集合或构建配置 | 能力包 `cap Io = { Clock, Fs };` | 平台配置（`Io`、`Full`）与 `Test`/`Prod` 构建变体 |
| 由调用方选择策略实现 | 泛型函数值句柄、`uses F`、上下文约束 | 高阶回调/包装器无需硬编码具体能力 |
| 给能力暴露更窄的视图 | 用普通能力接口转发到另一个能力 | 只读 `Fs` 投影作为库边界 |
| 给标量增加域约束 | 标量精化（`where`）+ 必要时运行时校验 | 单位/范围/端口/比例类型在常量和 API 契约处的检查 |
| 检查程序可能访问的外部权限 | `--claims`、`--claims-json`、`tools/capaudit.py` | CI 接口表面差异、未使用能力检查、来源解释 |
| 观测 mock 调用与确定性状态 | 缺省系统包 `capkit`（`import capkit;`） | 仅测试用的运行时追踪，以及确定性时钟/Fs/Env/Stdio mock |
| 让工具消费编译器语义 | `--hir-json` + Semantic Facts JSON | 工具、审计/缓存集成、编译器架构实验 |

## 1. 能力与 `uses`

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }

fn stamp() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    print(stamp(), "\n"); // 100
}
```

调用需要 `Clock` 的函数时，调用者必须在自己的 `uses` 中声明 `Clock`，或者在词法外层函数的 `uses` 中声明，或者由外层的 `provide` 消解。缺失时会编译报错：

```goose
fn pure() -> u64 { return Clock::now(); } // error: requires capability Clock
```

位置：`uses` 位于参数列表之后、返回类型之前（`fn f() uses Clock, Fs -> u64`）。
能力列表非空、以逗号分隔、不带花括号。`uses` 是显式的过近似，不从函数体推断；
它描述权限（Authority），不是运行时行为，运行时效果仍由 `effects`/claims 单独
表达。最有价值的场景是模块/API 边界：调用方和审查者必须显式看到函数可能触及的
每一项外部权限，同时不承担运行时证据成本。

## 2. 标量精化类型

```goose
type Month = u8 where self >= 1 && self <= 12;

fn main() {
    let m: Month = 12;       // 通过
    // let bad: Month = 13;  // error: value 13 does not satisfy Month
    print(m, "\n");
}
```

精化检查覆盖所有常量 fit site，包括不可变局部变量和常量表达式。明显不可满足的谓词会报错；冗余或恒真的谓词会给出警告。

高级规则：

- 链式精化（`type SmallMonth = Month where self <= 6;`）要求基础精化与派生精化
  同时成立；诊断会指出失败的别名。
- 谓词语言刻意保持很小并只在编译期求值；运行时输入值会直接按基础类型接受，
  不插入运行时检查。不可信运行时输入应使用 `requires`/`ensures` 或普通校验
  （见第 10 节）。
- 能力操作上的精化契约按结构化别名匹配，只做保守的契约一致性检查，不是通用
  SMT/蕴含证明器。

## 3. `provide`：静态选择实现

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn test_clock() provide Clock = MockClock -> u64 {
    return Clock::now(); // 编译期解析为 MockClock::now()
}

fn main() uses Clock {
    print("real ", Clock::now(), " mock ", test_clock(), "\n");
    var local: u64 = 0;
    provide { Clock = MockClock } {
        local = Clock::now(); // 局部词法 provide
    }
    print("local ", local, "\n");
}
```

输出：

```text
real 100 mock 7
local 7
```

`provide` 是词法名称解析，不是运行时 layer。它不会改写作用域内调用的、已经单独检查过的顶层辅助函数。

规范语法：

```goose
fn f() provide Clock = MockClock, Fs = MockFs uses Clock, Fs -> u64 { ... }
```

- 函数头 `provide` 绑定位于参数列表之后、`uses` 与 `-> 返回类型` 之前；多个绑定用
  逗号分隔。
- 局部语句形式保持 `provide { Clock = MockClock } { ... }`；花括号表示词法作用域
  边界。
- Provider 一致性是静态检查的：即使某个操作从未被调用，缺少操作或签名不兼容也会
  被拒绝。
- 最有价值的场景：确定性测试时钟/文件系统 mock、测试作用域内替换网络或存储适配器、
  以及在编译期静态接线嵌套 provider 层（见第 9 节）。如果希望顶层 helper 的函数体
  也被重定向，不要依赖调用点 `provide`：应使用嵌套函数或显式函数值句柄。

## 4. 能力接口与契约精化

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) uses Network -> Port { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test() provide Network = MockNetwork -> Port {
    return Network::connect(80);
}

fn main() uses Network {
    print(Network::connect(443), " ", test(), "\n");
}
```

- 实现命名空间必须为每个声明的操作提供兼容签名和精化契约的实现，即使从未调用。
- `MockNetwork::connect(p: u32)` 因为弱化了 `Port` 契约而被拒绝。
- `Network::connect(0)` 会被调用点的 `Port` refinement 检查拒绝。

接口细节：

- 默认实现位于能力命名空间中（`fn Network::connect`）。
- 操作参数名只是文档；同一操作名的多个重载组成一个参数化操作；即使从未调用，
  provider 也必须为每个操作通过一致性检查。
- 接口可以没有默认实现，完全依赖 `provide` 选择实现。
- 最有价值的场景：跨包保持稳定的能力边界，在测试/生产实现之间切换，同时保留
  `Port` 之类的精化契约。

## 5. 命名效果集合与 bundle

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn MockIo::now() -> u64 { return 7; }
fn MockIo::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) uses Io -> u64 { return Fs::write(v) + Clock::now(); }
fn test_save(v: u64) provide Io = MockIo -> u64 {
    return Fs::write(v) + Clock::now();
}

fn main() uses Io {
    print(save(5), " ", test_save(5), "\n"); // 106 14
}
```

`uses` 会递归展开效果集合；bundle `provide` 会把所有成员绑定到同一个实现命名空间（`Io = MockIo` 等价于 `Clock = MockIo, Fs = MockIo`）。

bundle 的详细行为与场景：

- 嵌套 bundle 会展平为按去重后的能力集合；成员顺序无关（当 `BC = { B, C }` 时，
  `cap N1 = { A, B, C };` 与 `cap N2 = { C, A, BC };` 等价）。
- 循环引用与未知成员会在解析阶段拒绝；空 bundle（`cap Pure = {};`）可用于 `uses`，
  但不能被 `provide`。
- bundle `provide` 会把一致性检查展开到每个成员实现。
- 最有价值的场景：多个函数复用平台级能力集合（`cap Io = { Clock, Fs };`），或用
  `cap Test = { Clock, Fs };` / `cap Prod = { Test };` 做构建变体，在测试中只写一条
  `provide` 绑定就切换整组 mock。
- 投影/转发可以用普通能力接口表达，无需新语法：

  ```goose
  cap ReadOnlyFs { fn read(v: u64) -> u64; }
  fn ReadOnlyFs::read(v: u64) uses Fs -> u64 { return Fs::read(v); }
  ```

  `ReadOnlyFs` 只暴露读权限；测试时可以用 `provide ReadOnlyFs = MemReadOnlyFs`
  替换它。

## 6. 效果多态句柄与上下文约束

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }

// F 实际绑定的能力集合通过 uses F 传递。
fn apply<F>() uses F -> u64 { return F(); }

// 上下文约束限制可以传给 F 的函数值。
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); } // 不需要能力

fn main() uses Clock {
    print(apply(Clock::now), " ", pure(), " ",
          bounded(Clock::now), " ", bounded(MockClock::now), "\n");
}
```

输出：

```text
100 7 100 7
```

纯调用者使用 `apply(SystemClock::now)` 会因为实例化需要 `Clock` 被拒绝；把使用 `Fs` 的函数传给 `bounded` 会因为超出约束 `uses Clock` 被拒绝。

高级用法需要注意：

- `uses F` 在每次实例化时展开为绑定到 `F` 的函数值的能力集合；纯句柄不需要权限，
  带能力的句柄传给纯调用者时会在实例化处被拒绝。
- 上下文约束 `F: fn() uses Clock -> u64` 是**能力上界**：实际传入函数值的有效能力
  必须是 `Clock` 的子集。Goose 函数类型中的参数/结果形状仍主要作为文档，只有
  `uses` 部分被强制检查。
- 上下文约束不会隐式给调用者增加能力：把实例化需求传递给调用者的仍是 `uses F`
  （或显式 `uses`）。
- 尾随块函数值与嵌套泛型转发参与同一套检查；这是效果多态的第一个务实切片。
- 最有价值的场景：重试/日志/事务包裹器从调用方接收带能力的策略实现；高阶库 helper
  不能索取超过允许范围的权限；显式策略句柄机制不需要运行时函数指针或字典。
- `provide` 可以在调用点消解带能力实例化的有效需求；完整 effect row 变量、显式
  并/子集约束、可存储且携带 `uses` 的函数类型仍推迟。

## 7. 用 claims 检查契约

```bash
./build/goosy check --claims test/typing/goosy_local_provide.goose
./build/goosy check --claims-json test/typing/goosy_local_provide.goose
```

有 capability 元数据的函数在文本报告中会出现 `uses`、`uses decl`（bundle 展开前的源码写法）、`provide`、`cap call`、`cap op`；JSON 报告对应 `uses`、`usesDeclared`、`provides`、`capabilityCalls`、`capabilityRedirects`。原有运行时 `effects`、abort 和 claim 信息仍在同一报告中。

外部工具 `tools/capaudit.py` 可以对这一能力表面做快照和版本差异：

```bash
./build/goosy check --claims-json file.goose > after.json
python3 tools/capaudit.py snapshot after.json --out surface.json
python3 tools/capaudit.py diff before.json after.json
```

完整的审计工作流：

```bash
python3 tools/capaudit.py graph after.json             # 文本能力图
python3 tools/capaudit.py graph after.json --dot       # 供 Graphviz 使用的 DOT
python3 tools/capaudit.py unused after.json            # 未使用的声明
python3 tools/capaudit.py explain after.json save      # 解析/来源解释
python3 tools/capaudit.py interface-hash after.json    # 稳定的接口哈希
```

最有价值的场景：CI 在函数契约变化时给出报告（`diff`）、审查某函数为何需要某能力（`explain`）、发现声明了能力但没有任何能力调用/重定向（`unused`）、追踪能力接口兼容性（`interface-hash`）。这些工具消费同一份 `--claims-json` 事实，不会引入第二套语义解释。

### 类型化 HIR 与 Semantic Facts

`goosy check --hir-json file.goose` 输出编译器内部的 P0.2 切片：Typed HIR 声明/能力/精化元数据以及 Semantic Facts（`goosy-hir-v0` JSON）。它面向工具、审计/缓存集成以及后续 Core IR 工作，不是运行时特性，也不改变生成的 C 代码。`tools/hir_check.py` 会将其与 `--claims-json` 及迁移 fixture 交叉校验。参见 [`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md)。

## 8. 命名空间能力与多模块边界

```goose
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now(), "\n");
}
```

能力名与操作遵循 Goose 限定名规则：能力可以位于命名空间中，调用使用限定形式 `ns::Cap::op(...)`，`uses`/`provide` 也使用相同的限定能力/provider 名。支持多段链式名称。

最有价值的场景：共享库拥有 `app::Clock` 而应用使用 `::Clock`；不同子系统避免命名冲突；在多模块大型程序中，限定 provider 命名空间让适配器身份保持显式。

## 9. 词法 provide 边界与分层 provider

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    let real = helper();
    var redirected: u64 = 0;
    var inherited: u64 = 0;
    provide { Clock = MockClock } {
        redirected = Clock::now();
        fn nested() uses Clock -> u64 { return Clock::now(); }
        inherited = nested();
    }
    print(real, " ", redirected, " ", inherited, " ", Clock::now(), "\n");
}
```

输出：

```text
100 7 7 100
```

边界规则是语义性的，而非实现细节：

- 局部块内的直接调用会被重定向。
- 块内声明的嵌套函数继承该绑定。
- 已单独检查的顶层辅助函数（`helper`）保持原有绑定 `Clock::now`；调用方的 `provide` 不会追溯改写它。
- 块结束后恢复外层绑定。
- 函数头 `provide` 作用于函数体及其内部声明的嵌套函数，但不作用于独立检查的外部辅助函数。

对于分层适配器，可在嵌套函数中嵌套 provider。例如外层函数 `provide Host = MockHost`，其内部的 `route` 辅助函数再叠加 `provide Http = MockHttp`；每个 provider 实现本身也可能需要能力，因此也要在外层作用域声明或 `provide` 这些能力。最有价值的场景：分层测试替身（host/传输/TLS/任务层）、无运行时服务容器的静态适配器、将 mock 接线隔离在单个词法作用域内。

## 10. 精化信任边界与运行时校验

```goose
type PositiveInt = i32 where self > 0;

cap Source { fn read() -> PositiveInt; }

fn Source::read() uses Source -> PositiveInt {
    var runtime_value: i32 = -1;
    return runtime_value; // 可接受：精化只检查编译期常量
}
```

请仔细理解这个边界：

- 精化在 fit site 检查编译期常量、可折叠的不可变局部变量和常量表达式。字面量错误（如 `Port = 0`）会被拒绝。
- 运行时值、可变变量、调用结果和外部输入会被精化类型直接接受，不插入运行时陷阱。能力操作返回精化结果是一种受信任的契约断言，不是运行时证明。
- 接口契约匹配只检查精化契约的结构相等，不是谓词之间的通用蕴含/子类型判断。
- 最有价值的场景：在文档化的常量位置与 API 契约中用精化做领域建模（端口、月份、比例、单位），而不可信的运行时输入则使用普通运行时校验、`requires`/`ensures`、`guard` 或显式校验。不要把精化当作沙箱或运行时输入验证器。
- 如果运行时值在使用前必须满足谓词，请显式校验，并只在受信任边界处将其赋值/返回为精化类型；同时用 `requires`/`ensures` 或周边代码记录该边界。

## 11. 用 `capkit` 测试与 mock

`capkit` 是缺省系统包（`import capkit;`），由普通固定容量 Goose 代码构成。它为 provider 提供确定性测试支持，且不会在生成运行时中增加能力数据：

```goose
import capkit;

cap Clock { fn now() -> u64; }
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}
fn stamp() uses Clock -> u64 { return Clock::now(); }

fn main() uses Clock {
    capkit::reset();
    capkit::set_test_clock(42);
    var mock: u64 = 0;
    provide { Clock = MockClock } { mock = Clock::now(); }
    var events: u8[>..] = [];
    capkit::report(events);
    print(stamp(), " ", mock, " ", capkit::count(), "\n");
    print(events[..]);
}
```

关键 API：

- 追踪：`record(cap, op, impl)`、`reset_audit()`、`count()`、`report(out)`。
- 确定性时钟：`set_test_clock`、`advance_test_clock`、`test_clock_now`。
- mock 状态：`reset()` 重置全部；`fs_write/fs_read/fs_writes`、`env_set/env_get/env_sets/env_gets`、`stdio_write/stdio_output/stdio_count`。

最有价值的场景：断言被重定向调用实际由哪个 provider 命名空间应答（`capkit::report`）、确定性时间相关测试、复现多步 Fs/Env/Stdio mock 交互，以及用单一 provider 命名空间测试生产/测试 bundle（`samples/47_goosy_capkit_trace.goose`、`samples/48_goosy_capkit_mocks.goose`）。缓冲区状态是普通固定大小的包数据，属于可重置状态；它不是能力字典或运行时派发层。

## 12. 仍然显式与暂缓的部分

- `uses` 表达的是能力需求（Authority），不是计算效果行；运行时行为仍由普通 `effects`/claims 表达。
- 公共 API 契约保持显式；不引入 Scala 式隐式解析或全局能力搜索。
- 精化只检查编译期常量；运行时输入校验仍留在普通代码 / `requires` / `ensures` / `guard` 中。
- 在既定模型上已实现的高级部分：能力接口与 provider 一致性、能力 bundle 与转发接口、局部词法 `provide`、效果参数 `uses F`、上下文函数约束、操作上的精化契约、claims/capaudit、缺省 `capkit`，以及编译器 HIR/Semantic Facts 切片。
- 暂缓/冻结：自由 effect-row 变量、泛型函数值之外的完整 row 多态、隐式能力推断、运行时 handler/DI 层、运行时精化陷阱/SMT 求解、精化感知的穷尽性检查、可存储且携带 `uses` 的函数类型。参见 [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md)、[`goosy-roadmap.md`](goosy-roadmap.md) 和 [`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md)。

English version: [`tutorial-capabilities-en.md`](tutorial-capabilities-en.md).
