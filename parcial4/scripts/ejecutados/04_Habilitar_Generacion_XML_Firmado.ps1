# Incorpora una accion de interfaz al addon existente. No envia comprobantes.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$view = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat\views\account_move_views.xml'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
if (-not (Test-Path -LiteralPath $view -PathType Leaf)) { throw "No se encontro la vista: $view" }
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro la carpeta de la migracion.' }
$cfg = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password.' }
function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
Write-Host '=== VERIFICACION PREVIA ==='
if ((Query-Db "SELECT state FROM ir_module_module WHERE name='pe_edi_sunat';") -ne 'installed') { throw 'El addon no esta instalado en la base final.' }
if ((Query-Db "SELECT count(*) FROM account_move WHERE state='posted' AND name IN ('F001-00000001','B001-00000001');") -ne '2') { throw 'No se encontraron los dos comprobantes de prueba registrados.' }
if ((Query-Db "SELECT count(*) FROM res_company WHERE l10n_pe_edi_environment='beta' AND l10n_pe_edi_certificate_id IS NOT NULL;") -ne '1') { throw 'No se confirmo Beta y certificado activo. Revise Ajustes SUNAT.' }
docker compose exec -T odoo grep -n 'def action_l10n_pe_edi_generate_xml' /mnt/custom_addons/pe_edi_sunat/models/account_move.py
if ($LASTEXITCODE -ne 0) { throw 'La funcion de generacion independiente no existe en el addon montado.' }

$encoding = New-Object System.Text.UTF8Encoding($false)
$original = [IO.File]::ReadAllText($view)
# Comprobar que el archivo del host corresponde al addon montado.
$containerHash = docker compose exec -T odoo sha256sum /mnt/custom_addons/pe_edi_sunat/views/account_move_views.xml
if ($LASTEXITCODE -ne 0) { throw 'No se pudo comprobar la vista montada.' }
$hostHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $view).Hash.ToLowerInvariant()
if (($containerHash -split '\s+')[0] -ne $hostHash) { throw 'La vista del host no coincide con la montada. No se modificara.' }

[xml]$before = $original
$headerPath = "//record[@id='view_move_form']//xpath[@expr='//header']"
$header = $before.SelectSingleNode($headerPath)
if (-not $header) { throw 'No se encontro la herencia de cabecera esperada.' }
$existing = $header.SelectNodes("button[@name='action_l10n_pe_edi_generate_xml']")
if ($existing.Count -gt 1) { throw 'Hay acciones de generacion duplicadas. Revise antes de continuar.' }
$changed = $false
$back = $null
if ($existing.Count -eq 0) {
    $anchor = [regex]'(?m)^(?<indent>[ \t]*)<button name="action_l10n_pe_edi_generate_and_send"'
    if ($anchor.Matches($original).Count -ne 1) { throw 'La cabecera difiere de la esperada. No se modificara.' }
    $newline = if ($original.Contains("`r`n")) { "`r`n" } else { "`n" }
    $indent = $anchor.Match($original).Groups['indent'].Value
    $newLines = @()
    if (-not $before.SelectSingleNode("//field[@name='l10n_pe_edi_xml_file']")) {
        $newLines += "$indent<field name=`"l10n_pe_edi_xml_file`" invisible=`"1`"/>"
    }
    $newLines += @(
        "$indent<button name=`"action_l10n_pe_edi_generate_xml`" type=`"object`"",
        "$indent        string=`"Generar XML firmado`"",
        "$indent        groups=`"pe_edi_sunat.group_pe_edi_user`"",
        "$indent        invisible=`"not l10n_pe_edi_is_required or state != 'posted' or l10n_pe_edi_xml_file or l10n_pe_edi_state == 'accepted'`"/>"
    )
    $at = $anchor.Match($original).Index
    $updated = $original.Insert($at, ($newLines -join $newline) + $newline)
    [xml]$after = $updated
    if ($after.SelectNodes("$headerPath/button[@name='action_l10n_pe_edi_generate_xml']").Count -ne 1 -or
        $after.SelectNodes("$headerPath/button[@name='action_l10n_pe_edi_generate_and_send']").Count -ne 1) {
        throw 'La validacion XML del cambio fallo.'
    }
    $back = Join-Path $backupDir ('account_move_views_antes_xml_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '.xml.bak')
    Copy-Item -LiteralPath $view -Destination $back
    [IO.File]::WriteAllText($view,$updated,$encoding)
    $changed = $true
    Write-Host "Vista actualizada. Copia reversible: $back"
} else {
    Write-Host 'La accion ya existe. Se verificara la actualizacion de la base.'
}
$common = @('--db_host=db','--db_port=5432','--db_user=odoo',$pgArg,
    '--data-dir=/var/lib/odoo','--addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons','--no-http','--stop-after-init')
Write-Host '=== ACTUALIZACION DEL ADDON (SOLO BASE FINAL) ==='
docker compose exec -T odoo python odoo-bin -d $target @common -u pe_edi_sunat
if ($LASTEXITCODE -ne 0) {
    if ($changed) { Copy-Item -LiteralPath $back -Destination $view -Force }
    throw 'La actualizacion fallo. Se restauro el archivo original si fue modificado. Comparta la salida de error.'
}
Write-Host '=== VERIFICACION POSTERIOR ==='
if ((Query-Db "SELECT count(*) FROM ir_ui_view v JOIN ir_model_data x ON x.model='ir.ui.view' AND x.res_id=v.id WHERE x.module='pe_edi_sunat' AND x.name='view_move_form' AND v.arch_db::text LIKE '%action_l10n_pe_edi_generate_xml%';") -ne '1') {
    throw 'La actualizacion termino pero la accion no aparece en la vista guardada. No se enviaron documentos.'
}
docker compose exec -T db psql -X -v ON_ERROR_STOP=1 -U odoo -d $target -c "SELECT id,name,state,amount_total FROM account_move WHERE move_type='out_invoice' ORDER BY id;"
if ($LASTEXITCODE -ne 0) { throw 'No se pudo verificar el estado de los comprobantes.' }
Write-Host '=== BOTON DE GENERACION XML HABILITADO ===' -ForegroundColor Green
Write-Host 'Recarga Odoo con Ctrl+F5. No se genero ni envio ningun comprobante; la prueba debe ejecutarse desde la interfaz.'
