# Formato legible y confirmacion visual solo para XML de diagnostico Beta.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$base = (Get-Location).Path
$model = Join-Path $base 'custom_addons\pe_edi_sunat\models\account_move.py'
$remote = '/mnt/custom_addons/pe_edi_sunat/models/account_move.py'
$backupDir = Join-Path $base 'migracion_selectiva'
$encoding = New-Object System.Text.UTF8Encoding($false)

function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
function Assert-Mounted {
    $hash = docker compose exec -T odoo sha256sum $remote
    if ($LASTEXITCODE -ne 0 -or ($hash -split '\s+')[0] -ne (Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'El archivo local no coincide con el archivo montado.'
    }
}
Write-Host '=== COMPROBACION PREVIA ==='
if (-not (Test-Path -LiteralPath $model -PathType Leaf) -or -not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro el proyecto esperado.' }
if ((Query-Db "SELECT state FROM ir_module_module WHERE name='pe_edi_sunat';") -ne 'installed') { throw 'Addon no instalado en base final.' }
if ((Query-Db "SELECT count(*) FROM res_company WHERE l10n_pe_edi_environment='beta';") -ne '1') { throw 'La empresa no esta en ambiente Beta.' }
if ((Query-Db "SELECT count(*) FROM account_move WHERE state='posted' AND name IN ('F001-00000001','B001-00000001');") -ne '2') { throw 'No se encontraron los comprobantes registrados.' }
$movesSql = "SELECT id,name,state,amount_total,COALESCE(l10n_pe_edi_state,''),COALESCE(l10n_pe_edi_hash,''),COALESCE(l10n_pe_edi_xml_filename,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
$attachmentsSql = "SELECT id,res_id,res_field,description,name,checksum,store_fname,file_size FROM ir_attachment WHERE res_model='account.move' AND (res_field IN ('l10n_pe_edi_xml_file','l10n_pe_edi_cdr_file','l10n_pe_edi_qr_image') OR description='pe_edi_sunat:xml_sin_firma_beta') ORDER BY id;"
$beforeMoves = Query-Db $movesSql
$beforeAttachments = Query-Db $attachmentsSql
Assert-Mounted
$source = [IO.File]::ReadAllText($model)
$nl = if ($source.Contains("`r`n")) { "`r`n" } else { "`n" }
$startAnchor = '    def action_l10n_pe_edi_generate_unsigned_xml(self):'
$endAnchor = '    def _l10n_pe_edi_unsigned_attachment_domain(self):'
if ([regex]::Matches($source,[regex]::Escape($startAnchor)).Count -ne 1 -or [regex]::Matches($source,[regex]::Escape($endAnchor)).Count -ne 1) { throw 'No se encontro metodo unico del paso 06.' }
$start = $source.IndexOf($startAnchor)
$end = $source.IndexOf($endAnchor)
if ($end -le $start) { throw 'Limites de metodo incorrectos.' }
$method = $source.Substring($start,$end-$start)
if (-not $method.Contains("'pe_edi_sunat:xml_sin_firma_beta'") -or -not $method.Contains("root.findall('.//{%s}Signature' % ns['ds'])")) { throw 'El metodo no coincide con el paso 06.' }
$oldLine = "        xml_bytes = etree.tostring(root, xml_declaration=True, encoding='UTF-8', standalone=False)"
$newLine = "        xml_bytes = etree.tostring(root, xml_declaration=True, encoding='UTF-8', standalone=False, pretty_print=True)"
$marker = '# 07: pretty-print unsigned XML and notify the operator.'
$changed = -not $method.Contains($marker)
if ($changed) {
    if ([regex]::Matches($method,[regex]::Escape($oldLine)).Count -ne 1 -or [regex]::Matches($method,'(?m)^        return True\r?$').Count -ne 1) { throw 'No coincide la version esperada del paso 06.' }
    $newMethod = $method.Replace($oldLine, ('        ' + $marker + $nl + $newLine + $nl + '        etree.fromstring(xml_bytes)'))
    $notification = @'
        return {
            'type': 'ir.actions.client',
            'tag': 'display_notification',
            'params': {
                'title': self.env._("XML de prueba listo"),
                'message': self.env._("XML sin firma disponible. Pulsa Descargar XML sin firma."),
                'type': 'success',
                'sticky': False,
            },
        }
'@
    $notification = ($notification -replace '\r?\n',$nl).TrimEnd([char[]]"`r`n")
    $newMethod = $newMethod.Replace('        return True',$notification)
    $newSource = $source.Substring(0,$start) + $newMethod + $source.Substring($end)
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $backup = Join-Path $backupDir "account_move_antes_formato_xml_$stamp.py.bak"
    Copy-Item -LiteralPath $model -Destination $backup
    try {
        [IO.File]::WriteAllText($model,$newSource,$encoding)
        Assert-Mounted
        docker compose exec -T odoo python -c "import ast; from pathlib import Path; ast.parse(Path('$remote').read_text(encoding='utf-8')); print('Sintaxis Python: OK')"
        if ($LASTEXITCODE -ne 0) { throw 'Fallo comprobacion de sintaxis.' }
    } catch {
        Copy-Item -LiteralPath $backup -Destination $model -Force
        throw
    }
    Write-Host "Respaldo reversible: $backup"
} else {
    if (-not $method.Contains($newLine) -or -not $method.Contains("'tag': 'display_notification'")) { throw 'Cambio previo incompleto.' }
    Write-Host 'Cambio ya presente.'
}
Write-Host '=== REINICIO PARA RECARGAR PYTHON (SIN ACTUALIZAR MODULOS) ==='
docker compose restart odoo
if ($LASTEXITCODE -ne 0) { throw 'Fallo reinicio. Comparta la salida.' }
if ($beforeMoves -ne (Query-Db $movesSql) -or $beforeAttachments -ne (Query-Db $attachmentsSql)) { throw 'Se detectaron diferencias inesperadas en documentos o adjuntos.' }
Write-Host '=== FORMATO XML SIN FIRMA HABILITADO ===' -ForegroundColor Green
Write-Host 'UTF-8 y sangria; confirmacion visual al generar.'
Write-Host 'Comprobantes, hashes, QR y adjuntos anteriores conservados.'
Write-Host 'No se genero ni envio ningun XML. Recargue Odoo y genere nuevamente el XML sin firma.'
