/* ============================================================================
   main.bicep — TokoRetail Azure infrastructure (guide Ch. 11, 20)
   Deploys: Azure SQL (OLTP + DW), Data Lake storage (Gen2), Data Factory.
   All in one resource group; cheapest tiers that work (DTU Basic).

   Deploy (see deploy.ps1):
     az deployment group create -g rg-tokoretail \
       --template-file main.bicep \
       -p sqlAdmin=sqladmin sqlAdminPassword='<strong-password>'
   ============================================================================ */

@description('Location for all resources. southeastasia = Singapore (closest to ID).')
param location string = 'southeastasia'

@description('Prefix for resource names (lowercase letters and digits only).')
param prefix string = 'tokoretail'

@description('Azure SQL admin login name.')
param sqlAdmin string = 'sqladmin'

@description('Azure SQL admin password (must meet complexity: 16+ chars, 3 of 4 categories).')
@secure()
param sqlAdminPassword string

var sqlServerName = '${prefix}-sql_server'
var storageName = '${prefix}datalake'   // 3-24 chars, lowercase only
var adfName = '${prefix}-adf'

// ---------------- Azure SQL: one logical server, two databases ----------------
resource sqlServer 'Microsoft.Sql/servers@2021-11-01' = {
  name: sqlServerName
  location: location
  properties: {
    administratorLogin: sqlAdmin
    administratorLoginPassword: sqlAdminPassword
    minimalTlsVersion: '1.2'
  }
}

// OLTP source database (run sql/01-oltp-setup.sql here)
resource oltpDb 'Microsoft.Sql/servers/databases@2021-11-01' = {
  parent: sqlServer
  name: 'TokoRetail'
  location: location
  sku: { name: 'Basic', tier: 'Basic', capacity: 5 }   // DTU model, cheapest
}

// Warehouse database (run sql/02 + 03 here; ADF transforms in-place)
resource dwDb 'Microsoft.Sql/servers/databases@2021-11-01' = {
  parent: sqlServer
  name: 'TokoRetailDW'
  location: location
  sku: { name: 'Basic', tier: 'Basic', capacity: 5 }
}

// Allow Azure services (incl. Data Factory's managed IR) to reach the server.
// 0.0.0.0-0.0.0.0 is the portal's "Allow Azure services" magic range.
// Production: replace with your office IP + private endpoints (Ch. 11).
resource fwAllowAzure 'Microsoft.Sql/servers/firewallRules@2021-11-01' = {
  parent: sqlServer
  name: 'AllowAzureServices'
  properties: {
    startIpAddress: '0.0.0.0'
    endIpAddress: '0.0.0.0'
  }
}

// ---------------- Data Lake storage (Gen2-capable) ----------------
// StorageV2 + hierarchical namespace = ADLS Gen2 semantics (Ch. 12).
// isHnsEnabled CANNOT be changed after creation — that's why it's here.
resource storage 'Microsoft.Storage/storageAccounts@2023-01-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    isHnsEnabled: true
    minimumTlsVersion: 'TLS1_2'
  }
}

// ---------------- Azure Data Factory ----------------
// System-assigned managed identity: grant it access to Azure SQL with
// "grants on SQL" instead of storing passwords (Ch. 11 security note).
resource adf 'Microsoft.DataFactory/factories@2018-06-01' = {
  name: adfName
  location: location
  identity: { type: 'SystemAssigned' }
  properties: {}
}

// ---------------- Outputs ----------------
output sqlServerFqdn string = reference(sqlServer.id).fullyQualifiedName
output oltpDbName string = oltpDb.name
output dwDbName string = dwDb.name
output storageAccountName string = storage.name
output adfName string = adf.name
output sqlAdminLogin string = sqlAdmin