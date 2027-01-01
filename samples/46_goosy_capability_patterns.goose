// M6-M10 realizations on the current capability feature set:
// - M7: a read-only view is an ordinary capability interface forwarding to Fs;
// - M8: wider capabilities satisfy a narrower requirement (Full ⊇ Io);
// - M9: capability `uses` stays separate from Goose runtime effects/claims;
// - M10: type-local extension is a UFCS function with explicit `uses`;
// - M6: inspect bindings/calls with `goosy check --claims[-json]`.
cap Clock;
cap Fs;
cap Io = { Clock, Fs };
cap Ext;
cap Full = { Io, Ext };

fn Clock::now() uses Clock -> u64 { return 100; }
fn Fs::read(v: u64) uses Fs -> u64 { return v + 1; }
fn Fs::write(v: u64) uses Fs -> u64 { return v + 2; }

cap ReadOnlyFs {
    fn read(v: u64) -> u64;
}

fn ReadOnlyFs::read(v: u64) uses Fs -> u64 { return Fs::read(v); }
fn MemReadOnlyFs::read(v: u64) -> u64 { return v + 10; }

struct Reader { fd: u64 }

fn twice(r: Reader) uses Fs -> u64 {
    return Fs::read(r.fd) + Fs::read(r.fd);
}

fn save(v: u64) uses Io -> u64 { return Fs::write(v) + Clock::now(); }
fn wider() uses Full -> u64 { return save(1); }
// The default ReadOnlyFs implementation forwards to Fs, so its capability
// dependency stays visible in `uses` (no hidden runtime adapter layer).
fn use_ro(v: u64) uses ReadOnlyFs, Fs -> u64 { return ReadOnlyFs::read(v); }

fn main() uses Full, ReadOnlyFs {
    let real = use_ro(5);
    var mock: u64 = 0;
    provide { ReadOnlyFs = MemReadOnlyFs } {
        mock = ReadOnlyFs::read(5);
    }
    let r = Reader { fd: 5 };
    print(real, " ", mock, " ", r.twice(), " ", wider(), " ", Clock::now(), "\n");
}
