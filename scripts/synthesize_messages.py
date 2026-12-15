import itertools
import json
import sys

import z3


def require(condition, detail):
    if not condition:
        raise AssertionError(detail)


def public(event):
    site, finish, _ = event
    return (finish, site if finish else site[0])


def capacity(events, menus):
    return max((sum(public(events[e]) == action for e in menu)
                for menu in menus.values() for action in {public(events[e]) for e in menu}),
               default=0)


def locks(events, menus, waiting):
    held = {(): {}}
    for t, menu in menus.items():
        for e in menu:
            site, finish, _ = events[e]
            j = site[0]
            h = held[t].copy()
            if not finish:
                if j in h:
                    return None
                if site in waiting:
                    h[j] = site
            elif site in waiting:
                if h.get(j) != site:
                    return None
                del h[j]
            held[t + (e,)] = h
    return held


def function(name, arity):
    return z3.Function(name, *([z3.IntSort()] * (arity + 1)))


def demands(events, menus, waiting, lanes):
    # 分支在收到下一次反馈之前保持同一控制位置。
    required = {}
    for t, menu in reversed(menus.items()):
        required[t] = {}
        for j in lanes:
            seen = set()
            for e in menu:
                site, finish, _ = events[e]
                if j == site[0] and (not finish or site in waiting):
                    seen.add(site[1])
                if j != site[0] or finish != (site in waiting):
                    after = required[t + (e,)].get(j)
                    if after is not None:
                        seen.add(after)
            if len(seen) > 1:
                return None
            if seen:
                required[t][j] = seen.pop()
    return required


def solve(case, events, menus, waiting, *, extra):
    held = locks(events, menus, waiting)
    if held is None:
        return None
    limits = {tuple(site): k for site, k in case["messages"]}
    counts = dict(case["locals"])
    sites = sorted(limits)
    lanes = sorted(counts)
    required = demands(events, menus, waiting, lanes)
    if required is None:
        return None
    names = {j: sorted(i for k, i in sites if k == j) for j in lanes}
    # 可达的附加请求位置数受分支状态数限制。额外端口不加入事件字母表。
    observable = sites.copy()
    for j in lanes:
        first = max(names[j]) + 1
        size = counts[j] if extra else 1
        names[j].extend(range(first, first + size))
        if extra:
            observable.extend((j, i) for i in range(first, first + min(case["ports"], size)))
    ports = [("at", o) for o in observable] + [("busy", j) for j in lanes]
    solver = z3.Solver()
    selected = [z3.Bool(f"enabled_{p}") for p in range(len(ports))]
    solver.add(z3.Sum([z3.If(v, 1, 0) for v in selected]) <= case["ports"])
    label = function("label", 2)
    resume = function("resume", 3)
    transition = function("transition", 3)
    packet = function("packet", 3)
    offers = function("offers", 2)
    states = {t: z3.Int(f"m{i}") for i, t in enumerate(menus)}
    solver.add(states[()] == 0)
    local = {(): {}}
    stop = {j: z3.Bool(f"stop{j}") for j in lanes}
    parked = {}
    # 正编号代表 Invoke，编号 0 对应 Halt。每次反馈都沿有向无环图恢复。
    for j in lanes:
        n = counts[j]
        root = z3.Int(f"root{j}")
        local[()][j] = root
        solver.add(root >= 0, root <= n, label(j, 0) == -1)
        for s in range(1, n + 1):
            head = label(j, s)
            solver.add(z3.Or([head == i for i in names[j]]))
            parked[j, s] = z3.Bool(f"parked{j}_{s}")
        occupied = [z3.If(parked[j, s], 1, 0) for s in range(1, n + 1)]
        solver.add(root + z3.If(stop[j], 1, 0) + z3.Sum(occupied) <= n)

    patterns = {}
    observations = {}
    outcomes = {}
    preferred = []
    # 同一位置的符号按第一次出现的顺序编号，避免无意义的置换。
    largest = {}
    for t, menu in menus.items():
        m = states[t]
        solver.add(m >= 0, m < case["states"])
        heads = {}
        for j in lanes:
            if j in held[t]:
                for s in range(1, counts[j] + 1):
                    solver.add(z3.Implies(local[t][j] == s, parked[j, s]))
            else:
                solver.add(z3.Implies(local[t][j] == 0, stop[j]))
            if j in required[t]:
                head = z3.IntVal(required[t][j])
                solver.add(label(j, local[t][j]) == head)
            else:
                head = label(j, local[t][j])
                if j not in held[t]:
                    preferred.append(local[t][j] == 0)
            heads[j] = z3.IntVal(-1) if j in held[t] else head
        tests = [heads[site[0]] == site[1] if kind == "at" else heads[site] != -1
                 for kind, site in ports]
        bits = [z3.If(z3.And(selected[i], test), 1 << i, 0)
                for i, test in enumerate(tests)]
        view = z3.Int(f"v{len(observations)}")
        solver.add(view == z3.Sum(bits))
        observations[t] = tests
        solver.add(offers(m, view) == patterns.setdefault(menu, len(patterns)))
        for e in menu:
            u = t + (e,)
            site, finish, _ = events[e]
            j = site[0]
            cur = local[t][j]
            solver.add(transition(m, view, e) == states[u])
            local[u] = local[t].copy()
            if finish == (site in waiting):
                msg = packet(m, view, e)
                solver.add(msg >= 0, msg < limits[site])
                prev = largest.get(site, z3.IntVal(-1))
                if limits[site] > 1:
                    solver.add(msg <= prev + 1)
                    top = z3.Int(f"peak{len(outcomes)}")
                    solver.add(top == z3.If(msg > prev, msg, prev))
                    largest[site] = top
                dest = z3.Int(f"next{len(outcomes)}")
                solver.add(dest == resume(j, cur, msg), dest >= 0, dest < cur)
                local[u][j] = dest
                outcomes[u] = msg
            else:
                outcomes[u] = z3.IntVal(0)
    prefer = z3.Bool("prefer")
    solver.add(z3.Implies(prefer, z3.And(preferred)))
    status = solver.check(prefer)
    if status == z3.unsat:
        status = solver.check(z3.Not(prefer))
    require(status != z3.unknown, solver.reason_unknown())
    if status == z3.unsat:
        return None
    model = solver.model()

    def value(x):
        return model.eval(x).as_long()

    def truth(x):
        return z3.is_true(model.eval(x))

    enabled = [i for i, x in enumerate(selected) if truth(x)]
    graphs = []
    for j in lanes:
        graph = []
        for s in range(value(local[()][j]), 0, -1):
            head = value(label(j, s))
            targets = [0] * limits.get((j, head), 0)
            for u, msg in outcomes.items():
                site, finish, _ = events[u[-1]]
                if site[0] == j and finish == (site in waiting) and value(local[u[:-1]][j]) == s:
                    targets[value(msg)] = value(local[u][j])
            graph.append([head, targets])
        graphs.append([j, graph])
    rows = {}
    for t, menu in menus.items():
        key = (value(states[t]), *(int(truth(observations[t][p])) for p in enabled))
        actions = []
        for e in menu:
            u = t + (e,)
            actions.append([e, [value(states[u]), value(outcomes[u])]])
        require(rows.setdefault(key, actions) == actions, ("controller conflict", key))
    return {"wait": sorted(waiting), "ports": [ports[i] for i in enabled],
            "graphs": graphs, "rows": list(rows.items())}


