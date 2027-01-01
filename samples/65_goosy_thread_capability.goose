// Thread capability interaction: a `thread_fn` declares its capability
// requirements, and `thread_spawn` checks the worker's requirements at the
// spawn site against the spawning function's `uses`/`provide`.
cap Clock;

fn Clock::now() uses Clock -> u64 { return 10; }

thread_fn worker() uses Clock {
    print("worker ", Clock::now());
}

fn main() uses Clock {
    let t = thread_spawn(worker);
    thread_wait(t);
    print("main");
}
