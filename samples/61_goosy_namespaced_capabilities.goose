// Namespaced capabilities: capability names and operations follow Goose
// qualified names. A capability can live in a namespace while callers and
// `uses`/`provide` clauses spell the same qualified name.
namespace app;

cap Clock;

fn app::Clock::now() uses app::Clock -> u64 { return 10; }

fn ::main() uses app::Clock {
    print(app::Clock::now());
}
