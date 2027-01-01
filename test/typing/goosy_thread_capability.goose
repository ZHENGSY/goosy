// Thread spawn checks the worker's capability requirements at the spawn site.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }

thread_fn worker() uses { Clock } {
    print(Clock::now(), "\n");
}

fn main() uses { Clock } {
    let t = thread_spawn(worker);
    thread_wait(t);
}
