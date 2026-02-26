// ------------------------------------------------------------------
// TENANT 1: Provider Side - APIM Gateway + Foundry A (PTU Models)
// ------------------------------------------------------------------
// This template deploys the provider infrastructure in Tenant 1:
// - Log Analytics Workspace (for LLM logging)
// - Application Insights (monitoring)
// - API Management (AI Gateway)
// - Foundry A with PTU model deployments
//
// After deployment, use the outputs (gateway URL, API key) to configure
// Foundry B in Tenant 2 using main-tenant2.bicep
// ------------------------------------------------------------------

// ------------------
//    PARAMETERS
// ------------------

@description('Configuration for Foundry A (PTU models provider)')
param foundryAConfig object = {
  name: 'foundry-a-ptu'
  location: 'uksouth'
}

@description('Configuration array for model deployments')
param modelsConfig array = []

@description('SKU for the API Management instance')
param apimSku string = 'Basicv2'

@description('Configuration array for APIM subscriptions')
param apimSubscriptionsConfig array = []

@description('Path for the inference API')
param inferenceAPIPath string = 'inference'

@description('Type of inference API')
param inferenceAPIType string = 'PassThrough'

@description('Name of the AI Foundry project')
@minLength(2)
param foundryProjectName string = 'default'

@description('Unique deployment instance. Set to generate unique role assignment IDs when re-running after cleanup.')
param deploymentInstance string = ''

@description('Use API key instead of managed identity for backend authentication to Foundry A')
param useApiKeyForBackend bool = false

// ------------------
//    VARIABLES
// ------------------

var resourceSuffix = uniqueString(subscription().id, resourceGroup().id)
var apimServiceName = 'apim-${resourceSuffix}'
var azureRoles = loadJsonContent('../../modules/azure-roles.json')
var cognitiveServicesUserRoleDefinitionID = resourceId('Microsoft.Authorization/roleDefinitions', azureRoles.CognitiveServicesUser)

// Model Gateway models array with PTU metadata for static discovery
var modelGatewayModels = [for model in modelsConfig: {
  name: model.name
  properties: {
    model: {
      name: model.name
      version: model.version
      format: model.publisher
    }
    sku: {
      name: model.sku
      capacity: model.capacity
    }
  }
}]

// ------------------
//    RESOURCES
// ------------------

// 1. Log Analytics Workspace - for centralized LLM logging
module lawModule '../../modules/operational-insights/v1/workspaces.bicep' = {
  name: 'lawModule'
}

// 2. Application Insights - for monitoring and telemetry
module appInsightsModule '../../modules/monitor/v1/appinsights.bicep' = {
  name: 'appInsightsModule'
  params: {
    lawId: lawModule.outputs.id
    customMetricsOptedInType: 'WithDimensions'
  }
}

// 3. API Management - Gateway with API key auth and LLM logging
module apimModule '../../modules/apim/v3/apim.bicep' = {
  name: 'apimModule'
  params: {
    apimSku: apimSku
    apimSubscriptionsConfig: apimSubscriptionsConfig
    lawId: lawModule.outputs.id
    appInsightsId: appInsightsModule.outputs.id
    appInsightsInstrumentationKey: appInsightsModule.outputs.instrumentationKey
  }
}

// 4. Foundry A - PTU Models (provider workspace)
resource foundryA 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: '${foundryAConfig.name}-${resourceSuffix}'
  location: foundryAConfig.location
  identity: {
    type: 'SystemAssigned'
  }
  sku: {
    name: 'S0'
  }
  kind: 'AIServices'
  properties: {
    allowProjectManagement: true
    customSubDomainName: toLower('${foundryAConfig.name}-${resourceSuffix}')
    disableLocalAuth: false
    publicNetworkAccess: 'Enabled'
  }
}

