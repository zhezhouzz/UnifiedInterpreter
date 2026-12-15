import json
import sys

import z3


def possible(table, budgets):
    m, u, r, local, peer, tags = budgets
    rows = len(table)
    cols = len(table[0])
    results = len({value for row in table for value in row})
    if m < 2 or peer < 2 or tags < max(rows, cols):
        return False
    solver = z3.Solver()
    state = [z3.Int(f"state{i}") for i in range(rows)]
    reply = [z3.Int(f"mode{i}") for i in range(rows)]
    head = [z3.Int(f"head{i}") for i in range(rows)]
    integer = z3.IntSort()
    next_head = z3.Function("resume_mode", integer, integer)
    send = z3.Function("reply", integer, integer, integer)
    resume = z3.Function("resume_read", integer, integer, integer)
    # 模式回复决定读取续延，控制器根据私有状态与列号回复，读取续延解码。
    for i in range(rows):
        solver.add(0 <= state[i], state[i] < m, 0 <= reply[i], reply[i] < u)
        solver.add(next_head(reply[i]) == head[i], 0 <= head[i], head[i] + results + 2 < local)
        for x, value in enumerate(table[i]):
            symbol = send(state[i], x)
            solver.add(symbol >= 0, symbol < r, resume(head[i], symbol) == value)
        for j in range(i):
            if table[i] != table[j]:
                solver.add(z3.Or(state[i] != state[j], head[i] != head[j]))
    # 同时重命名私有状态、回复及局部状态不改变可行性。
    for identifiers in (state, reply, head):
        for i, var in enumerate(identifiers):
            solver.add(z3.Or([var == 0] + [var == x + 1 for x in identifiers[:i]]))
    status = solver.check()
    if status == z3.unknown:
        raise AssertionError(solver.reason_unknown())
    return status == z3.sat


def main():
    with open(sys.argv[1], encoding="utf-8") as source:
        tests = json.load(source)
    count = 0
    yes = 0
    binary = set()
    for case in tests:
        table = case["table"]
        if case["name"].startswith("binary-"):
            binary.add(tuple(map(tuple, table)))
        for *budgets, answer in case["cases"]:
            if possible(table, budgets) != answer:
                raise AssertionError((case["name"], table, budgets, answer))
            count += 1
            yes += int(answer)
    if len(binary) != 64:
        raise AssertionError("missing binary tables")
    print(f"Z3 {z3.get_version_string()} checked {len(tests)} tables, {count} budgets, "
          f"{yes} feasible, {count - yes} infeasible")


if __name__ == "__main__":
    main()
