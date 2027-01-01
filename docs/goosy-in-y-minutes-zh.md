# Lean Goosy 速览（Y 分钟）

这是一份 Goosy 精简导览。Goosy 是 Goose 的分支，加入仅在编译期检查、生成 C
中完全擦除的能力契约、标量精化类型、静态 `provide` 以及效果多态函数值句柄。
不引入堆分配、运行时能力字典、派发表、handler 栈帧或运行时精化陷阱。

在 `goosy/` 目录下用 `./build/goosy run file.goose` 运行示例。核心语言完整导览见
[`../samples/01_tour.goose`](../samples/01_tour.goose)；能力系统参考见
[`goosy.md`](goosy.md) 与 [`tutorial-capabilities-zh.md`](tutorial-capabilities-zh.md)。

## 1. Hello、值与控制流

```goose
fn total(xs: i64[:]) -> i64 {
    var t = 0;
    for x in xs { t += x; }
    return t;
}

fn main() {
    let answer = 42;                 // 不可变；可变用 var
    var xs: i64[>..] = [];           // 只能增长的 inline 数组
    for i in 5 { xs.push(i * i); }   // 0, 1, 4, 9, 16
    let label = if answer > 10 { "big" } else { "small" };
    let level = match answer { 0 => "zero", 1..50 => "low", _ => "high" };
    print(label, " ", level, " ", total(xs)); // big low 30
}
```

- `let` 绑定常量，`var` 绑定变量；整数字面量按上下文适配（默认 `i64`）。
- 数组是内联紧凑数据：固定 `T[N]`、只增长 `T[>..]`、可增减 `T[>..<]`、
  容量受限 `T[..N]`、变长 `T[]`；`T[:]` 是非持有切片。
- `if`、`match`、`block` 是表达式；`guard cond else { ... }` 的 else 必须离开
  当前流程（`break`/`return`）。
- struct 是扁平值；enum 是封闭变体，`match` 做穷尽匹配。

## 2. 函数、泛型与内存

```goose
import std;

fn larger(a, b) { if a > b { a } else { b } }       // 隐式泛型
fn exchange<T>(var a: T, var b: T) { let t = a; a = b; b = t; }

struct Point { x: f64, y: f64 }

fn main() {
    var pts: Point[>..] = [];
    pts.push(Point { 1.0, 2.0 });                    // inline struct
    var p .= pts[0];                                 // 增长后引用仍有效
    p.x += 0.5;
    var text: u8[>..] = [];
    format(text, "points=", pts.len, " first x=", pts[0].x);
    print(text, " ", larger(3, 7));
}
```

- 无类型参数就是泛型；`fn f<T>(...)` 可显式要求多个参数类型一致。
- 数据位于数据栈；只增长数组增长时，已有引用保持有效。没有 `new`、GC、堆。
- 字符串就是 `u8` 数组；`str`/`format` 构造文本，`print` 渲染值。
- 函数值是编译期参数（`F(...)`），不是运行时函数指针。

## 3. 能力与 `uses`

```goose
cap Clock;
cap Fs;

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 1; }

fn stamp() uses Clock -> u64 { return Clock::now(); }
fn save(v: u64) uses Fs, Clock -> u64 { return Fs::write(v) + Clock::now(); }

// 拒绝：call to Clock::now requires capability Clock, which is not
// declared in the uses of pure and not provided here.
// fn pure() -> u64 { return Clock::now(); }

fn main() uses Clock, Fs {
    print(stamp(), " ", save(5)); // 100 106
}
```

- `cap` 声明权限边界；`Cap::op(...)` 是能力操作。
- `uses` 位于参数列表之后、`-> 返回类型` 之前，逗号分隔且非空：
  `fn f() uses Clock, Fs -> u64`。
- `uses` 是对所需**权限（Authority）**的显式过近似，不是运行时效果行；
  运行时行为仍由 Goose `effects`/claims 表达。
- 只有当调用方在 `uses` 中声明该能力，或被外层 `provide` 消解时，调用才合法。

## 4. 标量精化类型

