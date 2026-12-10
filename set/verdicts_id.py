"""Manual verdicts for the resources that #3177 did not settle: Create sends no
idempotency token (cls "id?/none") or one that is new on every call (cls
"id?/call", which does not help across reconciles), and the next reconcile
finds the resource only by an ID that AWS assigns and the controller stores in
the CR status. So the question is only: if the Create response is lost and the
controller calls Create again with the same input, does AWS refuse because
something unique already exists (STUCK), create a second resource (DUPLICATE),
or does the documentation not say (UNKNOWN)? Three operations are idempotent
by their input without any token (SAFE).

Each row has the same shape as verdicts.py: controller, Kind, SDK service
package, Create operation, token ("none" or "per call"), how the next reconcile
looks the resource up, verdict, what AWS documents, keys of extra links.

Quotes come from the operation's API Reference page unless an EXTRA link is
named; that page is PAGE[svc] with the operation name, or OP_PAGE for the REST
references (API Gateway v2, MSK) that have one page per path. Pages fetched
2026-12-10.

Rules used: STUCK only where a page states a unique key (or an "already
exists" error tied to the request); DUPLICATE where the request has no name or
other key, or a page says each call creates a new one; UNKNOWN where a name is
sent and no page says whether it must be unique. A generic ConflictException
alone is not counted as a uniqueness rule (API Gateway v2 lists "The resource
already exists." on every POST, CreateDeployment included).
"""

PAGE = {
    'acm': 'acm/latest/APIReference/API_{}',
    'apigateway': 'apigateway/latest/api/API_{}',
    'backup': 'aws-backup/latest/devguide/API_{}',
    'bedrock': 'bedrock/latest/APIReference/API_{}',
    'bedrockagent': 'bedrock/latest/APIReference/API_agent_{}',
    'bedrockagentcorecontrol': 'bedrock-agentcore-control/latest/APIReference/API_{}',
    'cloudfront': 'cloudfront/latest/APIReference/API_{}',
    'cloudwatchlogs': 'AmazonCloudWatchLogs/latest/APIReference/API_{}',
    'cognitoidentityprovider': 'cognito-user-identity-pools/latest/APIReference/API_{}',
    'dynamodb': 'amazondynamodb/latest/APIReference/API_{}',
    'ec2': 'AWSEC2/latest/APIReference/API_{}',
    'efs': 'efs/latest/ug/API_{}',
    'elasticloadbalancingv2': 'elasticloadbalancing/latest/APIReference/API_{}',
    'emrcontainers': 'emr-on-eks/latest/APIReference/API_{}',
    'fsx': 'fsx/latest/APIReference/API_{}',
    'iam': 'IAM/latest/APIReference/API_{}',
    'kms': 'kms/latest/APIReference/API_{}',
    'lambda': 'lambda/latest/api/API_{}',
    'networkmanager': 'networkmanager/latest/APIReference/API_{}',
    'organizations': 'organizations/latest/APIReference/API_{}',
    'rbin': 'recyclebin/latest/APIReference/API_{}',
    'route53resolver': 'Route53/latest/APIReference/API_route53resolver_{}',
    's3files': 'AmazonS3/latest/API/API_S3Files_{}',
    's3tables': 'AmazonS3/latest/API/API_s3Buckets_{}',
    'sagemaker': 'sagemaker/latest/APIReference/API_{}',
    'sfn': 'step-functions/latest/apireference/API_{}',
    'ssm': 'systems-manager/latest/APIReference/API_{}',
    'wafv2': 'waf/latest/APIReference/API_{}',
}
OP_PAGE = {
    ('apigatewayv2', 'CreateApi'): 'apigatewayv2/latest/api-reference/apis',
    ('apigatewayv2', 'CreateApiMapping'): 'apigatewayv2/latest/api-reference/domainnames-domainname-apimappings',
    ('apigatewayv2', 'CreateAuthorizer'): 'apigatewayv2/latest/api-reference/apis-apiid-authorizers',
    ('apigatewayv2', 'CreateDeployment'): 'apigatewayv2/latest/api-reference/apis-apiid-deployments',
    ('apigatewayv2', 'CreateIntegration'): 'apigatewayv2/latest/api-reference/apis-apiid-integrations',
    ('apigatewayv2', 'CreateRoute'): 'apigatewayv2/latest/api-reference/apis-apiid-routes',
    ('apigatewayv2', 'CreateVpcLink'): 'apigatewayv2/latest/api-reference/vpclinks',
    ('kafka', 'CreateCluster'): 'msk/1.0/apireference/clusters',
    ('kafka', 'CreateConfiguration'): 'msk/1.0/apireference/configurations',
    ('kafka', 'CreateClusterV2'): 'MSK/2.0/APIReference/v2-clusters',
    ('kafka', 'CreateVpcConnection'): 'msk/1.0/apireference/vpc-connection',
}

