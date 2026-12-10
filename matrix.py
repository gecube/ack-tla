#!/usr/bin/env python3
"""Generate the configs of the matrix: resource class x fault x fixes.

    python3 matrix.py gen      # writes cfg/m/*.cfg and jobs.txt
    ./run-matrix.sh            # runs every job, writes out/*.txt
    python3 matrix.py table    # results.md from out/

One TLC run per (config, invariant), so that each cell lists every
invariant the config breaks, each with its own shortest trace.
"""
import itertools
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).parent
CFG = ROOT / "cfg" / "m"
OUT = ROOT / "out"

CLASSES = {
    # ReadOne finds it by a unique name in the spec
    "name": dict(IdKind="name", Token="none"),
    # by an id from the status; the name is unique on Create
    "named-id": dict(IdKind="named-id", Token="none"),
    # by an id from the status; nothing else is unique
    "gen/none": dict(IdKind="generated", Token="none"),
    "gen/call": dict(IdKind="generated", Token="call"),
    "gen/uid": dict(IdKind="generated", Token="uid"),
}

READS = {
    "consistent": dict(Eventual=False, ReadTimeout=False),
    # a new resource is visible within the 10 s ReadOne retry after Create
    "lag-short": dict(Eventual=True, ReadTimeout=False),
    # it may take longer, or a shutdown cuts the retry short
    "lag-long": dict(Eventual=True, ReadTimeout=True),
}

# Every scenario may also delete the CR once, at any step.
SCENARIOS = {
    "none": {},
    "lost": dict(MaxLost=1),
    "sdk-retry": dict(MaxRetried=1),
    "crash": dict(MaxCrashes=1),
    "patch-fail": dict(MaxPatchFails=1),
    "2-pods": dict(Reps=["r1", "r2"]),
    "2-crs+crash": dict(CRs=["c1", "c2"], MaxCrashes=1),
    "foreign+crash": dict(MaxForeign=1, MaxCrashes=1),
    "rename": dict(MaxRenames=1),
}

FIXES = {
    "pre-#292": {},
    "main": dict(FixStatusAfterCreate=True),
    "+no-recreate": dict(FixStatusAfterCreate=True, FixNoRecreate=True),
    "+tags": dict(FixStatusAfterCreate=True, FixOwnerTags=True),
    "+grace": dict(FixStatusAfterCreate=True, FixGrace=True),
    "+tags+grace": dict(FixStatusAfterCreate=True, FixOwnerTags=True, FixGrace=True),
    "+all": dict(FixStatusAfterCreate=True, FixNoRecreate=True,
                 FixOwnerTags=True, FixGrace=True),
}

INVARIANTS = ["NoOrphan", "NoDuplicate", "NoLostFinalizer",
              "NoForeignWrite", "NoForeignDelete"]
SHORT = {"NoOrphan": "orphan", "NoDuplicate": "dup",
         "NoLostFinalizer": "lost-fin", "NoForeignWrite": "foreign-write",
         "NoForeignDelete": "foreign-delete"}

# Sanity: each must be violated, which shows that the config reaches the
# state after all of its faults, and a CR that was deleted and finalized.
REACH = ["NotReachedFullBudget", "NotReachedFinalized"]

BASE = dict(CRs=["c1"], Names=["n1", "n2"], FirstName="n1", Reps=["r1"],
            TagOnCreate=True, MaxIds=4, MaxCrashes=0, MaxPatchFails=0,
            MaxLost=0, MaxRetried=0, MaxDeletes=1, MaxRenames=0, MaxForeign=0,
            FixStatusAfterCreate=False, FixNoRecreate=False,
            FixOwnerTags=False, FixGrace=False)


def applies(cls, scen):
    kind = CLASSES[cls]["IdKind"]
    tok = CLASSES[cls]["Token"]
    if scen == "sdk-retry" and tok != "none":
        return False  # the retry reuses the token: same as "none"
    if scen in ("2-crs+crash", "foreign+crash", "rename") and kind == "generated":
        return False  # no unique name: CRs cannot clash
    return True


def checked(inv, scen):
    """True if the invariant is checked for the scenario.  After a rename the
    old name no longer finds the old resource, which NoOrphan reports by
    definition; what matters there is whether a second resource is made."""
    if scen == "rename":
        return inv != "NoOrphan"
    return True


def tla(v):
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, list):
        return "{" + ", ".join(tla(x) for x in v) + "}"
    return '"%s"' % v


def slug(*parts):
    return "_".join(re.sub(r"[^A-Za-z0-9]+", "-", p).strip("-") for p in parts)


def rows():
    for cls, rd, scen, fix in itertools.product(CLASSES, READS, SCENARIOS, FIXES):
        if applies(cls, scen):
            yield cls, rd, scen, fix


def gen():
    CFG.mkdir(parents=True, exist_ok=True)
    for f in CFG.glob("*.cfg"):
        f.unlink()
    jobs = []
    for cls, rd, scen, fix in rows():
        c = dict(BASE)
        for d in (CLASSES[cls], READS[rd], SCENARIOS[scen], FIXES[fix]):
            c.update(d)
        invs = [i for i in INVARIANTS
                if checked(i, scen)] + REACH
        for inv in invs:
            name = slug(cls, rd, scen, fix, inv)
            body = "SPECIFICATION Spec\nCONSTANTS\n"
            body += "".join("    %s = %s\n" % (k, tla(v)) for k, v in c.items())
            body += "INVARIANT %s\n" % inv
            (CFG / (name + ".cfg")).write_text(body)
            jobs.append(name)
    (ROOT / "jobs.txt").write_text("\n".join(jobs) + "\n")
    print(len(jobs), "jobs")


def result(name):
    p = OUT / (name + ".txt")
    if not p.exists():
        return "?"
    t = p.read_text()
    if "is violated" in t:
        return "V"
    if "No error has been found" in t:
        return "ok"
    return "ERR"


def table():
    lines = ["| class | reads | fault | " + " | ".join(FIXES) + " |",
             "|---|---|---|" + "---|" * len(FIXES)]
    errors = []
    for cls, rd, scen in itertools.product(CLASSES, READS, SCENARIOS):
        if not applies(cls, scen):
            continue
        cells = []
        for fix in FIXES:
            bad = []
            for inv in INVARIANTS:
                if not checked(inv, scen):
                    continue
                r = result(slug(cls, rd, scen, fix, inv))
                if r == "V":
                    bad.append(SHORT[inv])
                elif r != "ok":
                    errors.append((slug(cls, rd, scen, fix, inv), r))
                    bad.append(r)
            if not bad:
                reach = [result(slug(cls, rd, scen, fix, r)) for r in REACH]
                if reach != ["V", "V"]:
                    bad.append("ok, but reach " + "/".join(reach))
            cells.append(", ".join(bad) if bad else "ok")
        lines.append("| %s | %s | %s | %s |" % (cls, rd, scen, " | ".join(cells)))
    (ROOT / "results.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    if errors:
        print("\nnot finished or failed:", len(errors))
        for e in errors[:20]:
            print(" ", *e)


if __name__ == "__main__":
    {"gen": gen, "table": table}[sys.argv[1]]()
