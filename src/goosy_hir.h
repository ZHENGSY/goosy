// Goosy compiler — P0.2 HIR Adapter and Semantic Facts vertical slice.
//
// Extracts a typed, serializable HIR view and Semantic Facts sidecar from the
// compiler's already determined AST/typecheck/resolve results. It does not
// resolve names, expand capabilities, or reimplement type/refinement checking:
// it reads SFunction/caps/provides/FnSpec/SCap/SAlias and the recorded
// capability audit entries. Current Optimizer and CodeGen are untouched.
#pragma once

namespace goose {

// ---------------------------------------------------------------------------
// Small helpers over existing compiler facts.

inline bool GoosyHirTypeResolved(const TypeExpr *t) {
    if (!t) return true;
    switch (t->kind) {
        case TY_UNRESOLVED: return false;
        case TY_STRUCT:
            for (auto a : t->struc->args) if (!GoosyHirTypeResolved(a)) return false;
            return true;
        case TY_ENUM:
            for (auto a : t->enu->args) if (!GoosyHirTypeResolved(a)) return false;
            return true;
        case TY_GENERIC:
            for (auto a : t->named->args) if (!GoosyHirTypeResolved(a)) return false;
            return true;
        case TY_FN:
            for (auto a : t->fn->args) if (!GoosyHirTypeResolved(a)) return false;
            for (auto r : t->fn->rets) if (!GoosyHirTypeResolved(r)) return false;
            return true;
        case TY_ARRAY: return GoosyHirTypeResolved(t->arr->sub);
        case TY_REF: return GoosyHirTypeResolved(t->ref->sub);
        case TY_SLICE: return GoosyHirTypeResolved(t->sub);
        case TY_VARIANT: return GoosyHirTypeResolved(t->var->adt);
        default: return true;
    }
}

inline string GoosyHirTypeText(const TypeExpr *t) {
    if (!t) return {};
    string s;
    t->Dump(s);
    return s;
}

// The claims capability catalog spellings a refined type as `base where Alias`.
inline string GoosyHirCapTypeText(const TypeExpr *t) {
    if (!t) return {};
    string s;
    t->Dump(s);
    if (auto al = t->refine) Append(s, " where ", al->qname);
    return s;
}

inline string GoosyHirNodeText(const Node *n) {
    if (!n) return {};
    string s;
    n->Dump(s, 0);
    return s;
}

inline string GoosyHirFileText(const Ast &ast, int fileidx) {
    if (fileidx < 0 || fileidx >= (int)ast.sources.size()) return {};
    return ast.sources[(size_t)fileidx].first;
}

inline bool GoosyHirOwn(const Ast &ast, int fileidx) {
    return ast.StdlibFile(0) || !ast.StdlibFile(fileidx);
}

inline string GoosyHirFnId(int index) { return cat("fn#", (uint64_t)index); }
inline string GoosyHirSpecId(int index) { return cat("spec#", (uint64_t)index); }
inline string GoosyHirCapId(int index) { return cat("cap#", (uint64_t)index); }
inline string GoosyHirAliasId(int index) { return cat("alias#", (uint64_t)index); }

struct GoosyHirFact {
    string id;
    string subject;
    string predicate;
    string object;
    string origin;
    string derivation;
    string scope;
    string epistemic = "Proven";
    string validation = "NotValidated";
    int fileidx = -1;
    int line = 0;
};

struct GoosyHirBuilder {
    Ast &ast;
    vector<string> &errors;
    vector<GoosyHirFact> facts;
    unordered_map<const SFunction *, string> fnids;
    unordered_map<const FnSpec *, string> specids;
    set<string> capnames;
    set<string> aliasids;

