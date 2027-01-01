// A capability and its operation interface declared inside a package
// namespace; callers use fully qualified `capmod::Clock` names.
namespace capmod;

cap Clock {
    fn now() -> u64;
}

fn capmod::Clock::now() uses capmod::Clock -> u64 { return 10; }
