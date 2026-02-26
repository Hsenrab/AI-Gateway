// ------------------
//    PARAMETERS
// ------------------

@description('Configuration array for AI Services - Foundry A (PTU models) and Foundry B (consumer)')
param aiServicesConfig array = []

@description('Configuration array for model deployments (deployed to Foundry A)')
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
param foundryProjectName string = 'default'

@description('Use API key authentication for APIM → Foundry A backend (false = use managed identity)')
param useApiKeyForBackend bool = false

// ------------------
//    VARIABLES
// ------------------

var resourceSuffix = uniqueString(subscription().id, resourceGroup().id)
var apimServiceName = 'apim-${resourceSuffix}'

// Model Gateway models array with PTU metadata for static discovery
// This includes pretend PTU deployment information
var modelGatewayModels = [for model in modelsConfig: {
  name: model.name
  properties: {
    model: {
      name: model.name
      version: model.version
      format: model.publisher
    }
    // PTU metadata for static model discovery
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

// 4. AI Foundry - Both workspaces (A: PTU models, B: consumer)
module foundryModule '../../modules/cognitive-services/v3/foundry.bicep' = {
  name: 'foundryModule'
  params: {
    aiServicesConfig: aiServicesConfig
    modelsConfig: modelsConfig
    apimPrincipalId: apimModule.outputs.principalId
    foundryProjectName: foundryProjectName
    appInsightsId: appInsightsModule.outputs.id
    appInsightsInstrumentationKey: appInsightsModule.outputs.instrumentationKey
  }
}

// 5. Reference Foundry B (the consumer workspace) for Model Gateway Connection
resource foundryB 'Microsoft.CognitiveServices/accounts@2025-04-01-preview' existing = {
  name: '${aiServicesConfig[1].name}-${resourceSuffix}'
  scope: resourceGroup()
  dependsOn: [foundryModule]
}

// 5b. Reference Foundry A for API key retrieval (when using API key auth)
resource foundryA 'Microsoft.CognitiveServices/accounts@2025-04-01-preview' existing = {
  name: '${aiServicesConfig[0].name}-${resourceSuffix}'
  scope: resourceGroup()
  dependsOn: [foundryModule]
}

// 5c. Reference existing APIM for named value creation
resource apimService 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimServiceName
  dependsOn: [apimModule]
}

// 5d. Named value for Foundry A API key (only when using API key auth)
resource foundryAApiKeyNamedValue 'Microsoft.ApiManagement/service/namedValues@2024-06-01-preview' = if (useApiKeyForBackend) {
  parent: apimService
  name: 'foundry-a-api-key'
  properties: {
    displayName: 'foundry-a-api-key'
    value: foundryA.listKeys().key1
    secret: true
  }
}

// 6. APIM Inference API - Import Foundry A's API with LLM logging enabled
// Auth method depends on useApiKeyForBackend parameter:
// - false (default): Uses managed identity (required when tenant enforces disableLocalAuth)
// - true: Uses API key from named value
module inferenceAPIModule '../../modules/apim/v3/inference-api.bicep' = {
  name: 'inferenceAPIModule'
  params: {
    policyXml: useApiKeyForBackend ? loadTextContent('policy-apikey.xml') : loadTextContent('policy.xml')
    apimLoggerId: apimModule.outputs.loggerId
    appInsightsId: appInsightsModule.outputs.id
    appInsightsInstrumentationKey: appInsightsModule.outputs.instrumentationKey
    // Only include Foundry A (index 0) as the backend - PTU models
    aiServicesConfig: [foundryModule.outputs.extendedAIServicesConfig[0]]
    inferenceAPIType: inferenceAPIType
    inferenceAPIPath: inferenceAPIPath
  }
  dependsOn: useApiKeyForBackend ? [foundryAApiKeyNamedValue] : []
}

// 7. Model Gateway Connection - Connect Foundry B to APIM for accessing Foundry A's PTU models
// Using the BYO Gateway preview feature with category "ApiManagement"
// Reference: https://learn.microsoft.com/azure/ai-foundry/agents/how-to/ai-gateway
resource modelGatewayConnection 'Microsoft.CognitiveServices/accounts/connections@2025-04-01-preview' = {
  parent: foundryB
  name: 'ptu-gateway'
  properties: {
    authType: 'ApiKey'
    // ApiManagement category provides intelligent defaults and APIM-specific handling
    category: 'ApiManagement'
    // APIM gateway URL pointing to the inference API (which routes to Foundry A)
    target: '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}/openai'
    // Share with all projects in this Foundry workspace
    isSharedToAll: true
    credentials: {
      key: apimModule.outputs.apimSubscriptions[0].key
    }
    metadata: {
      // ApiType determines the API format (Azure = Azure OpenAI format)
      ApiType: 'Azure'
      // API version for inference requests
      inferenceAPIVersion: '2025-04-01-preview'
      // Location for regional routing hints
      Location: aiServicesConfig[0].location
      // Deployment name is included in the URL path
      deploymentInPath: 'true'
      // Static model discovery - PTU models from Foundry A
      // This allows Foundry B to know which models are available via the gateway
      models: string(modelGatewayModels)
      // APIM default endpoints (optional - these are the intelligent defaults)
      // listDeploymentsPath: '/deployments'
      // getDeploymentPath: '/deployments/{deploymentName}'
    }
  }
  dependsOn: [
    inferenceAPIModule
  ]
}

// ------------------
//    OUTPUTS
// ------------------

// Log Analytics
output logAnalyticsWorkspaceId string = lawModule.outputs.customerId

// APIM outputs
output apimServiceId string = apimModule.outputs.id
output apimResourceGatewayURL string = apimModule.outputs.gatewayUrl
output apimSubscriptions array = apimModule.outputs.apimSubscriptions

// Foundry A outputs (PTU Models)
output foundryAEndpoint string = foundryModule.outputs.extendedAIServicesConfig[0].endpoint
output foundryAProjectEndpoint string = foundryModule.outputs.extendedAIServicesConfig[0].foundryProjectEndpoint

// Foundry B outputs (Consumer)
output foundryBEndpoint string = foundryModule.outputs.extendedAIServicesConfig[1].endpoint
output foundryBProjectEndpoint string = foundryModule.outputs.extendedAIServicesConfig[1].foundryProjectEndpoint

// Model Gateway outputs
output modelGatewayUrl string = '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}'
output modelGatewayConnectionName string = modelGatewayConnection.name
