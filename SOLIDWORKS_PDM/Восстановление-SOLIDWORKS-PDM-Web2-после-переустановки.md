# Восстановление SOLIDWORKS PDM Web2 после переустановки сервера

**Дата фиксации:** 18.12.2026  
**Среда:** SOLIDWORKS PDM 2024 SP02, Windows Server 2025, Microsoft SQL Server 2022  
**Целевой сервер:** **WIN-81AAHS47DUO** (192.168.50.135)  
**Хранилище:** **PDM_Main**  
**Статус:** работоспособность Web2 восстановлена и проверена открытием веб-интерфейса.

## 1. Симптомы

После переустановки SOLIDWORKS PDM Server веб-интерфейс Web2 не открывал хранилище. В журнале PDM Database Server фиксировалась ошибка получения списков карточек:

    Failed to get cardlists from 'PDM_Main'.

В ходе диагностики также наблюдались HTTP 503 и остановленный пул приложений Web2.

SQL-база **PDM_Main** была в состоянии **ONLINE**, хранилище присутствовало в регистрации Archive Server, службы Archive Server и Database Server работали. Поэтому повторное создание SQL-базы или архива не требовалось.

## 2. Установленная причина

На сервере IIS отсутствовала регистрация локального вида хранилища в ветке реестра:

    HKLM:\SOFTWARE\SolidWorks\Applications\PDMWorks Enterprise\Databases

Проверка показала, что ветка отсутствовала или была пустой. Локальный вид хранилища на сервере после переустановки не был создан.

**Создание локального вида через штатную утилиту SOLIDWORKS PDM View Setup** зарегистрировало хранилище на сервере и автоматически создало необходимые параметры подключения к SQL Server и Archive Server.

Дополнительно была выявлена проблема с удостоверениями пулов IIS: после промежуточного тестирования под учётной записью **Администратор** пулы получили нестандартное удостоверение, что приводило к ошибке активации WAS 5021 и HTTP 503. Возврат штатного удостоверения **NetworkService** и запуск пулов восстановили обслуживание Web2.

## 3. Проверенные параметры среды

| Параметр | Значение |
|---|---|
| Сервер | WIN-81AAHS47DUO |
| IP | 192.168.50.135 |
| ОС | Windows Server 2025 |
| SQL Server | SQL Server 2022 Enterprise, экземпляр MSSQLSERVER |
| PDM | SOLIDWORKS PDM 2024 SP02, build 32.20.0119 |
| SQL-база хранилища | PDM_Main, состояние ONLINE |
| Archive Server | WIN-81AAHS47DUO, TCP 3030 |
| Корень архива | E:\PDM_Archives\Data |
| Каталог архива хранилища | E:\PDM_Archives\Data\PDM_Main |
| Локальный вид на сервере IIS | E:\PDM_Views\PDM_Main |
| Web2 | http://192.168.50.135/SOLIDWORKSPDM/ |

Каталог локального вида и каталог архива — разные сущности. Локальный вид нельзя создавать внутри каталога архива или вместо него. Архив не переносить, не пересоздавать и не очищать при восстановлении Web2.

## 4. Порядок восстановления

### Шаг 1. Проверить службы PDM

Запустить PowerShell от имени администратора:

~~~powershell
Get-Service -Name ArchiveServerService, ConisioDbServer |
    Select-Object Name, Status, StartType
~~~

Обе службы должны находиться в состоянии **Running**. Если служба остановлена, сначала выяснить причину; не переустанавливать службы и не менять их учётные записи без отдельного анализа.

### Шаг 2. Проверить регистрацию локального вида

Проверка только для чтения:

~~~powershell
$path = 'HKLM:\SOFTWARE\SolidWorks\Applications\PDMWorks Enterprise\Databases'

if (Test-Path $path) {
    Get-ChildItem $path | Select-Object PSChildName
} else {
    Write-Output 'Ветка Databases отсутствует'
}
~~~

В восстановленной конфигурации должна присутствовать регистрация соответствующего хранилища. Не создавать ключи и значения вручную: их должен сформировать штатный мастер установки вида.

### Шаг 3. Создать локальный вид штатным мастером

1. Запустить **SOLIDWORKS PDM — Установка вида (View Setup)**.
2. Выбрать Archive Server целевого сервера **WIN-81AAHS47DUO**, а не тестовый сервер.
3. Выбрать уже существующее хранилище **PDM_Main**.
4. Для локального вида использовать отдельный каталог, в проверенной конфигурации — **E:\PDM_Views\PDM_Main**.
5. Завершить мастер и проверить вход в хранилище через Проводник с существующей учётной записью PDM.

Не создавать новое хранилище, SQL-базу или архив. Не выбирать каталог **E:\PDM_Archives\Data\PDM_Main** в качестве пути локального вида.

Проверка каталога:

~~~powershell
Test-Path 'E:\PDM_Views\PDM_Main'
Get-Item 'E:\PDM_Views\PDM_Main' |
    Select-Object FullName, Attributes
~~~

Ожидается **True**; каталог обычно имеет атрибут **System**.

### Шаг 4. Проверить конфигурацию Web2

Файл:

    C:\inetpub\wwwroot\SOLIDWORKSPDM\Web2\Web.config

