// ------------------------------------------------------------------
// APIM EXTERNAL: Gateway Only (deployed in separate tenant)
// ------------------------------------------------------------------
// This template deploys APIM in Tenant 2, configured to call
// Foundry A in Tenant 1 as the backend.
//
// Flow:
// 1. Deploy main-foundry-a.bicep in Tenant 1 first
// 2. Deploy this template (APIM) in Tenant 2
// 3. Deploy main-tenant2.bicep (Foundry B) in Tenant 1
//
// Cross-tenant authentication:
// - APIM uses API key to call Foundry A (managed identity won't work cross-tenant)
// - Foundry B uses APIM subscription key to call APIM
// ------------------------------------------------------------------

// ------------------
//    PARAMETERS
// ------------------

@description('SKU for the API Management instance')
param apimSku string = 'Basicv2'

@description('Configuration array for APIM subscriptions')
param apimSubscriptionsConfig array = []

@description('Path for the inference API')
param inferenceAPIPath string = 'inference'

@description('Type of inference API')
param inferenceAPIType string = 'PassThrough'

// Cross-tenant parameters from Tenant 1 Foundry A deployment
@description('Foundry A endpoint from Tenant 1')
param foundryAEndpoint string

@description('Foundry A API Key from Tenant 1')
@secure()
param foundryAApiKey string

@description('Foundry A name for backend configuration')
param foundryAName string = 'foundry-a-ptu'

@description('Location of Foundry A in Tenant 1')
param foundryALocation string = 'uksouth'

// ------------------
//    VARIABLES
// ------------------

var resourceSuffix = uniqueString(subscription().id, resourceGroup().id)
var apimServiceName = 'apim-${resourceSuffix}'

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

// 4. Reference existing APIM for named value creation
resource apimService 'Microsoft.ApiManagement/service@2024-06-01-preview' existing = {
  name: apimServiceName
  dependsOn: [apimModule]
}

// 5. Named Value for Foundry A API Key (cross-tenant requires API key)
resource foundryAApiKeyNamedValue 'Microsoft.ApiManagement/service/namedValues@2024-06-01-preview' = {
  parent: apimService
  name: 'foundry-a-api-key'
  properties: {
    displayName: 'foundry-a-api-key'
    value: foundryAApiKey
    secret: true
  }
}

// 6. APIM Inference API - Import Foundry A's API with LLM logging enabled
module inferenceAPIModule '../../modules/apim/v3/inference-api.bicep' = {
  name: 'inferenceAPIModule'
  params: {
    policyXml: loadTextContent('policy-apikey.xml')
    apimLoggerId: apimModule.outputs.loggerId
    appInsightsId: appInsightsModule.outputs.id
    appInsightsInstrumentationKey: appInsightsModule.outputs.instrumentationKey
    aiServicesConfig: [{
      name: foundryAName
      endpoint: foundryAEndpoint
      location: foundryALocation
      weight: 1
    }]
    inferenceAPIType: inferenceAPIType
    inferenceAPIPath: inferenceAPIPath
  }
  dependsOn: [foundryAApiKeyNamedValue]
}

// ------------------
//    OUTPUTS
// ------------------

// Log Analytics
output logAnalyticsWorkspaceId string = lawModule.outputs.customerId

// APIM outputs - Share these with Tenant 1 for Foundry B Model Gateway Connection
output apimServiceId string = apimModule.outputs.id
output apimResourceGatewayURL string = apimModule.outputs.gatewayUrl
output apimSubscriptions array = apimModule.outputs.apimSubscriptions

// Cross-tenant configuration outputs - Use these in Tenant 1 for Foundry B
output modelGatewayUrl string = '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}'
// For PassThrough, don't include /openai - the SDK will append it. For typed APIs, include the endpoint path.
output modelGatewayTargetUrl string = (inferenceAPIType == 'PassThrough') ? '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}' : '${apimModule.outputs.gatewayUrl}/${inferenceAPIPath}/openai'
output foundryALocation string = foundryALocation
