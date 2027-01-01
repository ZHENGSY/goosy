// error: call to worker requires capability Clock
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 10; }
thread_fn worker() uses { Clock } { print(Clock::now(), "\n"); }

fn main() {
    let t = thread_spawn(worker);
    thread_wait(t);
}
