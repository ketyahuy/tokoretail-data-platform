# Azure production checklist — from this repo to a real cloud platform

This is the map from the local DEV/UAT platform you just built to the same
platform running on Azure. Every local piece has a cloud counterpart; the
table below is the whole translation. Work top to bottom — each step assumes
the previous one is done.

> **Rule of the house:** the local machine is for learning and breaking;
> Azure is for the frozen, monitored, backed-up version. The promotion
> habit you practised with `promote-to-uat.ps1` is the same habit you use
> here: nothing goes to production unless it passed the quality gate.

## The translation table

| Local (this repo) | Azure production | Notes |
|---|---|---|
| `TokoRetail` / `TokoRetailDW` on `localhost\SQLEXPRESS` | Azure SQL Database (two databases on one logical server) | `azure/main.bicep` creates both |
| `pipeline/run-pipeline.ps1` | Azure Data Factory pipeline `pl-elt` | `azure/adf/pl-elt.json` — same steps, cloud runner |
| `..\backups\*.bak` + `backup-db.ps1` | Azure SQL **automatic backups + point-in-time restore** | built in, no script needed |
| Windows auth (`Trusted_Connection`) | **Managed identity** for ADF, SQL/AAD auth for the app | no passwords in code |
| `appsettings.json` connection strings | **Key Vault** + environment variables | ADR-0008 |
| `test-all.ps1` quality gate (local) | same gate in **GitHub Actions** (`.github/workflows/ci.yml`) | runs on every commit |
| `docs/RUNBOOK.md` incidents | same playbook + Azure Monitor alerts | section 8 below |

---

## 0. Prerequisites

- [ ] An Azure subscription (a free account is enough — see costs below).
- [ ] Azure CLI installed and signed in:

  ```powershell
  az login
  az account show   # note your subscription id
  ```

- [ ] A **budget alert** (Portal → Cost Management + Billing → Budgets).
      Set it to e.g. $20/month with an email at 50% and 90%. This is the
      single most important production habit for a learner.

## 1. Deploy the infrastructure (Bicep)

`azure/main.bicep` creates everything in one command — the cloud version of
"install SQL Server and create the databases":

```powershell
az group create --name rg-tokoretail --location southeastasia

# The password is prompted, never typed on the command line, never in git:
az deployment group create `
  --resource-group rg-tokoretail `
  --template-file azure/main.bicep `
  --parameters sqlAdminPassword=$(Read-Host "SQL admin password" -AsSecureString | ConvertFrom-SecureString -AsPlainText)
```

What gets created (and its outputs):

| Resource | Purpose | Output |
|---|---|---|
| Azure SQL server + `TokoRetail` + `TokoRetailDW` | OLTP + warehouse | `sqlServerFqdn`, `oltpDbName`, `dwDbName` |
| Firewall rule "AllowAzure" | services inside Azure can connect | — |
| Storage account (Gen2, Data Lake) | raw landing zone (the `raw` layer's cloud home) | `storageAccountName` |
| Data Factory | runs `pl-elt` on a schedule | `adfName` |

- [ ] Save the outputs — the next steps need the FQDN and names.

## 2. Secrets — Key Vault, never git (ADR-0008)

- [ ] Create a Key Vault:

  ```powershell
  az keyvault create --name kv-tokoretail-<unique> --resource-group rg-tokoretail --location southeastasia
  az keyvault secret set --vault-name kv-tokoretail-<unique> --name sql-admin-password --value "<the password from step 1>"
  ```

- [ ] Give **Data Factory a managed identity** (Bicep already created one)
      and grant it *Key Vault Secrets User* on the vault:

  ```powershell
  $adfId = (az datafactory show --name <adfName> --resource-group rg-tokoretail --query identity.principalId -o tsv)
  az keyvault set-policy --name kv-tokoretail-<unique> --object-id $adfId --secret-permissions get
  ```

- [ ] In the ADF linked services, replace every `REPLACE_ME` with a Key
      Vault reference — this is exactly the pattern the artifacts document:

  ```
  @{linkedService().keyVault().connectionString('https://kv-tokoretail-<unique>.vault.azure.net/') + ...}
  ```

      or set the connection string password to
      `@Microsoft.KeyVault(SecretUri=https://kv-tokoretail-<unique>.vault.azure.net/secrets/sql-admin-password/)`.

- [ ] The app (when deployed) reads its connection string from an
      **environment variable**, never from a committed file — same
      precedence chain as `appsettings.Uat.json` (ADR-0008).

## 3. Database objects (run in this order)

Connect with `sqlcmd` (add `-N` — Azure SQL requires encryption) or Azure
Data Studio, using the SQL admin from step 1:

- [ ] `sql/01-oltp-setup.sql` — creates `TokoRetail` (source system)
- [ ] `sql/02-warehouse-setup.sql` — creates `TokoRetailDW` (raw/stg/mart)
- [ ] `sql/06-write-procs.sql` — the app's only write path (ADR-0005)
- [ ] `sql/07-security.sql` — least-privilege login. **Production note:**
      on Azure SQL prefer *contained database users* or the server's AAD
      admin over `sa`; the script's pattern (app login gets EXECUTE on the
      two procs and nothing else) is the part you keep.
