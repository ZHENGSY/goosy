// Adapted from the service/layer patterns in Blood 0.0.27 standalone examples
// easyracer and llm-gateway. Those programs nest `provide` layers around an
// HTTP client, host lookup, task pool, and TLS layer. Goosy has no runtime
// layer stack; nested lexical `provide` clauses in nested functions express
// the same static wiring of an outer Host layer and an inner Http layer.
import std;

cap Host;
cap Http;

fn Host::origin() -> u8[:] uses { Host } { return "live://"; }
fn MockHost::origin() -> u8[:] { return "http://localhost:8080"; }

fn Http::get(base: u8[:], path: u8[:]) -> u64 uses { Http } {
    return 200 + (base.len as u64) + (path.len as u64);
}

fn MockHttp::get(base: u8[:], path: u8[:]) -> u64 {
    return 100 + (base.len as u64) + (path.len as u64);
}

fn live_route(path: u8[:]) -> u64 uses { Host, Http } {
    return Http::get(Host::origin(), path);
}

// Outer provide chooses the host; the nested helper's provide chooses Http.
fn mock_routes() -> u64 uses { Http } provide { Host = MockHost } {
    fn route(path: u8[:]) -> u64 uses { Host, Http } provide { Http = MockHttp } {
        return Http::get(Host::origin(), path);
    }
    return route("/1") + route("/healthz");
}

fn main() uses { Host, Http } {
    print("live: ", live_route("/1"));
    print("nested mock: ", mock_routes());
}