Проверить параметры **VaultName**, **VisibleVaults**, **ColumnSetName** и секцию **vaultSettings**.

Для данной среды подтверждены значения:

~~~xml
<add key="VaultName" value="PDM_Main" />
<add key="VisibleVaults" value="PDM_Main" />
<add key="ColumnSetName" value="Explorer" />

<vault name="PDM_Main" defaultDelimiter="|" denyDownloadGroups="">
~~~

Значения **VaultName**, **VisibleVaults** и **vaultSettings/vault name** должны соответствовать реально зарегистрированным хранилищам. Не копировать значения тестовой среды механически: на тестовом сервере основным хранилищем был **Test_PDM**, а в **VisibleVaults** перечислялись другие хранилища.

Перед редактированием **Web.config** сохранить резервную копию. Не добавлять параметры AutoLogin и не записывать пароли без отдельной необходимости.

### Шаг 5. Проверить удостоверения пулов IIS

Проверить состояния и удостоверения пулов:

~~~powershell
Import-Module WebAdministration

$poolNames = @(
    'SOLIDWORKS PDM Web2',
    'Веб-сервер API SOLIDWORKS PDM'
)

foreach ($name in $poolNames) {
    Get-WebAppPoolState -Name $name
    Get-ItemProperty "IIS:\AppPools\$name" |
        Select-Object @{Name='Pool';Expression={$name}},
                      @{Name='Identity';Expression={$_.processModel.identityType}}
}
~~~

Для обоих пулов в восстановленной конфигурации использовано штатное удостоверение **NetworkService**. Не использовать встроенную учётную запись **Администратор** как удостоверение пула. В ходе диагностики назначение **Администратор** сопровождалось ошибкой WAS 5021 и HTTP 503.

Если требуется вернуть штатное удостоверение, предварительно сохранить текущую конфигурацию IIS:

~~~powershell
$backupName = 'Before-PDM-Web2-Identity-Restore'
& $env:windir\system32\inetsrv\appcmd.exe add backup $backupName

Set-ItemProperty 'IIS:\AppPools\SOLIDWORKS PDM Web2' `
    -Name processModel.identityType -Value NetworkService

Set-ItemProperty 'IIS:\AppPools\Веб-сервер API SOLIDWORKS PDM' `
    -Name processModel.identityType -Value NetworkService
~~~

Это изменение конфигурации IIS. Выполнять его только если проверка показала, что удостоверение отличается от **NetworkService**.

### Шаг 6. Запустить пулы IIS

~~~powershell
Import-Module WebAdministration

Start-WebAppPool -Name 'SOLIDWORKS PDM Web2'
Start-WebAppPool -Name 'Веб-сервер API SOLIDWORKS PDM'

Get-WebAppPoolState -Name 'SOLIDWORKS PDM Web2'
Get-WebAppPoolState -Name 'Веб-сервер API SOLIDWORKS PDM'
~~~

Оба пула должны иметь состояние **Started**. Если пул сразу останавливается, не выполнять циклические перезапуски: проверить события WAS/IIS и причину отказа активации.

### Шаг 7. Проверить работу

1. Открыть локальный вид **E:\PDM_Views\PDM_Main** и выполнить вход.
2. Открыть Web2: http://192.168.50.135/SOLIDWORKSPDM/.
3. Проверить отображение страницы входа и успешный вход в **PDM_Main**.
4. При ошибке проверить журналы IIS, WAS и события SOLIDWORKS PDM Database Server.

## 5. Контрольные результаты восстановления 18.12.2026

| Проверка | Результат |
|---|---|
| SQL-база PDM_Main | ONLINE |
| Регистрация локального вида в Databases | Создана мастером View Setup |
| Локальный вид | E:\PDM_Views\PDM_Main, существует |
| Вход через локальный вид | Успешен |
| Удостоверение пула Web2 | NetworkService |
| Удостоверение пула API | NetworkService |
| Пул Web2 | Started |
| Пул API | Started |
| Web2 | Работает, вход в хранилище восстановлен |

## 6. Что не следует делать при таком сбое

- Не удалять и не пересоздавать SQL-базу **PDM_Main**.
- Не удалять и не пересоздавать архив **E:\PDM_Archives\Data\PDM_Main**.
- Не менять пароль **sa**, режим SQL-аутентификации или права SQL без подтверждённой причины.
- Не создавать вручную ключи реестра в **Databases**.
- Не использовать тестовые значения **Test_PDM**, **SWPDM** или **SWPDM_Test** в конфигурации целевого сервера.
- Не назначать пулу IIS учётную запись **Администратор**.
- Не считать HTTP 503 доказательством неисправности SQL: сначала проверить состояние пула IIS и события WAS.

## 7. Эксплуатационное правило

После переустановки или переноса SOLIDWORKS PDM Server на сервер, где размещён Web2, необходимо отдельно проверить наличие локального вида каждого хранилища, которое обслуживает этот Web2. Сам факт наличия SQL-базы, регистрации хранилища на Archive Server и файлов **Web.config** не заменяет регистрацию локального вида на веб-сервере.

Локальный вид должен быть создан штатным View Setup и проверен входом. После этого проверить удостоверения и состояние пулов Web2 и API, затем выполнить контрольный вход через браузер.