EXTRA = {
    'ec2err': ('EC2 error codes', 'https://docs.aws.amazon.com/AWSEC2/latest/APIReference/errors-overview.html'),
    'vpcq': ('Amazon VPC quotas', 'https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html'),
    'vpccidr': ('VPC CIDR blocks', 'https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html'),
    'tgwq': ('Transit Gateway quotas', 'https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html'),
    'peering': ('How VPC peering connections work', 'https://docs.aws.amazon.com/vpc/latest/peering/vpc-peering-basics.html'),
    'bkpsel': ('BackupSelection', 'https://docs.aws.amazon.com/aws-backup/latest/devguide/API_BackupSelection.html'),
    'cfvpcoec': ('VpcOriginEndpointConfig', 'https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_VpcOriginEndpointConfig.html'),
    'emrreg': ('EMR on EKS: register the EKS cluster', 'https://docs.aws.amazon.com/emr/latest/EMR-on-EKS-DevelopmentGuide/setting-up-registration.html'),
    'fsxzfsvol': ('FSx for OpenZFS: creating volumes', 'https://docs.aws.amazon.com/fsx/latest/OpenZFSGuide/creating-volumes.html'),
    'orgcas': ('CreateAccountStatus', 'https://docs.aws.amazon.com/organizations/latest/APIReference/API_CreateAccountStatus.html'),
    's3fbp': ('S3 Files best practices', 'https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-files-best-practices.html'),
    's3fmt': ('S3 Files: creating mount targets', 'https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-files-mount-targets-creating.html'),
    's3tname': ('S3 Tables naming rules', 'https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-tables-buckets-naming.html'),
    'smmulti': ('SageMaker AI: multiple domains', 'https://docs.aws.amazon.com/sagemaker/latest/dg/domain-multiple.html'),
    'smonboard': ('SageMaker AI: custom domain setup', 'https://docs.aws.amazon.com/sagemaker/latest/dg/onboard-custom.html'),
}

