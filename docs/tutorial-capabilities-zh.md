# Goosy 能力系统教程（中文）

本教程介绍 Goosy 的编译期能力契约、精化类型、能力接口、效果集合、效果多态句柄和上下文函数约束。所有机制都只存在于编译期：生成的 C 中不包含能力字典、分派表、handler 帧或运行时 refinement 检查。

在 `goosy/` 目录下用 `./build/goosy run file.goose` 运行示例。

## 1. 能力与 `uses`

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }

fn stamp() -> u64 uses { Clock } { return Clock::now(); }

fn main() uses { Clock } {
    print(stamp(), "\n"); // 100
}
```

调用需要 `Clock` 的函数时，调用者必须在自己的 `uses` 中声明 `Clock`，或者在词法外层函数的 `uses` 中声明，或者由外层的 `provide` 消解。缺失时会编译报错：

```goose
fn pure() -> u64 { return Clock::now(); } // error: requires capability Clock
```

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

## 3. `provide`：静态选择实现

```goose
cap Clock;
fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn test_clock() -> u64 provide { Clock = MockClock } {
    return Clock::now(); // 编译期解析为 MockClock::now()
}

fn main() uses { Clock } {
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

## 4. 能力接口与契约精化

```goose
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) -> Port uses { Network } { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test() -> Port provide { Network = MockNetwork } {
    return Network::connect(80);
}

fn main() uses { Network } {
    print(Network::connect(443), " ", test(), "\n");
}
```

- 实现命名空间必须为每个声明的操作提供兼容签名和精化契约的实现，即使从未调用。
- `MockNetwork::connect(p: u32)` 因为弱化了 `Port` 契约而被拒绝。
- `Network::connect(0)` 会被调用点的 `Port` refinement 检查拒绝。

## 5. 命名效果集合与 bundle

```goose
cap Clock;
cap Fs;
cap Io = { Clock, Fs };

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn Fs::write(v: u64) -> u64 uses { Fs } { return v + 1; }

fn MockIo::now() -> u64 { return 7; }
fn MockIo::write(v: u64) -> u64 { return v + 2; }

fn save(v: u64) -> u64 uses { Io } { return Fs::write(v) + Clock::now(); }
fn test_save(v: u64) -> u64 provide { Io = MockIo } {
    return Fs::write(v) + Clock::now();
}

fn main() uses { Io } {
    print(save(5), " ", test_save(5), "\n"); // 106 14
}
```

`uses` 会递归展开效果集合；bundle `provide` 会把所有成员绑定到同一个实现命名空间（`Io = MockIo` 等价于 `Clock = MockIo, Fs = MockIo`）。

## 6. 效果多态句柄与上下文约束

```goose
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

// F 实际绑定的能力集合通过 uses { F } 传递。
fn apply<F>() -> u64 uses { F } { return F(); }

// 上下文约束限制可以传给 F 的函数值。
fn bounded<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

fn pure() -> u64 { return apply(MockClock::now); } // 不需要能力

fn main() uses { Clock } {
    print(apply(Clock::now), " ", pure(), " ",
          bounded(Clock::now), " ", bounded(MockClock::now), "\n");
}
```

输出：

```text
100 7 100 7
```

纯调用者使用 `apply(SystemClock::now)` 会因为实例化需要 `Clock` 被拒绝；把使用 `Fs` 的函数传给 `bounded` 会因为超出约束 `uses { Clock }` 被拒绝。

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

如需在 mock 实现中做可选的运行时追踪，普通包 `packages/capkit` 提供
`capkit::record`、`reset_audit`、`count`、`report` 和确定性测试时钟；
参见 `samples/47_goosy_capkit_trace.goose`。

## 8. 仍然显式与暂缓的部分

- `uses` 表达的是能力需求（Capability Requirement），不是计算效果行（Effect Row）。
- 公共接口保持显式，不引入 Scala 式隐式搜索。
- 精化检查仅针对编译期常量；运行时输入校验仍用普通代码或 `requires`。
- 自由 effect-row 变量、能力代数/投影、能力图与来源追踪、保守能力推断已列入 M6–M9；详见 [`goosy-capability-system-spec.md`](goosy-capability-system-spec.md) 和 [`goosy-roadmap.md`](goosy-roadmap.md)。

English version: [`tutorial-capabilities-en.md`](tutorial-capabilities-en.md).
