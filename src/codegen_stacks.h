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
// each indexed stack slot. A slot is reported bounded only when every recorded
// use of it is a constant-size fixed or statically limited value with a known
// capacity. Dynamic, growable, runtime-capacity and unclassified uses are
// unknown/unbounded, which means no finite static bound is proved, not a proof
// that the program will grow without bound or run out of memory.

inline CodeGen::StackSlotInfo CodeGen::ClassifyStackType(TypeExpr *t, const char *why) {
    StackSlotInfo info;
    if (t && IsFix(t)) {
        info.bounded = true;
        info.bound = FixedSize(t);
        return info;
    }
    info.bounded = false;
    if (why && *why) {
        info.reason = why;
    } else if (!t) {
        info.reason = "unclassified stack use; capacity not statically proved";
    } else if (t->kind == TY_ARRAY) {
        switch (t->arr->akind) {
            case A_FIXED:
                info.bounded = true;
                info.bound = FixedSize(t);
                info.reason.clear();
                return info;
            case A_GROW: case A_GROWSHRINK:
                info.reason = "growable array (append/resize); capacity not statically proved";
                break;
            case A_LIMITED:
                info.reason = "limited array with runtime capacity; capacity not statically proved";
                break;
            case A_VAR:
                info.reason = "variable-length array with input-dependent capacity";
                break;
            default:
                info.reason = "dynamic array; capacity not statically proved";
                break;
        }
    } else if (IsResz(t)) {
        info.reason = "resizable value; capacity not statically proved";
    } else if (IsBytesT(t)) {
        info.reason = "bytes value with dynamic capacity; capacity not statically proved";
    } else {
        info.reason = "dynamic value; capacity not statically proved";
    }
    return info;
}

inline void CodeGen::NoteStackSlot(FnSpec *sp, int k, const StackSlotInfo &info) {
    auto it = stackslots.find(sp);
    if (it == stackslots.end()) {
        stackslots[sp][k] = info;
        return;
    }
    auto sit = it->second.find(k);
    if (sit == it->second.end()) {
        it->second[k] = info;
        return;
    }
    auto &a = sit->second;
    if (a.bounded && info.bounded) {
        if (info.bound > a.bound) a.bound = info.bound;
        a.reason.clear();
    } else if (!a.bounded && !info.bounded) {
        if (a.reason.empty()) a.reason = info.reason;
        else if (!info.reason.empty() && a.reason.find(info.reason) == string::npos)
            a.reason += "; " + info.reason;
    } else if (a.bounded && !info.bounded) {
        a = info;
    }
}

namespace memreport_detail {

inline void MergeSlot(CodeGen::StackSlotInfo &a, const CodeGen::StackSlotInfo &b, char &seen) {
    if (!seen) {
        a = b;
        seen = 1;
        return;
    }
    if (a.bounded && b.bounded) {
        if (b.bound > a.bound) a.bound = b.bound;
        a.reason.clear();
    } else if (!a.bounded && !b.bounded) {
        if (a.reason.empty()) a.reason = b.reason;
        else if (!b.reason.empty() && a.reason.find(b.reason) == string::npos)
            a.reason += "; " + b.reason;
    } else if (a.bounded && !b.bounded) {
        a = b;
    }
}

inline void AddReason(vector<string> &v, const string &r) {
    if (r.empty()) return;
    for (auto &x : v) if (x == r) return;
    v.push_back(r);
}

inline string DedicatedReason(bool worker) {
    return worker
        ? "dedicated worker argument/global stack (resizable or bytes value); "
          "capacity not statically proved"
        : "dedicated global stack (resizable or bytes value); capacity not statically proved";
}

struct Summary {
    int64_t dataStacks = 0, dedicated = 0, regions = 0;
    bool bounded = false;
    int64_t bound = 0;
    vector<string> reasons;
    vector<CodeGen::StackSlotInfo> stacks;
};

inline Summary MakeSummary(const vector<CodeGen::StackSlotInfo> &slots, int64_t dedicated,
                           bool worker) {
    Summary s;
    s.dataStacks = (int64_t)slots.size();
    s.dedicated = dedicated;
    s.regions = s.dataStacks + dedicated;
    s.stacks = slots;
    s.bounded = true;
    s.bound = 0;
    for (auto &st : slots) {
        if (st.bounded) {
            s.bound += st.bound;
        } else {
            s.bounded = false;
            AddReason(s.reasons, st.reason);
        }
    }
    if (dedicated > 0) {
        s.bounded = false;
        AddReason(s.reasons, DedicatedReason(worker));
    }
    if (!s.bounded) s.bound = 0;
    return s;
}

// The absolute indexed stacks a thread program reaches, as the union of the
// function slots the roots reach and the call offsets they hand on. Members of
// a recursive cycle share the cycle's base (calls into the cycle carry no
// stack in use, codegen_stacks.h).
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
            abs[(size_t)i].bounded = true;
            abs[(size_t)i].bound = 0;
            abs[(size_t)i].reason = "unused (no data stack use recorded)";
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

inline void WriteJsonSlot(string &s, int64_t index, const CodeGen::StackSlotInfo &st) {
    Append(s, "{\"index\":", index, ",\"classification\":\"",
           st.bounded ? "bounded" : "unknown", "\",\"boundBytes\":");
    if (st.bounded) Append(s, st.bound);
    else s += "null";
    s += ",\"reason\":";
    if (st.reason.empty()) s += "null";
    else JsonQuote(s, st.reason);
    s += "}";
}

}  // namespace memreport_detail

