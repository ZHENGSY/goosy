// Capability declared and implemented in an imported package.
import capmod from "./pkgs/capmod";

fn main() uses { capmod::Clock } {
    print(capmod::Clock::now(), "\n");
}
