# 从 Scala 上下文抽象到 Blood 服务层：Goosy 采纳了什么，没采纳什么

**作者：** Simon Zheng

**日期：** 2026-12-30

**对象：** Blood 0.0.27（`anomalyco/blood`，`dev` 分支 clone `d2dadbd`；安装版版本串 `blood 0.0.27 (#fcb6d629, store vintage #b6a0044a)`）、旧 Blood 0.2.0（`jkindrix/blood`，commit `3ceccbd`）、Goosy（Goose 的 `goosy/` 分支）

## 0. 先说结论

Blood 0.0.27 没有直接使用 Scala 3 的 `given`/`using` 语法，其文档也没有把语言设计归功于 Scala。本文讨论的“Scala 技术”，指的是在 Scala 3 及 Scala 生态中成熟起来的一类设计方法：

1. **上下文抽象 / 能力传递（contextual abstraction / capability passing）**：用 `given`/`using`、context function、实验性的 capture checking、`CanThrow[E]` 等方式，把“这个函数需要什么权限、什么上下文”写进签名；
2. **类型级不变量（refinement / opaque types / contracts）**：用 `opaque type`、refinement 库（如 `refined`、Iron）以及 `require`/`ensuring`，把值的约束写进类型或契约；
3. **类型类与派生（type class / derives）**：用 `trait` + `given`/`using` 或 `derives` 做静态多态和样板代码生成；
4. **ADT、模式匹配与扩展方法**：`enum`、穷尽 `match`、extension method 等。

其中，**Blood 与 Scala 思想最接近、也最值得讨论的是第 1 类**：Blood 0.0.27 的 `service`、`needs`、`layer`、`provide` 本质上是一套编译期完成的服务/能力接线系统。它把“函数需要什么服务”写在签名里，把“用哪个实现”放在根入口或测试边界，由编译器检查并提供实现。这与 Scala 3 的 context function / `given` + `using`、以及 ZIO 的 `ZLayer` 思路属于同一技术家族。

Goosy 的选择可以概括为一句话：

> **Goosy 保留了“静态能力契约”和“常量级 refinement”这两条可以在前端完全擦除的主干，放弃了需要运行时状态、运行时控制流或完整类型系统扩展的部分。**

这不是说 Blood 的其他特性没有价值，而是 Goosy 的目标决定了边界：它必须继续遵守 Goose 的无堆分配、数据栈、零运行时开销、单一 C 后端和尽量少改动上游编译器的约束。

---

## 1. Scala 系技术的价值，以及它们在 Blood 中的形态

### 1.1 上下文抽象与能力接线：让依赖和权限出现在签名里

在 Scala 3 中，可以这样表达“这个函数需要 `Clock`”：

```scala
trait Clock:
  def now(): Long

def stamp(using clock: Clock): Long = clock.now()

given Clock with
  def now(): Long = 100L
```

在测试里换一个实现，只需要在局部作用域提供一个不同的 `given`：

```scala
def fixedStamp: Long =
  given Clock with
    def now(): Long = 7L
  stamp
```

这套技术的价值不在语法糖本身，而在以下几点：

- **依赖可见。** `stamp` 的签名直接告诉调用者：我需要一个 `Clock`。不需要读函数体，也不需要猜测某个全局单例从哪里来。
- **边界装配。** 业务函数只声明需要什么；真正选择 `Live` 还是 `Mock` 的代码集中在入口或测试边界。
- **测试可替换。** 测试不需要 monkey patch、不需要启动依赖注入容器，只需在局部作用域换成内存/固定实现。
- **编译期检查。** 调用方必须能提供一个合适的上下文；缺少提供者会编译失败，而不是运行时出现空指针或“忘了初始化”。

Blood 0.0.27 把这种思想做成了语言中的服务层。下面是一个可以直接在 Blood 0.0.27 中运行的最小例子：

```blood
// Blood 0.0.27
namespace blog.clock

service Clock {
    fn now() -> u64
}

layer Clock.Live: Clock {
    fn now() -> u64 { 100 }
}

layer Clock.Fixed: Clock {
    fn now() -> u64 { 7 }
}

fn stamp() -> u64 needs { Clock } {
    Clock.now()
}

test "clock wiring" {
    assert provide { Clock.Live } { stamp() } == 100
    assert provide { Clock.Fixed } { stamp() } == 7
}
```

这里的关键机制是：

- `service Clock` 定义能力接口；
- `layer Clock.Live` / `Clock.Fixed` 提供实现；
- `fn stamp() needs { Clock }` 把所需能力写进签名；
- `provide { Clock.Fixed } { stamp() }` 在局部/根作用域完成接线；
- 编译器在编译期解析服务调用，不需要虚表或运行时服务定位器。

