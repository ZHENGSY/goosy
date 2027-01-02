#ifdef NDEBUG
#undef NDEBUG
#endif
// Unit tests for the static memory report's pure summary/total helpers
// (memreport_detail::MakeSummary, TotalOf, AddChecked) in codegen_stacks.h.
#include "../src/includes.h"
#include "../src/utils.h"
#include "../src/small_vector.h"
#include "../src/flat_map.h"
#include "../src/lexer.h"
#include "../src/ast.h"
#include "../src/goosy.h"
#include "../src/dump.h"
#include "../src/builtins.h"
#include "../src/clone.h"
#include "../src/parser.h"
#include "../src/resolve.h"
#include "../src/gfx.h"
#include "../src/typecheck.h"
#include "../src/typecheck_types.h"
#include "../src/typecheck_exprs.h"
#include "../src/typecheck_expansion.h"
#include "../src/typecheck_flow.h"
#include "../src/typecheck_fill.h"
#include "../src/typecheck_linear.h"
#include "../src/typecheck_coro.h"
#include "../src/typecheck_calls.h"
#include "../src/typecheck_builtins.h"
#include "../src/typecheck_nodes.h"
#include "../src/optimize.h"
#include "../src/optimize_basecase.h"
#include "../src/optimize_tre.h"
#include "../src/optimize_loops.h"
#include "../src/optimize_reassoc.h"
#include "../src/bce.h"
#include "../src/loopdep.h"
#include "../src/codegen_deadloops.h"
#include "../src/codegen.h"
#include "../src/codegen_types.h"
#include "../src/codegen_frames.h"
#include "../src/codegen_values.h"
#include "../src/codegen_construct.h"
#include "../src/codegen_stmts.h"
#include "../src/codegen_calls.h"
#include "../src/codegen_builtins.h"
#include "../src/codegen_render.h"
#include "../src/codegen_emit.h"
#include "../src/json.h"
#include "../src/codegen_stacks.h"
using namespace goose;
using StackSlotInfo = CodeGen::StackSlotInfo;
using memreport_detail::Summary;
using memreport_detail::Overall;
using memreport_detail::AddChecked;
using memreport_detail::MakeSummary;
using memreport_detail::TotalOf;
using memreport_detail::AddContributor;
using memreport_detail::MergeSlotInfo;
using SlotContributor = CodeGen::SlotContributor;

static StackSlotInfo BoundedSlot(int64_t b) {
    StackSlotInfo s;
    s.cls = MemClass::Bounded;
    s.bound = b;
    return s;
}

static StackSlotInfo UnbSlot(MemClass c, const string &why) {
    StackSlotInfo s;
    s.cls = c;
    s.reason = why;
    return s;
}

static bool HasReason(const vector<string> &v, const string &sub) {
    for (auto &r : v)
        if (r.find(sub) != string::npos) return true;
    return false;
}

