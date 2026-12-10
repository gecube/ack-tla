"""Puts every resource of every ACK controller into a class of the model.

The class is what AckReconcile.tla calls IdKind and Token:

- lookup: the fields requiredFieldsMissingFromRead(One|Many)Input checks in
  the generated sdk.go (and a custom helper it returns). Only Spec fields:
  ReadOne finds the resource by a key from the spec ("name"). A Status field
  or the ARN: by an id that reaches the status only from the Create response
  ("named-id" or "generated"). Nothing: ReadOne always calls AWS
  ("always", read by hand).
- token on Create, from tokens.json of the community#3177 audit scripts
  (2_find_tokens.py): the CR UID -> "uid"; a value the SDK or the
  controller makes new for every call -> "call"; nothing, or the spec
  (unset by default) -> "none".
- whether the service refuses a second resource with the same name, from
  the manual verdicts of the #3177 audit (STUCK = refuses: "named-id",
  DUPLICATE = accepts: "generated"). Resources without a token member on
  Create were not in that audit: "id?" means the uniqueness is not known.

usage: python3 set/classify.py WORKDIR VERDICTS_PY [VERDICTS_PY...] > set/classes.md

set/verdicts_id.py adds verdicts in the same format for the 79 resources the
#3177 audit did not cover (no token, or a new token per call); SAFE there
means that AWS documents the Create call as idempotent on its input.
WORKDIR is the one 1_fetch_controllers.sh and 2_find_tokens.py wrote to.
"""
import collections
import glob
import importlib.util
import json
import os
import re
import sys

W, VERDICTS = sys.argv[1], sys.argv[2:]
REF = re.compile(r'r\.ko\.((?:Spec|Status)\.\w+(?:\.\w+)*)|r\.Identifiers\(\)\.ARN\(\)')


def func(srcs, name):
    for s in srcs.values():
        m = re.search(r'^func \(rm \*resourceManager\) ' + name + r'\(.*?^\}', s, re.M | re.S)
        if m:
            return m.group(0)
    return ''


def norm(s):
    return s.replace('_', '').lower()


def load_verdicts():
    out = {}
    for i, path in enumerate(VERDICTS):
        spec = importlib.util.spec_from_file_location(f'verdicts{i}', path)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        for r in mod.R:
            out.setdefault((r[0], norm(r[1])), r[6])
    return out


def token_class(rows):
    vals = {(r['value'], r['sdk_fills']) for r in rows}
    if any(v == 'uid' for v, _ in vals):
        return 'uid'
    if any(v == 'time' or (v == 'none' and fills) for v, fills in vals):
        return 'call'
    return 'none'


def main():
    tokens = collections.defaultdict(list)
    for r in json.load(open(f'{W}/tokens.json')):
        if r['role'] == 'create':
            tokens[(r['controller'], r['resource'])].append(r)
    verdicts = load_verdicts()
    out = []
    for d in sorted(glob.glob(f'{W}/ack/*-controller/pkg/resource/*/')):
        ctrl = d.split('/ack/')[1].split('-controller')[0]
        res = os.path.basename(d.rstrip('/'))
        srcs = {f: open(f).read() for f in glob.glob(f'{d}*.go') if not f.endswith('_test.go')}
        if not any('func (rm *resourceManager) sdkCreate(' in s for s in srcs.values()):
            continue
        body = func(srcs, r'requiredFieldsMissingFromRead(?:One|Many)Input')
        for helper in re.findall(r'return rm\.(\w+)\(r\)', body):
            body += func(srcs, helper)
        refs = sorted({m.group(1) or 'ARN' for m in REF.finditer(body)})
        # Code a hook puts in sdkFind before the required-fields check can
        # fill the id another way (iam Policy derives the ARN from the name,
        # iam-controller#210). Such resources are marked for reading by hand.
        find = func(srcs, 'sdkFind')
        pre = find.split('requiredFieldsMissingFrom')[0] if 'requiredFieldsMissingFrom' in find else ''
        pre = pre.split('err error) {', 1)[-1].splitlines()[:-1]  # drop the "if rm." line
        pre = [l.strip() for l in pre]
        pre = [l for l in pre if l and not l.startswith(('rlog', 'exit', 'defer', '}()', '//'))]
        hook = bool(pre)
        # A requeue that sdkCreate returns on success makes createResource
        # return before the ReadOne retry after Create (reconciler.go:
        # 1005-1023): the next reconcile reads at once, without the 10 s
        # wait, so any read lag counts as a long one (iam Role, repro/).
        create = func(srcs, 'sdkCreate')
        after = create.split('rm.metrics.RecordAPICall("CREATE"', 1)[-1]
        requeue = bool(re.search(r'return [^\n]*ackrequeue\.Needed', after))
        if any(x == 'ARN' or x.startswith('Status.') for x in refs):
            lookup = 'status'
        elif refs:
            lookup = 'spec'
        else:
            lookup = 'always'
        tok = token_class(tokens.get((ctrl, res), []))
        verdict = verdicts.get((ctrl, norm(res)), '')
        if lookup == 'spec':
            cls = 'name'
        elif lookup == 'always':
            cls = 'always'
        elif tok == 'uid':
            cls = 'gen/uid'
        elif verdict == 'STUCK':
            cls = 'named-id'
        elif verdict == 'DUPLICATE':
            cls = 'gen/' + tok
        elif verdict == 'SAFE':
            cls = 'id/idempotent'
        else:
            cls = 'id?/' + tok
        out.append(dict(controller=ctrl, resource=res, lookup=lookup, fields=refs,
                        token=tok, verdict3177=verdict, cls=cls, read_hook=hook,
                        create_requeue=requeue))
    json.dump(out, open(f'{W}/classes.json', 'w'), indent=1)

    by = collections.defaultdict(list)
    for r in out:
        by[r['cls']].append(f"{r['controller']} {r['resource']}" + (' (hook)' if r['read_hook'] else '')
                            + (' (requeue)' if r['create_requeue'] else ''))
    print(f'{len(out)} resources with a generated sdkCreate in '
          f'{len({r["controller"] for r in out})} controllers\n')
    print('"(hook)": sdkFind runs hook code before the required-fields check, which may')
    print('find the resource another way; read it before trusting the class.')
    print('"(requeue)": sdkCreate returns a requeue on success (in some cases or always),')
    print('so there is no ReadOne retry after Create: any read lag counts as a long one.\n')
    print('| class | count | resources |')
    print('|---|---|---|')
    for cls in sorted(by, key=lambda c: -len(by[c])):
        print(f'| {cls} | {len(by[cls])} | {", ".join(by[cls])} |')


if __name__ == '__main__':
    main()