Blood 比 Scala 3 的 `given`/`using` 更进一步的地方在于：

- 服务可以有 **默认 layer**（`service S default L`）；
- 一个 `provide` 块中会 **拓扑排序** 多个服务的依赖，并按构造逆序（LIFO）清理有状态的 layer；
- layer 可以有状态参数、`let` 步骤、`fails` 失败声明以及 `defer`/`errdefer` 清理；
- `provide { S.Wrap, S.Live }` 可以形成包装/中间件栈；
- 包级 `caps` 可以限制一个包允许声明或提供的宿主能力，FFI 服务也走同一套账本。

这些是 Scala 的上下文抽象、ZIO 的 `ZLayer`、以及能力式权限系统共同追求的价值：**把“需要什么能力”和“谁来提供能力”从运行时约定提升到编译期契约。**

### 1.2 Refinement types 与运行时契约：把不变量放进类型

Scala 生态中常见两种做法：

- 用 `opaque type`/新类型包装领域概念，避免 `u64` 和 `Percent` 混用；
- 用 `refined`/Iron 之类的库定义 `Percent` 必须满足 `self <= 100`，或者用 `require`/`ensuring` 在运行边界检查契约。

Blood 0.0.27 直接把 refinement 做进了语言：

```blood
// Blood 0.0.27
namespace blog.percent

type Percent = u64 where self <= 100

pub fn main() {
    let p = Percent(75)       // 合法
    let x = Percent.check(50) // Option：Some(50)
    let bad = Percent(101)    // 编译通过，运行时 trap，退出码 101
}
```

Blood 的文档和实际行为表明：

- `where` 可以给整数等基础类型附加谓词；
- 对字面量或沿路径已受保护的值（例如 `if n <= 100 { ... }` 里的 `n`），检查器可以静态证明；
- 证明不了时，`Percent(n)` 在运行时 trap，`Percent.check(n)` 返回 `Option`，或者给出 `type_mismatch` 并提示改用其中一种方式；
- `requires`/`ensures` 是在函数入口/出口执行的运行时契约，不保证对所有情况做静态证明，但能为边界检查提供统一入口，并给优化器提供信息。

价值很明确：**领域不变量不再散落在每个调用点的 `if` 里，而是集中在类型定义和函数契约上；该静态证明的静态证明，证明不了的至少在一个明确边界上失败。**

代价也很明确：需要谓词语言、常量求值或 SMT/区间分析、运行时检查代码，以及和所有权、布局、代码生成的交互。这正是 Goosy 必须谨慎处理的部分。

### 1.3 受检错误/效果行：把“会怎么失败”也写进签名

Blood 0.0.27 用 `fails { E }` 声明函数的失败集合，用 `?` 传播、`??` 提供默认值、`catch` 穷尽处理：

```blood
// Blood 0.0.27
struct TooBig { n: u64 }

fn checked(n: u64) -> u64 fails { TooBig } {
    if n > 100 { fail TooBig { n } } else { n }
}

fn use(x: u64) -> u64 {
    checked(x) ?? 100
}
```

它与 Scala 3 的 `CanThrow[E]`/能力式异常跟踪、以及 ZIO 等 effect 系统在目标上相似：错误不是隐藏的控制流，而是签名的一部分；调用者必须传播或处理；`defer`/`errdefer` 让资源清理和普通/失败路径绑定。

这部分是否算“Scala 技术”有争议（Blood 的语法与错误模型也有 Rust/函数式语言影响），但它和上下文能力、refinement 一样，属于“把约束写进类型、把运行时事故前移”的同一设计方向。

### 1.4 其他相关技术：type class、ADT、模式匹配、结构化并发

Blood 还提供 `trait`/`impl`、`@derive(...)`、`enum` + 穷尽 `match`、点式方法（类似 Scala extension method / UFCS）、`needs { std.tasks.Tasks }` 的任务服务、`race`/scope 等。

这些特性里，有些更接近 Rust/Julia 的谱系，不能全部算作“Scala 技术”。但它们在工程价值上一致：

- `trait`/`impl`/`@derive`：静态多态和样板生成，避免手写重复分发；
- `enum`/`match`：用类型表达状态，编译器检查穷尽性；
- 扩展/点式方法：把操作挂到类型上，调用处更接近自然语言；
- 结构化并发和可测试的 `Tasks` 服务：并发作用域、取消和确定性测试。

**小结：** Blood 真正从 Scala 系技术中吸收得最深的是“**能力/上下文写在签名里，在边界显式接线，尽量在编译期解决**”这一套方法论。Goosy 采纳的正是这套方法论中能静态擦除的部分。