- [ ] `sql/08-ops-audit.sql` — `ops.pipeline_runs` audit table
- [ ] `sql/09-quality-tests.sql` — the 11-check gate; run it once to prove
      the cloud copy is healthy (expect `PASS`).

## 4. Data Factory

- [ ] Import the artifacts from `azure/adf/` (Azure Studio → author →
      import, or `az datafactory pipeline create --@file`).
- [ ] Fix the linked services (step 2) and the dataset store paths.
- [ ] **Debug run** `pl-elt` once → check `ops.pipeline_runs` in
      `TokoRetailDW` shows a `SUCCESS` row (the audit table works in the
      cloud exactly like locally).
- [ ] Run `sql/09-quality-tests.sql` against the cloud warehouse → PASS.
- [ ] Only then enable the schedule trigger (nightly 02:00).

## 5. The app on Azure

- [ ] Deploy `app/TokoRetailApp` to App Service (or a container), with the
      connection string as an **app setting** (environment variable):

  ```
  Pipeline__ConnectionString = Server=tcp:<fqdn>,1433;Database=TokoRetailDW;Authentication=Active Directory Default;Encrypt=True
  ```

- [ ] Best practice: give the App Service a **managed identity** and create
      a contained user for it in both databases — then there is no
      password anywhere at all.
- [ ] `GET /api/health` must return `ok` and the last pipeline run.

## 6. Power BI

- [ ] Point the report at the Azure SQL server (SQL Server connector;
      Import mode + scheduled refresh needs an on-premises data gateway
      only if the server were on-prem — Azure SQL is cloud, no gateway).
- [ ] Same mart, same numbers as the dashboard: **60 / 67,948,000 / 453**
      on the sample data — that equality is your acceptance test in the
      cloud too.

## 7. CI/CD — the gate travels with you

- [ ] Push this repo to GitHub. `.github/workflows/ci.yml` then runs on
      every commit: secret scan → full ELT on a throwaway SQL container →
      11-check gate → app build. **A red CI = do not deploy.** That is the
      same exit-code rule as `test-all.ps1`, automated.
- [ ] When you add deployment later, the pattern is: a `deploy` job that
      `needs:` the CI jobs, gated by a GitHub **environment** with
      required reviewers (that reviewer is the cloud version of "type YES
      before restoring a backup").

## 8. Operations in the cloud (RUNBOOK mapping)

| `docs/RUNBOOK.md` incident | Cloud equivalent |
|---|---|
| SQL Server down | Azure SQL auto-heal + 99.99% SLA; check Azure status |
| Pipeline FAILED | ADF monitor + failure notification (email/Logic App); audit row still lands in `ops.pipeline_runs` |
| Gate FAIL | CI red on the commit that broke it — fix forward, never promote |
| Data corrupted / need yesterday | **Point-in-time restore** (PITR) — better than `.bak` files, restore to any second in the last 7–35 days |
| "When did it last run?" | `ops.vw_last_run` — unchanged, it lives in the warehouse |

- [ ] Turn on **short-term retention (7 days)** at minimum on both
      databases (this is the backup policy that replaces `backup-db.ps1`).
- [ ] Add an alert: Azure Monitor → alert on the ADF pipeline's failure
      metric → email/Teams. Monitoring is "the audit table plus something
      that pages a human".

## 9. Cost awareness & teardown

Rough monthly cost (pay-as-you-go, southeastasia, sample load):

| Resource | ~Cost/month |
|---|---|
| Azure SQL (2 × DTU basic or serverless) | $5–15 |
| Storage (a few GB) | < $1 |
| Data Factory (a few runs/night) | $1–2 per activity run — schedules keep it tiny |
| Key Vault | < $1 |

When you are done demonstrating it:

```powershell
az group delete --name rg-tokoretail --yes --no-wait
```

One command removes everything — no orphaned bills. (Keep the repo: the
code and the data dictionary outlive the subscription.)

---

## Interview one-liner

*"The local platform is the design; Azure is the same design with managed
identities instead of Windows auth, Key Vault instead of config files,
automatic backups instead of `.bak` files, and the same 11-check quality
gate running in CI on every commit — nothing reaches production unless it
passes the gate."*
