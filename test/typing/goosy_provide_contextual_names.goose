// Contextual names in provide/uses clauses: capabilities and implementation
// namespaces may be named uses, provide, requires or ensures; the clause
// boundary and `=` separator keep them unambiguous.
cap provide;
cap requires;
cap ensures;

fn provide::now() uses provide -> u64 { return 2; }
fn requires::now() uses requires -> u64 { return 3; }
fn ensures::now() uses ensures -> u64 { return 4; }

fn ImplProvide::now() -> u64 { return 20; }
fn ImplRequires::now() -> u64 { return 30; }
fn ImplEnsures::now() -> u64 { return 40; }

fn header() provide provide = ImplProvide, requires = ImplRequires, ensures = ImplEnsures uses provide, requires, ensures -> u64 {
    return provide::now() + requires::now() + ensures::now();
}

cap Clock;
fn Clock::now() uses Clock -> u64 { return 100; }
fn uses::now() -> u64 { return 7; }

fn impl_named_uses() provide Clock = uses -> u64 {
    return Clock::now();
}

fn impl_named_uses_with_clause() provide Clock = uses uses Clock -> u64 {
    return Clock::now();
}

fn main() uses provide, requires, ensures, Clock {
    print(header(), " ", impl_named_uses(), " ", impl_named_uses_with_clause(), "\n");
}
