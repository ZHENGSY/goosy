// Adapted from Blood tests/golden/t05_effect_state_loop_many.blood.
// 1000 get/put state cycles finish with the value 1000. The provider scope is
// a compile-time redirection to the mock state namespace, not a runtime frame.
// EXPECT: 1000
cap State;

var state_value: i64 = 0;

fn State::get() -> i64 uses { State } { return 0; }
fn State::put(v: i64) uses { State } {}
fn LocalState::get() -> i64 { return state_value; }
fn LocalState::put(v: i64) { state_value = v; }

fn main() provide { State = LocalState } {
    state_value = 0;
    var i: i64 = 0;
    while i < 1000 {
        let current: i64 = State::get();
        State::put(current + 1);
        i = i + 1;
    }
    print(State::get());
}