---

## 2. Goosy 采纳了什么

Goosy 是 Goose 的硬分叉扩展，核心约束是：所有新增内容只存在于前端元数据，不增加堆、不改变值布局、不改变 ABI、不生成运行时检查或派发表。Goosy 把 Blood 风格的特性缩减成四个优先级：

| 优先级 | Goosy 特性 | 状态 |
|---|---|---|
| P0 | `cap` 声明与 `uses { ... }` 能力契约 | 已实现 |
| P1 | 标量 refinement 类型 `type T = Base where ...` | 已实现（仅编译期常量） |
| P2 | 静态能力提供 `provide { Cap = Impl }` | 已实现（词法、编译期重定向） |
| P3 | 显式能力句柄（显式函数值参数） | 已实现；完整效果多态推迟 |

下面逐项说明，并给出可运行/可检查的例子。

### 2.1 P0：`cap` + `uses` —— Blood `needs` / Scala 上下文需求的静态化

Goosy 把能力建模为不透明的编译期标签，把操作建模为普通命名空间函数：

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } {
    return 100;
}

fn stamp() -> u64 uses { Clock } {
    return Clock::now();
}

fn main() uses { Clock } {
    print(stamp(), "\n");
}
```

调用规则很直接：调用一个 `uses { Clock }` 的函数时，调用点必须满足以下条件之一：

1. 当前函数（或词法上的外层函数）自己的 `uses` 包含 `Clock`；
2. 当前词法作用域处在某个 `provide { Clock = Impl }` 之内。

否则编译失败。例如：

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 1; }

fn main() {
    print(Clock::now(), "\n");
}
```

报错为：

```text
error: call to Clock::now requires capability Clock, which is not declared in the uses of main and not provided here
```

这套规则和 Blood 0.0.27 的 `needs { ... }` 对应；和 Scala 的 `using`/context function 对应的是“需求进入签名、由调用链传播/由边界提供”的结构。Goosy 的具体差异是：

- `cap` 只是一枚编译期标签，不声明操作签名；操作就是 `Cap::op` 形式的普通函数；
- 调用方 `uses` 是**显式的过近似**，不会自动推断最小效果集；
- 全局初始化器没有外层函数可声明 `uses`，因此要么被 `provide` 覆盖，要么被拒绝；
- 检查覆盖直接调用、重载/标签分发分支，以及泛型函数值实例化后的调用（见 P3）；
- **没有运行时表示**：不改变函数调用约定，不生成代码。

Value：它用极低的实现成本把“这个函数可能调用时钟/文件系统/网络”变成签名级事实。测试可以通过 `provide` 明确替换实现，而不需要全局状态或运行时代理。

### 2.2 P2：`provide` —— 词法级静态接线，而不是完整 layer 系统

Goosy 的 `provide` 是函数声明上的子句，作用域是整个函数体（包括内部嵌套函数）：

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn FixedClock::now() -> u64 { return 7; }

fn stamp() -> u64 uses { Clock } {
    return Clock::now();
}

fn fixed_stamp() -> u64 provide { Clock = FixedClock } {
    return Clock::now();   // 编译期重定向到 FixedClock::now
}

fn main() uses { Clock } {
    print(stamp(), " ", fixed_stamp(), "\n");  // 输出：100 7
}
```

多个能力可以在一行绑定（下面假设 `MockClock`、`MockFs` 与 `Fs::write` 已定义）：

```goose
fn pure_save(v: u64) -> u64
    provide { Clock = MockClock, Fs = MockFs } {
    return Fs::write(v) + Clock::now();
}
```

嵌套作用域通过嵌套函数表达：

```goose
cap Host;
cap Http;

fn Host::origin() -> u8[:] uses { Host } { return "live://"; }
fn MockHost::origin() -> u8[:] { return "http://localhost:8080"; }
fn Http::get(base: u8[:], path: u8[:]) -> u64 uses { Http } {
    return 200 + (base.len as u64) + (path.len as u64);
}
fn MockHttp::get(base: u8[:], path: u8[:]) -> u64 {
    return 100 + (base.len as u64) + (path.len as u64);
}

fn mock_routes() -> u64 uses { Http } provide { Host = MockHost } {
    fn route(path: u8[:]) -> u64 uses { Host, Http } provide { Http = MockHttp } {
        return Http::get(Host::origin(), path);
    }
    return route("/1") + route("/healthz");
}

