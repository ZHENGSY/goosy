// Capability contract refinement: interface operation parameter and return
// types keep their refinement contracts through default and provided
// implementations.
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) uses Network -> Port { return p; }
fn MockNetwork::connect(p: Port) -> Port { return p; }

fn test() provide Network = MockNetwork -> Port {
    return Network::connect(80);
}

fn main() uses Network {
    print(Network::connect(443), " ", test(), "\n");
}
