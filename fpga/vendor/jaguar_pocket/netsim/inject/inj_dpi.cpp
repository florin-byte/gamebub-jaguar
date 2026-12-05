// GB-274: late-capture injection, the data side (see timing/gb274/gen_inject.py for the map format).
// The bench calls inj_step() 100 ps after every clock edge. It reads the Q of every launch register of the map,
// works out how stale each endpoint pin is at the next edge and writes that into the flop models' late_d /
// late_ce / late_r variables (netsim/models/prims.sv, public for this purpose). One call per half-cycle: calls
// from inside the 9,400 flop models made the simulation ten times slower.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>
#include "verilated.h"
#include "verilated_syms.h"

namespace {
struct Fan { int pin; int n; };
struct Launch { CData* q = nullptr; CData prev = 0; std::vector<Fan> fan; };
struct Pin { CData* late = nullptr; CData a[4] = {0, 0, 0, 0}; };   // a[c] bit k-1: a launch with n >= c changed k edges ago

bool loaded = false, on = false;
std::vector<Launch> launches;
std::vector<Pin> pins;
std::vector<CData*> difs;                 // one per endpoint flop
long long armed = 0, diff = 0, steps = 0;
int forced = 0, unbound = 0;

CData* var(const std::string& inst, const char* name) {
    const VerilatedScope* s = Verilated::scopeFind(inst.c_str());
    if (!s) return nullptr;
    VerilatedVar* v = s->varFind(name);
    return v ? static_cast<CData*>(v->datap()) : nullptr;
}

CData* need(const std::string& inst, const char* name) {
    CData* p = var(inst, name);
    if (!p) {
        if (unbound++ < 5) std::fprintf(stderr, "INJECT: cannot find %s.%s\n", inst.c_str(), name);
        if (unbound == 1) {             // show how the simulator names its scopes and their variables
            int n = 0;
            const VerilatedScopeNameMap* m = Verilated::threadContextp()->scopeNameMap();
            for (const auto& it : *m) {
                if (std::strstr(it.first, "c1_l_reg") || std::strstr(it.first, "addr_b_reg") || n < 3) {
                    if (n++ < 10) {
                        std::fprintf(stderr, "INJECT: scope %s vars:", it.first);
                        if (const VerilatedVarNameMap* vm = it.second->varsp())
                            for (const auto& v : *vm) std::fprintf(stderr, " %s", v.first);
                        std::fprintf(stderr, "\n");
                    }
                }
            }
            std::fprintf(stderr, "INJECT: %zu scopes\n", m->size());
        }
    }
    return p;
}

const char* latevar(const std::string& pin) {
    return pin == "d" ? "late_d" : pin == "ce" ? "late_ce" : "late_r";
}

void load() {
    loaded = true;
    const char* arg = Verilated::threadContextp()->commandArgsPlusMatch("injmap=");
    if (!arg || !*arg) return;
    std::string path = std::strchr(arg, '=') + 1;
    const char* off = Verilated::threadContextp()->commandArgsPlusMatch("inject_off");
    on = !(off && *off);
    FILE* f = std::fopen(path.c_str(), "r");
    if (!f) { std::fprintf(stderr, "INJECT: cannot open %s\n", path.c_str()); std::exit(1); }
    char kind[8], name[4096];
    int a, b;
    std::vector<int> first, pl, pn;
    std::vector<std::string> lname, pname;
    std::unordered_map<std::string, CData*> ffdif;
    while (std::fscanf(f, "%7s", kind) == 1) {
        if (kind[0] == 'L' && std::fscanf(f, "%d %4095s", &a, name) == 2) lname.push_back(name);
        else if (kind[0] == 'P' && std::fscanf(f, "%d %4095s", &a, name) == 2) pname.push_back(name);
        else if (kind[0] == 'S' && std::fscanf(f, "%d", &a) == 1) first.push_back(a);
        else if (kind[0] == 'X' && std::fscanf(f, "%d %d", &a, &b) == 2) { pl.push_back(a); pn.push_back(b); }
        else if (kind[0] == 'F' && std::fscanf(f, "%d %4095s", &a, name) == 2) {
            std::string k(name);
            size_t c = k.rfind(':');
            CData* p = need(k.substr(0, c), latevar(k.substr(c + 1)));
            if (p) { *p = on ? a : 0; ++forced; }
        } else { std::fprintf(stderr, "INJECT: bad record in %s\n", path.c_str()); std::exit(1); }
    }
    std::fclose(f);
    launches.resize(lname.size());
    for (size_t i = 0; i < lname.size(); ++i) {
        launches[i].q = need(lname[i], "Q");
        if (launches[i].q) launches[i].prev = *launches[i].q & 1;
    }
    pins.resize(pname.size());
    for (size_t i = 0; i < pname.size(); ++i) {
        size_t c = pname[i].rfind(':');
        std::string inst = pname[i].substr(0, c);
        pins[i].late = need(inst, latevar(pname[i].substr(c + 1)));
        if (!ffdif.count(inst)) { ffdif[inst] = need(inst, "dif"); if (ffdif[inst]) difs.push_back(ffdif[inst]); }
        for (int j = first[i]; j < first[i + 1]; ++j) launches[pl[j]].fan.push_back({static_cast<int>(i), pn[j]});
    }
    std::printf("INJECT: map %s: %zu launches, %zu pins on %zu flops, %zu pairs, %d forced, %d not found, on=%d\n",
                path.c_str(), launches.size(), pins.size(), difs.size(), pl.size(), forced, unbound, on ? 1 : 0);
    if (unbound) { std::fprintf(stderr, "INJECT: %d names of the map are not in the design\n", unbound); std::exit(1); }
}
}  // namespace

extern "C" {
void inj_step() {
    if (!loaded) load();
    if (!on) return;
    ++steps;
    for (Pin& p : pins) { p.a[1] = (p.a[1] << 1) & 7; p.a[2] = (p.a[2] << 1) & 7; p.a[3] = (p.a[3] << 1) & 7; }
    for (Launch& l : launches) {
        CData q = *l.q & 1;
        if (q != l.prev) {
            l.prev = q;
            for (const Fan& f : l.fan) for (int c = 1; c <= f.n; ++c) pins[f.pin].a[c] |= 1;
        }
    }
    for (Pin& p : pins) {
        CData late = (p.a[3] & 4) ? 3 : (p.a[2] & 2) ? 2 : (p.a[1] & 1) ? 1 : 0;
        *p.late = late;
        if (late) ++armed;
    }
    for (CData* d : difs) if (*d) { ++diff; *d = 0; }
}

void inj_report() {
    std::printf("INJECT: %lld steps; %lld late pin-steps; %lld captures with a different value\n", steps, armed, diff);
}
}
