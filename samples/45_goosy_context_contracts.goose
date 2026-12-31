// M5 contextual contracts: a contextual function bound (`F: fn() uses ...`)
// checks that bound function values stay within their capability bound, and
// a capability interface preserves refined parameter/return contracts through
// default and provided implementations.
cap Clock;

fn Clock::now() -> u64 uses { Clock } { return 100; }
fn MockClock::now() -> u64 { return 7; }

fn apply<F: fn() -> u64 uses { Clock }>() -> u64 uses { F } {
    return F();
}

type Port = u32 where self > 0 && self < 65536;
cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) -> Port uses { Network } { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test_network() -> Port provide { Network = MockNetwork } {
    return Network::connect(80);
}

fn main() uses { Clock, Network } {
    print("bound ", apply(Clock::now), " ", apply(MockClock::now));
    print("network ", Network::connect(443), " ", test_network());
}
