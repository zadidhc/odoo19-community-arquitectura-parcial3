# Corrige el nombre HTTP de descarga, sin cambiar el XML ni su firma.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$path = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat\models\account_move.py'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'No se encontro account_move.py.' }
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
Write-Host '=== COMPROBACION PREVIA ==='
$rucRevision = Read-Host 'RUC de la empresa de laboratorio (no se publica el original)'
if ($rucRevision -notmatch '^\d{11}$') { throw 'RUC invalido' }
$expected = "$rucRevision-03-B001-00000001.xml"
$filename = Query-Db "SELECT l10n_pe_edi_xml_filename FROM account_move WHERE name='B001-00000001' AND state='posted' AND l10n_pe_edi_state='to_send';"
if ($filename -ne $expected) { throw "Nombre interno no esperado: $filename. No se modificara el codigo." }
Write-Host "Nombre SUNAT guardado: $filename"
$before = Query-Db "SELECT id,name,state,COALESCE(l10n_pe_edi_xml_filename,''),COALESCE(l10n_pe_edi_hash,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
docker compose exec -T odoo grep -n -F '/web/content/<int:id>/<string:filename>' /opt/odoo/addons/web/controllers/binary.py
if ($LASTEXITCODE -ne 0) { throw 'No se confirmo la ruta de descarga estandar de esta version de Odoo.' }
$remoteHash = docker compose exec -T odoo sha256sum /mnt/custom_addons/pe_edi_sunat/models/account_move.py
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer el addon montado.' }
if (($remoteHash -split '\s+')[0] -ne (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()) {
    throw 'El archivo local no coincide con el montado. No se modificara.'
}
$s = [IO.File]::ReadAllText($path)
$old = "'url': '/web/content/%d?download=true' % attachment.id,"
$new = "'url': '/web/content/%d/%s?download=true' % (attachment.id, quote(self[filename_field] or attachment.name, safe='')),"
$changed = $false
$backup = $null
if (-not $s.Contains($new)) {
    if ([regex]::Matches($s,[regex]::Escape($old)).Count -ne 1 -or -not $s.Contains('def _l10n_pe_edi_download(self, field_name, filename_field):')) {
        throw 'El metodo de descarga no coincide con la version esperada.'
    }
    $updated = $s.Replace($old,$new)
    if (-not $updated.Contains('from urllib.parse import quote')) {
        $anchor = [regex]'(?m)^import logging(?=\r?$)'
        if ($anchor.Matches($updated).Count -ne 1) { throw 'No se encontro la seccion de importaciones esperada.' }
        $nl = if ($updated.Contains("`r`n")) { "`r`n" } else { "`n" }
        $updated = $anchor.Replace($updated, ('import logging' + $nl + 'from urllib.parse import quote'),1)
    }
    $backup = Join-Path $backupDir ('account_move_antes_nombre_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '.py.bak')
    Copy-Item -LiteralPath $path -Destination $backup
    [IO.File]::WriteAllText($path,$updated,(New-Object System.Text.UTF8Encoding($false)))
    $changed = $true
    Write-Host "Copia reversible: $backup"
}
docker compose exec -T odoo python -c "import ast; from pathlib import Path; ast.parse(Path('/mnt/custom_addons/pe_edi_sunat/models/account_move.py').read_text(encoding='utf-8')); print('Sintaxis Python: OK')"
if ($LASTEXITCODE -ne 0) {
    if ($changed) { Copy-Item -LiteralPath $backup -Destination $path -Force }
    throw 'La verificacion de sintaxis fallo. Se restauro el codigo anterior.'
}
Write-Host '=== REINICIO DEL SERVICIO ODOO PARA RECARGAR PYTHON ==='
docker compose restart odoo
if ($LASTEXITCODE -ne 0) { throw 'El reinicio no termino correctamente. Comparta la salida.' }
$after = Query-Db "SELECT id,name,state,COALESCE(l10n_pe_edi_xml_filename,''),COALESCE(l10n_pe_edi_hash,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
if ($after -ne $before) { throw 'La verificacion detecto cambios inesperados en el estado de los comprobantes.' }
Write-Host '=== NOMBRE DE DESCARGA CORREGIDO ===' -ForegroundColor Green
Write-Host 'Comprobantes y hashes conservados. No se modificaron ni reenviaron los XML.'
Write-Host 'Recargue Odoo, abra la boleta y vuelva a Descargar XML. El nombre debe coincidir con el nombre SUNAT guardado.'
