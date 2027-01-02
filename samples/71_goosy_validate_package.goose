// validate package example: untrusted runtime input is validated with explicit
// checks before crossing into a Goosy refinement alias. Refinements stay
// compile-time metadata; the helpers report success with a trailing bool.
import validate from "../packages/validate";

fn describe_port(port: validate::Port) -> u32 {
    return port;
}

fn main() {
    let port, port_ok = validate::parse_port("443");
    let bad_high, bad_high_ok = validate::parse_port("70000");
    let bad_zero, bad_zero_ok = validate::parse_port("0");
    let bad_text, bad_text_ok = validate::parse_port("44x");

    var untrusted: u32 = 8080;
    let accepted, accepted_ok = validate::accept_port(untrusted);
    untrusted = 0;
    let rejected, rejected_ok = validate::accept_port(untrusted);

    let percent, percent_ok = validate::parse_percent("100");
    let over_percent, over_percent_ok = validate::parse_percent("101");

    let positive, positive_ok = validate::parse_positive("42");
    let zero, zero_ok = validate::parse_positive("0");
    let negative, negative_ok = validate::parse_positive("-7");

    print("port ", port, " ", port_ok, " -> ", describe_port(port));
    print("bad port ", bad_high, " ", bad_high_ok, "|", bad_zero, " ",
          bad_zero_ok, "|", bad_text, " ", bad_text_ok);
    print("untrusted ", accepted, " ", accepted_ok, "|", rejected, " ",
          rejected_ok);
    print("percent ", percent, " ", percent_ok, "|", over_percent, " ",
          over_percent_ok);
    print("positive ", positive, " ", positive_ok, "|", zero, " ", zero_ok,
          "|", negative, " ", negative_ok);
    print("predicates ", validate::is_port(1), " ", validate::is_port(65535),
          " ", validate::is_port(65536), " ", validate::is_percent(0), " ",
          validate::is_percent(101), " ", validate::is_positive(-1));
}