```goose
type Month = u8 where self >= 1 && self <= 12;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;

fn quarter(m: Month) -> u8 { return (m - 1) / 3 + 1; }

fn main() {
    let m: Month = 12;               // 合法
    // let bad: Month = 13;          // 编译错误：value 13 does not satisfy ...
    let small: SmallMonth = 6;       // 同时满足 Month 与 self <= 6
    let ratio: Ratio = 0.5;
    print(quarter(m), " ", m, " ", small, " ", ratio);
}
```

- 精化只作用于标量基础类型（整数、浮点、bool），运行时布局与基础类型一致。
- 谓词在编译期对常量、可折叠不可变局部变量和常量表达式求值；不可满足谓词报错，
  冗余谓词警告。
- 运行时值、可变变量、能力操作结果会被精化类型接受而不插入运行时陷阱。
  不可信运行时输入应显式校验，或使用 `requires`/`ensures`、`guard`。

## 5. 静态 `provide`

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 { return 7; }
fn helper() uses Clock -> u64 { return Clock::now(); }

fn pure_now() provide Clock = MockClock -> u64 { return Clock::now(); }

fn main() uses Clock {
    let real = helper();
    var local: u64 = 0;
    provide { Clock = MockClock } {
        local = Clock::now();
        fn nested() uses Clock -> u64 { return Clock::now(); }
        local = local + nested();
    }
    print(real, " ", pure_now(), " ", local, " ", Clock::now()); // 100 7 14 100
}
```

- 函数头形式：`fn f() provide Cap = Impl, ... uses ... -> T`；即使某操作从未
  被调用，provider 也必须满足能力接口。
- 局部形式保留花括号：`provide { Cap = Impl } { ... }`，仅在该词法作用域内
  重定向，块结束后恢复外层绑定。
- 词法 `provide` 边界：块内直接调用及块内声明的嵌套函数被重定向；独立检查过的
  顶层 helper 保持原绑定。分层适配器可通过嵌套函数逐层叠加 provider。

## 6. 能力接口与能力 bundle

```goose
type Port = u32 where self > 0 && self < 65536;

cap Clock { fn now() -> u64; }
cap Net { fn connect(port: Port) -> Port; }
cap Io = { Clock };
cap Full = { Io, Net };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Net::connect(p: Port) uses Net -> Port { return p; }
fn MockFull::now() -> u64 { return 7; }
fn MockFull::connect(p: Port) -> Port { return p; }

fn deploy(p: Port) uses Full -> u64 { return Net::connect(p) + Clock::now(); }

fn test_deploy(p: Port) provide Full = MockFull -> u64 {
    return Net::connect(p) + Clock::now();
}

fn main() uses Full {
    print(deploy(443), " ", test_deploy(443)); // 543 450
}
```

- 接口列出操作签名；默认实现位于能力命名空间（`fn Clock::now`）；被 `provide`
  指定的命名空间需通过操作一致性及精化契约检查。
- 能力 bundle 递归展平为去重的能力集合，成员顺序无关。
  `provide Io = MockIo` 把每个成员绑定到同一命名空间。
- 更宽的权限集合可满足更窄的需求（`Full ⊇ Io`）。
- 投影/转发用普通能力接口转发到另一个能力即可，无需新语法。

## 7. 显式句柄、效果多态与上下文约束

```goose
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }
fn SystemClock::now() uses Clock -> u64 { return 10; }
fn MockClock::now() -> u64 { return 20; }

// 显式句柄：调用方选择函数值。
fn choose<Read>() uses Clock -> u64 { return Read(); }

// `uses F` 在每次实例化时展开为 F 实际捕获的能力。
fn twice<G>() uses G -> u64 { return G() + G(); }

// 上下文上界：传入函数的有效能力必须是 Clock 的子集。
fn bounded<F: fn() uses Clock -> u64>() uses F -> u64 { return F(); }

