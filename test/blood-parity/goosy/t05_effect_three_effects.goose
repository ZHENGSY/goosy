// Adapted from Blood tests/golden/t05_effect_three_effects.blood.
// One computation requires three capabilities; all three are provided in one
// lexical scope. 40 + 2 = 42.
// EXPECT: 42
cap Reader;
cap Writer;
cap State;

var read_value: i64 = 40;
var state_value: i64 = 0;

fn Reader::read() -> i64 uses { Reader } { return 0; }
fn Writer::write(val: i64) uses { Writer } {}
fn State::get() -> i64 uses { State } { return 0; }
fn State::put(v: i64) uses { State } {}

fn FixedReader::read() -> i64 { return read_value; }
fn DiscardWriter::write(val: i64) {}
fn LocalState::get() -> i64 { return state_value; }
fn LocalState::put(v: i64) { state_value = v; }

fn run() -> i64 provide { Reader = FixedReader, Writer = DiscardWriter, State = LocalState } {
    fn compute() -> i64 uses { Reader, Writer, State } {
        let base: i64 = Reader::read();
        Writer::write(base);
        State::put(base);
        let current: i64 = State::get();
        return current + 2;
    }
    read_value = 40;
    state_value = 0;
    return compute();
}

fn main() {
    print(run());
}