def factor(case, events, prefixes):
    # 当一个分支的唯一事件可插入每个前缀的任意位置时，直接构造并行乘积。
    if case["ports"] < 1:
        return None
    for index, (site, finish, _) in enumerate(events):
        j, i = site
        if finish or sum(o[0] == j for o, _, _ in events) != 1:
            continue
        if dict(case["locals"])[j] < 2 or dict((tuple(o), k) for o, k in case["messages"])[site] < 1:
            continue
        core = {t for t in prefixes if index not in t}
        interleaved = {t[:k] + (index,) + t[k:] for t in core for k in range(len(t) + 1)}
        if core | interleaved != prefixes:
            continue
        ids = [e for e in range(len(events)) if e != index]
        new = {e: k for k, e in enumerate(ids)}
        sub = dict(case, ports=case["ports"] - 1,
                   events=[case["events"][e] for e in ids],
                   prefixes=[[new[e] for e in t] for t in core],
                   messages=[m for m in case["messages"] if m[0][0] != j],
                   locals=[m for m in case["locals"] if m[0] != j])
        proposal = synthesize(sub)
        if proposal is None:
            continue
        proposal["ports"].append(("busy", j))
        proposal["graphs"].append([j, [[i, [0]]]])
        rows = []
        for key, actions in proposal["rows"]:
            enabled = [[ids[e], action] for e, action in actions]
            rows.append([(*key, 0), enabled])
            rows.append([(*key, 1), enabled + [[index, [key[0], 0]]]])
        proposal["rows"] = rows
        return proposal
    return None


def synthesize(case):
    events = [(tuple(o), f, v) for o, f, v in case["events"]]
    prefixes = {tuple(t) for t in case["prefixes"]}
    require(() in prefixes and all(t[:-1] in prefixes for t in prefixes), "missing prefix")
    menus = {t: tuple(e for e in range(len(events)) if t + (e,) in prefixes)
             for t in sorted(prefixes, key=lambda t: (len(t), t))}
    if capacity(events, menus) > case["tags"]:
        return None
    product = factor(case, events, prefixes)
    if product is not None:
        return product
    paired = sorted({o for o, f, _ in events if f})
    for extra in (False, True):
        for k in range(len(paired) + 1):
            for mask in itertools.combinations(paired, k):
                result = solve(case, events, menus, mask, extra=extra)
                if result is not None:
                    return result
    return None


def main():
    with open(sys.argv[1], encoding="utf-8") as source:
        cases = json.load(source)
    answers = {}
    for case in cases:
        name = case["name"]
        require(name not in answers, "duplicate case")
        answers[name] = synthesize(case)
        status = "candidate" if answers[name] is not None else "no model"
        print(f"Z3 {z3.get_version_string()} {name} {status}", file=sys.stderr, flush=True)
    json.dump(answers, sys.stdout)


if __name__ == "__main__":
    main()
