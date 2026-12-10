"""How soon IAM returns a new role or user after it is created.

Creates a role (or a user), reads it with GetRole (GetUser) right away and
again until it is found, then deletes it. Prints how many reads got
NoSuchEntity and how long it took to find it, per attempt and in total.
Uses the credentials and region of the environment; the roles and users
are named ack-tla-lag-* and have no permissions.

    python3 iam_lag.py role|user N
"""
import json
import sys
import time
import uuid

import boto3

kind, n = sys.argv[1], int(sys.argv[2])
iam = boto3.client("iam")
TRUST = json.dumps({"Version": "2012-10-17", "Statement": [{
    "Effect": "Allow", "Principal": {"Service": "ec2.amazonaws.com"},
    "Action": "sts:AssumeRole"}]})
run = uuid.uuid4().hex[:6]


def create(name):
    if kind == "role":
        iam.create_role(RoleName=name, AssumeRolePolicyDocument=TRUST)
    else:
        iam.create_user(UserName=name)


def read(name):
    if kind == "role":
        iam.get_role(RoleName=name)
    else:
        iam.get_user(UserName=name)


def delete(name):
    if kind == "role":
        iam.delete_role(RoleName=name)
    else:
        iam.delete_user(UserName=name)


misses_total, lagged, worst = 0, 0, 0.0
for i in range(n):
    name = f"ack-tla-lag-{run}-{i}"
    create(name)
    t0 = time.monotonic()
    misses = 0
    try:
        while True:
            try:
                read(name)
                break
            except iam.exceptions.NoSuchEntityException:
                misses += 1
                if time.monotonic() - t0 > 60:
                    raise
                time.sleep(0.05)
        found = time.monotonic() - t0
    finally:
        delete(name)
    misses_total += misses
    lagged += misses > 0
    worst = max(worst, found)
    print(f"{i:3d} misses={misses:2d} found_after={found*1000:7.0f} ms", flush=True)

print(f"{kind}: {n} creates, {lagged} with at least one NoSuchEntity, "
      f"{misses_total} NoSuchEntity in all, slowest found after {worst*1000:.0f} ms")
