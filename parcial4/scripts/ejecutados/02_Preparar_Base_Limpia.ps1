# Inicializa solo una base nueva para migracion selectiva de Odoo 19.
# No restaura dumps, no elimina bases, no cambia las bases de origen y laboratorio.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$folder = Join-Path (Get-Location).Path 'migracion_selectiva'
$exportFile = Get-ChildItem -LiteralPath $folder -Filter 'parcial3_datos_*.json' -File |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $exportFile) { throw 'Primero ejecute la exportacion selectiva del Paso 01.' }
$src = Get-Content -LiteralPath $exportFile.FullName -Raw | ConvertFrom-Json
if ($src.source_db -ne 'odoo_parcial3' -or -not $src.read_only -or $src.schema_version -ne 1 -or
    $src.company.source_id -ne 2 -or $src.company.name -ne 'Demo Parcial 3' -or
    $src.users.Count -ne 3 -or $src.products.Count -ne 2 -or $src.orders.Count -ne 2) {
    throw 'El archivo de exportacion no corresponde a los datos seleccionados.'
}
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $exportFile.FullName).Hash
$marker = Join-Path $folder 'odoo_parcial4_final.preparacion.json'
$config = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($config.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password.' }

$common = @('--db_host=db','--db_port=5432','--db_user=odoo',$pgArg,
    '--data-dir=/var/lib/odoo','--addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons','--no-http')
function Query-Db([string]$database,[string]$query) {
    $lines = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $database -c $query
    if ($LASTEXITCODE -ne 0) { throw "Fallo la consulta de verificacion en $database." }
    return (($lines | Out-String).Trim())
}

Write-Host '=== FASE 1: BASE NUEVA, SIN DATOS DEMO ==='
$exists = Query-Db 'postgres' "SELECT datname FROM pg_database WHERE datname='$target';"
if ($exists -eq '') {
    if (Test-Path -LiteralPath $marker) { throw 'Existe un marcador previo sin su base correspondiente. Revise antes de continuar.' }
    docker compose exec -T db createdb -U odoo -T template0 -E UTF8 "$target"
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear la nueva base.' }
    @{ target = $target; source = 'odoo_parcial3'; export_sha256 = $hash; export_file = $exportFile.Name; created_at = (Get-Date).ToString('o') } |
        ConvertTo-Json | Set-Content -LiteralPath $marker -Encoding UTF8
    Write-Host "Base creada: $target"
} else {
    if (-not (Test-Path -LiteralPath $marker)) { throw "La base $target ya existe pero no tiene marcador de esta migracion. No se modificara." }
    $m = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
    if ($m.target -ne $target -or $m.source -ne 'odoo_parcial3' -or $m.export_sha256 -ne $hash) {
        throw 'El marcador existente no coincide con la exportacion. No se modificara la base.'
    }
    Write-Host 'Base propia de esta migracion detectada. Se permite continuar desde la fase pendiente.'
}
$hasTable = Query-Db $target "SELECT coalesce(to_regclass('public.ir_module_module')::text,'');"
$baseState = ''
if ($hasTable) { $baseState = Query-Db $target "SELECT state FROM ir_module_module WHERE name='base';" }
if ($baseState -ne 'installed') {
    docker compose exec -T odoo python odoo-bin -d "$target" @common -i base --without-demo=True --stop-after-init
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo inicializar base. Las otras bases no se tocaron.' }
}
if ((Query-Db $target "SELECT state FROM ir_module_module WHERE name='base';") -ne 'installed') {
    throw 'El modulo base no quedo instalado.'
}

$isPrepared = Query-Db $target "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.base_preparada';"
if ($isPrepared -and $isPrepared -ne $hash) { throw 'La base tiene una marca interna de otra exportacion.' }
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$remote = "/tmp/parcial4_preparacion_$stamp.json"
docker compose cp "$($exportFile.FullName)" "odoo:${remote}"
if ($LASTEXITCODE -ne 0) { throw 'No se pudo enviar el archivo privado al contenedor.' }

try {
    if ($isPrepared -ne $hash) {
        Write-Host '=== FASE 2: PAIS, MONEDA Y ACCESO ADMINISTRATIVO ==='
        Write-Host 'Introduce una contrasena para tu usuario administrador de la NUEVA base. Puedes usar tu contrasena habitual de Odoo si lo deseas; no afecta a la anterior.'
        $secure = Read-Host 'Contrasena del administrador en la base final' -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try {
            $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
            if ($plain.Length -lt 8) { throw 'La contrasena debe contener al menos 8 caracteres. Vuelva a ejecutar el script para continuar.' }
            $passwordB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($plain))
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
            $plain = $null
            $secure = $null
        }

        $code = @'
import json, base64
assert env.cr.dbname == "odoo_parcial4_final"
with open(EXPORT_PATH, encoding="utf-8") as f:
    src = json.load(f)
assert src["source_db"] == "odoo_parcial3"
company_model = env["res.company"].sudo()
companies = company_model.search([])
assert len(companies) == 1, "Se esperaba una sola empresa sin datos demo"
company = companies[0]
assert company.name in ("My Company", "Demo Parcial 3"), "Empresa inicial inesperada"
country = env["res.country"].sudo().search([("code", "=", "PE")], limit=1)
currency = env["res.currency"].sudo().with_context(active_test=False).search([("name", "=", "PEN")], limit=1)
assert country and currency, "Faltan los datos base de Peru o PEN"
currency.write({"active": True})
company.write({"name": src["company"]["name"], "currency_id": currency.id})
company.write({"country_id": country.id})
company.partner_id.write({"country_id": country.id})
source_admin = next(u for u in src["users"] if u["source_id"] == 2)
admin = env.ref("base.user_admin").sudo()
admin.write({"login": source_admin["login"], "name": source_admin["name"],
    "company_id": company.id, "company_ids": [(6, 0, [company.id])],
    "password": base64.b64decode(ADMIN_PASSWORD_B64).decode("utf-8")})
env["ir.config_parameter"].sudo().set_param("p4.migracion.base_preparada", EXPORT_SHA256)
env.cr.commit()
print("EMPRESA PREPARADA:", company.name, "| Pais:", company.country_id.code, "| Moneda:", company.currency_id.name)
print("Administrador inicial personalizado. Contrasena configurada sin mostrarla.")
'@
        $payload = "EXPORT_PATH = '$remote'`nEXPORT_SHA256 = '$hash'`nADMIN_PASSWORD_B64 = '$passwordB64'`n" + $code
        try {
            $payload | docker compose exec -T odoo python odoo-bin shell -d "$target" @common
            if ($LASTEXITCODE -ne 0) { throw 'La configuracion inicial no termino correctamente.' }
        } finally {
            $payload = $null
            $passwordB64 = $null
        }
        if ((Query-Db $target "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.base_preparada';") -ne $hash) {
            throw 'No se confirmo la marca interna de preparacion.'
        }
    } else {
        Write-Host '=== FASE 2 YA COMPLETADA: SE CONSERVA LA CONTRASENA ==='
    }

    Write-Host '=== FASE 3: INSTALACION DE APLICACIONES Y LOCALIZACION ==='
    $modules = @('account','contacts','mail','sale_management','stock','l10n_pe','account_debit_note','pe_edi_sunat')
    $sqlNames = "'" + ($modules -join "','") + "'"
    $installed = Query-Db $target "SELECT count(*) FROM ir_module_module WHERE state='installed' AND name IN ($sqlNames);"
    if ([int]$installed -ne $modules.Count) {
        $languages = @($src.users | ForEach-Object { $_.lang } | Where-Object { $_ -and $_ -ne 'en_US' } | Sort-Object -Unique)
        $languageArgs = @()
        if ($languages.Count -gt 0) { $languageArgs += "--load-language=$($languages -join ',')" }
        docker compose exec -T odoo python odoo-bin -d "$target" @common -i ($modules -join ',') --without-demo=True @languageArgs --stop-after-init
        if ($LASTEXITCODE -ne 0) { throw 'La instalacion de aplicaciones no termino. No se modificaron las bases anteriores.' }
    }

    Write-Host '=== FASE 4: VERIFICACION DE BASE LIMPIA Y PLAN CONTABLE ==='
    $verify = @'
assert env.cr.dbname == "odoo_parcial4_final"
assert env["ir.config_parameter"].sudo().get_param("p4.migracion.base_preparada") == EXPORT_SHA256
companies = env["res.company"].sudo().search([])
assert len(companies) == 1, "Hay mas de una empresa"
company = companies[0]
assert company.name == "Demo Parcial 3"
assert company.country_id.code == "PE" and company.currency_id.name == "PEN"
wanted = ["account","contacts","mail","sale_management","stock","l10n_pe","account_debit_note","pe_edi_sunat"]
states = {m.name:m.state for m in env["ir.module.module"].sudo().search([("name","in",wanted)])}
assert all(states.get(m) == "installed" for m in wanted), states
account_moves = env["account.move"].sudo().search_count([("company_id","=",company.id)])
assert account_moves == 0, "Hay movimientos contables; se detiene antes de cambiar el plan"
chart = env["account.chart.template"].sudo().with_company(company)
if company.chart_template != "pe":
    chart.try_loading("pe", company=company, install_demo=False)
    env.cr.commit()
assert company.chart_template == "pe", "No se confirmo el plan contable peruano"
assert company.account_fiscal_country_id.code == "PE", "El pais fiscal no es Peru"
taxes = env["account.tax"].sudo().with_company(company).search([
    ("company_id", "=", company.id), ("type_tax_use", "=", "sale"), ("amount", "=", 18),
    ("active", "=", True)])
assert taxes, "No se encontro un impuesto de venta de 18 por ciento"
journals = env["account.journal"].sudo().search([("company_id","=",company.id),("type","=","sale")])
assert journals, "No se encontro un diario de ventas"
assert env["account.move"].sudo().search_count([("company_id","=",company.id)]) == 0
print("=== BASE FINAL LISTA PARA EL SEEDER ===")
print("Base:", env.cr.dbname)
print("Empresa:", company.name, "| ID:", company.id)
print("Pais:", company.country_id.code, "| Pais fiscal:", company.account_fiscal_country_id.code, "| Moneda:", company.currency_id.name)
print("Plan contable:", company.chart_template)
print("Modulos:", ", ".join(m + "=" + states[m] for m in wanted))
print("Diarios de venta:", [(j.id, j.code, j.l10n_latam_use_documents, j.l10n_pe_edi_series) for j in journals])
print("Impuestos de venta de 18%:", [(t.id, t.name, t.amount) for t in taxes])
print("Movimientos contables:", env["account.move"].sudo().search_count([]))
print("Pedidos de venta:", env["sale.order"].sudo().search_count([]))
print("Empresas:", len(companies))
print("Idiomas activos:", [(l.code, l.name) for l in env["res.lang"].sudo().search([])])
env["ir.config_parameter"].sudo().set_param("p4.migracion.base_limpia_verificada", EXPORT_SHA256)
env.cr.commit()
'@
    $payload = "EXPORT_SHA256 = '$hash'`n" + $verify
    $payload | docker compose exec -T odoo python odoo-bin shell -d "$target" @common
    if ($LASTEXITCODE -ne 0) { throw 'La validacion de la base no termino correctamente.' }
    if ((Query-Db $target "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.base_limpia_verificada';") -ne $hash) {
        throw 'No se pudo confirmar la validacion de la base.'
    }
    Write-Host 'Preparacion completada. Se conservan odoo_parcial3 y odoo_parcial4_prueba.' -ForegroundColor Green
} finally {
    docker compose exec -T odoo rm -f -- "$remote"
}