int main() {
    // Checked addition rejects negative inputs and int64 overflow without UB.
    int64_t out = 0;
    assert(AddChecked(0, 0, out) && out == 0);
    assert(AddChecked(INT64_MAX - 10, 10, out) && out == INT64_MAX);
    assert(!AddChecked(INT64_MAX - 10, 11, out));
    assert(!AddChecked(-1, 5, out));
    assert(!AddChecked(5, -1, out));

    // Bounded slots and bounded dedicated slots sum exactly; regions = data + dedicated.
    {
        vector<StackSlotInfo> slots = { BoundedSlot(4096), BoundedSlot(8192), BoundedSlot(16384) };
        vector<StackSlotInfo> ded = { BoundedSlot(1024) };
        auto s = MakeSummary(slots, ded);
        assert(s.cls == MemClass::Bounded && s.bound == 4096 + 8192 + 16384 + 1024);
        assert(s.dataStacks == 3 && s.dedicated == 1 && s.regions == 4 && !s.overflow);
        assert(s.dedicatedInfo.cls == MemClass::Bounded && s.dedicatedInfo.bound == 1024);
        assert(s.dedSlots.size() == 1 && s.stacks.size() == 3);
    }

    // Empty program: bounded 0, dedicated bounded 0.
    {
        auto s = MakeSummary({}, {});
        assert(s.cls == MemClass::Bounded && s.bound == 0 && s.regions == 0);
        assert(s.dedicatedInfo.cls == MemClass::Bounded && s.dedicatedInfo.bound == 0);
    }

    // Classification lattice: unknown < bounded? No: unknown and unbounded dominate bounded;
    // unbounded dominates unknown; reasons accumulate from all non-bounded contributors, deduped.
    {
        vector<StackSlotInfo> slots = { BoundedSlot(4096),
                                        UnbSlot(MemClass::Unknown, "runtime capacity cap"),
                                        UnbSlot(MemClass::Unbounded, "growable buffer"),
                                        UnbSlot(MemClass::Unknown, "runtime capacity cap") };
        auto s = MakeSummary(slots, { UnbSlot(MemClass::Unknown, "dedicated runtime cap") });
        assert(s.cls == MemClass::Unbounded && s.bound == 0);
        assert(s.reasons.size() == 3);
        assert(HasReason(s.reasons, "runtime capacity cap"));
        assert(HasReason(s.reasons, "growable buffer"));
        assert(HasReason(s.reasons, "dedicated runtime cap"));
        assert(s.dedicatedInfo.cls == MemClass::Unknown);
        assert(s.dedicatedInfo.bound == 0);

        vector<StackSlotInfo> uonly = { BoundedSlot(1), UnbSlot(MemClass::Unknown, "runtime cap") };
        auto su = MakeSummary(uonly, {});
        assert(su.cls == MemClass::Unknown && su.bound == 0);
    }

    // 64-bit overflow downgrades to Unknown (never Bounded with a wrapped bound), bound = 0.
    {
        vector<StackSlotInfo> slots = { BoundedSlot(INT64_MAX - 5), BoundedSlot(10) };
        auto s = MakeSummary(slots, {});
        assert(s.overflow && s.cls == MemClass::Unknown && s.bound == 0);
        assert(HasReason(s.reasons, "stack bound sum exceeds 64-bit range"));

        // Slots sum fits, but slots + dedicated sum overflows.
        vector<StackSlotInfo> okSlots = { BoundedSlot(INT64_MAX - 10) };
        vector<StackSlotInfo> bigDed = { BoundedSlot(20) };
        auto s2 = MakeSummary(okSlots, bigDed);
        assert(s2.overflow && s2.cls == MemClass::Unknown && s2.bound == 0);

        // Dedicated sum itself overflows -> dedicatedInfo Unknown + overall Unknown.
        vector<StackSlotInfo> bigD2 = { BoundedSlot(INT64_MAX - 10), BoundedSlot(20) };
        auto s3 = MakeSummary({ BoundedSlot(64) }, bigD2);
        assert(s3.dedicatedInfo.cls == MemClass::Unknown && s3.dedicatedInfo.bound == 0);
        assert(s3.cls == MemClass::Unknown && s3.bound == 0);
        assert(HasReason(s3.reasons, "dedicated stack bound sum exceeds 64-bit range"));
    }

    // TotalOf: main-only bound applies without a concurrency contract.
    {
        auto mainS = MakeSummary({ BoundedSlot(1000) }, {});
        for (int64_t mc : { int64_t(-1), int64_t(0), int64_t(8) }) {
            auto t = TotalOf(mainS, {}, 0, mc);
            assert(t.cls == MemClass::Bounded && t.bound == 1000 && t.reasons.empty());
        }

        // Workers holding regions without an explicit concurrency bound -> Unknown total.
        auto w0 = MakeSummary({ BoundedSlot(500) }, {});
        auto w1 = MakeSummary({ BoundedSlot(1200) }, {});
        vector<Summary *> ws = { &w0, &w1 };
        for (int64_t mc : { int64_t(-1), int64_t(0) }) {
            auto t = TotalOf(mainS, ws, 3, mc);
            assert(t.cls == MemClass::Unknown && t.bound == 0);
            assert(HasReason(t.reasons, "concurrent worker count is not bounded"));
            assert(HasReason(t.reasons, "GS_STACK_BUDGET caps hardware_threads() only"));
        }

        // With a contract N, total = main + N * max(single-instance worker bounds) (not sum of types).
        auto t8 = TotalOf(mainS, ws, 3, 4);
        assert(t8.cls == MemClass::Bounded && t8.bound == 1000 + 4 * 1200);

        // Workers declared but holding zero regions: main's bound suffices even without N.
        auto t0r = TotalOf(mainS, ws, 0, -1);
        assert(t0r.cls == MemClass::Bounded && t0r.bound == 1000);
        auto tNoneW = TotalOf(mainS, {}, 5, 4);
        assert(tNoneW.cls == MemClass::Bounded && tNoneW.bound == 1000);
    }

    // TotalOf: worker arithmetic overflow and non-bounded worker propagation.
    {
        auto mainBig = MakeSummary({ BoundedSlot(INT64_MAX - 100) }, {});
        auto wBig = MakeSummary({ BoundedSlot(200) }, {});
        auto tAdd = TotalOf(mainBig, { &wBig }, 1, 1);
        assert(tAdd.cls == MemClass::Unknown && tAdd.bound == 0);
        assert(HasReason(tAdd.reasons, "combined worker bound exceeds 64-bit range"));

        auto main1k = MakeSummary({ BoundedSlot(1000) }, {});
        auto wHuge = MakeSummary({ BoundedSlot(INT64_MAX / 2 + 1) }, {});
        auto tMul = TotalOf(main1k, { &wHuge }, 1, 3);
        assert(tMul.cls == MemClass::Unknown && tMul.bound == 0);
        assert(HasReason(tMul.reasons, "combined worker bound exceeds 64-bit range"));

        auto wU = MakeSummary({ UnbSlot(MemClass::Unknown, "worker arg runtime cap") }, {});
        auto wB = MakeSummary({ BoundedSlot(500) }, {});
        auto tWu = TotalOf(main1k, { &wU, &wB }, 2, 8);
        assert(tWu.cls == MemClass::Unknown && tWu.bound == 0);
        assert(HasReason(tWu.reasons, "worker arg runtime cap"));

        auto wG = MakeSummary({ UnbSlot(MemClass::Unbounded, "worker growable arg") }, {});
        auto tWg = TotalOf(main1k, { &wU, &wG }, 2, 8);
        assert(tWg.cls == MemClass::Unbounded && tWg.bound == 0);
        assert(HasReason(tWg.reasons, "worker arg runtime cap"));
        assert(HasReason(tWg.reasons, "worker growable arg"));

        // Non-bounded main also wins over bounded workers even with an N contract.
        auto mUnk = MakeSummary({ UnbSlot(MemClass::Unknown, "spawn packet bytes temporary") }, {});
        auto w1k = MakeSummary({ BoundedSlot(8192) }, {});
        auto tM = TotalOf(mUnk, { &w1k }, 1, 16);
        assert(tM.cls == MemClass::Unknown && tM.bound == 0);
        assert(HasReason(tM.reasons, "spawn packet bytes temporary"));
    }

    // Contributors: identical (function, line, class, bound, reason) entries
    // collapse, distinct lines stay separate, and the list is capped at 32
    // with the truncation flag set instead of growing without bound.
    {
        StackSlotInfo s = BoundedSlot(1024);
        SlotContributor c;
        c.fn = "pkg.f";
        c.line = 7;
        c.cls = MemClass::Bounded;
        c.bound = 1024;
        AddContributor(s, c);
        AddContributor(s, c);
        assert(s.contributors.size() == 1 && !s.contributorsTruncated);
        c.line = 8;
        AddContributor(s, c);
        assert(s.contributors.size() == 2 && s.contributors[0].line == 7 &&
               s.contributors[1].line == 8);
        // Same function and line but a different bound is a distinct contributor.
        c.bound = 2048;
        AddContributor(s, c);
        assert(s.contributors.size() == 3);
        for (int i = 0; i < 40; i++) {
            c.line = 100 + i;
            c.bound = 1024;
            AddContributor(s, c);
        }
        assert(s.contributors.size() == 32 && s.contributorsTruncated);
        assert(s.contributors.back().line == 100 + 28);
    }

    // MergeSlotInfo unions contributors, keeps the first non-empty kind/owner,
    // keeps the maximum bounded bound, and accumulates non-bounded reasons.
    {
        StackSlotInfo a = BoundedSlot(1024);
        a.kind = "indexed";
        a.owner = "main";
        SlotContributor ca;
        ca.fn = "a"; ca.line = 1; ca.cls = MemClass::Bounded; ca.bound = 1024;
        a.contributors.push_back(ca);
        StackSlotInfo b = BoundedSlot(2048);
        b.kind = "other";
        b.owner = "other";
        SlotContributor cb;
        cb.fn = "b"; cb.line = 2; cb.cls = MemClass::Bounded; cb.bound = 2048;
        b.contributors.push_back(cb);
        bool seen = true;
        MergeSlotInfo(a, b, seen);
        assert(a.cls == MemClass::Bounded && a.bound == 2048);
        assert(a.kind == "indexed" && a.owner == "main");
        assert(a.contributors.size() == 2 && a.contributors[1].fn == "b");

        StackSlotInfo c = UnbSlot(MemClass::Unknown, "runtime capacity cap");
        SlotContributor cc;
        cc.fn = "c"; cc.line = 9; cc.cls = MemClass::Unknown; cc.reason = "runtime capacity cap";
        c.contributors.push_back(cc);
        StackSlotInfo d = BoundedSlot(4096);
        SlotContributor cd;
        cd.fn = "d"; cd.line = 10; cd.cls = MemClass::Bounded; cd.bound = 4096;
        d.contributors.push_back(cd);
        bool seen2 = true;
        MergeSlotInfo(c, d, seen2);
        assert(c.cls == MemClass::Unknown && c.bound == 0);
        assert(c.kind.empty() && c.owner.empty());
        assert(c.contributors.size() == 2 && c.contributors[1].fn == "d");
        assert(c.contributors[1].bound == 4096);
        // Merging into an empty kind/owner takes the incoming non-empty value.
        StackSlotInfo e = BoundedSlot(64);
        StackSlotInfo f = BoundedSlot(64);
        f.kind = "indexed";
        f.owner = "worker";
        bool seen3 = true;
        MergeSlotInfo(e, f, seen3);
        assert(e.kind == "indexed" && e.owner == "worker");
    }

    std::printf("compiler memreport ok\n");
    return 0;
}