    GoosyHirBuilder(Ast &a, vector<string> &e) : ast(a), errors(e) {
        for (size_t i = 0; i < ast.functions.size(); i++)
            fnids[ast.functions[i]] = GoosyHirFnId((int)i);
        for (size_t i = 0; i < ast.fnspecs.size(); i++)
            specids[ast.fnspecs[i]] = GoosyHirSpecId((int)i);
        for (auto c : ast.capdecls) capnames.insert(string(c->qname));
        for (size_t i = 0; i < ast.aliases.size(); i++)
            aliasids.insert(GoosyHirAliasId((int)i));
    }

    void Error(const string &msg) { errors.push_back(msg); }

    void Fact(const string &subject, const string &predicate, const string &object,
              const string &origin, const string &derivation, const string &scope,
              const Line &line, const string &epistemic = "Proven",
              const string &validation = "NotValidated") {
        GoosyHirFact f;
        f.id = cat("fact#", (uint64_t)facts.size() + 1);
        f.subject = subject;
        f.predicate = predicate;
        f.object = object;
        f.origin = origin;
        f.derivation = derivation;
        f.scope = scope;
        f.epistemic = epistemic;
        f.validation = validation;
        f.fileidx = line.fileidx;
        f.line = line.line;
        facts.push_back(std::move(f));
    }

    bool CheckType(const TypeExpr *t, const string &where, const Line &line) {
        if (!GoosyHirTypeResolved(t)) {
            Error(cat("unresolved type in ", where, " at ",
                      GoosyHirFileText(ast, line.fileidx), ":", (uint64_t)line.line));
            return false;
        }
        return true;
    }

    bool CheckCaps(const SFunction *sf, const vector<CapUse> &caps, const string &where) {
        bool ok = true;
        for (auto &u : caps) {
            if (u.name.empty()) continue;
            if (u.effectvar) {
                bool found = false;
                for (auto &g : sf->generics)
                    if (!g.integer && g.name == u.name) { found = true; break; }
                if (!found) {
                    Error(cat(where, ": effect parameter ", u.name,
                              " is not a function-value generic parameter"));
                    ok = false;
                }
                continue;
            }
            if (!capnames.count(string(u.name))) {
                Error(cat(where, ": capability ", u.name, " is unresolved"));
                ok = false;
            }
        }
        return ok;
    }

    vector<CapProvide> LocalProvides(Node *n) {
        vector<CapProvide> out;
        set<const Block *> seen;
        function<void(Node *)> walk = [&](Node *cur) {
            if (!cur) return;
            if (auto b = Is<Block>(cur)) {
                if (seen.insert(b).second)
                    for (auto &p : b->provides) out.push_back(p);
            }
            cur->Children([&](Node *ch) { walk(ch); });
        };
        walk(n);
        return out;
    }