fn main() uses Clock {
    let a = choose(MockClock::now);
    let b = twice(SystemClock::now);
    let c = bounded() { Clock::now() }; // 尾随块函数值
    print(a, " ", b, " ", c);           // 20 20 100
}
```

- 显式句柄就是普通的编译期函数值参数，没有隐式能力搜索。
- `uses F` 把句柄实际能力传给调用方与包装器；纯调用方只能传纯句柄。
- `F: fn() uses Bound -> T` 是泛型参数的能力上界；函数类型中只有 `uses` 部分
  被强制检查。尾随块函数值遵循同一套检查。
- 暂缓：自由 effect-row 变量、独立并/子集约束、可存储且携带 `uses` 的函数类型。

## 8. 命名空间与能力组合

```goose
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now());
}
```

能力、操作与 `provide` 目标都使用 Goose 限定名，支持多段链式名称。

同样的静态规则可与 Goose 其他特性组合：

```goose
cap Clock;
fn Clock::now() uses Clock -> u64 { return 10; }

coro fn tick() uses Clock yield u64 { yield Clock::now(); }

fn work() uses Clock -> u64 {
    defer { print("cleanup"); }      // 能力调用遵循外围函数的 `uses`
    return Clock::now();
}
```

- `coro fn` 检查函数体的 `uses`，并在构造/resume 时传播需求。
- `defer` 块中的能力调用使用外围函数的 `uses`。
- 线性句柄与能力可组合：消费 `linear` 值与调用能力操作都受静态检查。
- `thread_fn worker() uses Clock { ... }` 在 `thread_spawn` 处要求调用方具备 `Clock`。

## 9. 用 `capkit` 测试

`capkit` 是缺省系统包（`import capkit;`），由普通固定容量 Goose 代码实现：

```goose
import capkit;

cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn MockClock::now() -> u64 {
    capkit::record("Clock", "now", "MockClock");
    return capkit::test_clock_now();
}

fn main() uses Clock {
    capkit::reset();
    capkit::set_test_clock(42);
    var t: u64 = 0;
    provide { Clock = MockClock } { t = Clock::now(); }
    var events: u8[>..] = [];
    capkit::report(events);
    print(t, " ", capkit::count(), " ", events[..]);
}
```

- 追踪：`record(cap, op, impl)`、`reset_audit()`、`count()`、`report(out)`。
- 确定性时钟：`set_test_clock`、`advance_test_clock`、`test_clock_now`。
- mock 状态：`reset()`、`fs_write/fs_read/fs_writes`、
  `env_set/env_get/env_sets/env_gets`、`stdio_write/stdio_output/stdio_count`。
- 它不会向生成的 C 添加能力数据；状态只是普通包数据。

## 10. 检查程序与编译器语义

```bash
./build/goosy check --claims file.goose           # 文本契约报告
./build/goosy check --claims-json file.goose       # JSON 契约报告
./build/goosy check --hir-json file.goose          # 类型化 HIR + Semantic Facts

python3 tools/capaudit.py snapshot after.json --out surface.json
python3 tools/capaudit.py diff before.json after.json
python3 tools/capaudit.py graph after.json [--dot]
python3 tools/capaudit.py unused after.json
python3 tools/capaudit.py explain after.json save
python3 tools/capaudit.py interface-hash after.json
```

- claims 报告包含 `uses`、`usesDeclared`（bundle 展开前的源码写法）、
  `provides`、`capabilityCalls`、`capabilityRedirects`。
- `--hir-json` 输出编译器 P0.2 类型化 HIR 与 Semantic Facts 切片
  （`goosy-hir-v0`），服务于工具、审计/缓存集成和后续 Core IR 工作，
  不改变生成的 C 代码。
- `tools/capaudit.py` 消费同一份 `--claims-json` 事实，用于 CI 差异、
  来源解释、未使用能力检查与接口哈希。

## 11. 仍然显式或暂缓的部分

- `uses` 是权限（Authority），不是效果行；公共接口保持显式。
- 精化谓词只检查编译期常量；不引入运行时精化陷阱或 SMT 求解。
- 没有隐式能力解析、运行时 handler/layer 或 DI 容器。
- 暂缓/冻结：自由 effect-row 变量、完整 row 多态、隐式推断、运行时输入精化保证、
  精化感知穷尽性检查、可存储且携带 `uses` 的函数类型。

详见 [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md)、
[`goosy-roadmap.md`](goosy-roadmap.md) 和
[`goosy-compiler-tech-selection.md`](goosy-compiler-tech-selection.md)。

English version: [`goosy-in-y-minutes-en.md`](goosy-in-y-minutes-en.md).
