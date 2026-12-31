// error: provide: unknown namespace: Missing
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }

fn main() uses { Clock } {
    provide { Clock = Missing } {
        print(Clock::now(), "\n");
    }
}
