// error: provide: implementation namespace MockNetwork function connect is not compatible with capability operation Network::connect
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn MockNetwork::connect(p: u32) -> u32 { return p; }
fn f() -> Port provide { Network = MockNetwork } { return Network::connect(80); }

fn main() {}
