// Adapted from Blood tests/golden/t03_effect_counter.blood.
// Three calls to an effectful increment helper update the state from 0 to 3.
// EXPECT: 3
cap State;

var state_value: i64 = 0;

fn State::get() -> i64 uses { State } { return 0; }
fn State::put(v: i64) uses { State } {}
fn LocalState::get() -> i64 { return state_value; }
fn LocalState::put(v: i64) { state_value = v; }

fn counted() -> i64 provide { State = LocalState } {
    fn increment() uses { State } {
        let current: i64 = State::get();
        State::put(current + 1);
    }
    state_value = 0;
    increment();
    increment();
    increment();
    return State::get();
}

fn main() {
    print(counted());
}
