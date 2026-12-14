#!/usr/bin/env python3
"""从 runboard --json 输出里取字段。

两个坑：
1) JSON 之后还会有提示文本（如 "Board X is currently used by ..."），json.loads 会报 Extra data；
2) JSON 内部有嵌套对象（"session": {...}），从后往前找 { 会先命中内层，解出没有 ok/code 的子对象。

做法：对所有 { 位置尝试 raw_decode，取“跨度最大”的那个对象（=最外层完整 JSON）。
"""
import json, sys

def pick(s):
    dec = json.JSONDecoder()
    best = None
    for i, ch in enumerate(s):
        if ch != "{":
            continue
        try:
            obj, end = dec.raw_decode(s, i)
        except Exception:
            continue
        if not isinstance(obj, dict):
            continue
        if best is None or (end - i) > best[0]:
            best = (end - i, obj)
    return best[1] if best else {}

def main():
    d = pick(sys.stdin.read())
    q = sys.argv[1] if len(sys.argv) > 1 else ""
    if not q:
        print(json.dumps(d, ensure_ascii=False))
        return
    cur = d
    for part in q.split("."):
        if isinstance(cur, list):
            cur = cur[0] if cur else None
        if not isinstance(cur, dict):
            cur = None
            break
        cur = cur.get(part)
    if cur is None:
        print("")
    elif isinstance(cur, (dict, list)):
        print(json.dumps(cur, ensure_ascii=False))
    else:
        print(cur)

if __name__ == "__main__":
    main()
