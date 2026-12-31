// error: value 0 does not satisfy the refinement of type Port
type Port = u32 where self > 0 && self < 65536;

cap Network {
    fn connect(port: Port) -> Port;
}

fn Network::connect(p: Port) -> Port uses { Network } { return p; }

fn main() uses { Network } {
    print(Network::connect(0), "\n");
}
