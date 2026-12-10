#!/usr/bin/env python3
"""Prints a TLC counterexample from out/NAME.txt one step per line.

    python3 trace.py NAME [NAME...]
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).parent


def field(s, name):
    m = re.search(r"/\\ " + name + r" = (.*?)(?=\n/\\ |\Z)", s, re.S)
    return re.sub(r"\s+", " ", m.group(1)) if m else ""


def records(txt):
    return re.findall(r"\[([^\[\]]*)\]", txt)


def kv(rec):
    return dict(re.findall(r"(\w+) \|-> (\"[^\"]*\"|\w+)", rec))


def show(name):
    t = (ROOT / "out" / (name + ".txt")).read_text()
    inv = re.search(r"Invariant (\w+) is violated", t)
    print("==", name, "->", inv.group(1) if inv else "no violation")
    for s in re.split(r"\nState \d+: ", t)[1:]:
        action = re.match(r"<(\w+)", s)
        action = action.group(1) if action else "?"
        pcs = re.findall(r"<<\"(r\d)\", \"(c\d)\">> :> \"(\w+)\"", field(s, "pc"))
        crs = []
        for c, rec in re.findall(r"\"?(c\d)\"? (?::>|\|->) \[([^\[\]]*)\]", field(s, "cr")):
            d = kv(rec)
            if d.get("exists") == "TRUE":
                flags = "".join(f for f, k in (("D", "deleting"), ("F", "managed")) if d.get(k) == "TRUE")
                crs.append(f"{c or 'c1'}:{d['name'].strip(chr(34))}/sid={d['sid']}/{flags or '-'}")
            else:
                crs.append(f"{c or 'c1'}:gone")
        res = []
        for i, rec in enumerate(records(field(s, "aws")), 1):
            d = kv(rec)
            if d.get("used") == "TRUE":
                st = "alive" if d["alive"] == "TRUE" else "deleted"
                vis = "" if d["vis"] == "TRUE" else ",hidden"
                tag = "" if d["tagged"] == "TRUE" else ",untagged"
                res.append(f"#{i}{d['name'].strip(chr(34))}<{d['owner'].strip(chr(34))}>{st}{vis}{tag}")
        busy = " ".join(f"{r}/{c}:{l}" for r, c, l in pcs if l != "idle")
        print(f"  {action:<14} pods[{busy}]  crs[{' '.join(crs)}]  aws[{' '.join(res)}]")


if __name__ == "__main__":
    for n in sys.argv[1:]:
        show(n)
