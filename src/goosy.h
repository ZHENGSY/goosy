// Goosy language extensions — compile-time-only helpers.
// Author: Simon Zheng.
//
// This header holds the constant evaluator, validator, and simple predicate
// analysis for scalar refinement types (`type Month = u8 where self >= 1 &&
// self <= 12;`). The predicate language is deliberately small: literals,
// `self`, unary + - ! ~, arithmetic, shifts, bitwise operators, comparisons
// and &&/||. Anything outside it is a compile-time error at the alias.
// Non-constant values are accepted (the refinement is a compile-time contract
// on constants, not a runtime check), so the evaluator returning false for a
// value simply means the predicate could not be decided for it.
#pragma once

namespace goose {

struct RVal {
    enum Kind { RK_INT, RK_FLT, RK_BOOL } kind = RK_INT;
    int64_t i = 0;
    double f = 0;
    bool b = false;
    bool uns = false;
};

inline string RValText(const RVal &v) {
    if (v.kind == RVal::RK_BOOL) return v.b ? "true" : "false";
    if (v.kind == RVal::RK_FLT) return cat(v.f);
    if (v.uns) return cat((uint64_t)v.i);
    return cat(v.i);
}

inline size_t GoosyEditDistance(string_view a, string_view b) {
    vector<size_t> prev(b.size() + 1), cur(b.size() + 1);
    for (size_t j = 0; j <= b.size(); j++) prev[j] = j;
    for (size_t i = 1; i <= a.size(); i++) {
        cur[0] = i;
        for (size_t j = 1; j <= b.size(); j++) {
            auto sub = prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
            cur[j] = std::min({ prev[j] + 1, cur[j - 1] + 1, sub });
        }
        prev.swap(cur);
    }
    return prev[b.size()];
}

inline string GoosyCapSuggestion(const Ast &ast, string_view written) {
    string best;
    size_t bestd = 3;
    for (auto c : ast.capdecls) {
        for (string_view cand : { c->name, c->qname }) {
            if (cand == written) continue;
            auto d = GoosyEditDistance(written, cand);
            if (d < bestd) {
                bestd = d;
                best = string(cand);
            }
        }
    }
    return best.empty() ? string() : cat("; did you mean ", best, "?");
}

// Whether n is a predicate the Goosy refinement evaluator understands.
// `why` receives a short reason when it is not.
inline bool GoosyValidateRefinement(const Node *n, string &why) {
    if (!n) {
        why = "missing predicate";
        return false;
    }
    if (Is<IntLit>(n) || Is<FltLit>(n) || Is<BoolLit>(n) || Is<SelfRef>(n)) return true;
    if (auto u = Is<Unary>(n)) {
        switch (u->op) {
            case T_PLUS: case T_MINUS: case T_NOT: case T_BITNOT:
                return GoosyValidateRefinement(u->child, why);
            default:
                why = "unsupported unary operator in refinement predicate";
                return false;
        }
    }
    if (auto b = Is<Binary>(n)) {
        switch (b->op) {
            case T_PLUS: case T_MINUS: case T_MUL: case T_DIV: case T_MOD:
            case T_SHL: case T_SHR: case T_BITAND: case T_BITOR: case T_XOR:
            case T_EQ: case T_NEQ: case T_LT: case T_LTEQ: case T_GT: case T_GTEQ:
            case T_ANDAND: case T_OROR:
                return GoosyValidateRefinement(b->left, why) &&
                       GoosyValidateRefinement(b->right, why);
            default:
                why = "unsupported binary operator in refinement predicate";
                return false;
        }
    }
    why = "refinement predicates support only `self`, literals, and arithmetic, "
          "bitwise, comparison, and logical operators";
    return false;
}

// Evaluates a predicate or constant expression. `self` is null for a fit-site
// expression: only literals, constant operators, and immutable constants whose
// values the checker knows can then be folded. False means the expression
// could not be folded (not that it is false).
inline bool GoosyEvalValue(const Node *n, const RVal *self, RVal &out) {
    if (!n) return false;
    if (auto il = Is<IntLit>(n)) {
        out = {};
        out.kind = RVal::RK_INT;
        out.i = il->val;
        out.uns = il->uns;
        return true;
    }
    if (auto fl = Is<FltLit>(n)) {
        out = {};
        out.kind = RVal::RK_FLT;
        out.f = fl->val;
        return true;
    }
    if (auto bl = Is<BoolLit>(n)) {
        out = {};
        out.kind = RVal::RK_BOOL;
        out.b = bl->val;
        return true;
    }
    if (Is<SelfRef>(n)) {
        if (!self) return false;
        out = *self;
        return true;
    }
    if (auto id = Is<Ident>(n)) {
        if (!self) {
            auto vd = id->vdef;
            if (!vd || vd->isvar || !vd->constknown || vd->constnot) return false;
            // A writable reference to the binding or to a constant it read
            // could change the value, so do not treat it as fixed.
            for (auto d = vd; d; d = d->constfrom)
                if (d->refwrite) return false;
            out = {};
            if (vd->constflt) {
                out.kind = RVal::RK_FLT;
                out.f = vd->constfval;
                return true;
            }
            out.kind = RVal::RK_INT;
            out.i = vd->constval;
            out.uns = vd->constuns;
            return true;
        }
        return false;
    }
    if (auto u = Is<Unary>(n)) {
        RVal c;
        if (!GoosyEvalValue(u->child, self, c)) return false;
        out = c;
        if (u->op == T_PLUS) {
            if (c.kind == RVal::RK_INT || c.kind == RVal::RK_FLT) return true;
            return false;
        }
        if (u->op == T_MINUS) {
            if (c.kind == RVal::RK_INT) {
                out.i = (int64_t)(0 - (uint64_t)c.i);
                return true;
            }
            if (c.kind == RVal::RK_FLT) {
                out.f = -c.f;
                return true;
            }
            return false;
        }
        if (u->op == T_NOT) {
            if (c.kind != RVal::RK_BOOL) return false;
            out.b = !c.b;
            return true;
        }
        if (u->op == T_BITNOT) {
            if (c.kind != RVal::RK_INT) return false;
            out.i = ~c.i;
            return true;
        }
        return false;
    }
    if (auto b = Is<Binary>(n)) {
        RVal l, r;
        // Short-circuit logical operators keep the right side optional.
        if (b->op == T_ANDAND || b->op == T_OROR) {
            if (!GoosyEvalValue(b->left, self, l) || l.kind != RVal::RK_BOOL) return false;
            if (b->op == T_ANDAND && !l.b) {
                out = {};
                out.kind = RVal::RK_BOOL;
                out.b = false;
                return true;
            }
            if (b->op == T_OROR && l.b) {
                out = {};
                out.kind = RVal::RK_BOOL;
                out.b = true;
                return true;
            }
            if (!GoosyEvalValue(b->right, self, r) || r.kind != RVal::RK_BOOL) return false;
            out = {};
            out.kind = RVal::RK_BOOL;
            out.b = r.b;
            return true;
        }
        if (!GoosyEvalValue(b->left, self, l) ||
            !GoosyEvalValue(b->right, self, r))
            return false;
        if (l.kind == RVal::RK_INT && r.kind == RVal::RK_INT) {
            bool uns = l.uns || r.uns;
            uint64_t lu = (uint64_t)l.i, ru = (uint64_t)r.i;
            auto cmp = [&](uint64_t a, uint64_t b) {
                if (uns) return a < b;
                return (int64_t)a < (int64_t)b;
            };
            out = {};
            out.kind = RVal::RK_BOOL;
            switch (b->op) {
                case T_EQ:  out.b = lu == ru; return true;
                case T_NEQ: out.b = lu != ru; return true;
                case T_LT:  out.b = cmp(lu, ru); return true;
                case T_LTEQ:out.b = uns ? lu <= ru : (int64_t)lu <= (int64_t)ru; return true;
                case T_GT:  out.b = cmp(ru, lu); return true;
                case T_GTEQ:out.b = uns ? lu >= ru : (int64_t)lu >= (int64_t)ru; return true;
                default: break;
            }
            out.kind = RVal::RK_INT;
            out.uns = uns;
            switch (b->op) {
                case T_PLUS:  out.i = (int64_t)(lu + ru); return true;
                case T_MINUS: out.i = (int64_t)(lu - ru); return true;
                case T_MUL:   out.i = (int64_t)(lu * ru); return true;
                case T_DIV:
                    if (!ru) return false;
                    out.i = uns ? (int64_t)(lu / ru) : l.i / r.i;
                    return true;
                case T_MOD:
                    if (!ru) return false;
                    out.i = uns ? (int64_t)(lu % ru) : l.i % r.i;
                    return true;
                case T_SHL:
                    out.i = (int64_t)(lu << (ru & 63));
                    return true;
                case T_SHR:
                    out.i = uns ? (int64_t)(lu >> (ru & 63)) : (l.i >> (ru & 63));
                    return true;
                case T_BITAND: out.i = (int64_t)(lu & ru); return true;
                case T_BITOR:  out.i = (int64_t)(lu | ru); return true;
                case T_XOR:    out.i = (int64_t)(lu ^ ru); return true;
                default: return false;
            }
        }
        if ((l.kind == RVal::RK_FLT || l.kind == RVal::RK_INT) &&
            (r.kind == RVal::RK_FLT || r.kind == RVal::RK_INT)) {
            double lf = l.kind == RVal::RK_FLT ? l.f : (double)l.i;
            double rf = r.kind == RVal::RK_FLT ? r.f : (double)r.i;
            out = {};
            out.kind = RVal::RK_FLT;
            switch (b->op) {
                case T_EQ:   out.kind = RVal::RK_BOOL; out.b = lf == rf; return true;
                case T_NEQ:  out.kind = RVal::RK_BOOL; out.b = lf != rf; return true;
                case T_LT:   out.kind = RVal::RK_BOOL; out.b = lf <  rf; return true;
                case T_LTEQ: out.kind = RVal::RK_BOOL; out.b = lf <= rf; return true;
                case T_GT:   out.kind = RVal::RK_BOOL; out.b = lf >  rf; return true;
                case T_GTEQ: out.kind = RVal::RK_BOOL; out.b = lf >= rf; return true;
                case T_PLUS: out.f = lf + rf; return true;
                case T_MINUS:out.f = lf - rf; return true;
                case T_MUL:  out.f = lf * rf; return true;
                case T_DIV:
                    if (rf == 0) return false;
                    out.f = lf / rf;
                    return true;
                default: return false;
            }
        }
        if (l.kind == RVal::RK_BOOL && r.kind == RVal::RK_BOOL) {
            out = {};
            out.kind = RVal::RK_BOOL;
            if (b->op == T_EQ)  { out.b = l.b == r.b; return true; }
            if (b->op == T_NEQ) { out.b = l.b != r.b; return true; }
            return false;
        }
        return false;
    }
    return false;
}

// Evaluates a refinement predicate with `self` bound to self. False means the
// expression could not be folded (not that the predicate failed).
inline bool GoosyEvalRefinement(const Node *n, const RVal &self, RVal &out) {
    return GoosyEvalValue(n, &self, out);
}

// A conservative range analysis for simple scalar predicates. `complete` is
// true only when every conjunct was understood as a range constraint on
// `self`; unsupported predicates therefore never produce false positives.
struct RefineBounds {
    bool is_flt = false;
    bool is_bool = false;
    bool complete = true;
    bool haslo = false, hashi = false;
    bool lo_open = false, hi_open = false;
    int64_t ilo = 0, ihi = 0;
    double flo = 0, fhi = 0;
};

inline RefineBounds GoosyBaseBounds(const TypeExpr *t) {
    RefineBounds b;
    if (!t) {
        b.complete = false;
        return b;
    }
    if (t->kind == TY_BOOL) {
        b.is_bool = true;
        return b;
    }
    if (t->kind == TY_FLT) {
        b.is_flt = true;
        return b;
    }
    if (t->kind == TY_INT) {
        auto [lo, hi] = IntRange(t->intstorage);
        b.haslo = b.hashi = true;
        b.ilo = lo;
        b.ihi = hi;
        return b;
    }
    b.complete = false;
    return b;
}

inline bool GoosyBoundsEmpty(const RefineBounds &b) {
    if (b.is_flt) {
        if (!b.haslo || !b.hashi) return false;
        if (b.flo > b.fhi) return true;
        return b.flo == b.fhi && (b.lo_open || b.hi_open);
    }
    if (b.haslo && b.hashi) {
        if (b.ilo > b.ihi) return true;
        return b.ilo == b.ihi && (b.lo_open || b.hi_open);
    }
    return false;
}

inline bool GoosyBoundsSame(const RefineBounds &a, const RefineBounds &b) {
    if (a.is_flt != b.is_flt || a.is_bool != b.is_bool || a.complete != b.complete)
        return false;
    if (a.haslo != b.haslo || a.hashi != b.hashi ||
        a.lo_open != b.lo_open || a.hi_open != b.hi_open)
        return false;
    if (a.haslo && (a.is_flt ? a.flo != b.flo : a.ilo != b.ilo)) return false;
    if (a.hashi && (a.is_flt ? a.fhi != b.fhi : a.ihi != b.ihi)) return false;
    return true;
}

inline void GoosyLowerInt(RefineBounds &b, int64_t v, bool open) {
    if (!b.haslo || v > b.ilo || (v == b.ilo && open)) {
        b.haslo = true;
        b.ilo = v;
        b.lo_open = open;
    }
}

inline void GoosyUpperInt(RefineBounds &b, int64_t v, bool open) {
    if (!b.hashi || v < b.ihi || (v == b.ihi && open)) {
        b.hashi = true;
        b.ihi = v;
        b.hi_open = open;
    }
}

inline void GoosyLowerFlt(RefineBounds &b, double v, bool open) {
    if (!b.haslo || v > b.flo || (v == b.flo && open)) {
        b.haslo = true;
        b.flo = v;
        b.lo_open = open;
    }
}

inline void GoosyUpperFlt(RefineBounds &b, double v, bool open) {
    if (!b.hashi || v < b.fhi || (v == b.fhi && open)) {
        b.hashi = true;
        b.fhi = v;
        b.hi_open = open;
    }
}

inline TType GoosySwapCmp(TType op) {
    switch (op) {
        case T_LT: return T_GT;
        case T_LTEQ: return T_GTEQ;
        case T_GT: return T_LT;
        case T_GTEQ: return T_LTEQ;
        default: return op;
    }
}

inline void GoosyApplyCmp(RefineBounds &b, TType op, const RVal &c) {
    if (op == T_NEQ) {
        b.complete = false;
        return;
    }
    if (b.is_flt) {
        double v;
        if (c.kind == RVal::RK_FLT) v = c.f;
        else if (c.kind == RVal::RK_INT && !c.uns) v = (double)c.i;
        else {
            b.complete = false;
            return;
        }
        switch (op) {
            case T_EQ: GoosyLowerFlt(b, v, false); GoosyUpperFlt(b, v, false); return;
            case T_GT: GoosyLowerFlt(b, v, true); return;
            case T_GTEQ: GoosyLowerFlt(b, v, false); return;
            case T_LT: GoosyUpperFlt(b, v, true); return;
            case T_LTEQ: GoosyUpperFlt(b, v, false); return;
            default: b.complete = false; return;
        }
    }
    if (c.kind != RVal::RK_INT || c.uns) {
        b.complete = false;
        return;
    }
    switch (op) {
        case T_EQ: GoosyLowerInt(b, c.i, false); GoosyUpperInt(b, c.i, false); return;
        case T_GT: GoosyLowerInt(b, c.i, true); return;
        case T_GTEQ: GoosyLowerInt(b, c.i, false); return;
        case T_LT: GoosyUpperInt(b, c.i, true); return;
        case T_LTEQ: GoosyUpperInt(b, c.i, false); return;
        default: b.complete = false; return;
    }
}

// Intersects b with the constraints of a predicate. Only a conjunction of
// comparisons of `self` against a constant is understood; anything else marks
// the analysis incomplete without changing b.
inline void GoosyPredicateBounds(const Node *n, RefineBounds &b) {
    if (!n) {
        b.complete = false;
        return;
    }
    if (auto bin = Is<Binary>(n)) {
        if (bin->op == T_ANDAND) {
            GoosyPredicateBounds(bin->left, b);
            GoosyPredicateBounds(bin->right, b);
            return;
        }
        switch (bin->op) {
            case T_EQ: case T_NEQ: case T_LT: case T_LTEQ: case T_GT: case T_GTEQ: {
                if (Is<SelfRef>(bin->left)) {
                    RVal c;
                    if (GoosyEvalValue(bin->right, nullptr, c)) {
                        GoosyApplyCmp(b, bin->op, c);
                        return;
                    }
                } else if (Is<SelfRef>(bin->right)) {
                    RVal c;
                    if (GoosyEvalValue(bin->left, nullptr, c)) {
                        GoosyApplyCmp(b, GoosySwapCmp(bin->op), c);
                        return;
                    }
                }
                break;
            }
            default: break;
        }
    }
    b.complete = false;
}

}  // namespace goose
