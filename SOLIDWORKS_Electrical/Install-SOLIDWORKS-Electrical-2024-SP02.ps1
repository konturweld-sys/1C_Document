#requires -Version 5.1
<#
SOLIDWORKS Electrical 2024 SP02 — установка серверных компонентов
на существующий Microsoft SQL Server (без установки SQL Server Express).

Запускать в PowerShell от имени администратора на сервере SQL.
Учетная запись Windows, запускающая сценарий, должна иметь sysadmin
на целевом SQL Server. Скрипт не создает SQL Server instance и не создает
пустые базы вручную — базы создает штатный CreateDatabase.sql из MSI.
#>
[CmdletBinding()]
param(
    [string]$MediaRoot = 'F:\swelectric',
    [string]$InstallDir = 'C:\Program Files\SOLIDWORKS Corp\SOLIDWORKS Electrical',
    [string]$DataDir = 'E:\SWE_Data',
    [string]$SqlServer = 'WIN-81AAHS47DUO',
    [string]$CollabServerHost = 'localhost',
    [ValidateRange(1,65535)]
    [int]$CollabServerPort = 26666,
    [string]$LogPath = 'C:\swe_electrical_install.log'
)
$ErrorActionPreference = 'Stop'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Запустите PowerShell от имени администратора.'
}

$msiPath = Join-Path $MediaRoot 'SOLIDWORKS Electrical.msi'
$mstPath = Join-Path $MediaRoot '1049.mst'
$msiexec = Join-Path $env:SystemRoot 'System32\msiexec.exe'
foreach ($path in @($msiPath, $mstPath, $msiexec)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Не найден обязательный файл: $path"
    }
}

$sqlService = Get-Service -Name 'MSSQLSERVER' -ErrorAction SilentlyContinue
if (-not $sqlService) { throw 'Не найдена служба MSSQLSERVER; ожидается существующий default instance.' }
if ($sqlService.Status -ne 'Running') { throw 'Служба MSSQLSERVER не запущена.' }

$parentDataDir = Split-Path -Parent $DataDir
if (-not (Test-Path -LiteralPath $parentDataDir -PathType Container)) {
    throw "Не найден родительский каталог для DataDir: $parentDataDir"
}
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null

if (Test-Path -LiteralPath $LogPath) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $LogPath = [IO.Path]::Combine(
        [IO.Path]::GetDirectoryName($LogPath),
        ([IO.Path]::GetFileNameWithoutExtension($LogPath) + "-$stamp" + [IO.Path]::GetExtension($LogPath))
    )
}

$addLocal = 'Electrical,ElectricalServer,Data,CollabServer,BidXlsTemplate,DrawingStyle,LibraryImport,XlsAutomation,SQLServer'
$quote = '"'
$msiProperties = @(
    ('TRANSFORMS=' + $quote + $mstPath + $quote)
    ('INSTALLDIR=' + $quote + $InstallDir + $quote)
    ('DATADIR=' + $quote + $DataDir + $quote)
    ('COLLABSVRHOST=' + $quote + $CollabServerHost + $quote)
    "COLLABSVRPORT=$CollabServerPort"
    ('IS_SQLSERVER_SERVER=' + $quote + $SqlServer + $quote)
    'IS_SQLSERVER_AUTHENTICATION=0'
    'IS_SQLSERVER_DATABASE=master'
    'IS_SQLSERVER_DIALOG=0'
    "ADDLOCAL=$addLocal"
)
$arguments = @('/i', ($quote + $msiPath + $quote)) + $msiProperties + @('/L*V', ($quote + $LogPath + $quote))

Write-Host "MSI:        $msiPath"
Write-Host "SQL Server: $SqlServer (существующий default instance)"
Write-Host "DataDir:    $DataDir"
Write-Host "Журнал:     $LogPath"
Write-Host "ADDLOCAL:   $addLocal"
Write-Warning 'Учетная запись Windows должна иметь sysadmin на SQL Server.'
$confirmation = Read-Host 'Проверьте параметры. Для запуска MSI введите INSTALL'
if ($confirmation -cne 'INSTALL') {
    Write-Host 'Отменено пользователем. MSI не запускался.'
    exit 2
}

$process = Start-Process -FilePath $msiexec -ArgumentList $arguments -Wait -PassThru
switch ($process.ExitCode) {
    0 { Write-Host "Установка завершена успешно. Журнал: $LogPath" -ForegroundColor Green }
    3010 { Write-Warning "Установка завершена; требуется перезагрузка. Журнал: $LogPath" }
    default { throw "MSI завершился с кодом $($process.ExitCode). Изучите журнал: $LogPath" }
}
