// Goose compiler -- codegen's data stack accounting (definitions of CodeGen
// members, codegen.h): the static count of data stacks the main program and
// each worker can have in use at once, which the generated program hands the
// runtime to reserve as each thread program starts and for the cap on
// hardware_threads() (gs_rt_init, goose_spec.md 11.2), and the --stacks
// report of it.
#pragma once

namespace goose {

// An emitted function's stacks are gs_sp + k for constants k below its own
// count, and a callee's index starts above what the caller has in use at the
// call (SpTop), so a function's count is the larger of its own and, over its
// calls, the index handed on plus the callee's count. A call into a
// recursive cycle is made with nothing in use (§7.8, NoStackAcrossCycleCall),
// so the members of a cycle share one count, the largest of their own and of
// what they hand to callees outside it, and the count is a constant.

// Tarjan's components, callees' before callers', so a component's count can
// take its external callees' as final.
inline void CodeGen::BoundStacks() {
    unordered_map<FnSpec *, int> index, low;
    vector<FnSpec *> stack;
    unordered_set<FnSpec *> onstack;
    int next = 0;
    function<void(FnSpec *)> visit = [&](FnSpec *v) {
        index[v] = low[v] = next++;
        stack.push_back(v);
        onstack.insert(v);
        if (auto it = stackcalls.find(v); it != stackcalls.end()) {
            for (auto &c : it->second) {
                auto w = c.callee;
                if (!index.count(w)) {
                    visit(w);
                    low[v] = std::min(low[v], low[w]);
                } else if (onstack.count(w)) {
                    low[v] = std::min(low[v], index[w]);
                }
            }
        }
        if (low[v] != index[v]) return;
        vector<FnSpec *> scc;
        for (;;) {
            auto w = stack.back();
            stack.pop_back();
            onstack.erase(w);
            scc.push_back(w);
            if (w == v) break;
        }
        unordered_set<FnSpec *> members(scc.begin(), scc.end());
        int64_t need = 0;
        for (auto m : scc) {
            need = std::max(need, (int64_t)stackown[m]);
            auto it = stackcalls.find(m);
            if (it == stackcalls.end()) continue;
            for (auto &c : it->second) {
                if (members.count(c.callee)) {
                    if (c.offset)
                        Fail(c.line, cat("internal: ", m->sf->name, " holds ", c.offset,
                                         " data stack(s) across its call into the recursive "
                                         "cycle through ", c.callee->sf->name, " (§7.8)"));
                    continue;
                }
                need = std::max(need, c.offset + stackneed[c.callee]);
            }
        }
        for (auto m : scc) stackneed[m] = need;
    };
    for (auto sp : livespecs)
        if (!index.count(sp)) visit(sp);
    if (!index.count(nullptr)) visit(nullptr);
}

// A program's count: over its entry points, and on the main thread what
// gs_init_globals runs with gs_sp at 0 (the nullptr function).
inline int64_t CodeGen::ProgramStacks(const vector<FnSpec *> &roots, bool include_init) {
    int64_t n = include_init ? stackneed[nullptr] : 0;
    for (auto r : roots) n = std::max(n, stackneed[r]);
    return n;
}

// Where the main program starts: fn main(), and a library's exports.
inline vector<FnSpec *> CodeGen::MainRoots() {
    vector<FnSpec *> roots;
    auto mainsf = ast.MainFunction();
    if (mainsf && !mainsf->specs.empty() && sinfo.count(mainsf->specs[0]))
        roots.push_back(mainsf->specs[0]);
    for (auto sf : ast.functions)
        if (sf->isexport && sf->specs.size() == 1 && sinfo.count(sf->specs[0]))
            roots.push_back(sf->specs[0]);
    return roots;
}

// The thread programs, by their entry's name: the order the generated C
// and the report take them in.
inline vector<pair<string, FnSpec *>> CodeGen::WorkerEntries() {
    vector<pair<string, FnSpec *>> workers;
    for (auto &[sp, name] : thunks) workers.push_back({ string(sp->sf->qname), sp });
    sort(workers.begin(), workers.end());
    return workers;
}

// GS_MAX_STACKS, as the program is configured, is a compile-time limit on a
// thread program's count: the runtime reserves whatever it is told.
inline void CodeGen::CheckStackLimit(const string &what, int64_t stacks, Line ln) {
    if (maxstacks > 0 && stacks > maxstacks)
        Fail(ln, cat(what, " needs ", stacks, " data stacks at once, more than GS_MAX_STACKS (",
                     maxstacks, ") allows; `goose --stacks` shows each function's share"));
}

// A size in the largest unit that holds it exactly.
inline string FmtSize(uint64_t bytes) {
    static const char *const units[] = { "bytes", "KB", "MB", "GB", "TB" };
    int u = 0;
    while (u < 4 && bytes && bytes % 1024 == 0) {
        bytes /= 1024;
        u++;
    }
    return cat(bytes, " ", units[u]);
}

inline void CodeGen::StackReport(FILE *out, const StackConfig &cfg) {
    auto per = cfg.reserve + cfg.gap;
    uint64_t total = per ? cfg.budget / per : 0;
    fprintf(out, "data stacks: %s reserved per stack, %s guard gap, %s budget: %llu regions, "
                 "GS_MAX_STACKS %lld\n",
            FmtSize(cfg.reserve).c_str(), FmtSize(cfg.gap).c_str(), FmtSize(cfg.budget).c_str(),
            (unsigned long long)total, (long long)cfg.maxstacks);
    // One program's line; what it comes to is what gs_rt_init is told.
    auto describe = [&](const string &what, int64_t stacks, int regions, const char *extra) {
        fprintf(out, "%s: %lld data stacks + %d %s = %lld regions\n", what.c_str(),
                (long long)stacks, regions, extra, (long long)(stacks + regions));
        return stacks + regions;
    };
    auto mainregions = describe("main program", ProgramStacks(MainRoots(), true), globalregions,
                                "global stacks");
    auto workers = WorkerEntries();
    int64_t workerregions = 0;
    for (auto &[name, sp] : workers)
        workerregions = std::max(workerregions,
                                 describe(cat("worker `", name, "`"), ProgramStacks({ sp }),
                                          thunkregions[sp], "argument and global stacks"));
    // As gs_rt_start computes it: workers that hold no regions leave
    // hardware_threads() uncapped.
    if (workers.empty()) {
        fprintf(out, "thread cap: none, no workers\n");
    } else if (workerregions == 0) {
        fprintf(out, "thread cap: none, no worker holds a region\n");
    } else {
        auto spare = (int64_t)std::min<uint64_t>(total, INT64_MAX) - mainregions;
        auto cap = spare > workerregions ? spare / workerregions : 1;
        fprintf(out, "thread cap: %lld workers ((%llu - %lld) / %lld), what hardware_threads() "
                     "reports at most\n",
                (long long)cap, (unsigned long long)total, (long long)mainregions,
                (long long)workerregions);
    }
    // Every function with stacks, the heaviest first.
    vector<pair<string, FnSpec *>> fns;
    for (auto sp : livespecs)
        if (stackneed[sp]) fns.push_back({ string(sp->sf->qname), sp });
    sort(fns.begin(), fns.end(), [&](auto &a, auto &b) {
        auto na = stackneed[a.second], nb = stackneed[b.second];
        if (na != nb) return na > nb;
        return a.first < b.first;
    });
    for (auto &[name, sp] : fns)
        fprintf(out, "fn %s: %d own, %lld with callees\n", name.c_str(), stackown[sp],
                (long long)stackneed[sp]);
    if (stackneed[nullptr])
        fprintf(out, "global initializers: %d own, %lld with callees\n", stackown[nullptr],
                (long long)stackneed[nullptr]);
}


// ------------------------------------------------------------------
// Opt-in compile-time memory report (--memory-report / --memory-json).
// It reuses the stack assignment above and the concrete types codegen put on
// each indexed stack slot. Classification is three-state and strict:
//   bounded   - every recorded use has a statically proven finite bound
//               (a constant-size fixed or statically capacity-limited value).
//   unknown   - the analysis cannot prove a bound from the available input,
//               runtime or contract information (variable-length arrays,
//               runtime-capacity limited arrays, unclassified temporaries).
//   unbounded - the language construct explicitly permits growth with no
//               static upper bound (growable/resizable values), unless some
//               analysis proves a bound for every recorded use.
// A slot or summary is bounded only when every contributor is bounded; it is
// unbounded if any contributor is unbounded, otherwise unknown. Reasons from
// all non-bounded contributors are kept. Runtime watermarks observe one run
// and are never a worst-case proof.

namespace memreport_detail {

inline MemClass JoinClass(MemClass a, MemClass b) {
    if (a == MemClass::Unbounded || b == MemClass::Unbounded) return MemClass::Unbounded;
    if (a == MemClass::Unknown || b == MemClass::Unknown) return MemClass::Unknown;
    return MemClass::Bounded;
}

inline void AddReasonText(string &a, const string &r) {
    if (r.empty()) return;
    if (a.empty()) a = r;
    else if (a.find(r) == string::npos) a += "; " + r;
}

inline void AddReason(vector<string> &v, const string &r) {
    if (r.empty()) return;
    for (auto &x : v) if (x == r) return;
    v.push_back(r);
}

inline void AddContributor(CodeGen::StackSlotInfo &dst, const CodeGen::SlotContributor &c) {
    for (auto &x : dst.contributors)
        if (x.fn == c.fn && x.line == c.line && x.cls == c.cls && x.bound == c.bound &&
            x.reason == c.reason)
            return;
    if (dst.contributors.size() >= 32) {
        dst.contributorsTruncated = true;
        return;
    }
    dst.contributors.push_back(c);
}

inline void MergeSlotInfo(CodeGen::StackSlotInfo &a, const CodeGen::StackSlotInfo &b,
                          bool &seen) {
    if (!seen) {
        a = b;
        seen = true;
        return;
    }
    auto joined = JoinClass(a.cls, b.cls);
    if (joined == MemClass::Bounded) {
        if (b.bound > a.bound) a.bound = b.bound;
        a.reason.clear();
    } else {
        string reason;
        AddReasonText(reason, a.reason);
        AddReasonText(reason, b.reason);
        a.bound = 0;
        a.reason = reason;
    }
    a.cls = joined;
    if (a.kind.empty()) a.kind = b.kind;
    if (a.owner.empty()) a.owner = b.owner;
    for (auto &c : b.contributors) AddContributor(a, c);
    if (b.contributorsTruncated) a.contributorsTruncated = true;
}

inline const char *ClassName(MemClass c) {
    switch (c) {
        case MemClass::Bounded: return "bounded";
        case MemClass::Unknown: return "unknown";
        case MemClass::Unbounded: return "unbounded";
    }
    return "unknown";
}

}  // namespace memreport_detail

inline CodeGen::StackSlotInfo CodeGen::ClassifyStackType(TypeExpr *t, const char *why) {
    StackSlotInfo info;
    if (t && IsFix(t)) {
        info.cls = MemClass::Bounded;
        info.bound = FixedSize(t);
        return info;
    }
    if (t && t->kind == TY_ARRAY) {
        switch (t->arr->akind) {
            case A_FIXED:
                info.cls = MemClass::Bounded;
                info.bound = FixedSize(t);
                return info;
            case A_GROW:
            case A_GROWSHRINK:
                info.cls = MemClass::Unbounded;
                info.reason = "growable array (append/resize) permits growth with no static upper bound";
                break;
            case A_LIMITED:
                info.cls = MemClass::Unknown;
                info.reason = "limited array with runtime capacity; capacity is not statically known";
                break;
            case A_VAR:
                info.cls = MemClass::Unknown;
                info.reason = "variable-length array; length depends on runtime input/contract";
                break;
            default:
                info.cls = MemClass::Unknown;
                info.reason = "dynamic array; bound not statically proved";
                break;
        }
    } else if (t && IsResz(t)) {
        info.cls = MemClass::Unbounded;
        info.reason = "resizable value (growable tail) permits growth with no static upper bound";
    } else if (t && IsBytesT(t)) {
        info.cls = MemClass::Unknown;
        info.reason = "variable-size value; length depends on runtime input/contract";
    } else if (!t) {
        info.cls = MemClass::Unknown;
        info.reason = "unclassified stack use; bound not statically proved";
    } else {
        info.cls = MemClass::Unknown;
        info.reason = "dynamic value; bound not statically proved";
    }
    if (why && *why) info.reason = why;
    return info;
}

inline void CodeGen::NoteStackSlot(FnSpec *sp, int k, const StackSlotInfo &info) {
    using namespace memreport_detail;
    auto full = info;
    if (full.kind.empty()) full.kind = "indexed";
    if (full.contributors.empty()) {
        SlotContributor c;
        c.fn = sp ? string(sp->sf->qname) : string("global-initializers");
        c.line = srcline.line;
        c.cls = full.cls;
        c.bound = full.cls == MemClass::Bounded ? full.bound : 0;
        c.reason = full.reason;
        full.contributors.push_back(c);
    }
    auto it = stackslots.find(sp);
    if (it == stackslots.end()) {
        stackslots[sp][k] = full;
        return;
    }
    auto sit = it->second.find(k);
    if (sit == it->second.end()) {
        it->second[k] = full;
        return;
    }
    bool seen = true;
    MergeSlotInfo(sit->second, full, seen);
}

namespace memreport_detail {

inline void MergeSlot(CodeGen::StackSlotInfo &a, const CodeGen::StackSlotInfo &b, char &seen) {
    bool s = seen != 0;
    bool was = s;
    MergeSlotInfo(a, b, s);
    seen = s ? 1 : 0;
    if (!was && seen) a = b;
}

struct Summary {
    int64_t dataStacks = 0, dedicated = 0, regions = 0;
    MemClass cls = MemClass::Bounded;
    int64_t bound = 0;
    bool overflow = false;
    vector<string> reasons;
    vector<string> dedicatedReasons;
    vector<CodeGen::StackSlotInfo> stacks;
    vector<CodeGen::StackSlotInfo> dedSlots;
    CodeGen::StackSlotInfo dedicatedInfo;
};

inline bool AddChecked(int64_t a, int64_t b, int64_t &out) {
    if (a < 0 || b < 0 || a > INT64_MAX - b) return false;
    out = a + b;
    return true;
}

inline void Accumulate(Summary &s, const CodeGen::StackSlotInfo &c) {
    if (c.cls == MemClass::Bounded) {
        if (s.cls == MemClass::Bounded) {
            int64_t next = 0;
            if (!AddChecked(s.bound, c.bound, next)) s.overflow = true;
            else s.bound = next;
        }
    } else {
        s.cls = JoinClass(s.cls, c.cls);
        AddReason(s.reasons, c.reason);
    }
}

inline Summary MakeSummary(const vector<CodeGen::StackSlotInfo> &slots,
                           const vector<CodeGen::StackSlotInfo> &dedicated) {
    Summary s;
    s.dataStacks = (int64_t)slots.size();
    s.dedicated = (int64_t)dedicated.size();
    s.regions = s.dataStacks + s.dedicated;
    s.stacks = slots;
    s.dedSlots = dedicated;
    s.cls = MemClass::Bounded;
    s.bound = 0;
    for (auto &st : slots) Accumulate(s, st);
    MemClass dcls = MemClass::Bounded;
    int64_t dbound = 0;
    bool doverflow = false;
    for (auto &d : dedicated) {
        if (d.cls == MemClass::Bounded) {
            if (dcls == MemClass::Bounded) {
                int64_t next = 0;
                if (!AddChecked(dbound, d.bound, next)) doverflow = true;
                else dbound = next;
            }
        } else {
            dcls = JoinClass(dcls, d.cls);
            AddReason(s.dedicatedReasons, d.reason);
        }
    }
    if (doverflow) {
        dcls = JoinClass(dcls, MemClass::Unknown);
        AddReason(s.dedicatedReasons, "dedicated stack bound sum exceeds 64-bit range");
    }
    CodeGen::StackSlotInfo dagg;
    dagg.cls = dcls;
    dagg.bound = dcls == MemClass::Bounded ? dbound : 0;
    for (auto &r : s.dedicatedReasons) AddReasonText(dagg.reason, r);
    s.dedicatedInfo = dagg;
    if (dcls == MemClass::Bounded && s.cls == MemClass::Bounded) {
        int64_t next = 0;
        if (!AddChecked(s.bound, dbound, next)) s.overflow = true;
        else s.bound = next;
    }
    s.cls = JoinClass(s.cls, dcls);
    for (auto &r : s.dedicatedReasons) AddReason(s.reasons, r);
    if (s.overflow) {
        s.cls = MemClass::Unknown;
        AddReason(s.reasons, "stack bound sum exceeds 64-bit range");
    }
    if (s.cls != MemClass::Bounded) s.bound = 0;
    return s;
}

// The absolute indexed stacks a thread program reaches, as the union of the
// function slots the roots reach and the call offsets they hand on. Members of
// a recursive cycle share the cycle's base (calls into the cycle carry no
// stack in use, codegen_stacks.h). Repeated sequential uses of one absolute
// index merge to the maximum bound (never a sum); distinct absolute indices
// sum in the summary because they are simultaneously live along the call
// offsets.
inline vector<CodeGen::StackSlotInfo> CollectAbsStacks(CodeGen &cg,
                                                       const vector<FnSpec *> &roots,
                                                       int64_t nstacks) {
    vector<CodeGen::StackSlotInfo> abs((size_t)nstacks);
    vector<char> seen((size_t)nstacks, 0);
    auto canon = [](FnSpec *sp) {
        if (!sp) return sp;
        while (sp->cyclelink) sp = sp->cyclelink;
        return sp;
    };
    unordered_map<FnSpec *, vector<FnSpec *>> groups;
    for (auto sp : cg.livespecs) groups[canon(sp)].push_back(sp);
    groups[nullptr].push_back(nullptr);
    set<pair<FnSpec *, int64_t>> done;
    function<void(FnSpec *, int64_t)> walk = [&](FnSpec *root, int64_t base) {
        auto c = canon(root);
        if (!done.insert({ c, base }).second) return;
        vector<FnSpec *> members;
        if (auto it = groups.find(c); it != groups.end()) members = it->second;
        else members.push_back(root);
        if (find(members.begin(), members.end(), root) == members.end()) members.push_back(root);
        for (auto m : members) {
            if (auto sit = cg.stackslots.find(m); sit != cg.stackslots.end()) {
                for (auto &[k, info] : sit->second) {
                    auto idx = base + k;
                    if (idx < 0 || idx >= nstacks) continue;
                    MergeSlot(abs[(size_t)idx], info, seen[(size_t)idx]);
                }
            }
            if (auto cit = cg.stackcalls.find(m); cit != cg.stackcalls.end()) {
                for (auto &call : cit->second) {
                    auto cc = canon(call.callee);
                    if (cc == c) continue;
                    walk(call.callee, base + call.offset);
                }
            }
        }
    };
    for (auto r : roots) walk(r, 0);
    for (int64_t i = 0; i < nstacks; i++) {
        if (!seen[(size_t)i]) {
            abs[(size_t)i].cls = MemClass::Bounded;
            abs[(size_t)i].bound = 0;
            abs[(size_t)i].reason.clear();
        }
    }
    return abs;
}

inline bool CapOf(CodeGen &cg, const CodeGen::StackConfig &cfg,
                  const vector<pair<string, FnSpec *>> &workers, int64_t workerregions,
                  int64_t &cap, string &capReason) {
    uint64_t per = cfg.reserve + cfg.gap;
    uint64_t total = per ? cfg.budget / per : 0;
    if (workers.empty()) {
        capReason = "no workers";
        return false;
    }
    if (workerregions == 0) {
        capReason = "no worker holds a region";
        return false;
    }
    auto totali = (int64_t)std::min<uint64_t>(total, INT64_MAX);
    auto spare = totali - cg.ProgramStacks(cg.MainRoots(), true) - cg.globalregions;
    cap = spare > workerregions ? spare / workerregions : 1;
    capReason.clear();
    return true;
}

struct Overall {
    MemClass cls = MemClass::Bounded;
    int64_t bound = 0;
    vector<string> reasons;
};

// Per-worker summaries in `workers` are per single worker instance. A total
// data-stack bound over concurrent workers needs a concurrency bound: the
// GS_STACK_BUDGET-derived threadCap only limits hardware_threads() (pool
// sizing), never explicit thread_spawn calls (gs_thread_start checks only
// thread id space). So total is bounded over workers only when the caller
// supplies an explicit contract bound via --max-concurrent-workers=N.
inline Overall TotalOf(const Summary &mainS, const vector<Summary *> &workers,
                       int64_t workerregions, int64_t maxconworkers) {
    Overall o;
    auto collect = [&](const Summary &s) {
        if (s.cls != MemClass::Bounded) {
            o.cls = JoinClass(o.cls, s.cls);
            for (auto &r : s.reasons) AddReason(o.reasons, r);
        }
    };
    collect(mainS);
    for (auto w : workers) collect(*w);
    if (o.cls != MemClass::Bounded) return o;
    if (workers.empty() || workerregions == 0) {
        o.bound = mainS.bound;
        return o;
    }
    if (maxconworkers < 1) {
        o.cls = MemClass::Unknown;
        AddReason(o.reasons,
                  "concurrent worker count is not bounded by the program (GS_STACK_BUDGET caps "
                  "hardware_threads() only, not thread_spawn; pass --max-concurrent-workers=N for "
                  "an explicit concurrency bound)");
        return o;
    }
    int64_t maxW = 0;
    for (auto w : workers) maxW = std::max(maxW, w->bound);
    int64_t wsum = 0;
    if (maxconworkers > 0 && maxW > INT64_MAX / maxconworkers) {
        o.cls = MemClass::Unknown;
        AddReason(o.reasons, "combined worker bound exceeds 64-bit range");
        return o;
    }
    wsum = maxconworkers * maxW;
    int64_t total = 0;
    if (!AddChecked(mainS.bound, wsum, total)) {
        o.cls = MemClass::Unknown;
        AddReason(o.reasons, "combined worker bound exceeds 64-bit range");
        return o;
    }
    o.bound = total;
    return o;
}

inline void WriteJsonReasons(string &s, const vector<string> &reasons) {
    s += "[";
    for (size_t i = 0; i < reasons.size(); i++) {
        if (i) s += ", ";
        JsonQuote(s, reasons[i]);
    }
    s += "]";
}

inline void WriteJsonClass(string &s, MemClass cls, int64_t bound) {
    Append(s, "\"classification\": \"", ClassName(cls), "\", \"boundBytes\": ");
    if (cls == MemClass::Bounded) Append(s, bound);
    else s += "null";
}

inline void WriteJsonContributors(string &s, const CodeGen::StackSlotInfo &st) {
    s += ", \"contributors\": [";
    for (size_t i = 0; i < st.contributors.size(); i++) {
        if (i) s += ", ";
        auto &c = st.contributors[i];
        s += "{\"function\": ";
        JsonQuote(s, c.fn);
        Append(s, ", \"line\": ", c.line, ", ");
        WriteJsonClass(s, c.cls, c.bound);
        s += ", \"reason\":";
        if (c.cls == MemClass::Bounded || c.reason.empty()) s += "null";
        else JsonQuote(s, c.reason);
        s += "}";
    }
    s += "]";
    Append(s, ", \"contributorsTruncated\": ", st.contributorsTruncated ? "true" : "false");
}

inline void WriteJsonSlot(string &s, int64_t index, const CodeGen::StackSlotInfo &st,
                          const string &progOwner) {
    Append(s, "{\"index\":", index, ", \"slotId\":\"indexed:", index,
           "\", \"kind\":");
    JsonQuote(s, st.kind.empty() ? "indexed" : st.kind);
    s += ", \"owner\": ";
    JsonQuote(s, st.owner.empty() ? progOwner : st.owner);
    s += ", ";
    WriteJsonClass(s, st.cls, st.bound);
    s += ", \"reason\":";
    if (st.cls == MemClass::Bounded || st.reason.empty()) s += "null";
    else JsonQuote(s, st.reason);
    WriteJsonContributors(s, st);
    s += "}";
}

}  // namespace memreport_detail

// Stable compile fingerprint of the generated program body (head + result),
// normalized by dropping observation-only lines (anything mentioning gs_wm_ /
// GS_WM_ or the build-id export symbol). Toggling GS_STACK_WATERMARK* or
// --mem-profile therefore leaves buildId unchanged, while any source or
// codegen change that alters the generated program C changes it.
inline void CodeGen::ComputeBuildId() {
    uint64_t h = 1469598103934665603ULL;
    auto feed = [&](unsigned char c) {
        h ^= (uint64_t)c;
        h *= 1099511628211ULL;
    };
    auto feedText = [&](string_view t) { for (char c : t) feed((unsigned char)c); };
    feedText("goosy-buildid-v1\n");
    auto feedPart = [&](const string &part) {
        size_t pos = 0;
        while (pos < part.size()) {
            size_t eol = part.find('\n', pos);
            if (eol == string::npos) eol = part.size();
            string_view line(part.data() + pos, eol - pos);
            if (line.find("gs_wm_") == string_view::npos &&
                line.find("GS_WM_") == string_view::npos) {
                feedText(line);
                feed('\n');
            }
            if (eol == part.size()) break;
            pos = eol + 1;
        }
    };
    feedPart(head);
    feedPart(result);
    char buf[17];
    snprintf(buf, sizeof buf, "%016llx", (unsigned long long)h);
    buildid = buf;
}

inline void CodeGen::MemoryReport(FILE *out, const StackConfig &cfg, int64_t maxconworkers,
                                  bool verbose) {
    using namespace memreport_detail;
    auto mainstacks = ProgramStacks(MainRoots(), true);
    auto mainAbs = CollectAbsStacks(*this, [&] {
        vector<FnSpec *> roots = MainRoots();
        roots.push_back(nullptr);
        return roots;
    }(), mainstacks);
    auto mainS = MakeSummary(mainAbs, globalStackSlots);
    auto workers = WorkerEntries();
    struct WorkerInfo { string name; int64_t stacks; Summary s; };
    vector<WorkerInfo> winfo;
    vector<Summary *> wsums;
    int64_t workerregions = 0;
    winfo.reserve(workers.size());
    for (auto &[name, sp] : workers) {
        auto stacks = ProgramStacks({ sp });
        auto abs = CollectAbsStacks(*this, { sp }, stacks);
        static const vector<StackSlotInfo> noDedicated;
        auto dit = thunkStackSlots.find(sp);
        auto s = MakeSummary(abs, dit == thunkStackSlots.end() ? noDedicated : dit->second);
        winfo.push_back({ name, stacks, s });
        workerregions = std::max(workerregions, stacks + s.dedicated);
    }
    // Fill wsums only after winfo is fully built so pointers never dangle
    // across vector reallocation.
    for (auto &w : winfo) wsums.push_back(&w.s);
    uint64_t per = cfg.reserve + cfg.gap;
    uint64_t totalRegions = per ? cfg.budget / per : 0;
    fprintf(out, "Memory Analysis\n===============\n");
    fprintf(out, "Configuration: %s reserved per stack, %s guard gap, %s budget (%llu regions), "
                 "GS_MAX_STACKS %lld\n", FmtSize(cfg.reserve).c_str(), FmtSize(cfg.gap).c_str(),
            FmtSize(cfg.budget).c_str(), (unsigned long long)totalRegions,
            (long long)cfg.maxstacks);
    auto printProg = [&](const string &label, const Summary &s, bool worker) {
        fprintf(out, "%s: %lld data stack(s), %lld %s stack(s), %lld region(s)\n", label.c_str(),
                (long long)s.dataStacks, (long long)s.dedicated,
                worker ? "argument/global" : "dedicated global", (long long)s.regions);
        for (int64_t i = 0; i < (int64_t)s.stacks.size(); i++) {
            auto &st = s.stacks[(size_t)i];
            if (st.cls == MemClass::Bounded) {
                fprintf(out, "  stack %lld: bounded, <= %s\n", (long long)i,
                        FmtSize((uint64_t)st.bound).c_str());
            } else {
                fprintf(out, "  stack %lld: %s: %s\n", (long long)i, ClassName(st.cls),
                        st.reason.c_str());
            }
            if (verbose)
                for (auto &c : st.contributors) {
                    fprintf(out, "    from %s", c.fn.c_str());
                    if (c.line > 0) fprintf(out, ":%d", c.line);
                    if (c.cls == MemClass::Bounded)
                        fprintf(out, " (bounded, <= %s)\n", FmtSize((uint64_t)c.bound).c_str());
                    else
                        fprintf(out, " (%s: %s)\n", ClassName(c.cls), c.reason.c_str());
                }
        }
        if (s.dedicated > 0) {
            auto &d = s.dedicatedInfo;
            if (d.cls == MemClass::Bounded)
                fprintf(out, "  dedicated stacks: %lld region(s): bounded, <= %s\n",
                        (long long)s.dedicated, FmtSize((uint64_t)d.bound).c_str());
            else
                fprintf(out, "  dedicated stacks: %lld region(s): %s: %s\n",
                        (long long)s.dedicated, ClassName(d.cls), d.reason.c_str());
            for (size_t j = 0; j < s.dedSlots.size(); j++) {
                auto &ds = s.dedSlots[j];
                if (ds.cls == MemClass::Bounded)
                    fprintf(out, "  dedicated slot %lld (region %lld): bounded, <= %s\n",
                            (long long)j, (long long)(s.dataStacks + (int64_t)j),
                            FmtSize((uint64_t)ds.bound).c_str());
                else
                    fprintf(out, "  dedicated slot %lld (region %lld): %s: %s\n",
                            (long long)j, (long long)(s.dataStacks + (int64_t)j),
                            ClassName(ds.cls), ds.reason.c_str());
                if (verbose && (ds.kind.size() || !ds.contributors.empty())) {
                    fprintf(out, "    regionKind %s, owner %s\n",
                            ds.kind.empty() ? "dedicated" : ds.kind.c_str(),
                            ds.owner.c_str());
                    for (auto &c : ds.contributors) {
                        fprintf(out, "    from %s", c.fn.c_str());
                        if (c.line > 0) fprintf(out, ":%d", c.line);
                        if (c.cls == MemClass::Bounded)
                            fprintf(out, " (bounded, <= %s)\n",
                                    FmtSize((uint64_t)c.bound).c_str());
                        else
                            fprintf(out, " (%s: %s)\n", ClassName(c.cls), c.reason.c_str());
                    }
                }
            }
        }
        if (s.cls == MemClass::Bounded) {
            fprintf(out, "  classification: bounded, <= %s\n", FmtSize((uint64_t)s.bound).c_str());
        } else {
            fprintf(out, "  classification: %s:", ClassName(s.cls));
            for (size_t i = 0; i < s.reasons.size(); i++)
                fprintf(out, "%s %s", i ? ";" : "", s.reasons[i].c_str());
            fputc('\n', out);
        }
    };
    printProg("Main program", mainS, false);
    for (auto &w : winfo) printProg(cat("Worker `", w.name, "`"), w.s, true);
    int64_t cap = 0;
    string capReason;
    bool capOk = CapOf(*this, cfg, workers, workerregions, cap, capReason);
    if (!capOk) {
        fprintf(out, "Thread cap: none, %s\n", capReason.c_str());
    } else {
        auto mainregions = mainstacks + globalregions;
        fprintf(out, "Thread cap: %lld workers ((%llu - %lld) / %lld), what hardware_threads() "
                     "reports at most\n", (long long)cap, (unsigned long long)
                std::min<uint64_t>(totalRegions, (uint64_t)INT64_MAX),
                (long long)mainregions, (long long)workerregions);
    }
    if (maxconworkers >= 1) {
        fprintf(out, "Concurrency contract: --max-concurrent-workers=%lld worker(s) besides main "
                     "(workers[i].boundBytes is per single worker instance)\n",
                (long long)maxconworkers);
    } else if (workerregions > 0) {
        fprintf(out, "Concurrency contract: none (GS_STACK_BUDGET caps hardware_threads() only, "
                     "not thread_spawn; pass --max-concurrent-workers=N for a total bound)\n");
    } else {
        fprintf(out, "Concurrency contract: none needed (no worker holds a region)\n");
    }
    auto overall = TotalOf(mainS, wsums, workerregions, maxconworkers);
    if (overall.cls == MemClass::Bounded)
        fprintf(out, "Total: bounded, <= %s\n", FmtSize((uint64_t)overall.bound).c_str());
    else {
        fprintf(out, "Total: %s:", ClassName(overall.cls));
        for (size_t i = 0; i < overall.reasons.size(); i++)
            fprintf(out, "%s %s", i ? ";" : "", overall.reasons[i].c_str());
        fputc('\n', out);
    }
    fprintf(out, "Note: bounded = statically proven finite bound; unknown = analysis cannot "
                 "prove a bound from available input/runtime/contract information; unbounded = "
                 "the construct permits growth with no static upper bound. Runtime watermark "
                 "observations are not worst-case proofs. Scope is data stacks only (native C "
                 "stack, worker global-instance heap copy and extern C heap excluded).\n");
}

inline void CodeGen::MemoryJson(string &out, const StackConfig &cfg, int64_t maxconworkers) {
    using namespace memreport_detail;
    auto mainstacks = ProgramStacks(MainRoots(), true);
    auto roots = MainRoots();
    roots.push_back(nullptr);
    auto mainS = MakeSummary(CollectAbsStacks(*this, roots, mainstacks), globalStackSlots);
    auto workers = WorkerEntries();
    struct WorkerInfo { string name; int64_t stacks; Summary s; };
    vector<WorkerInfo> winfo;
    vector<Summary *> wsums;
    int64_t workerregions = 0;
    winfo.reserve(workers.size());
    for (auto &[name, sp] : workers) {
        auto stacks = ProgramStacks({ sp });
        static const vector<StackSlotInfo> noDedicated;
        auto dit = thunkStackSlots.find(sp);
        auto s = MakeSummary(CollectAbsStacks(*this, { sp }, stacks),
                             dit == thunkStackSlots.end() ? noDedicated : dit->second);
        winfo.push_back({ name, stacks, s });
        workerregions = std::max(workerregions, stacks + s.dedicated);
    }
    // Fill wsums only after winfo is fully built so pointers never dangle
    // across vector reallocation.
    for (auto &w : winfo) wsums.push_back(&w.s);
    uint64_t per = cfg.reserve + cfg.gap;
    uint64_t totalRegions = per ? cfg.budget / per : 0;
    out += "{\n  \"version\": 2,\n  \"buildId\": ";
    JsonQuote(out, buildid);
    out += ",\n  \"byteUnit\": \"bytes\",\n  \"configuration\": {";
    Append(out, "\"stackReserveBytes\": ", cfg.reserve, ", \"guardGapBytes\": ", cfg.gap,
           ", \"budgetBytes\": ", cfg.budget, ", \"regionsInBudget\": ", totalRegions,
           ", \"maxStacks\": ", cfg.maxstacks, "},\n");
    // Writes the comma-separated fields shared by main and each workers[i]
    // object (no outer braces). dedicatedEntries[].index is the thread
    // program's runtime registry index (dataStacks + slot); [].slot is the
    // 0-based position in the dedicated group (regions[index].kind is
    // "dedicated").
    auto writeProgFields = [&](const Summary &s, const string &progOwner) {
        Append(out, "\"dataStacks\": ", s.dataStacks,
               ", \"dedicatedStacks\": ", s.dedicated, ", \"regions\": ", s.regions, ", ");
        WriteJsonClass(out, s.cls, s.bound);
        out += ", \"reasons\": ";
        WriteJsonReasons(out, s.reasons);
        out += ", \"dedicated\": {";
        auto &d = s.dedicatedInfo;
        WriteJsonClass(out, d.cls, d.bound);
        out += ", \"reasons\": ";
        if (s.dedicated == 0) out += "[]";
        else WriteJsonReasons(out, s.dedicatedReasons);
        out += "}, \"dedicatedEntries\": [";
        for (size_t j = 0; j < s.dedSlots.size(); j++) {
            if (j) out += ", ";
            const auto &ds = s.dedSlots[j];
            Append(out, "{\"index\": ", s.dataStacks + (int64_t)j, ", \"slot\": ", (int64_t)j,
                   ", \"slotId\": \"dedicated:", (int64_t)j, "\", \"kind\": ");
            JsonQuote(out, ds.kind.empty() ? "global_dedicated" : ds.kind);
            out += ", \"owner\": ";
            JsonQuote(out, ds.owner);
            out += ", \"classification\": \"";
            out += ClassName(ds.cls);
            out += "\", \"boundBytes\": ";
            if (ds.cls == MemClass::Bounded) Append(out, ds.bound);
            else out += "null";
            out += ", \"reason\":";
            if (ds.cls == MemClass::Bounded || ds.reason.empty()) out += "null";
            else JsonQuote(out, ds.reason);
            WriteJsonContributors(out, ds);
            out += "}";
        }
        out += "], \"stacks\": [";
        for (size_t i = 0; i < s.stacks.size(); i++) {
            if (i) out += ", ";
            WriteJsonSlot(out, (int64_t)i, s.stacks[i], progOwner);
        }
        out += "]";
    };
    out += "  \"main\": {";
    writeProgFields(mainS, "main");
    out += "},\n  \"workers\": [";
    for (size_t i = 0; i < winfo.size(); i++) {
        auto &w = winfo[i];
        if (i) out += ", ";
        out += "\n    {\"name\": ";
        JsonQuote(out, w.name);
        out += ", ";
        writeProgFields(w.s, w.name);
        out += "}";
    }
    if (!winfo.empty()) out += "\n  ";
    out += "],\n  \"threadCap\": {";
    int64_t cap = 0;
    string capReason;
    bool capOk = CapOf(*this, cfg, workers, workerregions, cap, capReason);
    if (capOk) {
        Append(out, "\"workers\": ", cap, ", \"bounded\": true, \"reason\": null");
    } else {
        out += "\"workers\": null, \"bounded\": false, \"reason\": ";
        JsonQuote(out, capReason);
    }
    out += "},\n  \"concurrency\": {";
    if (maxconworkers >= 1) {
        Append(out, "\"maxConcurrentWorkers\": ", maxconworkers,
               ", \"bounded\": true, \"source\": \"--max-concurrent-workers\", \"reason\": null");
    } else {
        out += "\"maxConcurrentWorkers\": null, \"bounded\": false, \"source\": null, \"reason\": ";
        JsonQuote(out, workerregions > 0
                       ? "workers hold data stack regions without an explicit concurrency bound"
                       : "no worker holds a region");
    }
    out += "},\n  \"total\": {";
    auto overall = TotalOf(mainS, wsums, workerregions, maxconworkers);
    WriteJsonClass(out, overall.cls, overall.bound);
    out += ", \"reasons\": ";
    WriteJsonReasons(out, overall.reasons);
    out += "},\n  \"excludes\": [\"native C stack\", "
           "\"extern/FFI C heap allocations\", "
           "\"worker global-instance heap copy (gs_gl) and spawn packet heap\", "
           "\"guard pages and per-region alignment pad bytes\"],\n  \"note\": ";
    JsonQuote(out, "bounded = statically proven finite bound; unknown = analysis cannot prove a "
                   "bound from available input/runtime/contract information; unbounded = the "
                   "construct permits growth with no static upper bound. Runtime watermark "
                   "observations are not worst-case proofs. Scope is data stacks only (see "
                   "excludes); workers[i].boundBytes bounds one worker instance's data stacks, "
                   "while total multiplies worker bounds only with --max-concurrent-workers=N.");
    out += "\n}\n";
}

}  // namespace goose
