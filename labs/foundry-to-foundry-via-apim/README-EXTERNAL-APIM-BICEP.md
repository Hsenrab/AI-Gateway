# External APIM Scenario - Bicep Guide

This guide explains the Bicep templates for the **External APIM** scenario where Azure API Management is deployed in a separate tenant from the AI Foundry workspaces.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                              TENANT 1                                    │
│  ┌─────────────────┐                           ┌─────────────────┐      │
│  │   Foundry A     │                           │   Foundry B     │      │
│  │  (PTU Models)   │◄──────────────────────────│  (Consumer)     │      │
│  │  gpt-4o-mini    │                           │  Agent Service  │      │
│  └────────┬────────┘                           └────────┬────────┘      │
└───────────┼─────────────────────────────────────────────┼───────────────┘
            │ API Key                           API Key   │
            ▼                                             ▼
┌───────────────────────────────────────────────────────────────────────┐
│                              TENANT 2                                  │
│           ┌─────────────────────────────────────────┐                 │
│           │               APIM                       │                 │
│           │  - Named Value (Foundry A API Key)      │                 │
│           │  - Subscription Keys (for consumers)    │                 │
│           │  - LLM Logging → Log Analytics         │                 │
│           └─────────────────────────────────────────┘                 │
└───────────────────────────────────────────────────────────────────────┘
```

**Request Flow:**
1. Foundry B → APIM (using APIM Subscription Key)
2. APIM → Foundry A (using Foundry A's API Key stored as Named Value)

---

## Templates Overview

| Step | Template | Tenant | Deploys |
|------|----------|--------|---------|
| 1 | `main-foundry-a.bicep` | Tenant 1 | Foundry A + PTU models |
| 2 | `main-apim-external.bicep` | Tenant 2 | APIM + Log Analytics |
| 3 | `main-tenant2.bicep` | Tenant 1 | Foundry B + Model Gateway Connection |

---

## Step 1: main-foundry-a.bicep

**Deploys:** AI Foundry workspace with model deployments.

### Key Resources

| Resource | Purpose |
|----------|---------|
| `Microsoft.CognitiveServices/accounts` | Foundry A workspace |
| `Microsoft.CognitiveServices/accounts/projects` | Foundry project |
| `Microsoft.CognitiveServices/accounts/deployments` | Model deployments (gpt-4o-mini, etc.) |

### Critical Settings

```bicep
properties: {
  disableLocalAuth: false  // ⚠️ Must be false - API key auth required for cross-tenant
  allowProjectManagement: true
}
```

### Outputs to Copy

| Output | Used In |
|--------|---------|
| `foundryAEndpoint` | Step 2 - APIM backend URL |
| `foundryAApiKey` | Step 2 - APIM Named Value |
| `modelGatewayModelsMetadata` | Step 3 - Static model discovery |
| `foundryALocation` | Step 3 - Region metadata for the connection |

---

## Step 2: main-apim-external.bicep

**Deploys:** API Management gateway configured to call Foundry A.

### Key Resources

| Resource | Purpose |
|----------|---------|
| Log Analytics Workspace | LLM request logging |
| Application Insights | Monitoring/telemetry |
| API Management | Gateway with subscription keys |
| Named Value (`foundry-a-api-key`) | Securely stores Foundry A's API key |
| Inference API | OpenAI-compatible API with policy |

### Critical Settings

**Named Value for Backend Auth:**
```bicep
resource foundryAApiKeyNamedValue ... = {
  properties: {
    displayName: 'foundry-a-api-key'
    value: foundryAApiKey      // From Step 1 output
    secret: true               // Encrypted storage
  }
}
```

**APIM Policy (policy-apikey.xml):**
```xml
<set-header name="api-key" exists-action="override">
    <value>{{foundry-a-api-key}}</value>  <!-- References the Named Value -->
</set-header>
```

### Outputs to Copy

| Output | Used In |
|--------|---------|
| `modelGatewayTargetUrl` | Step 3 - Connection target |
| `apimSubscriptions[0].key` | Step 3 - Consumer API key |

---

## Step 3: main-tenant2.bicep

**Deploys:** Foundry B consumer workspace with BYO Gateway connection to APIM.

### Key Resources

| Resource | Purpose |
|----------|---------|
| `Microsoft.CognitiveServices/accounts` | Foundry B workspace |
| `Microsoft.CognitiveServices/accounts/projects` | Consumer project |
| `Microsoft.CognitiveServices/accounts/connections` | Model Gateway Connection |
| Role Assignment | Azure AI Developer role for current user |

### Critical Settings

**Model Gateway Connection:**
```bicep
resource modelGatewayConnection ... = {
  properties: {
    authType: 'ApiKey'
    category: 'ApiManagement'           // BYO Gateway - enables APIM-specific handling
    target: apimGatewayTargetUrl        // APIM URL from Step 2
    isSharedToAll: true                 // Available to all projects
    credentials: {
      key: apimApiKey                   // APIM subscription key from Step 2
    }
    metadata: {
      ApiType: 'Azure'
      deploymentInPath: 'true'          // Model name in URL path
      models: modelsMetadata            // Static model list from Step 1
    }
  }
}
```

| Property | Why It Matters |
|----------|---------------|
| `category: 'ApiManagement'` | Tells Foundry to use APIM-specific defaults and routing |
| `deploymentInPath: 'true'` | Routes `/ptu-gateway/gpt-4o-mini/...` correctly |
| `models` metadata | Static discovery - agents know which models are available |

---

## Deployment Commands

### Step 1: Foundry A (Tenant 1)
```bash
az login --tenant <tenant1-id>
az deployment group create -g lab-foundry --template-file main-foundry-a.bicep
# Copy outputs: foundryAEndpoint, foundryAApiKey, modelGatewayModelsMetadata
```

### Step 2: APIM (Tenant 2)
```bash
az login --tenant <tenant2-id>
az deployment group create -g lab-apim --template-file main-apim-external.bicep \
  --parameters foundryAEndpoint='...' foundryAApiKey='...'
# Copy outputs: modelGatewayTargetUrl, apimSubscriptions
```

### Step 3: Foundry B (Tenant 1)
```bash
az login --tenant <tenant1-id>
az deployment group create -g lab-foundry --template-file main-tenant2.bicep \
  --parameters apimGatewayTargetUrl='...' apimApiKey='...' modelsMetadata='...'
```

---

## Why API Keys?

**Cross-tenant requires API key authentication** because:
- Managed identities only work within the same tenant
- APIM in Tenant 2 cannot use its managed identity to call Foundry A in Tenant 1
- API keys provide a simple, portable authentication mechanism

This is why `disableLocalAuth: false` is critical on Foundry A.

---

## Customizations

| Change | Where |
|--------|-------|
| Add models | `modelsConfig` parameter in Step 1 |
| Change APIM tier | `apimSku` parameter (`Basicv2`, `Standardv2`, `Premium`) |
| Add rate limiting | Modify `policy-apikey.xml` |
| Different regions | `location` in each config object |

---

## Troubleshooting

| Error | Fix |
|-------|-----|
| "API key authentication is disabled" | Set `disableLocalAuth: false` on Foundry A |
| "Named value not found" | Ensure Named Value deploys before API policy |
| "Unauthorized" from APIM to Foundry A | Check `foundry-a-api-key` Named Value has correct key |
| Agent can't find models | Verify `modelsMetadata` matches actual deployments |
