<#
.SYNOPSIS
    Deploys the TokoRetail Azure infrastructure (main.bicep).
    Prereq: Azure CLI (https://aka.ms/installazurecli) + an Azure subscription
    (free account: https://azure.microsoft.com/free/ — $200 credit, 12 months).

.EXAMPLE
    .\deploy.ps1
    .\deploy.ps1 -Location "eastasia" -Prefix tokoretail
#>
param(
    [string]$ResourceGroup = "rg-tokoretail",
    [string]$Location = "southeastasia",
    [string]$Prefix = "tokoretail",
    [string]$SqlAdmin = "sqladmin"
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    Write-Host "Azure CLI not found. Install it first: https://aka.ms/installazurecli" -ForegroundColor Red
    exit 1
}

Write-Host "=== Step 1: sign in ===" -ForegroundColor Cyan
az account show 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { az login }

Write-Host "`n=== Step 2: pick a strong SQL password ===" -ForegroundColor Cyan
Write-Host "Rules: 16+ chars, upper+lower+digit+symbol. You will need it to connect."
$sec = Read-Host "SQL admin password" -AsSecureString
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
$sqlPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)

Write-Host "`n=== Step 3: create resource group + deploy ===" -ForegroundColor Cyan
az group create --name $ResourceGroup --location $Location -o none
az deployment group create `
    --resource-group $ResourceGroup `
    --template-file (Join-Path $PSScriptRoot "main.bicep") `
    --parameters prefix=$Prefix sqlAdmin=$SqlAdmin sqlAdminPassword=$sqlPassword

Write-Host "`n=== Step 4: outputs ===" -ForegroundColor Cyan
az deployment group show `
    --resource-group $ResourceGroup --name main.bicep `
    --query properties.outputs -o json

Write-Host @"

=== Next steps (after deploy) ===
1. Connect with Azure Data Studio / SSMS to <sqlServerFqdn> using $SqlAdmin.
2. Run sql\01-oltp-setup.sql, then sql\02-warehouse-setup.sql, sql\03-transform-proc.sql.
3. In the Azure portal, open the Data Factory -> Import the JSON files
   from azure\adf\ (see azure\adf\README.md for the order).
4. Point the .NET app's connection string at the Azure SQL server
   (Enforce TLS; use a SQL login or managed identity).
5. Point Power BI at the same server (see powerbi\README.md).

Cost note: DTU Basic + small storage is a few USD/month. Delete the resource
group when done learning:  az group delete -n $ResourceGroup --yes
"@ -ForegroundColor Yellow