fn main() uses { Host, Http } {
    print(mock_routes(), "\n");   // 252
}
```

解析规则：

- `provide` 属于当前函数及其词法内嵌函数；
- 在当前作用域调用 `Cap::op(...)` 时，如果存在 `Cap = Impl`，就直接把调用解析为 `Impl::op(...)`；
- 如果 `Impl` 命名空间没有对应函数，报错；
- 之后仍按普通函数调用检查参数/返回类型；
- `provide` 不能加在 `extern fn` 上（没有函数体可作用域）；
- 重复能力、未知能力、未知实现命名空间在声明解析阶段拒绝。

**和 Blood 的关键差异**：Blood 的 `provide { Layer } { ... }` 是块级表达式，且 layer 可以带状态、执行步骤并参与清理；Goosy 的 `provide` 只是函数头部的词法名字重定向，没有 layer 对象、没有运行时状态、没有依赖图拓扑排序、没有自动 LIFO 清理。

这也带来一个必须知道的限制：**`provide` 不会重写已经单独检查过的顶层被调函数。** 例如：

```goose
fn helper() -> u64 uses { Clock } { return Clock::now(); }

fn fixed_stamp() -> u64 provide { Clock = FixedClock } {
    return helper();   // helper 内部仍按自己的声明检查/解析，不会被 provide 改写
}
```

如果实现选择必须由调用者决定，就需要用 P3 的显式句柄，或者在提供者内部声明嵌套函数。Goosy 文档和样例 44 正是这样表达嵌套 layer 的。

### 2.3 P1：标量 refinement —— 只做常量级静态检查

Goosy 支持标量基类型上的 `where`：

```goose
type Month = u8 where self >= 1 && self <= 12;
type Even = i32 where self % 2 == 0;
type SmallMonth = Month where self <= 6;
type Ratio = f64 where self >= 0.0 && self <= 1.0;
type Flag = bool where self;

fn quarter(m: Month) -> u8 {
    return (m - 1) / 3 + 1;
}

fn main() {
    let ok: Month = 12;
    let small: SmallMonth = 6;
    let ratio: Ratio = 0.5;
    print(quarter(ok), " ", quarter(5), " ", small, " ", ratio, "\n");
}
```

规则：

- 基类型必须是整数、浮点或布尔标量；数组、结构体、引用、其他复合类型不支持，避免牵动布局/数据栈；
- 谓词语言只有 `self`、字面量、一元 `+ - ! ~`、算术、移位、位运算、比较、`&&`/`||`，不接受变量、函数调用、字段访问等；
- 常量值在绑定到 refinement 类型的所有“fit”位置检查：`let`/`var`/`const` 初始化、赋值、函数参数、返回值、结构体字段、数组元素、参数默认值；
- 支持 refinement 链（`SmallMonth` 基于 `Month`），两层谓词都必须满足；
- 非常量值（变量、调用结果等）**不拒绝**：Goosy 目前只检查编译期可求值的常量；
- 没有运行时 `.check` 方法、没有 SMT、没有与 `match` 穷尽性的集成；
- 布局、大小、类型身份仍然是基标量，谓词只是编译期元数据。

被拒绝的常量会得到明确诊断：

```text
$ ./build/goosy --check bad.goose
bad.goose:2: error: value 101 does not satisfy the refinement of type Percent
```

这里正好体现 Goosy 和 Blood 0.0.27 的故意差异：

| 场景 | Blood 0.0.27 | Goosy |
|---|---|---|
| `Percent(101)`（常量 101 绑定到 `Percent = u64 where self <= 100`） | 编译通过，运行时 trap，退出码 101 | 类型检查阶段拒绝，退出码 1 |
| 非常量 `n` | `Percent(n)` 可能运行时 trap；`Percent.check(n)` 返回 `Option`；部分受保护路径可静态证明 | 接受，不插入运行时检查 |
| 谓词能力 | 整数基础类型，字面量/守卫路径可证明；文档说明并非通用静态证明系统 | 只做小型常量求值器，仅 `self`/字面量/运算 |
| 运行时代码 | 构造器 trap；`requires`/`ensures` 运行时契约 | 零生成代码 |

Value：Goosy 用非常小的前端代价，把“这个 `u8` 其实必须是月份”这种领域约束放在类型别名上，并在编译期拦住明显的常量错误。它明确不承诺运行时输入校验；需要校验外部输入时仍应写普通运行时辅助函数（例如样例 43 的 `percent_ok(n)` 仅用于模拟 Blood `.check` 的可观察结果）。

### 2.4 P3：显式能力句柄 —— 显式的 context function，而不是隐式字典

完整效果多态（把效果集作为泛型参数、做并集/子集约束、函数类型携带效果行）在 Goosy 中没有实现。Goosy 给出的中间方案是把实现作为普通的泛型函数值参数显式传入：

```goose
cap Clock;

fn SystemClock::now() -> u64 uses { Clock } { return 10; }
fn MockClock::now() -> u64 { return 20; }

