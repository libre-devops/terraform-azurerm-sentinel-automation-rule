<!--
  Keep the title and badges OUTSIDE the centered <div>: the Terraform Registry's markdown renderer
  does not parse markdown inside an HTML block, so a # heading or [![badge]] in the div renders as
  literal text on the registry. Only the logo (HTML) goes in the div.
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="300">
    </picture>
  </a>
</div>

# Terraform Azure Sentinel Automation Rule

Microsoft Sentinel automation rules with typed conditions, validated incident actions, and
deterministic identities.

[![CI](https://github.com/libre-devops/terraform-azurerm-sentinel-automation-rule/actions/workflows/ci.yml/badge.svg)](https://github.com/libre-devops/terraform-azurerm-sentinel-automation-rule/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/libre-devops/terraform-azurerm-sentinel-automation-rule?sort=semver&label=release)](https://github.com/libre-devops/terraform-azurerm-sentinel-automation-rule/releases/latest)
[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
[![License](https://img.shields.io/github/license/libre-devops/terraform-azurerm-sentinel-automation-rule)](./LICENSE)

---

## Overview

Automation rules are the glue between Sentinel incidents and everything that should happen to
them: triage, enrichment tasks, playbooks. The raw resource wants a UUID for a name, raw JSON for
conditions, and rejects half-valid action combinations at apply time. This module moves all of
that to plan time:

- **Deterministic identity.** Azure requires the rule name to be a UUID; the module derives one
  from your label with uuidv5, so plans are stable across runs and workspaces, and an explicit
  `name` adopts an existing rule.
- **Typed conditions.** Property conditions as `{ property, operator, values }` objects that the
  module serializes into the ARM triggering-logic JSON, with the operator enum validated. Raw
  `condition_json` stays available for changed-property conditions and boolean containers.
- **Actions validated the way ARM enforces them.** Closing an incident requires a classification;
  a classification comment is only legal on a close; every incident action must actually change
  something; every rule needs at least one action; enums for status, severity, and classification
  are checked at plan.
- **Checks that catch the quiet failures.** A rule with a past expiration is flagged (Sentinel
  treats it as disabled), and an alert-triggered rule carrying incident actions is flagged
  (alert-triggered rules can only run playbooks).
- **Explicit onboarding dependency.** `workspace_id` accepts the sentinel module's
  `onboarding_id` (or a plain workspace id) and parses the workspace id back out of it.

Requires Terraform >= 1.17 and azurerm >= 5.0. Pairs with
[`libre-devops/sentinel/azurerm`](https://registry.terraform.io/modules/libre-devops/sentinel/azurerm/latest)
(the onboarding) and any Logic App playbooks you pass by id. Sentinel triggers playbooks as the
first-party Azure Security Insights service principal, which needs the Microsoft Sentinel
Automation Contributor role on the playbook's resource group; the complete example wires that
grant with the role-assignment module.

## Usage

```hcl
module "sentinel" {
  source  = "libre-devops/sentinel/azurerm"
  version = "~> 5.0"

  workspace_id = module.log_analytics.workspace_ids["log-ldo-uks-prd-001"]
}

module "sentinel_automation_rule" {
  source  = "libre-devops/sentinel-automation-rule/azurerm"
  version = "~> 5.0"

  workspace_id = module.sentinel.onboarding_id

  automation_rules = {
    "triage-high-severity" = {
      order = 10

      conditions = [
        { property = "IncidentSeverity", operator = "Equals", values = ["High"] },
      ]

      action_incident = [
        { order = 1, severity = "High", labels = ["triage"] },
      ]

      action_incident_task = [
        { order = 2, title = "Confirm affected accounts" },
      ]
    }

    "notify-on-incident" = {
      order = 200

      action_playbook = [
        { order = 1, logic_app_id = azurerm_logic_app_workflow.playbook.id },
      ]
    }
  }
}
```

## Examples

- [`examples/minimal`](./examples/minimal) - one rule tagging every new incident on a freshly
  onboarded workspace.
- [`examples/complete`](./examples/complete) - typed conditions, a raw condition_json passthrough,
  a classified close, incident tasks, and a playbook action against a real Logic App with the
  Sentinel service principal grant wired up.

## Developing

Local work needs **PowerShell 7+** and **[`just`](https://github.com/casey/just)**, because the recipes
wrap the [LibreDevOpsHelpers](https://www.powershellgallery.com/packages/LibreDevOpsHelpers)
PowerShell module (the same engine the `libre-devops/terraform-azure` action runs in CI). Install
just with `brew install just`, or `uv tool add rust-just` then `uv run just <recipe>`.

Run `just` to list recipes: `just update-ldo-pwsh` (install or force-update LibreDevOpsHelpers from
PSGallery), `just validate`, `just scan` (Trivy only), `just pwsh-analyze` (PSScriptAnalyzer only),
`just plan`, `just apply`, `just destroy`, `just e2e`, `just test`, and `just docs` (the
plan/apply/destroy recipes mirror the action, including the storage firewall dance; `just e2e`
applies an example then always destroys it, defaulting to `minimal`, so nothing is left running).
Releasing is also `just`:
`just increment-release [patch|minor|major]` bumps, tags, and publishes a GitHub release, and the
Terraform Registry picks up the tag.

## Security scan exceptions

This module is scanned with [Trivy](https://github.com/aquasecurity/trivy); HIGH and CRITICAL
findings fail the build. Any waiver is a deliberate, reviewed decision, never a way to quiet a
finding that should be fixed. Waivers live in a `.trivyignore.yaml` (the machine-applied source of
truth, passed to Trivy with `--ignorefile`) and are mirrored in a table here so the reason is
auditable.

There are currently **no exceptions**: the module and its examples scan clean.

## Reference

The Requirements, Providers, Inputs, Outputs, and Resources below are generated by `terraform-docs`.
