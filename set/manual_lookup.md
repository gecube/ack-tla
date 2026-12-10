# Manual lookup review: 53 resources (41 "always" + 14 "hook", 2 overlap)

Paths are relative to `set/ack/`. `sdk.go` = `<controller>-controller/pkg/resource/<resource>/sdk.go`; `tpl` = `<controller>-controller/templates/hooks/<resource>/`.
"Lost Create" = the Create call went through on AWS but the response never reached the CR status.

| controller | resource | group | lookup | key missing | evidence | note |
|---|---|---|---|---|---|---|
| acmpca | certificate | hook | status:ACKResourceMetadata.ARN (+ spec:CertificateAuthorityARN) | NotFound without AWS call | sdk.go:78-80, 120, 131-136 | The hook (sdk.go:71-73) returns `r` without calling AWS if the CR is being deleted. Create sends `IdempotencyToken = metadata.uid` (sdk.go:160), so a repeated IssueCertificate within ACM PCA's 5-minute token window gets the same certificate back; after that window it issues a second certificate |
| acmpca | certificate_authority_activation | always | spec:CertificateAuthorityARN (custom DescribeCertificateAuthority) | NotFound without AWS call | sdk.go:61 -> hooks.go:68-76 | "Found" means the CA status is past CREATING/PENDING_CERTIFICATE (hooks.go:93-95); a replica CA returns an error (hooks.go:81-82) |
| cloudwatch | metric_alarm | always | spec:Name (DescribeAlarms AlarmNames=[Name], takes the first result) | ReadMany check is `false`; a nil Name would cause a nil-pointer panic (`*r.ko.Spec.Name`) | sdk.go:70, 78-81, 96-339, 365-369 | PutMetricAlarm is an upsert anyway |
| dms | certificate | always | spec:Name (Filter certificate-id = Name, takes the first result) | AWS call with filter value "" | sdk.go:82-90, 104-153, 176-180 | The tpl hook builds the filter; the DMS id filter is an exact match |
| dms | endpoint | always | spec:Name (Filter endpoint-id) | AWS call with filter value "" | sdk.go:84-92, 106-1244 | — |
| dms | replication_instance | always | spec:Name (Filter replication-instance-id) | AWS call with filter value "" | sdk.go:85-93, 107-247 | — |
| dms | replication_subnet_group | always | spec:Name (Filter replication-subnet-group-id) | AWS call with filter value "" | sdk.go:82-90, 104-163 | The ARN is built from Spec.Name (sdk.go:174-181) |
| dms | replication_task | always | spec:Name (Filter replication-task-id) | AWS call with filter value "" | sdk.go:84-92, 106-226 | — |
| documentdb | db_cluster | always | spec:DBClusterIdentifier (DescribeDBClusters) | Without the identifier, Describe lists every cluster and the loop takes the first one (the loop does not compare the identifier) | sdk.go:74-79, 94-345, 406-408 | Theoretical, because the identifier is required on Create |
| documentdb | db_instance | always | spec:DBInstanceIdentifier | Same: without the identifier, the loop takes the first instance in the account | sdk.go:74-79, 94-393, 429-431 | — |
| ec2 | elastic_ip_address | always+hook | status:AllocationID | NotFound without AWS call (hook) | sdk.go:66-67, 80-84, 101-107 | The `else if PublicIP` branch (sdk.go:82-83) is dead code because of the early return at line 66. A lost AllocateAddress leaves an orphaned, billed EIP and Create allocates a second one |
| ec2 | flow_log | hook | status:FlowLogID | NotFound without AWS call (hook plus ReadMany check) | sdk.go:67-68, 81, 183 | Create sends no ClientToken (tpl sdk_create_post_build_request only sets ResourceIds) |
| ecr | pull_through_cache_rule | always | spec:ECRRepositoryPrefix (+ RegistryID) | Without a prefix: lists every rule in the registry, no client-side compare, takes the first one | sdk.go:77-81, 112-125, 174-176 | The client-side compare only runs when the spec field is set. Theoretical, because the prefix is required |
| ecr | repository_creation_template | always | spec:Prefix (client-side compare only) | Lists every template; with a nil Prefix it would take the first one | sdk.go:73-78, 158-161, 216-221 | DescribeRepositoryCreationTemplates is called with no `Prefixes` filter and only the first page is read (no NextToken loop), so with many templates it can miss its own, return NotFound, and Create again |
| ecs | capacity_provider | always | spec:Name (DescribeCapacityProviders names=[Name]) | nil-pointer panic (`*Spec.Name`) | sdk.go:78-84, 475-476 | INACTIVE returns NotFound, so the controller creates it again |
| ecs | cluster | always | spec:Name (DescribeClusters clusters=[Name]) | nil-pointer panic | sdk.go:78-87, 300-302 | INACTIVE returns NotFound, so the controller creates it again |
| ecs | service | always | spec:Name + spec:Cluster | Name nil means services=[], which AWS rejects with a validation error | sdk.go:78-88, 101-106, 832-834 | `*resp.Services[0].Status` is read without a nil check (sdk.go:102). INACTIVE returns NotFound; DRAINING requeues |
| efs | access_point | hook | status:AccessPointID; token lookup (ClientToken = metadata.uid) runs only while the CR is being deleted | NotFound without AWS call (outside of delete) | sdk.go:66-69, 74-75, 206; hooks.go:94-124 (gate at 99) | Recovered on the Create side: ClientToken = UID (sdk.go:244), and AccessPointAlreadyExists hands back the ID (sdk.go:249, hooks.go:64-72) |
| efs | file_system | hook | status:FileSystemID, then DescribeFileSystems(CreationToken = metadata.uid) | Token lookup finds nothing, so NotFound | sdk.go:70-73, 78-79, 237; hooks.go:86-113 | Recovers on read. Create also sends CreationToken = UID and handles FileSystemAlreadyExists (sdk.go:272, 277). The hook also rejects Spec.Backup with a terminal error (sdk.go:66-68) |
| eks | pod_identity_association | hook | status:AssociationID (+ spec:ClusterName); lookup by spec ClusterName/Namespace/ServiceAccount only when NeedAdoption | NotFound without AWS call | sdk.go:68-72, 77-78, 200; hooks.go:28-66 | `runtime.NeedAdoption` means the adoption-policy annotation is set and the CR is not yet adopted, so the lookup does not run after a lost Create. The List treats a result count other than 1 as not found (hooks.go:52-54) |
| eventbridge | event_bus | always | spec:Name (DescribeEventBus) | Name nil means DescribeEventBus without a name, which returns the account's **default** bus | sdk.go:69-79, 122-125, 135-137 | Theoretical, because Name is required |
| iam | policy | hook | status:ARN; an ARN built from spec Name+Path is used only while the CR is not yet managed (no finalizer) | NotFound without AWS call | sdk.go:66, 71-72, 189; hooks.go:481-529 (IsManaged gate at 508) | Deliberate (comment at hooks.go:486-493): after a lost Create the CR holds the finalizer, so CreatePolicy returns EntityAlreadyExists, a terminal error (generator.yaml:189) |
| iam | user | always | spec:Name (GetUser UserName) | Name nil means GetUser() for the caller's own identity | sdk.go:69-79, 172, 182-184 | Theoretical, because Name is required |
| kafka | cluster | hook | status:ARN; ListClusters(ClusterNameFilter = Name) with an exact-name match only when the adoption-policy annotation is set | NotFound without AWS call | sdk.go:73-86, 91-92; hooks.go:1183-1185, 1195-1225 | `adoption.ShouldLookupARN` = no ARN and an adoption-policy annotation (pkg/adoption/lookup.go on GitHub main; not in the sparse clone). Without the annotation, a lost Create is lost: the name is taken |
| kafka | configuration | hook | status:ARN; name lookup only with the adoption-policy annotation | NotFound without AWS call | sdk.go:71-84, 89-90; hooks.go:28-30, 44-72 | The name lookup pages through every configuration in the region (ListConfigurations has no name filter) |
| kafka | serverless_cluster | hook | status:ARN; name lookup only with the adoption-policy annotation (ListClustersV2 with an exact match) | NotFound without AWS call | sdk.go:73-86, 91-92; hooks.go:1148-1150, 1160-1210 | Same pattern as cluster |
| kinesis | stream | always | spec-or-status: one call sends spec:Name and status ARN (when present) together | Without Name/ARN, DescribeStreamSummary returns a validation error (not NotFound) | sdk.go:74-80, 204-209 | Name alone is enough, so a lost Create is found. Aside: the requeue check uses the *desired* status, `isStreamActive(r.ko.Status.StreamStatus)` (sdk.go:181), not the latest one |
| kms | alias | always | spec:Name (ListAliases over **every** alias, exact match on `alias/<name>`) | Name nil means no match after listing everything, so NotFound | sdk.go:77-106, 107-119; hooks.go:25-35 | Pages through every alias in the account/region on every reconcile |
| lambda | version | hook | status:Version (+ spec:FunctionName as Qualifier/FunctionName) | NotFound without AWS call (hook) | sdk.go:66-67, 72-73, 415-420; tpl sdk_read_one_pre_build_request | The script read this as "spec" because only FunctionName is in the required-fields check. **A lost PublishVersion becomes terminal**: the next Create lists versions (sdk.go:444), PublishVersion returns the existing version, and the controller raises a terminal "No changes were made..." error (sdk.go:472; tpl sdk_create_pre_set_output) |
| networkfirewall | firewall | always | spec-or-status: one call sends status ARN (if present) and spec:FirewallName | Name and ARN both nil: AWS error | sdk.go:69-79, 274, 284-289 | The name alone finds it after a lost Create |
| networkfirewall | firewall_policy | always | spec-or-status: status ARN + spec:FirewallPolicyName | Same | sdk.go:70-80, 280, 290-295 | — |
| networkfirewall | rule_group | always | spec-or-status: status ARN + spec:RuleGroupName + Type (+ AnalyzeRuleGroup) | Same | sdk.go:70-80, 469, 479-490 | — |
| organizations | account | hook | status:AccountID, or status:CreateAccountRequestID -> DescribeCreateAccountStatus | NotFound without AWS call | sdk.go:68-74, 78-79, 142; hooks.go:67-97 | Both keys come only from the CreateAccount response. After a lost Create, the next CreateAccount fails asynchronously (email taken) and the CR goes terminal with "account creation failed" (hooks.go:86-87). The AWS account stays unmanaged |
| rds | db_cluster | always | spec:DBClusterIdentifier | Without the identifier, the loop takes the first cluster | sdk.go:76-81, 96-603, 668-669 | — |
| rds | db_cluster_endpoint | always | spec:DBClusterEndpointIdentifier + DBClusterIdentifier | Without the endpoint id, the loop takes the cluster's first endpoint | sdk.go:73-78, 93-145, 177-181 | — |
| rds | db_cluster_snapshot | always | spec:DBClusterSnapshotIdentifier + DBClusterIdentifier (+ status SnapshotType as a filter when present) | Without the snapshot id, the loop takes the cluster's first snapshot | sdk.go:73-78, 93-229, 266-273 | Sends both DBClusterIdentifier and DBClusterSnapshotIdentifier, which the API docs say "can't be used in conjunction" (models/rds.json) |
| rds | db_instance | always | spec:DBInstanceIdentifier | Without the identifier, the loop takes the first instance | sdk.go:74-79, 94-777, 924-925 | — |
| rds | db_snapshot | always | spec:DBSnapshotIdentifier + DBInstanceIdentifier (+ status DbiResourceId/SnapshotType as filters when present) | Without the snapshot id, the loop takes the instance's first snapshot | sdk.go:73-78, 93-282, 319-329 | — |
| rds | global_cluster | always | spec:GlobalClusterIdentifier | Without the identifier, the loop takes the first global cluster | sdk.go:73-78, 93-203, 226-227 | — |
| redshift | cluster | always | spec:Identifier (DescribeClusters ClusterIdentifier) | Without the identifier, the loop takes the first cluster | sdk.go:76-81, 96-711, 746-747 | The ARN is built from Spec.Identifier (sdk.go:716-717) |
| route53 | record_set | always | spec:HostedZoneID + Name + RecordType (+ SetIdentifier); ListResourceRecordSets from StartRecordName, client-side filter | Name nil means the zone apex (valid). HostedZoneID nil: error from getHostedZoneDomain | sdk.go:79-97, 116-171, 233, 259-262, 325-326 | First page only, but it starts at the name. When Spec.SetIdentifier is nil, a record that has a SetIdentifier still matches (sdk.go:259-262: the compare only runs when the spec field is set) |
| s3 | bucket | always | spec:Name (custom: ListBuckets, exact match; ListDirectoryBuckets for directory buckets) | NotFound without AWS call | sdk.go:62 -> hook.go:163-165, 170-199, 202-223 | ListBuckets is unpaginated (no MaxBuckets/ContinuationToken) and lists every bucket in the account, in all regions, on every reconcile. AWS requires pagination for accounts with a bucket quota above 10k |
| s3tables | table | always | spec-or-status: status ARN first (TableArn only); without an ARN, the spec triplet TableBucketARN+Namespace+Name | Incomplete triplet: GetTable validation error | sdk.go:84-91, 200-210 | Recovers after a lost Create through the triplet |
| s3vectors | index | always | spec:VectorBucketName + Name (GetIndex) | AWS call without the names: validation error | sdk.go:74-80, 168-171, 181-185 | — |
| s3vectors | vector_bucket | always | spec:Name (GetVectorBucket) | Same | sdk.go:73-79, 137-140, 150-151 | — |
| sns | platform_application | always | status:ACKResourceMetadata.ARN | NotFound without AWS call (requiredFieldsMissingFromGetAttributesInput) | sdk.go:68-69, 156, 167-170 | The script saw "always" because the check has a different name (GetAttributes). The `ARNFromName(Spec.Name)` fallback (sdk.go:170) is dead code, and it would also be wrong (the real ARN is `...:app/<platform>/<name>`, manager.go:196-203). The API docs do not say whether CreatePlatformApplication is idempotent |
| sns | platform_endpoint | always | status:EndpointARN | NotFound without AWS call | sdk.go:68-69, 120, 131-132 | CreatePlatformEndpoint is documented as idempotent for the same token and attributes, so a second Create returns the same ARN |
| sns | subscription | always | status:ACKResourceMetadata.ARN | NotFound without AWS call | sdk.go:68-69, 175, 186-187 | Recovery depends on Subscribe returning the existing ARN; the model docs do not say it is idempotent |
| sns | topic | always | status:ACKResourceMetadata.ARN | NotFound without AWS call | sdk.go:69-70, 282, 293-296 | The `ARNFromName(Spec.Name)` fallback (sdk.go:296) is dead code, because the check at line 69 returns NotFound first, even though the topic ARN can be built from the name. CreateTopic is documented as idempotent by name, so a second Create returns the same ARN |
| sqs | queue | always | status:QueueURL | NotFound without AWS call | sdk.go:69-70, 216, 233-234 | GetQueueUrl(QueueName) is not used. CreateQueue returns the existing URL only if every attribute matches exactly; otherwise QueueNameExists |
| ssm | resource_data_sync | always | **other**: ListResourceDataSync(SyncType = spec), then the **first item**; SyncName is never compared | Without SyncType, lists the default type, then the first item | sdk.go:73-78, 93-166 (no `continue`), 122-123, 191-192 | **Bug**: any other sync of the same type is taken as this CR's sync, and Spec.SyncName is overwritten with that sync's name. Deleting the CR calls DeleteResourceDataSync(Spec.SyncName) on that `observed` object (sdk.go:435-436; runtime reconciler.go:1466/1485), so it can delete a sync it does not own. The List is not paginated |
| wafv2 | rule_group | always+hook | status:ID or status:ARN (+ spec Name/Scope) | NotFound without AWS call (hook) | sdk.go:69-71, 2023, 2033-2043 | After a lost Create, CreateRuleGroup with the same Name+Scope gets WAFDuplicateItemException |
| wafv2 | web_acl | hook | status:ID (+ spec Name/Scope) | NotFound without AWS call | sdk.go:69-71, 77-78, 2123, 2134-2141 | The hook accepts "ID **or** ARN", but the required-fields check needs Status.ID and the payload never sends the ARN, so an ARN alone always gives NotFound. A second Create gets WAFDuplicateItemException |

