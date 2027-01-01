// Adapted from Blood tests/golden/t05_effect_return_advanced.blood.
// Blood's handler return clause adds the log count to the body's result.
// Goosy has no runtime return clause, so the provider wrapper adds the count
// after discharging the effect; the expected result is still 25.
// EXPECT: 25
cap Logger;

var log_count: i64 = 0;

fn Logger::log(msg: i64) uses Logger {}
fn CountingLogger::log(msg: i64) {
    log_count = log_count + 1;
}

fn counted() provide Logger = CountingLogger -> i64 {
    fn compute_with_logging() uses Logger -> i64 {
        Logger::log(1);
        Logger::log(2);
        Logger::log(3);
        Logger::log(4);
        Logger::log(5);
        return 20;
    }
    log_count = 0;
    let result = compute_with_logging();
    return result + log_count;
}

fn main() {
    print(counted());
}