// 显式句柄参数；uses 是保守标注，覆盖被调用句柄可能使用的所有能力。
fn read_with<Read>() -> u64 uses { Clock } {
    return Read();
}

// 不声明能力的调用者只能接收“纯”句柄。
fn read_without<Read>() -> u64 {
    return Read();
}

fn main() uses { Clock } {
    print(read_with(SystemClock::now), " ",
          read_with(MockClock::now), " ",
          read_without(MockClock::now), "\n");
}
```

输出：

```text
10 20 20
```

性质：

- 调用者在每个调用点显式选择实现；Goosy 不做隐式搜索，不生成字典/证据表，不发生动态分发；
- 使用能力的函数值必须满足被调者对 `uses` 的要求：`read_without(SystemClock::now)` 在实例化时被拒绝；
- 但 `read_with` 即使传入纯的 `MockClock::now`，也必须声明 `uses { Clock }`，因为 `uses` 不会按具体句柄自动收窄；
- `provide` 可以在调用点消解被调者的 `uses` 要求。

与 Scala 对比：Scala 的 context function 让上下文通过 `using` 隐式传递，编译器负责解析 `given`；Goosy 的显式句柄则把同一个“上下文参数”彻底显式化，等价于把 `using` 参数改写成普通参数并做单态化。它牺牲了便利性，换来了零运行时开销、无需隐式搜索/字典构造，以及更可控的编译模型。

### 2.5 已采纳特性的映射表

| Blood / Scala 系概念 | Goosy 对应物 | 采纳程度 |
|---|---|---|
| Blood `needs { Service }`；Scala `using`/context function 的需求声明 | `cap C;` + `fn ... uses { C }` | 采纳静态契约部分 |
| Blood `provide { Layer } { ... }`；Scala `given` + 局部作用域 | `fn ... provide { C = Impl }` | 采纳词法编译期重定向；无 layer 值/状态/生命周期 |
| Blood `type T = Base where ...`；Scala `opaque type`/refinement | `type T = Base where ...` | 采纳标量常量检查；无运行时 trap/检查 |
| Blood `fails { E }`、`?`/`catch`、`errdefer` | 未新增；Goose 原有 `return ... from`、尾部 `bool`、可选值、`defer` | 未采纳 Blood 模型 |
| 完整效果多态/效果行 | 暂未实现；用 P3 显式函数值句柄代替 | 压缩/推迟 |
| `service`/`layer` 图与依赖排序 | 无 | 未采纳 |
| `trait`/`impl`/`@derive`、`enum`/`match` | 未作为 Goosy 扩展；Goose 已有自己的 `enum`/`match`/泛型/重载/UFCS 等 | 不移植 Blood 模型 |
| 运行时代数效应处理器（旧 Blood `perform`/`resume`/handler） | 无；`provide` 只是静态重定向 | 明确不采纳 |

---

## 3. Goosy 没有采纳什么，以及为什么

### 3.1 完整的 `service`/`layer` 系统与有状态 layer 生命周期

Blood 0.0.27 的 `service`/`layer` 不只是“函数名重定向”，它包含：

- `service S` 声明能力接口；
- `layer L: S` 实现服务，可以有 `view`/`move` 状态参数、`let` 构造步骤、`fails`、`defer`/`errdefer`；
- 一个 `provide { ... }` 内按依赖拓扑排序，按逆序清理有状态 layer；
- `service S default L`、复合 `layer B = { A, C }`、包装 layer `layer S.Wrap: S needs { S }`、`provide { std.sys.Host }` 懒装配；
- 包级 `caps`、`extern service`、跨包能力授予等安全边界。

这些都需要**运行时表示**：layer 实例的状态、构造/清理顺序、服务调用解析后的代码路径、失败传播，以及一套更复杂的包/视界规则。Goosy 的硬约束是前端元数据、无堆、无 ABI 改动、无运行时表；如果引入 layer 实例和生命周期，就会把语言从“零运行时成本的静态契约”推向一个需要运行时装配和清理的系统，也会大幅增加与上游 Goose 的冲突面。

因此 Goosy 只保留 `cap` + `provide { Cap = Impl }` 这个可完全在编译期擦除的近似：用嵌套函数表达嵌套作用域，用普通静态变量/重置函数模拟有状态 mock。样例 37（`samples/37_blood_memfs_defer.goose`）就是这样模拟 Blood 的 `MemFs`、`Clock.Test`、`Env.Test`、`Stdio.Capture` 和 `defer`/`errdefer` 行为；它验证输出一致，但文档明确说明这不是 layer 生命周期等价，多实例、重入、并发下的状态隔离仍需普通代码自己负责。

### 3.2 旧 Blood 0.2.0 的运行时代数效应与处理器

旧 Blood 0.2.0（`jkindrix/blood`）提供另一条路线：`effect E { op ... }`、`perform E.op()`、`with Handler handle { ... }`、`resume`、处理器状态、`return(x) { ... }` 返回变换等。它更接近 Koka 的代数效应，而不是 Scala 的 `given`/`using`。

```blood
// 旧 Blood 0.2.0 风格的计数器效果（简化）
effect Counter {
    op tick() -> i32;
}