    void Validate() {
        for (auto sf : ast.functions) {
            if (!GoosyHirOwn(ast, sf->line.fileidx)) continue;
            string fid = fnids[sf];
            string where = cat("function ", sf->qname);
            for (auto &g : sf->generics) {
                if (!CheckType(g.bound, where + " generic parameter " + string(g.name), g.line))
                    continue;
                if (g.bound && g.bound->kind == TY_FN)
                    CheckCaps(sf, g.bound->fn->caps, where + " generic bound " + string(g.name));
            }
            for (auto &p : sf->params)
                CheckType(p.type, where + " parameter " + string(p.name), p.line);
            for (auto r : sf->rets) CheckType(r, where + " result", sf->line);
            CheckCaps(sf, sf->caps, where);
            for (auto &p : sf->provides) {
                if (!capnames.count(string(p.cap)))
                    Error(cat(where, ": provide capability ", p.cap, " is unresolved"));
                if (!p.impl.empty() && !ast.FindNS(p.impl))
                    Error(cat(where, ": provide implementation namespace ", p.impl,
                              " is unresolved"));
            }
            for (auto &p : LocalProvides(sf->body)) {
                if (!capnames.count(string(p.cap)))
                    Error(cat(where, ": local provide capability ", p.cap, " is unresolved"));
                if (!p.impl.empty() && !ast.FindNS(p.impl))
                    Error(cat(where, ": local provide implementation namespace ", p.impl,
                              " is unresolved"));
            }
            (void)fid;
        }
        for (auto a : ast.aliases) {
            if (!GoosyHirOwn(ast, a->line.fileidx)) continue;
            CheckType(a->type, cat("refinement alias ", a->qname), a->line);
            if (a->where && !GoosyHirTypeResolved(a->type))
                Error(cat("refinement alias ", a->qname, " has unresolved base type"));
        }
        for (auto c : ast.capdecls) {
            for (auto &op : c->ops) {
                for (auto &p : op.params)
                    CheckType(p.type, cat("capability operation ", c->qname, "::", op.name),
                              p.line);
                for (auto r : op.rets)
                    CheckType(r, cat("capability operation ", c->qname, "::", op.name), op.line);
            }
        }
        for (auto sp : ast.fnspecs) {
            if (!sp->sf || !GoosyHirOwn(ast, sp->sf->line.fileidx)) continue;
            for (auto t : sp->argtypes)
                CheckType(t, "specialization argument", sp->sf->line);
            for (auto &b : sp->bindings)
                CheckType(b.second, cat("generic binding ", b.first), sp->sf->line);
        }
    }
};

inline string GoosyHirJson(Ast &ast, vector<string> &errors) {
    GoosyHirBuilder b(ast, errors);

    // Deterministic declaration order, matching the compiler's own report
    // ordering (source position) while retaining IDs from Ast order.
    auto fnkey = [&](const SFunction *sf) {
        return tie(sf->line.fileidx, sf->line.line, sf->line.col, sf->qname);
    };
    vector<SFunction *> fns;
    for (auto sf : ast.functions)
        if (GoosyHirOwn(ast, sf->line.fileidx)) fns.push_back(sf);
    sort(fns.begin(), fns.end(), [&](auto a, auto b) { return fnkey(a) < fnkey(b); });

    vector<const SCap *> caps(ast.capdecls.begin(), ast.capdecls.end());
    sort(caps.begin(), caps.end(), [](const SCap *a, const SCap *b) {
        return tie(a->line.fileidx, a->line.line, a->line.col, a->qname) <
               tie(b->line.fileidx, b->line.line, b->line.col, b->qname);
    });
    vector<pair<const SAlias *, int>> refs;
    for (size_t i = 0; i < ast.aliases.size(); i++) {
        auto a = ast.aliases[i];
        if (GoosyHirOwn(ast, a->line.fileidx) && (a->where || a->refinebase))
            refs.push_back({ a, (int)i });
    }
    sort(refs.begin(), refs.end(), [](auto a, auto b) {
        return tie(a.first->line.fileidx, a.first->line.line, a.first->line.col,
                   a.first->qname) <
               tie(b.first->line.fileidx, b.first->line.line, b.first->line.col,
                   b.first->qname);
    });
    vector<pair<const FnSpec *, int>> specs;
    for (size_t i = 0; i < ast.fnspecs.size(); i++) {
        auto sp = ast.fnspecs[i];
        if (sp->sf && GoosyHirOwn(ast, sp->sf->line.fileidx)) specs.push_back({ sp, (int)i });
    }
    sort(specs.begin(), specs.end(), [&](auto a, auto b) {
        auto sa = a.first->sf, sb = b.first->sf;
        if (fnkey(sa) != fnkey(sb)) return fnkey(sa) < fnkey(sb);
        return a.second < b.second;
    });

    b.Validate();

    auto quoteList = [](string &out, const vector<string> &v) {
        out += "[";
        for (size_t i = 0; i < v.size(); i++) {
            if (i) out += ", ";
            JsonQuote(out, v[i]);
        }
        out += "]";
    };

    string out;
    out += "{\n\"schema\": \"goosy-hir-v0\",\n\"schemaVersion\": 1,\n";

    // Capabilities catalog: mirror Claims' normalized capability catalog plus
    // stable IDs and source positions.
    out += "\"capabilities\": [";
    for (size_t ci = 0; ci < caps.size(); ci++) {
        auto c = caps[ci];
        if (ci) out += ", ";
        out += "\n  {\"id\": ";
        JsonQuote(out, GoosyHirCapId((int)(find(ast.capdecls.begin(), ast.capdecls.end(), c) -
                                            ast.capdecls.begin())));
        out += ", \"name\": ";
        JsonQuote(out, c->qname);
        out += ", \"kind\": ";
        JsonQuote(out, c->is_bundle ? "bundle" : c->is_interface ? "interface" : "capability");
        out += ", \"file\": ";
        JsonQuote(out, GoosyHirFileText(ast, c->line.fileidx));
        Append(out, ", \"line\": ", (uint64_t)c->line.line, ", \"members\": ");
        vector<string> members;
        for (auto &m : c->members) members.push_back(string(m.name));
        quoteList(out, members);
        out += ", \"operations\": [";
        for (size_t oi = 0; oi < c->ops.size(); oi++) {
            auto &op = c->ops[oi];
            if (oi) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, op.name);
            out += ", \"params\": ";
            vector<string> ps;
            for (auto &p : op.params) ps.push_back(GoosyHirCapTypeText(p.type));
            quoteList(out, ps);
            Append(out, ", \"hasRets\": ", op.has_rets ? "true" : "false", ", \"rets\": ");
            vector<string> rs;
            for (auto r : op.rets) rs.push_back(GoosyHirCapTypeText(r));
            quoteList(out, rs);
            out += "}";
        }
        out += "]}";
    }
    out += "\n],\n";