// 5. Foundry A Project
resource foundryAProject 'Microsoft.CognitiveServices/accounts/projects@2025-04-01-preview' = {
  name: '${foundryProjectName}-${foundryAConfig.name}'
  parent: foundryA
  location: foundryAConfig.location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {}
}

// 6. Model Deployments in Foundry A
resource modelDeployments 'Microsoft.CognitiveServices/accounts/deployments@2025-04-01-preview' = [for model in modelsConfig: {
  name: model.name
  parent: foundryA
  sku: {
    name: model.sku
    capacity: model.capacity
  }
  properties: {
    model: {
      name: model.name
      format: model.publisher
      version: model.version
    }
    versionUpgradeOption: 'OnceCurrentVersionExpired'
    raiPolicyName: 'Microsoft.DefaultV2'
  }
}]

// 7. RBAC - Grant APIM access to Foundry A (only needed for managed identity auth)
// deploymentInstance makes the guid unique per fresh deployment, avoiding "already exists" errors
resource apimRoleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = if (!useApiKeyForBackend) {
  name: guid(resourceGroup().id, foundryA.id, 'apim-cognitive-services-user', cognitiveServicesUserRoleDefinitionID, deploymentInstance)
  scope: foundryA
  properties: {
    roleDefinitionId: cognitiveServicesUserRoleDefinitionID
    principalId: apimModule.outputs.principalId
    principalType: 'ServicePrincipal'
  }
}

// 7.5. Reference existing APIM for named value creation
resource apimService 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimServiceName
  dependsOn: [apimModule]
}

// 7.6. Named Value for Foundry A API Key (only for API key auth)
resource foundryAApiKeyNamedValue 'Microsoft.ApiManagement/service/namedValues@2024-06-01-preview' = if (useApiKeyForBackend) {
  parent: apimService
  name: 'foundry-a-api-key'
  properties: {
    displayName: 'foundry-a-api-key'
    value: foundryA.listKeys().key1
    secret: true
  }
}

// 8. APIM Inference API - Import Foundry A's API with LLM logging enabled
module inferenceAPIModule '../../modules/apim/v3/inference-api.bicep' = {
  name: 'inferenceAPIModule'
  params: {
    policyXml: useApiKeyForBackend ? loadTextContent('policy-apikey.xml') : loadTextContent('policy.xml')
    apimLoggerId: apimModule.outputs.loggerId
    appInsightsId: appInsightsModule.outputs.id
    appInsightsInstrumentationKey: appInsightsModule.outputs.instrumentationKey
    aiServicesConfig: [{
      name: foundryAConfig.name
      endpoint: foundryA.properties.endpoint
      location: foundryAConfig.location
      weight: 1
    }]
    inferenceAPIType: inferenceAPIType
    inferenceAPIPath: inferenceAPIPath
  }
  dependsOn: [
    modelDeployments
    apimRoleAssignment
    foundryAApiKeyNamedValue
  ]
}

// ------------------
//    OUTPUTS
// ------------------

// Log Analytics
output logAnalyticsWorkspaceId string = lawModule.outputs.customerId

// APIM outputs - Share these with Tenant 2 for cross-tenant connection
output apimServiceId string = apimModule.outputs.id
output apimResourceGatewayURL string = apimModule.outputs.gatewayUrl
output apimSubscriptions array = apimModule.outputs.apimSubscriptions

// Foundry A outputs
output foundryAEndpoint string = foundryA.properties.endpoint
output foundryAProjectEndpoint string = 'https://${foundryA.properties.endpoint}/api/projects/${foundryAProject.name}'

// Cross-tenant configuration outputs - Use these in Tenant 2
output modelGatewayUrl string = '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}'
// For PassThrough, don't include /openai - the SDK will append it. For typed APIs, include the endpoint path.
output modelGatewayTargetUrl string = (inferenceAPIType == 'PassThrough') ? '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}' : '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}/openai'
output modelGatewayModelsMetadata string = string(modelGatewayModels)
output foundryALocation string = foundryAConfig.location