deep handler Count for Counter {
    let mut n: i32
    return(x) { x }
    op tick() { n += 1; resume(n) }
}

fn three_ticks() -> i32 / { Counter } {
    perform Counter.tick();
    perform Counter.tick();
    perform Counter.tick()
}
```

Goosy 没有实现 handler、`resume`、`perform`、多发射续体、可中止/可恢复的控制流、handler 状态或返回子句。原因有三层：

1. **实现成本**：需要 handler 帧、证据传递、控制流捕获/恢复或至少专门的调用约定和代码生成，绝不可能是纯前端元数据；
2. **与 Goose 模型冲突**：Goose 的核心卖点是数据栈、无堆、无展开器、简单 C 后端和可预测的零成本抽象；引入通用 handler/continuation 会破坏这些前提；
3. **语义不等价**：`provide` 只是在编译期把 `Cap::op` 改成 `Impl::op`，不能让一个操作“暂停后恢复多次”或动态改变外层 handler。旧 Blood 兼容性测试里依赖真正运行时 handler 的用例，Goosy 只保留了相同输出的静态改写版本（例如用普通静态状态模拟计数器），不能宣称处理器等价。

这也是为什么仓库把两套 Blood 对比分开：

- `test/blood-parity/` 对照旧 Blood 0.2.0 的 18 个效果 golden tests（Goosy 18/18 通过，但文档明确标注了运行时 handler 的不等价与跨作用域差异）；
- `test/blood-examples/` 对照实际安装的 Blood 0.0.27 的 8 个例子 + refinement trap/rejection 对（10/10 通过）。

### 3.3 完整效果多态与效果行

Goosy 目前没有：

- 把效果集作为泛型参数（例如 `fn f<E>() uses { E }`）；
- 效果行的并集/子集约束；
- 函数类型携带可推断的 `uses` 集合；
- 按具体函数值自动收窄 `uses`。

它只实现了方向性的函数值子类型检查：纯函数可以传给声明 `uses` 的调用者（因为纯函数不要求能力），但使用能力的函数值传给不声明能力的被调者会在实例化时拒绝；反过来不行。这与 Blood/Scala 的完整效果多态相比能力有限。

为什么不做完整版：

- 需要在类型系统中引入效果行/效果集变量、约束求解、泛型实例化时的效果传播，并处理重载、函数值、闭包、跨模块调用等所有路径；
- Goosy 现有泛型是编译期函数值/整体程序单态化的轻量模型，完整效果多态会显著扩大类型检查器和测试矩阵，提高与上游 Goose 同步的冲突成本；
- P3 显式句柄已经可以在不改变运行时模型的前提下表达“由调用者注入实现”的大部分实际需求，因此被作为可逆的中间方案。

### 3.4 `fails { E }`、受检失败与 `errdefer`

Blood 0.0.27 的 `fails { E }` 把失败类型写入签名，配套 `?`、`??`、`try`/`catch`、`fail` 和 `defer`/`errdefer`；Goosy 没有新增这套机制。

原因主要是**范围与已有机制**，而不是“做不到”：

- Goose 已经提供了自己的错误习惯：尾部 `bool`、可选值 `T?`、`guard`，以及 `return E from f` 的跨多层轻量返回。它们已经在无异常、无 `Result`、无运行时展开器的前提下工作；
- Goosy 的扩展目标被限定为“能力契约 + refinement”，不打算同时重做错误系统；
- 引入完整的 `fails` 行意味着改函数签名解析、类型检查、调用/传播规则、`catch` 穷尽性、`defer`/`errdefer` 清理和代码生成，几乎是一个独立的大特性；
- Blood 样例 37 中的 `errdefer` 语义在 Goosy 里用普通条件标志/清理函数模拟；这能匹配样例输出，但不应被理解为 Goosy 支持了 `errdefer`。

### 3.5 `trait`/`impl`/`@derive` 与 type class 字典

Blood 有 `trait`、`impl`、`@derive(...)`、`std.Eq`/`std.Ord` 等静态多态/派生设施；Scala 有 `trait` + `given`/`using` + `derives`。

Goosy 没有移植它们，因为：

- Goose 已经有自己的多态模型：不声明类型参数的泛型参数、重载、case function/标签分发、UFCS、`enum` + `match`、内联字符串等；
- Blood 的 `trait`/`@derive` 是一套独立的 nominal trait/接口与派生系统，和 Goose 的既有泛型/重载/标签分发模型并不相同，引入它需要处理一致性、孤儿规则、派生代码生成、与 `enum`/重载的交互；
- Goosy 的显式函数值句柄**不是** Scala 的 `given`/类型类字典：它没有隐式搜索、没有字典构造、没有运行时证据表；它只是把函数作为普通参数显式传递并做编译期单态化。

因此，“没有采用 Blood 的 trait/derive”不是这项技术没有价值，而是 Goosy 的扩展边界和 Goose 的既有设计决定了不重复建设第二套多态系统。

### 3.6 所有权/线性类型、Arena/region、任务服务与系统能力栈

Blood 0.0.27 还有完整的拥有权/借用/线性类型、`provide { std.mem.Arena }` 区域分配、`needs { std.tasks.Tasks }` 任务服务、`std.sys.*` 宿主能力（文件、网络、进程、时钟等）和 FFI 服务。

Goosy 没有移植它们，原因各不相同：

- **内存模型已经不同**：Goose 是无堆数据栈模型、带线性句柄和 `defer`；Blood 是所有权/借用/region 模型。把 Blood 的线性/区域机制移植进来会改变 Goosy 的根基；
- **并发模型已经存在**：Goose 有自己的线程/并发、协程和 `par for` 等；Blood 的 `Tasks` 服务是 layer 系统的一部分，Goosy 只在需要对照样例时用 `cap Tasks` + 普通静态 mock 适配（样例 40）；
- **系统库/FFI 能力栈**：Blood 的 `std.sys.*` 服务与 `extern service`、`caps` 授权是一套运行时宿主边界；Goose 标准库和 C 后端没有对应的服务层抽象，Goosy 也不计划扩展运行时/FFI 边界。

### 3.7 工具链层面的差异（附注）

Blood 0.0.27 的 store-backed 查询/缓存、包管理、`@derive` 生成器和增量检查是其编译器架构的一部分，并不属于语言契约本身。Goosy 保留 Goose 的 C++ 编译器和 CMake 构建（产物名为 `goosy`），没有引入 Blood 的 store/包系统；这样做是为了保持与上游 Goose 的同步成本可控，也避免把语言扩展和工具链重写绑在一起。

---

## 4. 设计边界：哪些东西能被“静态擦除”

把上面的取舍抽象出来，可以得到一条很清晰的判据：

| 机制 | 是否需要运行时表示 | Goosy 的选择 |
|---|---|---|
| `cap`/`uses` 静态检查 | 否，纯前端元数据 | 采纳 |
| `provide { Cap = Impl }` 词法重定向 | 否，编译期名字解析 | 采纳（限函数词法作用域） |
| 常量 refinement 检查 | 否，编译期常量求值 | 采纳（仅标量常量） |
| 运行时 refinement trap / `.check` | 是，运行时代码/分支 | 不采纳 |
| 有状态 layer 构造/清理/依赖图 | 是，运行时状态与顺序 | 不采纳 |
| 完整效果多态 | 否（可单态化），但类型系统成本高 | 推迟，P3 显式句柄 |
| 代数效应 handler/continuation | 是，控制流/证据/handler 帧 | 不采纳 |
| `fails` 行/`errdefer` | 需要扩展类型检查与代码生成 | 不采纳（Goose 已有错误习惯） |
| trait/derive/typeclass | 需要新类型/多态子系统 | 不采纳（Goose 已有自己的模型） |

这条边界的判断标准不是“这个特性是否先进”，而是：

1. **是否能在编译期完全擦除，不改变运行时布局和调用约定；**
2. **是否与 Goose 已有机制冲突或重复；**
3. **是否会把 Goosy 变成另一个完整语言设计项目，从而失去与 Goose 同步的可维护性。**

Goosy 选择了能做到 1 的部分，并明确记录 2、3 造成的未采纳项。

---

## 5. 给 Goosy 使用者的实践建议

### 5.1 推荐用法

- **用 `cap` 标记外部权威**：时钟、文件系统、环境变量、随机数、任务调度等，让函数签名直接表达它需要哪些能力。
- **把模拟实现放在 `provide` 的词法作用域内**：测试函数或 provider 包装函数中 `provide { Clock = FixedClock }`，生产入口保留真实实现；需要嵌套作用域时用嵌套函数（参考样例 44）。
- **需要让调用者选择实现时用 P3 显式句柄**：把实现定义为泛型函数值参数；接受能力需求时在被调函数上如实写 `uses`，不要指望根据具体句柄自动推导。
- **refinement 只用于标量常量和明确的领域不变量**：例如 `Month`、`Ratio`、`Flag`；把谓词写成 `self` 和纯算术/比较表达式，避免依赖变量或函数调用。
- **运行时校验外部输入仍用普通代码**：例如 `if n > 100 { ... }` 或独立的 `*_ok` 辅助函数；不要把 `where` 当作输入验证器。

### 5.2 常见误区

- **误区：`provide` 会全局替换所有同名调用。** 实际上它只影响当前函数体及其嵌套函数内的词法调用，不会重写已经单独检查过的顶层辅助函数。
- **误区：`provide` 等价于 Blood layer。** 它没有 layer 实例、状态、依赖排序、默认 layer 或清理生命周期；需要状态时用普通静态数据并自行重置。
- **误区：`where` 会在运行时检查。** Goosy 在非常量值上不做任何检查；`let x: Percent = runtime_value` 不会 trap。
- **误区：P3 是 Scala 隐式 `given` 搜索。** Goosy 没有隐式解析、字典或类型类证据；所有实现都由调用点显式传入。
- **误区：Goosy 支持 Blood 的 `fails`/`errdefer`。** 它没有；Goose 已有 `return ... from`、尾部 `bool`、可选值和 `defer`，需要清理语义时用普通控制流表达。

---

## 6. 结语

Blood 0.0.27 的最有价值之处，是把**能力需求、服务接线、失败/效果约束和 refinement 不变量**这些原本靠约定维持的东西，放进了类型签名和编译期检查里；它与 Scala 3 的上下文抽象、能力/效果跟踪和 refinement 生态共享同一套思想：

> 让依赖和约束显式化，让边界负责装配，让编译器尽早拒绝不合法的组合，让测试可以替换真实世界。

Goosy 并没有照搬 Blood 的全部机制，而是提取了其中最符合 Goose 零运行时成本哲学的两块：

1. **静态能力契约**：`cap` + `uses` + 词法级 `provide`，用 Blood `needs`/`provide` 和 Scala 上下文抽象的思想实现“签名声明权限、边界静态接线”；
2. **标量常量 refinement**：`type T = Base where ...`，把简单领域不变量放进类型别名，在编译期拦截常量错误，同时不改变布局、不生成运行时检查。

它明确没有做的部分——完整 layer 生命周期、运行时 refinement trap、旧 Blood 的代数效应 handler、完整效果多态、`fails`/`errdefer`、trait/derive 与所有权/任务/系统服务栈——都有相同的原因：**要么需要运行时状态或控制流，要么与 Goose 现有机制重复或冲突，要么会把改动扩大到无法维持与上游 Goose 的同步。**

对使用者来说，理解这条边界比记住语法更重要：Goosy 提供的是**可静态擦除的契约**，不是 Blood 的完整效果系统。把能力、refinement 和显式句柄用在它们擅长的位置，Goosy 就能以极低的运行时成本获得 Scala/Blood 风格的显式依赖与可测试性；把运行时检查、动态 handler 或完整 DI 容器寄希望于它，则会得到错误的预期。

---

## 7. 复现与参考

本文涉及的 Goosy 样例/夹具位于 `goosy/` 仓库中：

```bash
cd goosy
cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build