    // Refinements: source predicate plus resolved base/refine-base chain.
    out += "\"refinements\": [";
    for (size_t ri = 0; ri < refs.size(); ri++) {
        auto a = refs[ri].first;
        if (ri) out += ", ";
        out += "\n  {\"id\": ";
        JsonQuote(out, GoosyHirAliasId(refs[ri].second));
        out += ", \"qualifiedName\": ";
        JsonQuote(out, a->qname);
        out += ", \"baseType\": ";
        JsonQuote(out, GoosyHirTypeText(a->type));
        out += ", \"predicate\": ";
        JsonQuote(out, GoosyHirNodeText(a->where));
        out += ", \"refineBase\": ";
        if (a->refinebase)
            JsonQuote(out, a->refinebase->qname);
        else
            out += "null";
        out += ", \"file\": ";
        JsonQuote(out, GoosyHirFileText(ast, a->line.fileidx));
        Append(out, ", \"line\": ", (uint64_t)a->line.line, "}");
    }
    out += "\n],\n";

    // Functions: the semantic declaration view (ordinary, generic, etc.).
    out += "\"functions\": [";
    for (size_t fi = 0; fi < fns.size(); fi++) {
        auto sf = fns[fi];
        if (fi) out += ", ";
        out += "\n  {\"id\": ";
        JsonQuote(out, b.fnids[sf]);
        out += ", \"name\": ";
        JsonQuote(out, sf->qname);
        out += ", \"qualifiedName\": ";
        JsonQuote(out, sf->qname);
        out += ", \"namespace\": ";
        JsonQuote(out, sf->ns);
        out += ", \"file\": ";
        JsonQuote(out, GoosyHirFileText(ast, sf->line.fileidx));
        Append(out, ", \"line\": ", (uint64_t)sf->line.line, ", \"column\": ",
               (uint64_t)sf->line.col);
        out += ", \"declKind\": ";
        JsonQuote(out, sf->isextern ? "extern" : sf->iscoro ? "coroutine" :
                       sf->isthread ? "thread" : "function");
        out += ", \"generic\": ";
        out += sf->generics.empty() ? "false" : "true";
        out += ", \"generics\": [";
        for (size_t gi = 0; gi < sf->generics.size(); gi++) {
            auto &g = sf->generics[gi];
            if (gi) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, g.name);
            out += ", \"kind\": ";
            JsonQuote(out, g.integer ? "value" : "type");
            out += ", \"bound\": ";
            if (g.bound)
                JsonQuote(out, GoosyHirTypeText(g.bound));
            else
                out += "null";
            out += ", \"boundUses\": ";
            vector<string> bu;
            if (g.bound && g.bound->kind == TY_FN)
                for (auto &u : g.bound->fn->caps) bu.push_back(string(u.name));
            quoteList(out, bu);
            out += "}";
        }
        out += "], \"params\": [";
        for (size_t pi = 0; pi < sf->params.size(); pi++) {
            auto &p = sf->params[pi];
            if (pi) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, p.name);
            out += ", \"type\": ";
            if (p.type)
                JsonQuote(out, GoosyHirTypeText(p.type));
            else
                out += "null";
            Append(out, ", \"var\": ", p.isvar ? "true" : "false", ", \"distinct\": ",
                   p.isdistinct ? "true" : "false", ", \"hasDefault\": ",
                   p.defaultval ? "true" : "false", "}");
        }
        out += "], \"hasResults\": ";
        out += sf->has_rets ? "true" : "false";
        out += ", \"results\": ";
        vector<string> rs;
        for (auto r : sf->rets) rs.push_back(GoosyHirTypeText(r));
        quoteList(out, rs);
        out += ",\n   \"usesDeclared\": ";
        vector<string> declared;
        if (!sf->uses_written.empty())
            for (auto &u : sf->uses_written) declared.push_back(string(u));
        else
            for (auto &u : sf->caps) declared.push_back(string(u.name));
        quoteList(out, declared);
        out += ",\n   \"usesEffective\": [";
        for (size_t ui = 0; ui < sf->caps.size(); ui++) {
            auto &u = sf->caps[ui];
            if (ui) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, u.name);
            Append(out, ", \"effectVar\": ", u.effectvar ? "true" : "false", "}");
        }
        out += "], \"provides\": [";
        for (size_t pi = 0; pi < sf->provides.size(); pi++) {
            auto &p = sf->provides[pi];
            if (pi) out += ", ";
            out += "{\"cap\": ";
            JsonQuote(out, p.cap);
            out += ", \"impl\": ";
            JsonQuote(out, p.impl);
            out += ", \"file\": ";
            JsonQuote(out, GoosyHirFileText(ast, p.line.fileidx));
            Append(out, ", \"line\": ", (uint64_t)p.line.line, "}");
        }
        out += "], \"inheritedProvides\": [";
        for (size_t pi = 0; pi < sf->inheritedprovides.size(); pi++) {
            auto &p = sf->inheritedprovides[pi];
            if (pi) out += ", ";
            out += "{\"cap\": ";
            JsonQuote(out, p.cap);
            out += ", \"impl\": ";
            JsonQuote(out, p.impl);
            Append(out, ", \"line\": ", (uint64_t)p.line.line, "}");
        }
        auto locals = b.LocalProvides(sf->body);
        out += "], \"localProvides\": [";
        for (size_t pi = 0; pi < locals.size(); pi++) {
            auto &p = locals[pi];
            if (pi) out += ", ";
            out += "{\"cap\": ";
            JsonQuote(out, p.cap);
            out += ", \"impl\": ";
            JsonQuote(out, p.impl);
            Append(out, ", \"line\": ", (uint64_t)p.line.line, "}");
        }
        out += "], \"capabilityCalls\": [";
        vector<const CapAuditCall *> calls;
        set<tuple<int, int, int, string, string, string>> cseen;
        for (auto &c : ast.capauditcalls) {
            if (c.caller != sf) continue;
            auto k = tie(c.line.fileidx, c.line.line, c.line.col, c.callee, c.cap, c.via);
            if (cseen.insert(k).second) calls.push_back(&c);
        }
        sort(calls.begin(), calls.end(), [](auto a, auto b) {
            return tie(a->line.fileidx, a->line.line, a->line.col, a->callee, a->cap,
                       a->via) <
                   tie(b->line.fileidx, b->line.line, b->line.col, b->callee, b->cap,
                       b->via);
        });
        for (size_t ci = 0; ci < calls.size(); ci++) {
            auto c = calls[ci];
            if (ci) out += ", ";
            out += "{\"file\": ";
            JsonQuote(out, GoosyHirFileText(ast, c->line.fileidx));
            Append(out, ", \"line\": ", (uint64_t)c->line.line, ", \"callee\": ");
            JsonQuote(out, c->callee);
            out += ", \"cap\": ";
            JsonQuote(out, c->cap);
            out += ", \"via\": ";
            JsonQuote(out, c->via);
            out += "}";
        }
        out += "], \"capabilityRedirects\": [";
        vector<const CapAuditRedirect *> redirects;
        set<tuple<int, int, int, string, string, string>> rseen;
        for (auto &c : ast.capauditredirects) {
            if (c.caller != sf) continue;
            auto k = tie(c.line.fileidx, c.line.line, c.line.col, c.cap, c.impl, c.op);
            if (rseen.insert(k).second) redirects.push_back(&c);
        }
        sort(redirects.begin(), redirects.end(), [](auto a, auto b) {
            return tie(a->line.fileidx, a->line.line, a->line.col, a->cap, a->impl, a->op) <
                   tie(b->line.fileidx, b->line.line, b->line.col, b->cap, b->impl, b->op);
        });
        for (size_t ci = 0; ci < redirects.size(); ci++) {
            auto c = redirects[ci];
            if (ci) out += ", ";
            out += "{\"file\": ";
            JsonQuote(out, GoosyHirFileText(ast, c->line.fileidx));
            Append(out, ", \"line\": ", (uint64_t)c->line.line, ", \"cap\": ");
            JsonQuote(out, c->cap);
            out += ", \"impl\": ";
            JsonQuote(out, c->impl);
            out += ", \"op\": ";
            JsonQuote(out, c->op);
            out += "}";
        }
        out += "], \"ffi\": {\"isExtern\": ";
        out += sf->isextern ? "true" : "false";
        out += ", \"symbol\": ";
        JsonQuote(out, sf->cname);
        out += ", \"dylib\": ";
        JsonQuote(out, sf->dylib);
        out += ", \"pure\": ";
        out += sf->ispure ? "true" : "false";
        out += ", \"export\": ";
        out += sf->isexport ? "true" : "false";
        out += "}, \"requires\": ";
        if (sf->clause)
            JsonQuote(out, GoosyHirNodeText(sf->clause));
        else
            out += "null";
        out += ", \"ensures\": ";
        if (sf->promise)
            JsonQuote(out, GoosyHirNodeText(sf->promise));
        else
            out += "null";
        out += ", \"outer\": ";
        if (sf->outer && b.fnids.count(sf->outer))
            JsonQuote(out, b.fnids[sf->outer]);
        else
            out += "null";
        out += "}";
    }
    out += "\n],\n";

    // Generic applications / specializations: explicit instantiation state.
    out += "\"specializations\": [";
    for (size_t si = 0; si < specs.size(); si++) {
        auto sp = specs[si].first;
        if (si) out += ", ";
        out += "\n  {\"id\": ";
        JsonQuote(out, GoosyHirSpecId(specs[si].second));
        out += ", \"function\": ";
        JsonQuote(out, b.fnids[sp->sf]);
        out += ", \"state\": ";
        JsonQuote(out, sp->exemplar ? "exemplar" : "concrete");
        out += ", \"argTypes\": ";
        vector<string> args;
        for (auto t : sp->argtypes) args.push_back(GoosyHirTypeText(t));
        quoteList(out, args);
        out += ", \"bindings\": [";
        for (size_t bi = 0; bi < sp->bindings.size(); bi++) {
            auto &[name, ty] = sp->bindings[bi];
            if (bi) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, name);
            out += ", \"type\": ";
            JsonQuote(out, GoosyHirTypeText(ty));
            out += "}";
        }
        out += "], \"fnValues\": [";
        for (size_t vi = 0; vi < sp->fnvals.size(); vi++) {
            auto &[name, fb] = sp->fnvals[vi];
            if (vi) out += ", ";
            out += "{\"name\": ";
            JsonQuote(out, name);
            out += ", \"kind\": ";
            if (fb.fv)
                JsonQuote(out, "block");
            else if (fb.set && !fb.set->empty())
                JsonQuote(out, "set");
            else
                JsonQuote(out, fb.named ? "named" : "none");
            out += ", \"targets\": ";
            vector<string> targets;
            if (fb.set && !fb.set->empty()) {
                for (auto t : *fb.set) if (t) targets.push_back(string(t->qname));
            } else if (fb.named) {
                targets.push_back(string(fb.named->qname));
            }
            quoteList(out, targets);
            out += "}";
        }
        out += "], \"results\": ";
        vector<string> rr;
        for (auto r : sp->rets) rr.push_back(GoosyHirTypeText(r));
        quoteList(out, rr);
        out += "}";
    }
    out += "\n],\n";

    // Semantic Facts: source/semantic/derived records with separate
    // epistemic status and validation. Generated from the same compiler
    // decisions read above.
    for (auto c : caps) {
        string cid = GoosyHirCapId((int)(find(ast.capdecls.begin(), ast.capdecls.end(), c) -
                                          ast.capdecls.begin()));
        b.Fact(cid, "declaresCapability", string(c->qname), "SourceDeclaration",
               "capability declaration", cid, c->line);
        b.Fact(cid, "capabilityKind",
               c->is_bundle ? "bundle" : c->is_interface ? "interface" : "capability",
               "NameResolution", "capability declaration resolution", cid, c->line);
        for (auto &m : c->members)
            b.Fact(cid, "bundleMember", string(m.name), "CapabilityExpansion",
                   "normalized capability bundle expansion", cid, m.line);
        for (auto &op : c->ops)
            b.Fact(cid, "capabilityOperation", string(op.name), "NameResolution",
                   "capability interface operation", cid, op.line);
    }
    for (auto &rp : refs) {
        auto a = rp.first;
        string aid = GoosyHirAliasId(rp.second);
        b.Fact(aid, "declaresRefinement", string(a->qname), "SourceDeclaration",
               "refinement alias declaration", aid, a->line);
        b.Fact(aid, "refinesBaseType", GoosyHirTypeText(a->type), "NameResolution",
               "resolved alias base type", aid, a->line);
        if (a->where)
            b.Fact(aid, "refinementPredicate", GoosyHirNodeText(a->where),
                   "SourceDeclaration", "refinement predicate as written", aid, a->line);
        if (a->refinebase)
            b.Fact(aid, "refinesAlias", string(a->refinebase->qname), "NameResolution",
                   "chained refinement base alias", aid, a->line);
    }
    for (auto sf : fns) {
        string fid = b.fnids[sf];
        for (auto &g : sf->generics)
            b.Fact(fid, "declaresGeneric", string(g.name), "SourceDeclaration",
                   g.integer ? "integer generic parameter" : "type generic parameter",
                   fid, g.line);
        for (auto &u : sf->uses_written)
            b.Fact(fid, "declaresUses", string(u), "SourceDeclaration",
                   "source uses clause", fid, sf->line);
        for (auto &u : sf->caps) {
            string declared;
            for (auto &w : sf->uses_written) {
                if (declared.empty()) declared = string(w);
            }
            bool effectvar = u.effectvar;
            string origin = effectvar ? "NameResolution" :
                            declared != string(u.name) ? "CapabilityExpansion" :
                            "NameResolution";
            string deriv = effectvar ? "effect parameter from generic binding" :
                           "capability requirement resolved/normalized";
            b.Fact(fid, "requiresCapability", string(u.name), origin, deriv, fid, u.line);
        }
        for (auto &p : sf->provides)
            b.Fact(fid, "providesCapability", cat(p.cap, " = ", p.impl),
                   "ProvisionResolution", "resolved provide binding", fid, p.line);
        for (auto &p : b.LocalProvides(sf->body))
            b.Fact(fid, "providesCapabilityLocal", cat(p.cap, " = ", p.impl),
                   "ProvisionResolution", "resolved local provide binding", fid, p.line);
        vector<const CapAuditCall *> calls;
        set<tuple<int, int, int, string, string, string>> cseen;
        for (auto &c : ast.capauditcalls) {
            if (c.caller != sf) continue;
            auto k = tie(c.line.fileidx, c.line.line, c.line.col, c.callee, c.cap, c.via);
            if (cseen.insert(k).second) calls.push_back(&c);
        }
        for (auto c : calls)
            b.Fact(fid, "callsCapability", cat(c->callee, " requires ", c->cap, " via ", c->via),
                   "NameResolution", "capability call checked during typecheck", fid, c->line);
        vector<const CapAuditRedirect *> redirects;
        set<tuple<int, int, int, string, string, string>> rseen;
        for (auto &c : ast.capauditredirects) {
            if (c.caller != sf) continue;
            auto k = tie(c.line.fileidx, c.line.line, c.line.col, c.cap, c.impl, c.op);
            if (rseen.insert(k).second) redirects.push_back(&c);
        }
        for (auto c : redirects)
            b.Fact(fid, "redirectsCapability",
                   cat(c->cap, "::", c->op, " -> ", c->impl, "::", c->op),
                   "ProvisionResolution", "static provide redirect", fid, c->line);
    }
    for (auto &sp : specs) {
        auto fspec = sp.first;
        string sid = GoosyHirSpecId(sp.second);
        for (auto &[name, ty] : fspec->bindings)
            b.Fact(sid, "genericBinding", cat(name, " = ", GoosyHirTypeText(ty)),
                   "GenericInstantiation", "generic argument binding", sid, fspec->sf->line);
        for (auto &[name, fb] : fspec->fnvals) {
            string target;
            if (fb.set && !fb.set->empty()) {
                for (auto t : *fb.set) {
                    if (t) {
                        if (!target.empty()) target += ",";
                        target += string(t->qname);
                    }
                }
            } else if (fb.named) {
                target = string(fb.named->qname);
            } else if (fb.fv) {
                target = "<block>";
            }
            b.Fact(sid, "genericFnValue", cat(name, " = ", target),
                   "GenericInstantiation", "function value bound to effect generic", sid,
                   fspec->sf->line);
        }
    }

    out += "\"semanticFacts\": [";
    for (size_t i = 0; i < b.facts.size(); i++) {
        auto &f = b.facts[i];
        if (i) out += ", ";
        out += "\n  {\"id\": ";
        JsonQuote(out, f.id);
        out += ", \"subject\": ";
        JsonQuote(out, f.subject);
        out += ", \"predicate\": ";
        JsonQuote(out, f.predicate);
        out += ", \"object\": ";
        JsonQuote(out, f.object);
        out += ", \"origin\": ";
        JsonQuote(out, f.origin);
        out += ", \"derivation\": ";
        JsonQuote(out, f.derivation);
        out += ", \"scope\": ";
        JsonQuote(out, f.scope);
        out += ", \"epistemicStatus\": ";
        JsonQuote(out, f.epistemic);
        out += ", \"validation\": ";
        JsonQuote(out, f.validation);
        if (f.fileidx >= 0) {
            out += ", \"file\": ";
            JsonQuote(out, GoosyHirFileText(ast, f.fileidx));
            Append(out, ", \"line\": ", (uint64_t)f.line);
        }
        out += "}";
    }
    out += "\n]\n}\n";
    return out;
}

}  // namespace goose