inline void CodeGen::MemoryReport(FILE *out, const StackConfig &cfg) {
    using namespace memreport_detail;
    auto mainstacks = ProgramStacks(MainRoots(), true);
    auto mainAbs = CollectAbsStacks(*this, [&] {
        vector<FnSpec *> roots = MainRoots();
        roots.push_back(nullptr);
        return roots;
    }(), mainstacks);
    auto mainS = MakeSummary(mainAbs, globalregions, false);
    auto workers = WorkerEntries();
    struct WorkerInfo { string name; FnSpec *sp; int64_t stacks; int64_t dedicated; Summary s; };
    vector<WorkerInfo> winfo;
    int64_t workerregions = 0;
    for (auto &[name, sp] : workers) {
        auto stacks = ProgramStacks({ sp });
        auto abs = CollectAbsStacks(*this, { sp }, stacks);
        auto s = MakeSummary(abs, thunkregions[sp], true);
        winfo.push_back({ name, sp, stacks, thunkregions[sp], s });
        workerregions = std::max(workerregions, stacks + thunkregions[sp]);
    }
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
            if (st.bounded) {
                fprintf(out, "  stack %lld: bounded, <= %s", (long long)i,
                        FmtSize((uint64_t)st.bound).c_str());
                if (!st.reason.empty()) fprintf(out, " (%s)", st.reason.c_str());
                fputc('\n', out);
            } else {
                fprintf(out, "  stack %lld: unknown/unbounded (not statically proved): %s\n",
                        (long long)i, st.reason.c_str());
            }
        }
        if (s.dedicated > 0)
            fprintf(out, "  dedicated stacks: %lld region(s): unknown/unbounded (not "
                         "statically proved): %s\n", (long long)s.dedicated,
                    DedicatedReason(worker).c_str());
        if (s.bounded)
            fprintf(out, "  classification: bounded, <= %s\n", FmtSize((uint64_t)s.bound).c_str());
        else {
            fprintf(out, "  classification: unknown/unbounded (not statically proved):");
            for (size_t i = 0; i < s.reasons.size(); i++)
                fprintf(out, "%s %s", i ? ";" : "", s.reasons[i].c_str());
            fputc('\n', out);
        }
    };
    printProg("Main program", mainS, false);
    for (auto &w : winfo) printProg(cat("Worker `", w.name, "`"), w.s, true);
    int64_t cap = 0;
    string capReason;
    if (!CapOf(*this, cfg, workers, workerregions, cap, capReason)) {
        fprintf(out, "Thread cap: none, %s\n", capReason.c_str());
    } else {
        auto mainregions = mainstacks + globalregions;
        fprintf(out, "Thread cap: %lld workers ((%llu - %lld) / %lld), what hardware_threads() "
                     "reports at most\n", (long long)cap, (unsigned long long)
                std::min<uint64_t>(totalRegions, (uint64_t)INT64_MAX),
                (long long)mainregions, (long long)workerregions);
    }
    // Overall classification: main plus every worker, with the worker cap
    // multiplying a bounded worker's bound only where the cap is finite.
    bool overall = mainS.bounded;
    int64_t overallBound = mainS.bounded ? mainS.bound : 0;
    vector<string> overallReasons;
    if (!mainS.bounded) for (auto &r : mainS.reasons) AddReason(overallReasons, r);
    for (auto &w : winfo) {
        if (!w.s.bounded) {
            overall = false;
            for (auto &r : w.s.reasons) AddReason(overallReasons, r);
        }
    }
    if (overall && !winfo.empty()) {
        if (workerregions == 0) {
            // Every worker holds no region: its bound is zero whatever the count.
        } else if (!capReason.empty()) {
            overall = false;
            AddReason(overallReasons, "worker count is not capped (" + capReason + ")");
        } else {
            int64_t maxW = 0;
            for (auto &w : winfo) maxW = std::max(maxW, w.s.bound);
            if (cap > 0 && maxW > 0 && cap > INT64_MAX / maxW) {
                overall = false;
                AddReason(overallReasons, "combined worker bound exceeds 64-bit range");
            } else if (mainS.bound > INT64_MAX - cap * maxW) {
                overall = false;
                AddReason(overallReasons, "combined worker bound exceeds 64-bit range");
            } else {
                overallBound = mainS.bound + cap * maxW;
            }
        }
    }
    if (!overall) overallBound = 0;
    if (overall)
        fprintf(out, "Total: bounded, <= %s\n", FmtSize((uint64_t)overallBound).c_str());
    else {
        fprintf(out, "Total: unknown/unbounded (not statically proved):");
        for (size_t i = 0; i < overallReasons.size(); i++)
            fprintf(out, "%s %s", i ? ";" : "", overallReasons[i].c_str());
        fputc('\n', out);
    }
    fprintf(out, "Note: \"unknown/unbounded\" means no finite static bound is proved, not that "
                 "the program will run out of memory or grow without bound.\n");
}