## Summary

| class | count |
|---|---|
| spec-based | 28 |
| status-based | 18 |
| spec-or-status (mixed) | 5 (kinesis stream; networkfirewall firewall, firewall_policy, rule_group: name and ARN in one call; s3tables table: ARN first, then the name triplet) |
| other | 2 (efs file_system: status ID, then CreationToken = metadata.uid, recovers; ssm resource_data_sync: first item of a List by type, name not compared) |
| **total** | **53** |

The "always" group is not really "no check". Most of these resources use `requiredFieldsMissingFromReadManyInput` (returns `false`) or `requiredFieldsMissingFromGetAttributesInput`. The 5 SNS/SQS resources have a real **status** check under the GetAttributes name, which is why the script missed them.

### Status-based (18): a lost Create response loses the resource

Recovered anyway by AWS or by the controller on the Create side:
- efs access_point: ClientToken = UID and AccessPointAlreadyExists hand back the ID.
- acmpca certificate: IdempotencyToken = UID, but only within ACM PCA's 5-minute window.
- sns topic: CreateTopic is idempotent by name (documented).
- sns platform_endpoint: CreatePlatformEndpoint is idempotent for the same token and attributes (documented).
- sqs queue: CreateQueue returns the existing URL only if every attribute matches.

Lost (duplicate, conflict, or terminal error):
- ec2 elastic_ip_address: duplicate EIP; the first one stays allocated and billed.
- ec2 flow_log: no ClientToken.
- eks pod_identity_association: the spec lookup runs only for adoption.
- iam policy: EntityAlreadyExists, terminal, by design.
- kafka cluster, configuration, serverless_cluster: the name lookup runs only with the adoption-policy annotation.
- lambda version: terminal "No changes were made".
- organizations account: the next CreateAccount fails, so the CR goes terminal.
- wafv2 rule_group, web_acl: WAFDuplicateItemException.
- sns platform_application, subscription: the API docs do not say whether a second Create is idempotent.

