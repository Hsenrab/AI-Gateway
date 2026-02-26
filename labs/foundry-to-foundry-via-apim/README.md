---
name: "Foundry-to-Foundry via APIM"
architectureDiagram: images/foundry-to-foundry-via-apim.gif
categories: ["Model Integration", "AI Agents & MCP"]
services: ["Azure AI Foundry", "Azure API Management", "Azure OpenAI"]
shortDescription: "Expose PTU models from one Foundry workspace via APIM for consumption by another Foundry workspace using BYO Gateway"
detailedDescription: "This lab demonstrates the BYO (Bring Your Own) Gateway preview feature to expose PTU models deployed in one Azure AI Foundry workspace (Foundry A) via Azure API Management, and consume them from another Foundry workspace (Foundry B) using a Model Gateway Connection with category ApiManagement. Includes API key authentication, static model discovery, and built-in LLM logging."
tags: ["BYO Gateway", "PTU", "Model Gateway Connection"]
authors: ["Azure-Samples"]
---

# APIM ❤️ AI Foundry

## [Foundry-to-Foundry via APIM lab](foundry-to-foundry-via-apim.ipynb)

[![flow](../../images/foundry-to-foundry-via-apim.gif)](foundry-to-foundry-via-apim.ipynb)

This lab demonstrates the **BYO (Bring Your Own) Gateway** preview feature to expose models deployed in one Azure AI Foundry workspace (**Foundry A**) via Azure API Management (APIM), and consume them from another Foundry workspace (**Foundry B**) using a **Model Gateway Connection**. This pattern simulates how organizations share PTU (Provisioned Throughput Units) models across workspaces.

> **Note**: This lab uses the [BYO AI Gateway preview feature](https://learn.microsoft.com/azure/ai-foundry/agents/how-to/ai-gateway) with `category: "ApiManagement"` connections.

### Scenario

Organizations often have dedicated PTU deployments in a central AI Foundry workspace for cost optimization and guaranteed capacity. Other teams or projects running in separate Foundry workspaces need access to these PTU models without direct Azure RBAC permissions. APIM serves as the gateway layer providing:

- **API Key authentication** for simplified access control
- **Built-in LLM logging** for usage tracking across workspaces
- **Rate limiting** and quota management per consumer
- **Static model discovery** so consuming workspaces know available models

### Architecture

```
┌─────────────────┐     ┌─────────────────┐     ┌─────────────────┐
│   Foundry B     │     │      APIM       │     │   Foundry A     │
│  (Consumer)     │────▶│  (API Gateway)  │────▶│  (PTU Models)   │
│                 │     │                 │     │                 │
│  Agent Service  │     │  - API Keys     │     │  gpt-5-mini     │
│  Model Gateway  │     │  - LLM Logging  │     │                 │
│  Connection     │     │  - Named Values │     │                 │
│                 │     │  - Monitoring   │     │                 │
└─────────────────┘     └─────────────────┘     └─────────────────┘
        │                       │
        │               ┌───────┴───────┐
  [API Key]             │ Log Analytics │
        │               │  (LLM Logs)   │
        │               └───────────────┘
        │                       │
        └───── Same Tenant ─────┘
              (Same or Different Subscription)
```

**Authentication Flow (API Keys Throughout):**
```
Foundry B Agent → [APIM Subscription Key] → APIM → [API Key] → Foundry A
```

### BYO Gateway Features Used

This lab demonstrates the following BYO Gateway preview features:

| Feature | Implementation |
|---------|---------------|
| **ApiManagement Category** | `category: "ApiManagement"` for APIM-specific handling |
| **API Key Auth** | Subscription key stored in connection credentials |
| **Static Model Discovery** | Models array in metadata for predefined model list |
| **Intelligent Defaults** | APIM default endpoints for deployment listing |
| **Model Path Format** | `{connection-name}/{model-name}` routing |

### Key Features

| Feature | Description |
|---------|-------------|
| **Cross-Workspace Model Sharing** | Foundry B accesses Foundry A's models without direct RBAC |
| **API Key Auth Throughout** | Consistent API key auth for both hops (Foundry B→APIM and APIM→Foundry A) |
| **APIM Subscription Keys** | Foundry B uses subscription key to access APIM |
| **Static Model Discovery** | Model metadata exposed via Model Gateway Connection |
| **Built-in LLM Logging** | Token usage and request tracking via Azure Monitor |
| **Same-Tenant Deployment** | All resources in UK South for low latency |

### Known Limitations

> ⚠️ **Model Gateway Connection Limitations**: Currently, only **Agents via the Azure AI Projects SDK** work with the Model Gateway Connection. Other features such as **Evaluations** (OpenAI Evals API) do not work through the Model Gateway Connection and will return 500 errors. This is a limitation of the BYO Gateway preview feature.

### Subscription & Tenant Support

| Configuration | Support |
|--------------|---------|
| **Same Tenant** | ✅ Required - Foundry A and B must be in the same Microsoft Entra tenant |
| **Same Subscription** | ✅ Supported - Default configuration |
| **Cross-Subscription** | ✅ Supported - Deploy separately per subscription |

> **Cross-Subscription Setup**: To deploy across subscriptions:
> 1. Deploy Foundry A + APIM to Subscription A
> 2. Store Foundry A's API key as an APIM named value
> 3. Deploy Foundry B to Subscription B  
> 4. Create the Model Gateway Connection pointing to APIM in Subscription A

### Prerequisites

- [Python 3.12 or later version](https://www.python.org/) installed
- [VS Code](https://code.visualstudio.com/) installed with the [Jupyter notebook extension](https://marketplace.visualstudio.com/items?itemName=ms-toolsai.jupyter) enabled
- [Python environment](https://code.visualstudio.com/docs/python/environments#_creating-environments) with the [requirements.txt](../../requirements.txt) or run `pip install -r requirements.txt` in your terminal
- [An Azure Subscription](https://azure.microsoft.com/free/) with [Contributor](https://learn.microsoft.com/en-us/azure/role-based-access-control/built-in-roles/privileged#contributor) + [RBAC Administrator](https://learn.microsoft.com/en-us/azure/role-based-access-control/built-in-roles/privileged#role-based-access-control-administrator) or [Owner](https://learn.microsoft.com/en-us/azure/role-based-access-control/built-in-roles/privileged#owner) roles
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) installed and [Signed into your Azure subscription](https://learn.microsoft.com/cli/azure/authenticate-azure-cli-interactively)

### 🚀 Get started

Proceed by opening the [Jupyter notebook](foundry-to-foundry-via-apim.ipynb), and follow the steps provided.

### What you'll learn

1. Deploy two AI Foundry workspaces in the same tenant (UK South)
2. Import Foundry A's API into APIM with API key authentication
3. Configure static model discovery with PTU deployment metadata
4. Create a Model Gateway Connection from Foundry B to APIM
5. Test inference using the Azure AI Projects SDK agent
6. Track usage with built-in LLM logging

### Related Labs

- [AI Foundry Model Gateway](../ai-foundry-model-gateway/) - Basic Model Gateway setup
- [AI Foundry SDK](../ai-foundry-sdk/) - Working with AI Foundry SDK
- [Built-in Logging](../built-in-logging/) - LLM logging patterns
- [Token Metrics Emitting](../token-metrics-emitting/) - Custom token metrics

### 🗑️ Clean up resources

When you're finished with the lab, you should remove all your deployed resources from Azure to avoid extra charges and keep your Azure subscription uncluttered.
Use the [clean-up-resources notebook](clean-up-resources.ipynb) for that.