# 已采纳特性的正例
./build/goosy run test/typing/goosy_capabilities.goose
./build/goosy run test/typing/goosy_refinements.goose
./build/goosy run test/typing/goosy_explicit_handles.goose

# 对照 Blood 0.0.27 例子（需要已安装的 Blood CLI）
test/blood-examples/run.sh

# 对照旧 Blood 0.2.0 效果测试
test/blood-parity/run.sh
```

相关文档：

- [`goosy.md`](goosy.md)：Goosy 扩展的设计、规则与限制；
- [`../test/blood-examples/README.md`](../test/blood-examples/README.md)：Blood 0.0.27 例子的逐项映射、实际运行结果与不等价说明；
- [`../test/blood-parity/README.md`](../test/blood-parity/README.md)：旧 Blood 0.2.0 效果测试的适配与差异；
- [`../samples/36_goosy_contracts.goose`](../samples/36_goosy_contracts.goose) 到 `../samples/44_blood_nested_layers.goose`：可运行样例。

**文中验证基线：** Goosy 测试夹具与样例（`goosy_capabilities`、`goosy_refinements`、`goosy_explicit_handles`）；Blood 0.0.27 实际编译运行；`test/blood-examples/run.sh` 10/10；`test/blood-parity/run.sh` 18/18。
