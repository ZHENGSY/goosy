// Existing Goose enum + match already provides closed variants, inline
// payloads, exhaustive checking, generic variants and nested matching via
// explicit nested matches. This sample demonstrates the proposal's core
// functionality using the established language constructs.
enum Result { Ok { value: u64 }, Err { code: u32 } }
enum Inner { Some { value: u64 }, None }
enum Outer { Wrap { inner: Inner }, Empty }

struct User { id: u64, age: u8 }
enum Response { Found { user: User }, Missing }

fn result_value(r: Result) -> u64 {
    match r {
        Ok v => v.value,
        Err e => e.code,
    }
}

fn nested_value(o: Outer) -> u64 {
    match o {
        Wrap i => match i.inner {
            Some v => v.value,
            None => 0,
        },
        Empty => 0,
    }
}

fn response_id(r: Response) -> u64 {
    match r {
        Found u => u.user.id + u.user.age,
        Missing => 0,
    }
}

fn main() {
    let ok = Result.Ok { value: 42 };
    let err = Result.Err { code: 7 };
    let some = Outer.Wrap { inner: Inner.Some { value: 9 } };
    let none = Outer.Wrap { inner: Inner.None };
    let found = Response.Found { user: User { id: 5, age: 3 } };
    print(result_value(ok), " ", result_value(err));
    print("nested ", nested_value(some), " ", nested_value(none));
    print("response ", response_id(found), " ", response_id(Response.Missing));
}
