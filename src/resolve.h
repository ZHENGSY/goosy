// Goose compiler — post-parse type name resolution, possible only once every
// file is in (top-level declarations are order-independent). Every parse-time
// TY_UNRESOLVED is rewritten in place: struct and enum names become TY_STRUCT /
// TY_ENUM, alias uses are substituted with the aliased type, and anything else
// becomes TY_GENERIC — a generic type parameter, or an unknown name, which
// typecheck decides since it knows scopes. A qualified name (`ns::Name`) can
// only be a declaration, so an unknown one is an error here, as is a name in
// a struct's, an enum's or an alias's declaration that is not one of its type
// parameters. After this pass no TY_UNRESOLVED remains and aliases do not
// exist as types.
//
// An error here is reported (Ast::Report) and the pass goes on: the name is
// given a type that keeps the analysis going. An unknown one, or one this
// pass cannot make a type of, stands for a struct with no fields that names
// nothing (SStruct::unknown, Ast::unknowntypes), which the checker takes for
// a consequence of the error wherever it meets a value of it.
#pragma once
#include "expansion_bind.h"

namespace goose {

// Goosy: resolve capability declarations, `uses` / `provide` clauses and
// refinement aliases once every declaration is in. Called from ResolveTypeNames.
inline void ResolveGoosyDecls(Ast &ast, vector<Diagnostic> &errors) {
    auto ReportAt = [&](Line l, const string &msg) {
        Diagnostic d;
        d.where = LocOf(l);
        d.message = msg;
        errors.push_back(std::move(d));
    };
    // Refinements are restricted to scalar types (integers, floats, bool),
    // and their predicates to the small compile-time expression language in
    // goosy.h. Validate before linking aliases so an invalid base predicate
    // is not carried by aliases built on it.
    vector<SAlias *> refined;
    for (auto a : ast.aliases) {
        if (!a->where) continue;
        bool valid = true;
        auto t = a->type;
        if (!(t->kind == TY_INT || t->kind == TY_FLT || t->kind == TY_BOOL)) {
            ReportAt(a->line, cat("refinement type ", a->name,
                                  " must be based on a scalar type (integer, float, or bool)"));
            valid = false;
        } else {
            string why;
            if (!GoosyValidateRefinement(a->where, why)) {
                ReportAt(a->line, cat("refinement type ", a->name, ": ", why));
                valid = false;
            }
        }
        if (!valid) {
            for (auto u : ast.alltypes)
                if (u->refine == a) u->refine = nullptr;
            a->where = nullptr;
            a->refinebase = nullptr;
            continue;
        }
        refined.push_back(a);
    }
    // Link each refinement over a refinement base it was declared on
    // (`type Small = Month where ...`), so both predicates must hold.
    for (auto a : refined) {
        auto base = a->type->refine;
        if (base == a) base = nullptr;
        a->refinebase = base;
        a->type->refine = a;
    }
    // Conservative diagnostics for clearly impossible or redundant predicates.
    // Only conjunctions of comparisons of `self` with a constant are analyzed;
    // unsupported predicates stay quiet instead of risking a false warning.
    for (auto a : refined) {
        if (!a->where) continue;
        if (a->type->kind == TY_BOOL) {
            auto evalChain = [&](SAlias *start, bool &t_ok, bool &f_ok, bool &known) {
                t_ok = f_ok = true;
                known = true;
                for (auto cur = start; cur; cur = cur->refinebase) {
                    if (!cur->where) continue;
                    for (int v = 0; v < 2; v++) {
                        RVal self;
                        self.kind = RVal::RK_BOOL;
                        self.b = v == 1;
                        RVal out;
                        if (!GoosyEvalRefinement(cur->where, self, out) ||
                            out.kind != RVal::RK_BOOL) {
                            known = false;
                            return;
                        }
                        if (!out.b) (v == 1 ? t_ok : f_ok) = false;
                    }
                }
            };
            bool base_t, base_f, base_known, all_t, all_f, all_known;
            evalChain(a->refinebase, base_t, base_f, base_known);
            evalChain(a, all_t, all_f, all_known);
            if (!base_known || !all_known) continue;
            if (!all_t && !all_f) {
                ReportAt(a->line, cat("refinement type ", a->qname,
                                      " has an unsatisfiable predicate (no boolean value satisfies it)"));
            } else if (base_t == all_t && base_f == all_f) {
                if (a->refinebase)
                    ast.Warn(LocOf(a->line), cat("refinement type ", a->qname,
                                                 " predicate does not narrow base refinement type ",
                                                 a->refinebase->qname));
                else if (all_t && all_f)
                    ast.Warn(LocOf(a->line), cat("refinement type ", a->qname,
                                                 " predicate accepts every value of bool"));
            }
            continue;
        }
        auto full_base = GoosyBaseBounds(a->type);
        if (!full_base.complete) continue;
        vector<SAlias *> chain;
        for (auto cur = a; cur; cur = cur->refinebase) chain.push_back(cur);
        RefineBounds base_bounds = full_base;
        for (size_t i = chain.size(); i-- > 0;) {
            auto cur = chain[i];
            if (cur == a) break;
            GoosyPredicateBounds(cur->where, base_bounds);
        }
        RefineBounds bounds = base_bounds;
        GoosyPredicateBounds(a->where, bounds);
        if (GoosyBoundsEmpty(bounds)) {
            ReportAt(a->line, cat("refinement type ", a->qname,
                                  " has an unsatisfiable predicate for its base scalar type"));
            continue;
        }
        if (base_bounds.complete && bounds.complete &&
            GoosyBoundsSame(base_bounds, bounds)) {
            if (a->refinebase)
                ast.Warn(LocOf(a->line), cat("refinement type ", a->qname,
                                             " predicate does not narrow base refinement type ",
                                             a->refinebase->qname));
            else if (GoosyBoundsSame(full_base, bounds))
                ast.Warn(LocOf(a->line), cat("refinement type ", a->qname,
                                             " predicate accepts every value of its base scalar type"));
        }
    }
    // Resolve named capability bundles (`cap Io = { Clock, Fs };`) before expanding
    // them in function uses/provide clauses.
    map<string_view, SCap *> cap_by_qname;
    for (auto c : ast.capdecls) cap_by_qname[c->qname] = c;
    map<SCap *, int> capstate;
    function<bool(SCap *)> resolveCap = [&](SCap *c) -> bool {
        auto &st = capstate[c];
        if (st == 2) return true;
        if (st == 1) {
            ReportAt(c->line, cat("capability bundle ", c->qname, " contains a cycle"));
            st = 2;
            return false;
        }
        st = 1;
        bool ok = true;
        vector<CapUse> kept;
        set<string_view> seen;
        for (auto &m : c->members) {
            auto target = ast.LookupCap(m.name, c->ns);
            if (!target) {
                ReportAt(m.line, cat("unknown capability in capability bundle ", c->qname, ": ",
                                     m.name, GoosyCapSuggestion(ast, m.name)));
                ok = false;
                continue;
            }
            if (!resolveCap(target)) {
                ok = false;
                continue;
            }
            // Bundles normalize to a flat, duplicate-free capability set;
            // nested bundles are expanded in place.
            if (target->is_bundle) {
                for (auto &mm : target->members)
                    if (seen.insert(mm.name).second)
                        kept.push_back({ mm.name, m.line, false });
            } else if (seen.insert(target->qname).second) {
                kept.push_back({ target->qname, m.line, false });
            }
        }
        c->members = std::move(kept);
        st = 2;
        return ok;
    };
    for (auto c : ast.capdecls)
        if (c->is_bundle) resolveCap(c);

    auto TypeText = [](TypeExpr *t) {
        string s;
        if (t) {
            t->Dump(s);
            // Refinement aliases are part of an interface contract. Comparing
            // only the base scalar would let an unrefined implementation
            // silently weaken a capability operation's precondition or
            // postcondition.
            if (auto al = t->refine; al) Append(s, " where ", al->qname);
        }
        return s;
    };
    auto SigMatches = [&](SFunction *op, SFunction *impl) {
        if (op->params.size() != impl->params.size()) return false;
        if (op->has_rets != impl->has_rets || op->rets.size() != impl->rets.size()) return false;
        if (!op->generics.empty() || !impl->generics.empty()) return true;
        for (size_t i = 0; i < op->params.size(); i++)
            if (op->params[i].type && impl->params[i].type &&
                TypeText(op->params[i].type) != TypeText(impl->params[i].type))
                return false;
        for (size_t i = 0; i < op->rets.size(); i++)
            if (TypeText(op->rets[i]) != TypeText(impl->rets[i])) return false;
        return true;
    };
    auto DeclMatches = [&](const CapOpDecl &op, SFunction *impl) {
        if (op.params.size() != impl->params.size()) return false;
        if (op.has_rets != impl->has_rets || op.rets.size() != impl->rets.size()) return false;
        if (!impl->generics.empty()) return true;
        for (size_t i = 0; i < op.params.size(); i++) {
            if (!op.params[i].type || !impl->params[i].type) return false;
            if (TypeText(op.params[i].type) != TypeText(impl->params[i].type)) return false;
        }
        for (size_t i = 0; i < op.rets.size(); i++)
            if (TypeText(op.rets[i]) != TypeText(impl->rets[i])) return false;
        return true;
    };
    auto DeclMismatch = [&](const CapOpDecl &op, SFunction *impl) -> string {
        if (op.params.size() != impl->params.size())
            return cat("parameter count: expected ", (uint64_t)op.params.size(),
                       ", found ", (uint64_t)impl->params.size());
        if (op.has_rets != impl->has_rets || op.rets.size() != impl->rets.size())
            return cat("return count: expected ", (uint64_t)op.rets.size(),
                       ", found ", (uint64_t)impl->rets.size());
        if (!impl->generics.empty()) return {};
        for (size_t i = 0; i < op.params.size(); i++) {
            if (!op.params[i].type || !impl->params[i].type)
                return cat("parameter ", (uint64_t)i, ": missing type annotation");
            auto a = TypeText(op.params[i].type), b = TypeText(impl->params[i].type);
            if (a != b)
                return cat("parameter ", (uint64_t)i, ": expected ", a, ", found ", b);
        }
        for (size_t i = 0; i < op.rets.size(); i++) {
            auto a = TypeText(op.rets[i]), b = TypeText(impl->rets[i]);
            if (a != b)
                return cat("return ", (uint64_t)i, ": expected ", a, ", found ", b);
        }
        return {};
    };
    auto CheckConformance = [&](const CapProvide &p, SCap *cap) {
        // An interface lists its operation signatures explicitly. Without an
        // interface, functions declared in the capability's namespace are its
        // operations (the original convention). Overloads with one leaf name
        // form one parametric operation; every operation name needs at least
        // one compatible implementation overload even when uncalled.
        if (cap->is_interface && !cap->ops.empty()) {
            map<string_view, vector<const CapOpDecl *>> ops;
            for (auto &op : cap->ops) ops[op.name].push_back(&op);
            for (auto &[name, group] : ops) {
                auto q = ast.Intern(cat(p.impl, "::", name));
                const auto &cands = ast.LookupFunctions(q, string_view());
                if (cands.empty()) {
                    ReportAt(p.line, cat("provide: implementation namespace ", p.impl,
                                         " has no function ", name,
                                         " for capability operation ", cap->qname, "::", name));
                    continue;
                }
                bool ok = false;
                for (auto op : group)
                    for (auto impl : cands)
                        if (DeclMatches(*op, impl)) { ok = true; break; }
                if (!ok) {
                    string detail;
                    for (auto op : group)
                        for (auto impl : cands)
                            if (detail.empty()) detail = DeclMismatch(*op, impl);
                    string msg = cat("provide: implementation namespace ", p.impl,
                                     " function ", name,
                                     " is not compatible with capability operation ",
                                     cap->qname, "::", name);
                    if (!detail.empty()) Append(msg, ": ", detail);
                    ReportAt(p.line, msg);
                }
            }
            return;
        }
        set<string_view> opnames;
        for (auto op : ast.functions)
            if (op->ns == cap->qname) opnames.insert(op->name);
        for (auto name : opnames) {
            vector<SFunction *> ops;
            for (auto op : ast.functions)
                if (op->ns == cap->qname && op->name == name) ops.push_back(op);
            if (ops.empty()) continue;
            auto q = ast.Intern(cat(p.impl, "::", name));
            const auto &cands = ast.LookupFunctions(q, string_view());
            if (cands.empty()) {
                ReportAt(p.line, cat("provide: implementation namespace ", p.impl,
                                     " has no function ", name,
                                     " for capability operation ", cap->qname, "::", name));
                continue;
            }
            bool ok = false;
            for (auto op : ops)
                for (auto impl : cands)
                    if (SigMatches(op, impl)) { ok = true; break; }
            if (!ok)
                ReportAt(p.line, cat("provide: implementation namespace ", p.impl,
                                     " function ", name,
                                     " is not compatible with capability operation ",
                                     cap->qname, "::", name));
        }
    };
    // A default implementation in a capability interface's namespace must
    // match one declared operation of the same name.
    for (auto cap : ast.capdecls) {
        if (!cap->is_interface || cap->ops.empty()) continue;
        for (auto sf : ast.functions) {
            if (sf->ns != cap->qname) continue;
            bool declared = false, ok = false;
            for (auto &op : cap->ops) {
                if (op.name != sf->name) continue;
                declared = true;
                if (DeclMatches(op, sf)) { ok = true; break; }
            }
            if (declared && !ok) {
                string detail;
                for (auto &op : cap->ops)
                    if (op.name == sf->name && detail.empty())
                        detail = DeclMismatch(op, sf);
                string msg = cat("capability default implementation ", sf->qname,
                                 " is not compatible with its declared operation ",
                                 cap->qname, "::", sf->name);
                if (!detail.empty()) Append(msg, ": ", detail);
                ReportAt(sf->line, msg);
            }
        }
    }
    auto ResolveProvides = [&](vector<CapProvide> &provides, string_view usens) {
        vector<CapProvide> kept;
        set<string_view> seenp;
        function<void(SCap *, string_view, Line)> add = [&](SCap *cap, string_view impl, Line line) {
            if (cap->is_bundle) {
                if (cap->members.empty()) {
                    ReportAt(line, cat("capability bundle ", cap->qname, " has no capabilities to provide"));
                    return;
                }
                for (auto &m : cap->members) {
                    auto it = cap_by_qname.find(m.name);
                    if (it != cap_by_qname.end()) add(it->second, impl, line);
                }
                return;
            }
            if (!seenp.insert(cap->qname).second) {
                ReportAt(line, cat("capability ", cap->qname, " is provided twice"));
                return;
            }
            CapProvide np{ cap->qname, impl, line };
            kept.push_back(np);
            CheckConformance(np, cap);
        };
        for (auto &p : provides) {
            auto cap = ast.LookupCap(p.cap, usens);
            if (!cap) {
                ReportAt(p.line, cat("unknown capability: ", p.cap, GoosyCapSuggestion(ast, p.cap)));
                continue;
            }
            if (!ast.FindNS(p.impl)) {
                ReportAt(p.line, cat("provide: unknown namespace: ", p.impl));
                continue;
            }
            add(cap, p.impl, p.line);
        }
        return kept;
    };
    // Capability names in uses/provide resolve like any declaration name.
    for (auto sf : ast.functions) {
        vector<CapUse> kept;
        set<string_view> seen;
        for (auto &u : sf->caps) {
            if (u.name.empty()) continue;
            auto cap = ast.LookupCap(u.name, sf->ns);
            if (cap) {
                function<void(SCap *, Line)> addCap = [&](SCap *c, Line line) {
                    if (c->is_bundle) {
                        for (auto &m : c->members) {
                            auto it = cap_by_qname.find(m.name);
                            if (it != cap_by_qname.end()) addCap(it->second, line);
                        }
                        return;
                    }
                    if (!seen.insert(c->qname).second) {
                        ReportAt(line, cat("capability ", c->qname, " is listed twice in uses"));
                        return;
                    }
                    kept.push_back({ c->qname, line, false });
                };
                addCap(cap, u.line);
                continue;
            }
            // A generic function parameter in `uses { F }` stands for the
            // capability set of the function value bound to F.
            const GenericParam *gp = nullptr;
            for (auto &g : sf->generics)
                if (g.name == u.name) { gp = &g; break; }
            if (gp && !gp->integer) {
                if (!seen.insert(gp->name).second) {
                    ReportAt(u.line, cat("capability parameter ", gp->name, " is listed twice in uses"));
                    continue;
                }
                kept.push_back({ gp->name, u.line, true });
                continue;
            }
            if (gp) {
                ReportAt(u.line, cat("effect parameter ", gp->name,
                                     " must be a function-value generic parameter, not an integer"));
                continue;
            }
            ReportAt(u.line, cat("unknown capability: ", u.name, GoosyCapSuggestion(ast, u.name)));
        }
        sf->caps = std::move(kept);
        sf->provides = ResolveProvides(sf->provides, sf->ns);
        // Resolve capabilities in contextual function bounds
        // (`F: fn(...) -> T uses { Clock }`).
        for (auto &g : sf->generics) {
            if (!g.bound || g.bound->kind != TY_FN || g.bound->fn->caps.empty()) continue;
            vector<CapUse> bkept;
            set<string_view> bseen;
            for (auto &u : g.bound->fn->caps) {
                if (u.name.empty()) continue;
                auto cap = ast.LookupCap(u.name, sf->ns);
                if (!cap) {
                    ReportAt(u.line, cat("unknown capability in function bound: ", u.name,
                                         GoosyCapSuggestion(ast, u.name)));
                    continue;
                }
                function<void(SCap *, Line)> addCap = [&](SCap *c, Line line) {
                    if (c->is_bundle) {
                        for (auto &m : c->members) {
                            auto it = cap_by_qname.find(m.name);
                            if (it != cap_by_qname.end()) addCap(it->second, line);
                        }
                        return;
                    }
                    if (!bseen.insert(c->qname).second) {
                        ReportAt(line, cat("capability ", c->qname,
                                           " is listed twice in function bound"));
                        return;
                    }
                    bkept.push_back({ c->qname, line, false });
                };
                addCap(cap, u.line);
            }
            g.bound->fn->caps = std::move(bkept);
        }
    }
    // Resolve local `provide` blocks in each function/global lexical context.
    set<Block *> resolvedblocks;
    function<void(Node *, string_view)> walk = [&](Node *n, string_view usens) {
        if (!n) return;
        if (auto b = Is<Block>(n)) {
            if (!b->provides.empty() && resolvedblocks.insert(b).second)
                b->provides = ResolveProvides(b->provides, usens);
        }
        n->Children([&](Node *ch) { walk(ch, usens); });
    };
    for (auto sf : ast.functions)
        if (sf->body) walk(sf->body, sf->ns);
    for (auto g : ast.globals)
        for (auto init : g->inits) walk(init, g->ns);
}

inline void ResolveTypeNames(Ast &ast) {
    BindExpansionNames(ast);
    // Once per name as written, however many nodes share its detail (a
    // `const` copy, an alias's uses): `detail` is that detail. Reported in
    // the order of the source at the end, rather than of the steps below.
    set<const void *> reported;
    vector<Diagnostic> errors;
    auto ErrorAt = [&](const TypeExpr *t, const void *detail, const string &msg,
                       string_view written = {}) {
        if (!reported.insert(detail).second) return;
        Diagnostic d;
        d.where = LocOf(t->line);
        if (!written.empty() && t->line.col > 0) {
            d.where.endline = t->line.line;
            d.where.endcol = t->line.col;
            for (auto c : written) {
                if (c == '\n') {
                    d.where.endline++;
                    d.where.endcol = 1;
                } else {
                    d.where.endcol++;
                }
            }
        }
        d.message = msg;
        errors.push_back(std::move(d));
    };
    // Makes t the struct standing for a name that names nothing, one per
    // detail, so that every copy of the use is the same type.
    map<const void *, SStruct *> unknowns;
    auto MakeUnknown = [&](TypeExpr *t, const void *detail, string_view name) {
        auto &st = unknowns[detail];
        if (!st) {
            st = new SStruct();
            st->name = st->qname = ast.Intern(string(name));
            st->line = st->end = t->line;
            st->broken = st->unknown = true;
            ast.unknowntypes.push_back(st);
        }
        auto d = ast.NewDetail<TypeStruct>();
        d->st = st;
        t->kind = TY_STRUCT;
        t->struc = d;
    };

    // Classify every parsed name that is not an alias use. A name's detail
    // may be shared with a `const` copy of its node (Ast::ConstOf), which is
    // classified on its own, so the arguments are copied out of it.
    for (auto t : ast.alltypes) {
        if (t->kind == TY_GENERIC && t->named->integerparam && !t->named->expansionbinding) {
            auto nm = t->named;
            ErrorAt(t, nm, cat("integer generic parameter ", nm->name, " is a value, not a type"), nm->name);
            MakeUnknown(t, nm, nm->name);
            continue;
        }
        if (t->kind != TY_UNRESOLVED) continue;
        auto nm = t->named;
        if (auto s = ast.LookupStruct(nm->name, nm->ns)) {
            if (nm->varmode)
                ErrorAt(t, nm, cat("struct ", nm->name,
                                   " has no variable mode (.. applies to enums)"));
            auto d = ast.NewDetail<TypeStruct>();
            d->st = s;
            d->args = nm->args;
            t->kind = TY_STRUCT;
            t->struc = d;
        } else if (auto e = ast.LookupEnum(nm->name, nm->ns)) {
            auto d = ast.NewDetail<TypeEnum>();
            d->en = e;
            d->args = nm->args;
            d->varmode = nm->varmode;
            t->kind = TY_ENUM;
            t->enu = d;
        } else if (!ast.LookupAlias(nm->name, nm->ns)) {
            if (SplitName(nm->name, nm->ns).qualified) {
                ErrorAt(t, nm, cat("unknown type: ", nm->name), nm->written.empty() ? nm->name : nm->written);
                MakeUnknown(t, nm, nm->name);
            } else {
                t->kind = TY_GENERIC;  // Keeps its TypeName detail, varmode included.
            }
        }
        // Alias uses stay TY_UNRESOLVED for the substitution loop below.
    }

    // A declaration's types can name no generic but its own type
    // parameters (Parser::BindGenericNames), and an alias's none: any
    // other name is unknown, which the declaration's validation would only
    // find at the checker's start, ending the analysis there. A generic of
    // a const for expansion is bound by name only in a body.
    function<void(TypeExpr *, const vector<GenericParam> *)> unknownin =
        [&](TypeExpr *t, const vector<GenericParam> *generics) {
            if (!t) return;
            auto each = [&](const vector<TypeExpr *> &ts) {
                for (auto child : ts) unknownin(child, generics);
            };
            switch (t->kind) {
                case TY_GENERIC: {
                    auto nm = t->named;
                    each(nm->args);
                    if (nm->expansionbinding) break;
                    if (generics)
                        for (auto &g : *generics)
                            if (g.name == nm->name) return;
                    ErrorAt(t, nm, cat("unknown type: ", nm->name), nm->written.empty() ? nm->name : nm->written);
                    MakeUnknown(t, nm, nm->name);
                    break;
                }
                case TY_ARRAY: unknownin(t->arr->sub, generics); break;
                case TY_REF: unknownin(t->ref->sub, generics); break;
                case TY_SLICE: unknownin(t->sub, generics); break;
                case TY_VARIANT: unknownin(t->var->adt, generics); break;
                case TY_STRUCT: each(t->struc->args); break;
                case TY_ENUM: each(t->enu->args); break;
                case TY_UNRESOLVED: each(t->named->args); break;
                case TY_FN: each(t->fn->args); each(t->fn->rets); break;
                default: break;
            }
        };
    for (auto st : ast.structs)
        for (auto &f : st->fields) unknownin(f.type, &st->generics);
    for (auto en : ast.enums)
        for (auto &v : en->variants)
            for (auto &f : v.fields) unknownin(f.type, &en->generics);
    for (auto a : ast.aliases) unknownin(a->type, nullptr);

    // Aliases expand structurally, so a cycle is invalid even when it passes
    // through a reference, array, function signature or generic argument.
    // Check before substitution can turn such a cycle into a recursive
    // TypeExpr graph that later tree walks cannot traverse. Nominal struct
    // and enum declarations are boundaries: their fields may refer back to
    // the declaration legally, and are checked by the layout/lifetime passes.
    unordered_map<SAlias *, int> aliasstate;  // 1 visiting, 2 complete.
    vector<TypeExpr *> targets;
    function<void(TypeExpr *)> checkaliases = [&](TypeExpr *t) {
        auto each = [&](const vector<TypeExpr *> &ts) {
            for (auto child : ts) checkaliases(child);
        };
        switch (t->kind) {
            case TY_UNRESOLVED: {
                auto a = ast.LookupAlias(t->named->name, t->named->ns);
                if (aliasstate[a] == 1) {
                    // The use closing the cycle stands for nothing, which
                    // ends the cycle there.
                    ErrorAt(t, t->named, cat("type alias cycle involving: ", t->named->name));
                    MakeUnknown(t, t->named, t->named->name);
                    break;
                }
                if (aliasstate[a] == 2) break;
                aliasstate[a] = 1;
                checkaliases(a->type);
                aliasstate[a] = 2;
                if (a->type->kind == TY_UNRESOLVED) targets.push_back(a->type);
                break;
            }
            case TY_ARRAY: checkaliases(t->arr->sub); break;
            case TY_REF: checkaliases(t->ref->sub); break;
            case TY_SLICE: checkaliases(t->sub); break;
            case TY_VARIANT: checkaliases(t->var->adt); break;
            case TY_STRUCT: each(t->struc->args); break;
            case TY_ENUM: each(t->enu->args); break;
            case TY_FN: each(t->fn->args); each(t->fn->rets); break;
            default: break;
        }
    };
    for (auto a : ast.aliases) checkaliases(a->type);

    // Substitute alias uses: the use-site node becomes a copy of the target
    // type (sharing its detail), keeping its own source line for diagnostics.
    // A `..` on the use gets a fresh detail with the flag set instead. Either
    // way the node is marked as an alias use (TypeExpr::aliasuse).
    auto substitute = [&](TypeExpr *t) {
        auto use = t->named;
        // The use names the alias, whatever else it says wrongly.
        if (!use->args.empty())
            ErrorAt(t, use, cat("type alias ", use->name, " takes no type arguments"));
        auto firstalias = ast.LookupAlias(use->name, use->ns);
        auto target = firstalias->type;
        assert(target->kind != TY_UNRESOLVED);
        auto cq = t->cq || target->cq;
        auto lq = t->lq || target->lq;
        auto varmode = use->varmode;
        if (varmode && target->kind == TY_ENUM && target->enu->varmode) {
            ErrorAt(t, use, "type is already variable-mode");
            varmode = false;
        } else if (varmode && target->kind != TY_ENUM) {
            // An alias's type names no generic (unknownin): a name in it
            // that names nothing is the struct standing for it, whose `..`
            // is a consequence of the error reported for the name.
            if (!(target->kind == TY_STRUCT && target->struc->st->unknown))
                ErrorAt(t, use, "variable mode (..) requires an ADT type");
            varmode = false;
        }
        if (varmode) {
            auto d = ast.NewDetail<TypeEnum>();
            d->en = target->enu->en;
            d->args = target->enu->args;
            d->varmode = true;
            t->kind = TY_ENUM;
            t->enu = d;
            t->cq = cq;
            t->lq = lq;
        } else {
            auto line = t->line;
            *t = *target;
            t->line = line;
            t->cq = cq;   // `const` on the use or any alias in the chain stays.
            t->lq = lq;   // And so does `linear`.
        }
        t->aliasuse = firstalias;
        // Goosy: a use of a refinement alias carries its predicate.
        if (firstalias->where) t->refine = firstalias;
    };
    // Resolve alias chains in the cycle check's postorder. Each use then
    // reaches its fully resolved target in one step, even for forward names.
    for (auto t : targets) substitute(t);
    for (auto a : ast.aliases) if (a->type->kind == TY_UNRESOLVED) substitute(a->type);
    for (auto t : ast.alltypes) if (t->kind == TY_UNRESOLVED) substitute(t);

    // Variant lookup runs last, when every ADT name is resolved.
    for (auto t : ast.alltypes) {
        if (t->kind != TY_VARIANT) continue;
        auto adt = t->var->adt;
        if (adt->kind == TY_STRUCT && adt->struc->st->unknown) {
            MakeUnknown(t, t->var, cat(adt->struc->st->name, ".", t->var->name));
            continue;
        }
        if (adt->kind != TY_ENUM) continue;  // E.g. a generic param; typecheck decides.
        auto name = t->var->name;
        auto en = adt->enu->en;
        auto found = en->FindVariant(name);
        if (!found) {
            // The variant a broken enum lacks is a consequence of its error.
            if (!en->broken)
                ErrorAt(t, t->var, cat("enum ", en->name, " has no variant named ", name));
            MakeUnknown(t, t->var, cat(en->qname, ".", name));
            continue;
        }
        t->var->variant = found;  // Alias/const copies may share this detail.
    }

    ResolveGoosyDecls(ast, errors);

    std::stable_sort(errors.begin(), errors.end(), [](const Diagnostic &a, const Diagnostic &b) {
        return tie(a.where.fileidx, a.where.line, a.where.col) <
               tie(b.where.fileidx, b.where.line, b.where.col);
    });
    for (auto &d : errors) ast.Report(std::move(d));
}

}  // namespace goose
