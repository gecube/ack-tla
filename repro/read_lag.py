"""How soon AWS returns a new resource after it is created, with the read
the ACK controller uses.

Creates the resource, reads it right away and again until it is found, then
deletes it. Prints how many reads did not find it and how long it took, per
attempt and in total. Uses the credentials and region of the environment.

    role         iam CreateRole, GetRole (no permissions)
    user         iam CreateUser, GetUser
    hostedzone   route53 CreateHostedZone (private, ack-tla-lag-*.internal, VPC from
                 LAG_VPC_ID), GetHostedZone
    targetgroup  elbv2 CreateTargetGroup (TargetType lambda, no VPC), DescribeTargetGroups by name

    python3 read_lag.py KIND N
"""
import json
import os
import sys
import time
import uuid

import boto3
import botocore.exceptions

kind, n = sys.argv[1], int(sys.argv[2])
iam = boto3.client("iam")
r53 = boto3.client("route53")
elb = boto3.client("elbv2")
ids = {}
TRUST = json.dumps({"Version": "2012-10-17", "Statement": [{
    "Effect": "Allow", "Principal": {"Service": "ec2.amazonaws.com"},
    "Action": "sts:AssumeRole"}]})
run = uuid.uuid4().hex[:6]


def create(name):
    if kind == "role":
        iam.create_role(RoleName=name, AssumeRolePolicyDocument=TRUST)
    elif kind == "user":
        iam.create_user(UserName=name)
    elif kind == "hostedzone":
        # Private, as route53-controller requeues after Create only for a
        # private zone with more than one VPC; VPC from LAG_VPC_ID.
        r = r53.create_hosted_zone(
            Name=f"{name}.internal", CallerReference=name,
            VPC={"VPCRegion": os.environ["AWS_DEFAULT_REGION"], "VPCId": os.environ["LAG_VPC_ID"]},
            HostedZoneConfig={"PrivateZone": True})
        ids[name] = r["HostedZone"]["Id"]
    else:
        r = elb.create_target_group(Name=name[-32:], TargetType="lambda")
        ids[name] = r["TargetGroups"][0]["TargetGroupArn"]


class Missing(Exception):
    pass


def read(name):
    try:
        if kind == "role":
            iam.get_role(RoleName=name)
        elif kind == "user":
            iam.get_user(UserName=name)
        elif kind == "hostedzone":
            r53.get_hosted_zone(Id=ids[name])
        else:
            elb.describe_target_groups(Names=[name[-32:]])
    except (iam.exceptions.NoSuchEntityException,
            r53.exceptions.NoSuchHostedZone,
            elb.exceptions.TargetGroupNotFoundException) as e:
        raise Missing() from e


def delete(name):
    if kind == "role":
        iam.delete_role(RoleName=name)
    elif kind == "user":
        iam.delete_user(UserName=name)
    elif kind == "hostedzone":
        r53.delete_hosted_zone(Id=ids[name])
    else:
        elb.delete_target_group(TargetGroupArn=ids[name])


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
            except Missing:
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
