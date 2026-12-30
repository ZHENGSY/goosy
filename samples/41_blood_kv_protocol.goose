// Adapted from Blood 0.0.27 examples kqueue_server.blood and io.blood. The
// socket and poller loops cannot be expressed with Goose's standard library,
// so this sample keeps the testable protocol core: line framing, SET/GET/DEL
// replies, word counting, and HTTP response framing. Goosy's static globals
// hold the tiny key/value store; there is no runtime handler or dispatch.
import std;
import dictionary;

root struct Conn {
    inbox: u8[>..],
    outbox: u8[>..],
}

struct Slot {
    used: bool,
    key: u8[..32],
    value: u8[..32],
}

var STORE: Slot[>..] = [];

fn store_clear() {
    STORE.clear();
}

fn store_find(key: u8[:]) -> i64 {
    for i in STORE.len {
        if STORE[i].used && compare(STORE[i].key[..], key) == 0 { return i; }
    }
    return -1;
}

fn store_set(key: u8[:], value: u8[:]) -> bool {
    if key.len > 32 || value.len > 32 { return false; }
    let found = store_find(key);
    if found >= 0 {
        STORE[found].value.clear();
        STORE[found].value.append(value);
        return true;
    }
    var slot: Slot = Slot { used: true, key: [], value: [] };
    slot.key.append(key);
    slot.value.append(value);
    STORE.push(slot);
    return true;
}

fn store_get(key: u8[:], out: u8[>..]&) -> bool {
    let found = store_find(key);
    if found < 0 { return false; }
    out.append(STORE[found].value[..]);
    return true;
}

fn store_del(key: u8[:]) -> bool {
    let found = store_find(key);
    if found < 0 { return false; }
    STORE[found].used = false;
    return true;
}

fn trim_end_ws(text: u8[:]) -> u8[:] {
    var end = text.len;
    while end > 0 {
        let c = text[end - 1];
        if c == ' ' || c == '\t' || c == '\r' || c == '\n' { end--; } else { break; }
    }
    return text[..end];
}

// The `reply` protocol from kqueue_server.blood: SET k v -> OK, GET k -> value
// or NIL, DEL k -> 1 or 0, anything else -> ERR.
fn reply(line: u8[:], out: u8[>..]&) {
    let space = find(line, " ");
    if space < 0 {
        if compare(line, "PING") == 0 { format(out, "ERR"); } else { format(out, "ERR"); }
        return;
    }
    let command = line[..space];
    let rest = line[space + 1..];
    if compare(command, "SET") == 0 {
        let second = find(rest, " ");
        if second < 0 { format(out, "ERR"); return; }
        let key = rest[..second];
        let value = rest[second + 1..];
        if store_set(key, value) { format(out, "OK"); } else { format(out, "ERR"); }
    } else if compare(command, "GET") == 0 {
        var value: u8[>..] = [];
        if store_get(rest, value) { out.append(value); } else { format(out, "NIL"); }
    } else if compare(command, "DEL") == 0 {
        if store_del(rest) { format(out, "1"); } else { format(out, "0"); }
    } else {
        format(out, "ERR");
    }
}

// Answer every whole line in c.inbox and keep the trailing partial line.
fn take(c: Conn&) {
    let n = c.inbox.len;
    var at = 0;
    while at < n {
        let nl = find(c.inbox[at..n], "\n");
        if nl < 0 { break; }
        let line = trim_end_ws(c.inbox[at..at + nl]);
        reply(line, c.outbox);
        c.outbox.push('\n');
        at += nl + 1;
    }
    if at > 0 {
        var rest: u8[>..] = [];
        rest.append(c.inbox[at..]);
        c.inbox.clear();
        c.inbox.append(rest);
    }
}

// io.blood's word counter, using Goosy slices into the input text.
fn count_words(text: u8[:], out: dictionary<const u8[:], i64>&) {
    each_split(text, ' ') {
        if it.len > 0 { out.update(it, 0) { it += 1; }; }
    };
}

fn main() {
    store_clear();
    var reply_line: u8[>..] = [];
    var first: u8[>..] = [];
    reply("SET a 1", first); reply_line.append(first); reply_line.push(' ');
    first.clear();
    reply("GET a", first); reply_line.append(first); reply_line.push(' ');
    first.clear();
    reply("DEL a", first); reply_line.append(first); reply_line.push(' ');
    first.clear();
    reply("DEL a", first); reply_line.append(first); reply_line.push(' ');
    first.clear();
    reply("GET a", first); reply_line.append(first); reply_line.push(' ');
    first.clear();
    reply("PING", first); reply_line.append(first);
    print("reply: ", reply_line);

    store_clear();
    var conn: Conn = Conn { inbox: [], outbox: [] };
    conn.inbox.append("SET k v\nG");
    take(conn);
    var value: u8[>..] = [];
    let found = store_get("k", value);
    print("take: ", value, " outbox=", conn.outbox.len, " inbox=", conn.inbox.len,
          " text=", conn.outbox[..conn.outbox.len - 1]);

    var words = dictionary<const u8[:], i64> {};
    count_words("a b a", words);
    let a = words.get("a");
    let b = words.get("b");
    var ac = 0;
    var bc = 0;
    if a != null { ac = a; }
    if b != null { bc = b; }
    print("words: a=", ac, " b=", bc);

    let body = "hello from blood\n";
    var response: u8[>..] = [];
    format(response, "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: ",
           body.len, "\r\nConnection: close\r\n\r\n", body);
    print("http: status=", starts_with(response, "HTTP/1.1 200 OK"),
          " length=", response.len);
}
