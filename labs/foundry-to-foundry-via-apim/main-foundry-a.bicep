// ------------------------------------------------------------------
// FOUNDRY A ONLY: PTU Models Provider (for External APIM scenario)
// ------------------------------------------------------------------
// This template deploys Foundry A with PTU models in Tenant 1.
// Use this template for the "apim-external" scenario where APIM is
// deployed in a separate tenant.
//
// Flow:
// 1. Deploy this template (Foundry A) in Tenant 1
// 2. Deploy main-apim-external.bicep in Tenant 2
// 3. Deploy main-tenant2.bicep (Foundry B) in Tenant 1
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

@description('Name of the AI Foundry project')
@minLength(2)
param foundryProjectName string = 'default'

// ------------------
//    VARIABLES
// ------------------

var resourceSuffix = uniqueString(subscription().id, resourceGroup().id)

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

// 1. Foundry A - PTU Models (provider workspace)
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
    disableLocalAuth: false  // API key auth required for cross-tenant
    publicNetworkAccess: 'Enabled'
  }
}

// 2. Foundry A Project
resource foundryAProject 'Microsoft.CognitiveServices/accounts/projects@2025-04-01-preview' = {
  name: '${foundryProjectName}-${foundryAConfig.name}'
  parent: foundryA
  location: foundryAConfig.location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {}
}

// 3. Model Deployments in Foundry A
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

// ------------------
//    OUTPUTS
// ------------------

// Foundry A outputs - Share these with Tenant 2 for APIM configuration
output foundryAEndpoint string = foundryA.properties.endpoint
output foundryAProjectEndpoint string = 'https://${foundryA.properties.endpoint}/api/projects/${foundryAProject.name}'
#disable-next-line outputs-should-not-contain-secrets
output foundryAApiKey string = foundryA.listKeys().key1  // Required for cross-tenant APIM configuration
output foundryALocation string = foundryAConfig.location
output foundryAName string = foundryAConfig.name

// Models metadata for Model Gateway Connection
output modelGatewayModelsMetadata string = string(modelGatewayModels)