### Most surprising
1. **ssm resource_data_sync**: the lookup does not compare SyncName. It adopts the first sync of the same type and can delete it when the CR is deleted (ssm-controller/pkg/resource/resource_data_sync/sdk.go:93-166, 122-123, 435-436).
2. **lambda version**: a lost PublishVersion leads to a terminal error on the next Create (lambda-controller/pkg/resource/version/sdk.go:66-67, 472).
3. **sns topic / platform_application**: the `ARNFromName` fallback is dead code behind the status check (sns-controller/pkg/resource/topic/sdk.go:69, 296). For platform_application the fallback would also build the wrong ARN format.
4. **ecr repository_creation_template**: no Prefixes filter and no pagination (ecr-controller/pkg/resource/repository_creation_template/sdk.go:73-78, 216-221).
5. **wafv2 web_acl**: the hook says "ID or ARN", but the read works only with Status.ID (wafv2-controller/pkg/resource/web_acl/sdk.go:69-71, 2123).
6. **ec2 elastic_ip_address**: the PublicIP fallback is dead code (ec2-controller/pkg/resource/elastic_ip_address/sdk.go:66, 82).
7. **Unbounded List calls on every reconcile**: kms alias (all aliases), s3 bucket (unpaginated ListBuckets of the whole account), kafka configuration (all configurations, adoption only).
8. **rds db_cluster_snapshot**: sends two identifiers that the API docs call mutually exclusive (rds-controller/pkg/resource/db_cluster_snapshot/sdk.go:266-270).
