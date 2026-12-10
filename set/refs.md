42 resources in 16 controllers: ReadOne needs a spec field that a reference fills

| controller | resources (field) |
|---|---|
| acmpca | certificate (CertificateAuthorityARN) |
| apigateway | api_integration_response (ResourceID, RestAPIID), api_method_response (ResourceID, RestAPIID), authorizer (RestAPIID), deployment (RestAPIID), integration (ResourceID, RestAPIID), method (ResourceID, RestAPIID), resource (RestAPIID), stage (RestAPIID) |
| apigatewayv2 | api_mapping (DomainName), authorizer (APIID), deployment (APIID), integration (APIID), route (APIID), stage (APIID) |
| applicationautoscaling | scaling_policy (ResourceID) |
| athena | prepared_statement (WorkGroup) |
| bedrockagentcorecontrol | gateway_rate_limit (GatewayIdentifier), gateway_target (GatewayIdentifier), harness_endpoint (HarnessID), policy (PolicyEngineID) |
| cloudwatchlogs | delivery_destination_policy (DeliveryDestinationName) |
| codeartifact | package_group (Domain) |
| cognitoidentityprovider | resource_server (UserPoolID), user_pool_client (UserPoolID) |
| eks | access_entry (ClusterName), addon (ClusterName), capability (ClusterName), fargate_profile (ClusterName), identity_provider_config (ClusterName), nodegroup (ClusterName), pod_identity_association (ClusterName) |
| emrcontainers | job_run (VirtualClusterID) |
| kms | grant (KeyID) |
| lambda | alias (FunctionName), function_url_config (FunctionName), version (FunctionName) |
| opensearchservice | vpc_endpoint_access (DomainName) |
| prometheusservice | alert_manager_definition (WorkspaceID), logging_configuration (WorkspaceID), rule_groups_namespace (WorkspaceID) |
| s3tables | namespace (TableBucketARN) |
