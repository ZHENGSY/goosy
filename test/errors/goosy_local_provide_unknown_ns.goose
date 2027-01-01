// error: provide: unknown namespace: Missing
cap Clock;

fn Clock::now() uses Clock -> u64 { return 100; }

fn main() uses Clock {
    provide { Clock = Missing } {
        print(Clock::now(), "\n");
    }
}
