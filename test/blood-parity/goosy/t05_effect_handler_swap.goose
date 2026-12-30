// Adapted from Blood tests/golden/t05_effect_handler_swap.blood.
// Observe 5, 3, 7, 4; min is 3 and max is 7. Two provider runs reset the
// mock handler's static state between queries.
// EXPECT: 3
// EXPECT: 7
cap MinMax;

var min_value: i64 = 0;
var max_value: i64 = 0;

fn MinMax::observe(val: i64) uses { MinMax } {}
fn MinMax::get_min() -> i64 uses { MinMax } { return 0; }
fn MinMax::get_max() -> i64 uses { MinMax } { return 0; }

fn Tracker::observe(val: i64) {
    if val < min_value { min_value = val; }
    if val > max_value { max_value = val; }
}
fn Tracker::get_min() -> i64 { return min_value; }
fn Tracker::get_max() -> i64 { return max_value; }

fn run_min() -> i64 provide { MinMax = Tracker } {
    min_value = 999;
    max_value = -999;
    MinMax::observe(5);
    MinMax::observe(3);
    MinMax::observe(7);
    MinMax::observe(4);
    return MinMax::get_min();
}

fn run_max() -> i64 provide { MinMax = Tracker } {
    min_value = 999;
    max_value = -999;
    MinMax::observe(5);
    MinMax::observe(3);
    MinMax::observe(7);
    MinMax::observe(4);
    return MinMax::get_max();
}

fn main() {
    print(run_min());
    print(run_max());
}
