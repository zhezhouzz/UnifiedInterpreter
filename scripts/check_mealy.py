import itertools
import json
import sys

import z3


def check(condition, detail):
    if not condition:
        raise AssertionError(detail)


def protocol(events, prefixes, waiting):
    # 只从前缀树重建每条分支能看到的回复与必须发起的请求。
    requests = {}
    tokens = set()
    observations = {}
    for t in prefixes:
        held = {}
        data = {}
        for i in t:
            site, finish, value = events[i]
            lane = site[0]
            if not finish:
                if lane in held:
                    return None
                if site in waiting:
                    held[lane] = site
            elif site in waiting:
                if held.get(lane) != site:
                    return None
                del held[lane]
            if finish == (site in waiting):
                tokens.add((site, value))
                data[lane] = data.get(lane, ()) + (value,)
        observations[t] = held, data
        for i, (site, finish, _) in enumerate(events):
            if t + (i,) not in prefixes or (finish and site not in waiting):
                continue
            lane, position = site
            key = lane, data.get(lane, ())
            if requests.setdefault(key, position) != position:
                return None
    heads = {}
    for t, (held, data) in observations.items():
        heads[t] = {j: i for (j, values), i in requests.items()
                    if j not in held and data.get(j, ()) == values}
    return heads, len(tokens)


def infer_variants(events, prefixes):
    pairs = sorted({site for site, finish, _ in events if finish})
    variants = {}
    for k in range(len(pairs) + 1):
        for mask in itertools.combinations(pairs, k):
            result = protocol(events, prefixes, mask)
            if result is not None:
                variants[mask] = result
    return variants


def view(ports, heads):
    bits = []
    for kind, observed in ports:
        if kind == "at":
            j, i = observed
            bits.append(int(heads.get(j) == i))
        else:
            check(kind == "busy", kind)
            bits.append(int(observed in heads))
    return tuple(bits)


def residuals(events, prefixes):
    # 不使用观察端口时，有限前缀树从叶子向根部合并相同的剩余语言。
    identifiers = {}
    classes = {}
    for t in sorted(prefixes, key=len, reverse=True):
        key = tuple(identifiers.get(t + (e,), -1) for e in range(len(events)))
        identifiers[t] = classes.setdefault(key, len(classes))
    return len(classes)


def realizable(events, prefixes, views, k):
    if k < 1:
        return False
    solver = z3.Solver()
    states = {t: z3.Int(f"q_{i}") for i, t in enumerate(prefixes)}
    inputs = {v: i for i, v in enumerate(sorted(set(views.values())))}
    transition = z3.Function("transition", *([z3.IntSort()] * 4))
    # 一个全函数同时决定许可性与后继。拒绝由 -1 表示。
    for t, state in states.items():
        solver.add(state >= 0, state < k)
        for e in range(len(events)):
            nxt = states.get(t + (e,), -1)
            solver.add(transition(state, inputs[views[t]], e) == nxt)
    solver.add(states[()] == 0)
    outcome = solver.check()
    check(outcome != z3.unknown, solver.reason_unknown())
    return outcome == z3.sat


def verify(case):
    name = case["name"]
    events = [(tuple(site), phase, value) for site, phase, value in case["events"]]
    ordered = [tuple(t) for t in case["prefixes"]]
    prefixes = set(ordered)
    check(len(prefixes) == len(ordered) and () in prefixes, name)
    check(all(t[:-1] in prefixes for t in prefixes), name)
    check(all(0 <= e < len(events) for t in prefixes for e in t), name)
    variants = infer_variants(events, prefixes)
    base = residuals(events, prefixes)
    cases = 0
    for profile in case["profiles"]:
        k = profile["minimum"]
        ports = profile["ports"]
        supplied = {tuple(sorted(tuple(o) for o in row["wait"])): row for row in profile["variants"]}
        check(variants.keys() == supplied.keys(), (name, "timing"))
        check((k is None) == (not variants), (name, "infeasible"))
        if k is None:
            continue
        check(k <= base and (ports or k == base), (name, "residuals", k, base))
        has_model = False
        for wait, (heads, replies) in variants.items():
            views = {t: view(ports, heads[t]) for t in ordered}
            check([list(views[t]) for t in ordered] == supplied[wait]["heads"], (name, "ports"))
            check(replies == supplied[wait]["replies"], (name, "replies"))
            check(not realizable(events, ordered, views, k - 1), (name, wait, k - 1))
            has_model |= realizable(events, ordered, views, k)
            cases += 1
        check(has_model, (name, "upper bound", k))
    print(f"{name:12} prefixes={len(ordered):2} masks={len(variants)} "
          f"residuals={base:2} profiles={len(case['profiles'])} comparisons={cases}")
    return cases


def main():
    with open(sys.argv[1], encoding="utf-8") as source:
        cases = json.load(source)
    total = sum(verify(case) for case in cases)
    check(total > 0, "empty run")
    print(f"Z3 {z3.get_version_string()} verified {total} timing and observation combinations")


if __name__ == "__main__":
    main()