inline void CodeGen::MemoryJson(string &out, const StackConfig &cfg) {
    using namespace memreport_detail;
    auto mainstacks = ProgramStacks(MainRoots(), true);
    auto roots = MainRoots();
    roots.push_back(nullptr);
    auto mainS = MakeSummary(CollectAbsStacks(*this, roots, mainstacks), globalregions, false);
    auto workers = WorkerEntries();
    struct WorkerInfo { string name; int64_t stacks, dedicated; Summary s; };
    vector<WorkerInfo> winfo;
    int64_t workerregions = 0;
    for (auto &[name, sp] : workers) {
        auto stacks = ProgramStacks({ sp });
        auto s = MakeSummary(CollectAbsStacks(*this, { sp }, stacks), thunkregions[sp], true);
        winfo.push_back({ name, stacks, thunkregions[sp], s });
        workerregions = std::max(workerregions, stacks + thunkregions[sp]);
    }
    uint64_t per = cfg.reserve + cfg.gap;
    uint64_t totalRegions = per ? cfg.budget / per : 0;
    out += "{\n  \"version\": 1,\n  \"configuration\": {";
    Append(out, "\"stackReserveBytes\": ", cfg.reserve, ", \"guardGapBytes\": ", cfg.gap,
           ", \"budgetBytes\": ", cfg.budget, ", \"regionsInBudget\": ", totalRegions,
           ", \"maxStacks\": ", cfg.maxstacks, "},\n");
    auto writeProg = [&](const string &key, const Summary &s) {
        Append(out, "  \"", key, "\": {\"dataStacks\": ", s.dataStacks,
               ", \"dedicatedStacks\": ", s.dedicated, ", \"regions\": ", s.regions,
               ", \"classification\": \"", s.bounded ? "bounded" : "unknown",
               "\", \"boundBytes\": ");
        if (s.bounded) Append(out, s.bound);
        else out += "null";
        out += ", \"reasons\": [";
        for (size_t i = 0; i < s.reasons.size(); i++) {
            if (i) out += ", ";
            JsonQuote(out, s.reasons[i]);
        }
        out += "], \"stacks\": [";
        for (size_t i = 0; i < s.stacks.size(); i++) {
            if (i) out += ", ";
            WriteJsonSlot(out, (int64_t)i, s.stacks[i]);
        }
        out += "]}";
    };
    writeProg("main", mainS);
    out += ",\n  \"workers\": [";
    for (size_t i = 0; i < winfo.size(); i++) {
        if (i) out += ", ";
        out += "\n    {";
        Append(out, "\"name\": ");
        JsonQuote(out, winfo[i].name);
        Append(out, ", \"dataStacks\": ", winfo[i].stacks, ", \"dedicatedStacks\": ",
               winfo[i].dedicated, ", \"regions\": ", winfo[i].stacks + winfo[i].dedicated,
               ", \"classification\": \"",
               winfo[i].s.bounded ? "bounded" : "unknown", "\", \"boundBytes\": ");
        if (winfo[i].s.bounded) Append(out, winfo[i].s.bound);
        else out += "null";
        out += ", \"reasons\": [";
        for (size_t j = 0; j < winfo[i].s.reasons.size(); j++) {
            if (j) out += ", ";
            JsonQuote(out, winfo[i].s.reasons[j]);
        }
        out += "], \"stacks\": [";
        for (size_t j = 0; j < winfo[i].s.stacks.size(); j++) {
            if (j) out += ", ";
            WriteJsonSlot(out, (int64_t)j, winfo[i].s.stacks[j]);
        }
        out += "]}";
    }
    if (!winfo.empty()) out += "\n  ";
    out += "],\n  \"threadCap\": {";
    int64_t cap = 0;
    string capReason;
    if (CapOf(*this, cfg, workers, workerregions, cap, capReason)) {
        Append(out, "\"workers\": ", cap, ", \"bounded\": true, \"reason\": null");
    } else {
        out += "\"workers\": null, \"bounded\": false, \"reason\": ";
        JsonQuote(out, capReason);
    }
    out += "},\n  \"total\": {\"classification\": \"";
    bool overall = mainS.bounded;
    int64_t overallBound = mainS.bounded ? mainS.bound : 0;
    vector<string> overallReasons;
    if (!mainS.bounded) for (auto &r : mainS.reasons) AddReason(overallReasons, r);
    for (auto &w : winfo)
        if (!w.s.bounded) {
            overall = false;
            for (auto &r : w.s.reasons) AddReason(overallReasons, r);
        }
    if (overall && !winfo.empty()) {
        if (workerregions == 0) {
        } else if (!capReason.empty()) {
            overall = false;
            AddReason(overallReasons, "worker count is not capped (" + capReason + ")");
        } else {
            int64_t maxW = 0;
            for (auto &w : winfo) maxW = std::max(maxW, w.s.bound);
            if ((cap > 0 && maxW > 0 && cap > INT64_MAX / maxW) ||
                mainS.bound > INT64_MAX - cap * maxW) {
                overall = false;
                AddReason(overallReasons, "combined worker bound exceeds 64-bit range");
            } else {
                overallBound = mainS.bound + cap * maxW;
            }
        }
    }
    if (!overall) overallBound = 0;
    out += overall ? "bounded\", \"boundBytes\": " : "unknown\", \"boundBytes\": ";
    if (overall) Append(out, overallBound);
    else out += "null";
    out += ", \"reasons\": [";
    for (size_t i = 0; i < overallReasons.size(); i++) {
        if (i) out += ", ";
        JsonQuote(out, overallReasons[i]);
    }
    out += "]},\n  \"note\": ";
    JsonQuote(out, "unknown/unbounded means no finite static bound is proved, not a proof that "
                   "the program will run out of memory or grow without bound.");
    out += "\n}\n";
}

}  // namespace goose
