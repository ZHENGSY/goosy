// error: capability default implementation Clock::now is not compatible with its declared operation Clock::now
cap Clock {
    fn now() -> u64;
}

fn Clock::now() uses Clock -> i8 { return 1; }

fn main() {}