# verdict: DUPLICATE, STUCK, SAFE, UNKNOWN (same meaning as verdicts.py).
R = [
 # ctrl, Kind, svc, op, token, lookup, verdict, AWS behaviour (quote), extra link keys
 ('acm','AcmeDomainValidation','acm','CreateAcmeDomainValidation','per call','status ARN','UNKNOWN',
  'Keyed by endpoint ARN + `DomainName`; the page does not say whether a second validation of the same domain is rejected. Its `ConflictException` is about a resource "already being created or updated".',[]),

 ('apigateway','APIKey','apigateway','CreateApiKey','none','status ID','UNKNOWN',
  '`name` (optional): "The name of the ApiKey."; no uniqueness rule. `ConflictException` is generic: "The request configuration has conflicts."',[]),
 ('apigateway','Authorizer','apigateway','CreateAuthorizer','none','status ID','UNKNOWN',
  '`name`: "The name of the authorizer."; no uniqueness rule within the RestApi, only the generic `ConflictException`.',[]),
 ('apigateway','Deployment','apigateway','CreateDeployment','none','status ID','DUPLICATE',
  'No name in the request: "Creates a Deployment resource, which makes a specified RestApi callable over the internet." A second call adds a second deployment.',[]),
 ('apigateway','Resource','apigateway','CreateResource','none','status ID','UNKNOWN',
  'Keyed by `parentId` + `pathPart` ("The last path segment for this resource."); the page does not say a second resource with the same path part under the same parent is rejected, only the generic `ConflictException`.',[]),
 ('apigateway','RestAPI','apigateway','CreateRestApi','none','status ID','UNKNOWN',
  'Only the ID is said to be unique: "This identifier is unique across all of your APIs in API Gateway." `name` is "The name of the RestApi." with no uniqueness rule.',[]),
 ('apigateway','VPCLink','apigateway','CreateVpcLink','none','status ID','UNKNOWN',
  '`name`: "The name used to label and identify the VPC link."; no uniqueness rule for the name or the target NLB ARNs.',[]),

 ('apigatewayv2','API','apigatewayv2','CreateApi','none','status APIID','UNKNOWN',
  '`name`: "The name of the API."; no uniqueness rule. "409 ConflictException The resource already exists." is listed on every POST of this reference, CreateDeployment included, so it names no key.',[]),
 ('apigatewayv2','APIMapping','apigatewayv2','CreateApiMapping','none','status APIMappingID','UNKNOWN',
  'Keyed by domain name + `apiMappingKey` ("The API mapping key."); the reference does not say a key can be mapped only once.',[]),
 ('apigatewayv2','Authorizer','apigatewayv2','CreateAuthorizer','none','status AuthorizerID','UNKNOWN',
  '`name`: "The name of the authorizer."; no uniqueness rule.',[]),
 ('apigatewayv2','Deployment','apigatewayv2','CreateDeployment','none','status DeploymentID','DUPLICATE',
  'No name in the request: "Creates a Deployment for an API."',[]),
 ('apigatewayv2','Integration','apigatewayv2','CreateIntegration','none','status IntegrationID','DUPLICATE',
  'No name in the request: "Creates an Integration." Each call adds an integration to the API.',[]),
 ('apigatewayv2','Route','apigatewayv2','CreateRoute','none','status RouteID','UNKNOWN',
  '`routeKey`: "For HTTP APIs, the route key can be either $default, or a combination of an HTTP method and resource path, for example, GET /pets." The reference does not say a route key is unique per API.',[]),
 ('apigatewayv2','VPCLink','apigatewayv2','CreateVpcLink','none','status VPCLinkID','UNKNOWN',
  '`name`: "The name of the VPC link."; no uniqueness rule.',[]),

 ('backup','BackupPlan','backup','CreateBackupPlan','per call','status ID','STUCK',
  '"If you call CreateBackupPlan with a plan that already exists, you receive an AlreadyExistsException exception." A retry sends the same plan, so it is that case whichever of name or document is the key (the page does not say; #3177 left it UNKNOWN).',[]),
 ('backup','BackupSelection','backup','CreateBackupSelection','per call','status ID','UNKNOWN',
  '`AlreadyExistsException` is listed; `SelectionName` is "The display name of a resource selection document." with no uniqueness rule.',['bkpsel']),

 ('bedrock','InferenceProfile','bedrock','CreateInferenceProfile','per call','status ARN','UNKNOWN',
  '`inferenceProfileName`: "A name for the inference profile."; no uniqueness rule. `ConflictException` is generic.',[]),
 ('bedrockagent','Agent','bedrockagent','CreateAgent','per call','status AgentID','UNKNOWN',
  '`agentName`: "A name for the agent that you create."; no uniqueness rule. `ConflictException` (409) is generic.',[]),
 ('bedrockagentcorecontrol','AgentRuntime','bedrockagentcorecontrol','CreateAgentRuntime','per call','status AgentRuntimeID','UNKNOWN',
  '`agentRuntimeName`: "The name of the AgentCore Runtime."; no uniqueness rule. The ID is the name plus a generated suffix.',[]),
 ('bedrockagentcorecontrol','Harness','bedrockagentcorecontrol','CreateHarness','per call','status HarnessID','UNKNOWN',
  '`harnessName`: "The name of the harness."; no uniqueness rule.',[]),
 ('bedrockagentcorecontrol','PolicyEngine','bedrockagentcorecontrol','CreatePolicyEngine','per call','status ID','UNKNOWN',
  'The name "identifies the policy engine and cannot be changed after creation"; uniqueness is not stated.',[]),

 ('cloudfront','CachePolicy','cloudfront','CreateCachePolicy','none','status ID','STUCK',
  '`CachePolicyAlreadyExists`: "A cache policy with this name already exists. You must provide a unique name."',[]),
 ('cloudfront','ConnectionGroup','cloudfront','CreateConnectionGroup','none','status ID','STUCK',
  'Name: "Enter a friendly identifier that is unique within your AWS account."; `EntityAlreadyExists`.',[]),
 ('cloudfront','DistributionTenant','cloudfront','CreateDistributionTenant','none','status ID','STUCK',
  'Name: "Enter a friendly identifier that is unique within your AWS account." The domains also collide: `CNAMEAlreadyExists` "The CNAME specified is already defined for CloudFront."',[]),
 ('cloudfront','OriginAccessControl','cloudfront','CreateOriginAccessControl','none','status ID','STUCK',
  '`OriginAccessControlAlreadyExists`: "An origin access control with the specified parameters already exists." A retry repeats every parameter; the page does not say which one is the key.',[]),
 ('cloudfront','OriginRequestPolicy','cloudfront','CreateOriginRequestPolicy','none','status ID','STUCK',
  '`OriginRequestPolicyAlreadyExists`: "An origin request policy with this name already exists. You must provide a unique name."',[]),
 ('cloudfront','ResponseHeadersPolicy','cloudfront','CreateResponseHeadersPolicy','none','status ID','STUCK',
  'Name: "The name must be unique for response headers policies in this AWS account."',[]),
 ('cloudfront','VPCOrigin','cloudfront','CreateVpcOrigin','none','status ID','UNKNOWN',
  '`EntityAlreadyExists` ("The entity already exists. You must provide a unique entity.") is listed, but the page does not say which field is unique; the endpoint config `Name` has no rule.',['cfvpcoec']),

 ('cloudwatchlogs','Delivery','cloudwatchlogs','CreateDelivery','none','status ID','UNKNOWN',
  'A delivery pairs "exactly one delivery source and one delivery destination"; `ConflictException`: "This operation attempted to create a resource that already exists." The page does not say a second delivery for the same pair is that conflict.',[]),

 ('cognitoidentityprovider','UserPool','cognitoidentityprovider','CreateUserPool','none','status ID','UNKNOWN',
  '`PoolName`: "A friendly name for your user pool."; no uniqueness rule.',[]),
 ('cognitoidentityprovider','UserPoolClient','cognitoidentityprovider','CreateUserPoolClient','none','status ID','UNKNOWN',
  '`ClientName`: "A friendly name for the app client that you want to create."; no uniqueness rule.',[]),

 ('dynamodb','Backup','dynamodb','CreateBackup','none','status ARN','DUPLICATE',
  '"Each time you create an on-demand backup, the entire table data is backed up. There is no limit to the number of on-demand backups that can be taken." `BackupName` has no uniqueness rule.',[]),

 ('ec2','DHCPOptions','ec2','CreateDhcpOptions','none','status DHCPOptionsID','DUPLICATE',
  'No name in the request: "Creates a custom set of DHCP options."',[]),
 ('ec2','InternetGateway','ec2','CreateInternetGateway','none','status InternetGatewayID','DUPLICATE',
  'No name in the request: "Creates an internet gateway for use with a VPC." The controller attaches the second one; the first stays detached.',[]),
 ('ec2','SecurityGroup','ec2','CreateSecurityGroup','none','status ID','STUCK',
  '"You can\'t have two security groups for the same VPC with the same name." `GroupName`: "Names are case-insensitive and must be unique within the VPC." Error `InvalidGroup.Duplicate`.',['ec2err']),
 ('ec2','Subnet','ec2','CreateSubnet','none','status SubnetID','STUCK',
  '"A subnet CIDR block must not overlap the CIDR block of an existing subnet in the VPC." Error `InvalidSubnet.Conflict`: "The specified CIDR block conflicts with that of another subnet in your VPC."',['ec2err']),
 ('ec2','TransitGateway','ec2','CreateTransitGateway','none','status TransitGatewayID','DUPLICATE',
  'No name in the request (description and options only): "Creates a transit gateway."',[]),
 ('ec2','TransitGatewayVPCAttachment','ec2','CreateTransitGatewayVpcAttachment','none','status ID','STUCK',
  '"A transit gateway cannot have more than one VPC attachment to the same VPC." (Transit Gateway quotas; the API page does not say it).',['tgwq']),
 ('ec2','VPC','ec2','CreateVpc','none','status VPCID','DUPLICATE',
  'No name in the request; a CIDR only has to be free inside its own VPC ("The CIDR block must not overlap with any existing CIDR block that\'s associated with the VPC."). Each copy counts against "VPCs per Region 5".',['vpccidr','vpcq']),
 ('ec2','VPCPeeringConnection','ec2','CreateVpcPeeringConnection','none','status VPCPeeringConnectionID','STUCK',
  '"You cannot have more than one VPC peering connection between two VPCs at the same time." Error `VpcPeeringConnectionAlreadyExists`: "A VPC peering connection between the VPCs already exists."',['peering','ec2err']),

 ('efs','MountTarget','efs','CreateMountTarget','none','status MountTargetID','STUCK',
  '"you can create mount targets for a file system in only one VPC, and there can be only one mount target per Availability Zone." Error `MountTargetConflict` (409).',[]),

 ('elbv2','Listener','elasticloadbalancingv2','CreateListener','none','status ARN','SAFE',
  '"This operation is idempotent, which means that it completes at most one time. If you attempt to create multiple listeners with the same settings, each call succeeds." Idempotent by settings, no token; other settings on the same port fail with `DuplicateListener`.',[]),
 ('elbv2','Rule','elasticloadbalancingv2','CreateRule','none','status ARN','STUCK',
  '`Priority`: "A listener can\'t have multiple rules with the same priority." Error `PriorityInUse`.',[]),

 ('emrcontainers','VirtualCluster','emrcontainers','CreateVirtualCluster','per call','status ID','STUCK',
  '"Each virtual cluster must have a unique name across all the EKS clusters. If two virtual clusters have the same name, the deployment process will fail even if the two virtual clusters belong to different EKS clusters." (EMR on EKS guide; the API page lists no conflict error; #3177 left it UNKNOWN).',['emrreg']),

 ('fsx','Backup','fsx','CreateBackup','per call','status ID','DUPLICATE',
  'No name in the request; only the token prevents it: "By using the idempotent operation, you can retry a CreateBackup operation without the risk of creating an extra backup."',[]),
 ('fsx','Snapshot','fsx','CreateSnapshot','per call','status ID','UNKNOWN',
  '`Name`: "The name of the snapshot."; no uniqueness rule. Only a matching token returns the existing snapshot.',[]),
 ('fsx','StorageVirtualMachine','fsx','CreateStorageVirtualMachine','per call','status ID','UNKNOWN',
  '`Name`: "The name of the SVM."; no uniqueness rule.',[]),
 ('fsx','Volume','fsx','CreateVolume','per call','status ID','STUCK',
  'OpenZFS: "The name must be unique among all the volume names on the same parent volume on the same file system." (OpenZFS guide). ONTAP volumes: not documented.',['fsxzfsvol']),

 ('iam','OpenIDConnectProvider','iam','CreateOpenIDConnectProvider','none','status ARN','STUCK',
  '`Url`: "You cannot register the same provider multiple times in a single AWS account. If you try to submit a URL that has already been used for an OpenID Connect provider in the AWS account, you will get an error." `EntityAlreadyExists`.',[]),
 ('iam','Policy','iam','CreatePolicy','none','status ARN','STUCK',
  '`PolicyName`: "IAM user, group, role, and policy names must be unique within the account." `EntityAlreadyExists` (409). The controller derives the ARN from the name only before it holds the finalizer, so the retry fails (terminal).',[]),
 ('iam','ServiceLinkedRole','iam','CreateServiceLinkedRole','none','status RoleName','STUCK',
  '`CustomSuffix`: "If you make multiple requests for the same service, then you must supply a different CustomSuffix for each request. Otherwise the request fails with a duplicate role name error."',[]),
 ('iam','WorkloadIdentityProvider','iam','CreateWorkloadIdentityProvider','none','status ARN','STUCK',
  '"The provider\'s name must be unique within the collection it is created in. A name conflict returns EntityAlreadyExistsException."',[]),
 ('iam','WorkloadIdentityTemplate','iam','CreateWorkloadIdentityTemplate','none','status ARN','STUCK',
  '`Name` "is the leaf of the template\'s own resource ARN"; "A template that is deleted and recreated under the same name keeps the ARN but gets a new identifier." Uniqueness follows from the ARN, it is not stated; `EntityAlreadyExists` is listed.',[]),

 ('kafka','Cluster','kafka','CreateCluster','none','status ARN','STUCK',
  '409: "This cluster name already exists. Retry your request using another name."',[]),
 ('kafka','Configuration','kafka','CreateConfiguration','none','status ARN','STUCK',
  '409 on POST /v1/configurations: "This cluster name already exists. Retry your request using another name." (wording copied from clusters; the only conflict listed).',[]),
 ('kafka','ServerlessCluster','kafka','CreateClusterV2','none','status ARN','STUCK',
  '409: "HTTP Status Code 409: Conflict. This cluster name already exists."',[]),
 ('kafka','VPCConnection','kafka','CreateVpcConnection','none','status ARN','UNKNOWN',
  'Keyed by target cluster ARN + VPC, no name; the reference lists no 409 and does not say a second connection from the same VPC is rejected.',[]),

 ('kms','Grant','kms','CreateGrant','none','status GrantID','DUPLICATE',
  '"When this value is absent, all CreateGrant requests result in a new grant with a unique GrantId even if all the supplied parameters are identical." With `spec.name` set it is SAFE: "if the grant already exists, the original GrantId is returned without creating a new grant."',[]),
 ('kms','Key','kms','CreateKey','none','status KeyID','DUPLICATE',
  'No name (aliases are separate): "Creates a unique customer managed KMS key in your AWS account and Region."',[]),

 ('lambda','CodeSigningConfig','lambda','CreateCodeSigningConfig','none','status ARN','DUPLICATE',
  'No name in the request (publishers, policies, description): "Creates a code signing configuration."',[]),
 ('lambda','EventSourceMapping','lambda','CreateEventSourceMapping','none','status UUID','UNKNOWN',
  'Keyed by event source + function; `ResourceConflictException` "The resource already exists, or another operation is in progress." does not say which mappings count as the same.',[]),
 ('lambda','LayerVersion','lambda','PublishLayerVersion','none','status VersionNumber','DUPLICATE',
  '"Each time you call PublishLayerVersion with the same layer name, a new version is created."',[]),

 ('networkmanager','GlobalNetwork','networkmanager','CreateGlobalNetwork','none','status GlobalNetworkID','DUPLICATE',
  'Description and tags only: "Creates a new, empty global network."',[]),

 ('organizations','Account','organizations','CreateAccount','none','status AccountID','STUCK',
  '`Email`: "This email address must not already be associated with another AWS account." The call is asynchronous: the second request is accepted and its status fails with `EMAIL_ALREADY_EXISTS`.',['orgcas']),
 ('organizations','OrganizationalUnit','organizations','CreateOrganizationalUnit','none','status ID','STUCK',
  '`DuplicateOrganizationalUnitException`: "An OU with the same name already exists." (the request carries `ParentId`; the scope is not stated).',[]),

 ('recyclebin','Rule','rbin','CreateRule','none','status Identifier','DUPLICATE',
  'No name in the request (resource type, tags, retention): "Creates a Recycle Bin retention rule."',[]),

 ('route53resolver','ResolverQueryLogConfig','route53resolver','CreateResolverQueryLogConfig','per call','status ID','UNKNOWN',
  '`Name`: "The name that you want to give the query logging configuration."; no uniqueness rule. `ResourceExistsException` is listed without saying what makes a duplicate.',[]),
 ('route53resolver','ResolverQueryLogConfigAssociation','route53resolver','AssociateResolverQueryLogConfig','none','status ID','UNKNOWN',
  'Keyed by configuration + VPC: "To associate more than one VPC with a configuration, submit one AssociateResolverQueryLogConfig request for each VPC." `ResourceExistsException` is listed; a second association of the same pair is not described.',[]),
 ('route53resolver','ResolverRuleAssociation','route53resolver','AssociateResolverRule','none','status ID','UNKNOWN',
  'Keyed by rule ID + VPC ID; `ResourceExistsException` is listed, but the page does not say a rule can be associated with a VPC only once.',[]),

 ('s3files','FileSystem','s3files','CreateFileSystem','per call','status FileSystemID','UNKNOWN',
  'Several file systems per bucket are allowed ("multiple file systems scoped to different specific prefixes within the same bucket"); the same prefix twice is not documented.',['s3fbp']),
 ('s3files','MountTarget','s3files','CreateMountTarget','none','status ID','STUCK',
  '"you can create a maximum of one mount target per Availability Zone" (S3 Files guide); the API page only lists `ConflictException`, which "can occur when trying to create a resource that already exists".',['s3fmt']),

 ('s3tables','TableBucket','s3tables','CreateTableBucket','none','status ARN','STUCK',
  '"the name must be unique for your account in the chosen Region." (S3 Tables naming rules; the API page does not say it).',['s3tname']),

 ('sagemaker','Domain','sagemaker','CreateDomain','none','status DomainID','UNKNOWN',
  '"Amazon SageMaker AI supports the creation of multiple Amazon SageMaker AI domains in a single AWS Region for each account." The console asks "enter a unique name for your domain"; no page says a duplicate `DomainName` is rejected.',['smmulti','smonboard']),

 ('sfn','Activity','sfn','CreateActivity','none','status ARN','SAFE',
  '"CreateActivity is an idempotent API. Subsequent requests won’t create a duplicate resource if it was already created. CreateActivity\'s idempotency check is based on the activity name." Idempotent by name, no token.',[]),
 ('sfn','StateMachine','sfn','CreateStateMachine','none','status ARN','SAFE',
  '"CreateStateMachine is an idempotent API. Subsequent requests won’t create a duplicate resource if it was already created." The check covers name, definition, type, logging, tracing and encryption; if the spec changed before the retry, `StateMachineAlreadyExists` (STUCK).',[]),
 ('sfn','StateMachineAlias','sfn','CreateStateMachineAlias','none','status ARN','SAFE',
  '"Requests that contain the same values for these parameters return a successful idempotent response without creating a duplicate resource." (stateMachineArn, description, name, routingConfiguration).',[]),

 ('ssm','PatchBaseline','ssm','CreatePatchBaseline','none','status BaselineID','UNKNOWN',
  '`Name`: "The name of the patch baseline."; no uniqueness rule. `ClientToken` comes from the spec and is unset by default.',[]),

 ('wafv2','IPSet','wafv2','CreateIPSet','none','status ID','UNKNOWN',
  '`WAFDuplicateItemException` ("the resource that you tried to save is a duplicate of an existing one") is listed, but the page does not say `Name` is unique within a scope.',[]),
 ('wafv2','WebACL','wafv2','CreateWebACL','none','status ID','UNKNOWN',
  'Same `WAFDuplicateItemException`; uniqueness of `Name` within a scope is not stated.',[]),
]


if __name__ == '__main__':
    from collections import Counter
    c = Counter(r[6] for r in R)
    print(f'{len(R)} rows: ' + ', '.join(f'{k} {v}' for k, v in sorted(c.items())))
    for v in ('DUPLICATE', 'STUCK', 'SAFE'):
        print(f'{v}: ' + ', '.join(f'{r[0]} {r[1]}' for r in R if r[6] == v))
