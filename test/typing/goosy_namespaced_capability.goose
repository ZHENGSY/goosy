// Capabilities declared inside a namespace use multi-segment qualified
// operation names (`app::Clock::now`) and are callable/requireable with the
// same qualified capability name.
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now(), "\n");
}
