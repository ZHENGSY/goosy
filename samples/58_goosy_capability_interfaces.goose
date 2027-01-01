// Capability interfaces declare operation signatures explicitly; default and
// provided implementations are checked against them without a runtime trait
// dictionary. Refined parameter/return contracts survive both default and
// provided implementations.
type Port = u32 where self > 0 && self < 65536;

cap Clock {
    fn now() -> u64;
}
cap Network {
    fn connect(port: Port) -> Port;
}

fn Clock::now() uses Clock -> u64 { return 100; }

fn Network::connect(p: Port) uses Network -> Port { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test_connect() provide Network = MockNetwork -> Port {
    return Network::connect(80);
}

fn main() uses Clock, Network {
    print(Clock::now(), " ", Network::connect(443), " ", test_connect());
}
