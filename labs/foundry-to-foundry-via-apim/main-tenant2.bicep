// ------------------------------------------------------------------
// TENANT 2: Consumer Side - Foundry B (External Tenant)
// ------------------------------------------------------------------
// This template deploys Foundry B in an external tenant and configures
// the Model Gateway Connection to access Foundry A's models via APIM.
//
// Prerequisites:
// 1. Deploy main-tenant1.bicep in Tenant 1 first
// 2. Collect these outputs from Tenant 1:
//    - modelGatewayTargetUrl (APIM gateway URL for inference)
//    - apimSubscriptions[0].key (API key for authentication)
//    - modelGatewayModelsMetadata (available models JSON)
//    - foundryALocation (location for routing hints)
//
// Cross-tenant flow:
// Foundry B Agent → [API Key] → APIM (Tenant 1) → Foundry A (Tenant 1)
// ------------------------------------------------------------------

// ------------------
//    PARAMETERS
// ------------------

@description('Configuration for Foundry B (consumer workspace in external tenant)')
param foundryBConfig object = {
  name: 'foundry-b-agents'
  location: 'uksouth'
}

@description('Name of the AI Foundry project')
@minLength(2)
param foundryProjectName string = 'default'

@description('Name for the Model Gateway Connection')
param modelGatewayConnectionName string = 'ptu-gateway'

// Cross-tenant parameters from Tenant 1 deployment
@description('APIM Gateway URL from Tenant 1 (modelGatewayTargetUrl output)')
param apimGatewayTargetUrl string

@description('API Key from Tenant 1 APIM subscription')
@secure()
param apimApiKey string

@description('Models metadata JSON from Tenant 1 (modelGatewayModelsMetadata output)')
param modelsMetadata string = '[]'

@description('Location of Foundry A in Tenant 1 (for routing hints)')
param foundryALocation string = 'uksouth'

// ------------------
//    VARIABLES
// ------------------

var resourceSuffix = uniqueString(subscription().id, resourceGroup().id)

// Azure AI Developer role - required to create agents
// https://learn.microsoft.com/azure/role-based-access-control/built-in-roles/ai-machine-learning#azure-ai-developer
var azureAIDeveloperRoleId = '64702f94-c441-49e6-a78b-ef80e0188fee'

// ------------------
//    RESOURCES
// ------------------

// 1. Foundry B - Consumer workspace (no model deployments)
resource foundryB 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: '${foundryBConfig.name}-${resourceSuffix}'
  location: foundryBConfig.location
  identity: {
    type: 'SystemAssigned'
  }
  sku: {
    name: 'S0'
  }
  kind: 'AIServices'
  properties: {
    allowProjectManagement: true
    customSubDomainName: toLower('${foundryBConfig.name}-${resourceSuffix}')
    disableLocalAuth: false
    publicNetworkAccess: 'Enabled'
  }
}

// 2. Foundry B Project
resource foundryBProject 'Microsoft.CognitiveServices/accounts/projects@2025-04-01-preview' = {
  name: '${foundryProjectName}-${foundryBConfig.name}'
  parent: foundryB
  location: foundryBConfig.location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {}
}

// 3. Model Gateway Connection - Cross-tenant connection to APIM in Tenant 1
// Using ModelGateway category (not ApiManagement) because APIM uses a custom domain.
// The ApiManagement category does not support custom domain names on APIM.
resource modelGatewayConnection 'Microsoft.CognitiveServices/accounts/connections@2025-04-01-preview' = {
  parent: foundryB
  name: modelGatewayConnectionName
  properties: {
    authType: 'ApiKey'
    // ModelGateway category for custom domain APIM endpoints
    category: 'ModelGateway'
    // Target URL points to APIM gateway in Tenant 1 (custom domain)
    target: apimGatewayTargetUrl
    // Share with all projects in this Foundry workspace
    isSharedToAll: true
    credentials: {
      // API key from Tenant 1 APIM subscription
      key: apimApiKey
    }
    metadata: {
      // ApiType determines the API format
      ApiType: 'Azure'
      // API version for inference requests
      inferenceAPIVersion: '2025-04-01-preview'
      // Location hint for cross-tenant routing
      Location: foundryALocation
      // Deployment name is included in the URL path
      deploymentInPath: 'true'
      // Static model discovery - models available via the cross-tenant gateway
      models: modelsMetadata
    }
  }
}

// 4. Grant current user Azure AI Developer role on Foundry B
// Required for creating agents via the Azure AI Projects SDK
resource userAIDeveloperRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryB.id, 'AzureAIDeveloper', resourceSuffix)
  scope: foundryB
  properties: {
    principalId: deployer().objectId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', azureAIDeveloperRoleId)
    principalType: 'User'
  }
}

// ------------------
//    OUTPUTS
// ------------------

// Foundry B outputs
output foundryBEndpoint string = foundryB.properties.endpoint
output foundryBProjectEndpoint string = '${foundryB.properties.endpoint}/api/projects/${foundryBProject.name}'

// Model Gateway outputs
output modelGatewayConnectionName string = modelGatewayConnection.name
output modelGatewayTargetUrl string = apimGatewayTargetUrl
