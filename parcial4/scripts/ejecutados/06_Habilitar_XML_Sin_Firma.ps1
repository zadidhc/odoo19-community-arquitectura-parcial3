# Crea una salida UBL de diagnostico independiente del XML firmado.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$base = (Get-Location).Path
$model = Join-Path $base 'custom_addons\pe_edi_sunat\models\account_move.py'
$view = Join-Path $base 'custom_addons\pe_edi_sunat\views\account_move_views.xml'
$backupDir = Join-Path $base 'migracion_selectiva'
$encoding = New-Object System.Text.UTF8Encoding($false)
function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
function Assert-Mounted([string]$local,[string]$remote) {
    if (-not (Test-Path -LiteralPath $local -PathType Leaf)) { throw "No se encontro $local" }
    $hash = docker compose exec -T odoo sha256sum $remote
    if ($LASTEXITCODE -ne 0 -or ($hash -split '\s+')[0] -ne (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw "No coincide el archivo montado: $local"
    }
}
function Insert-Before([string]$source,[string]$anchor,[string]$block) {
    if ([regex]::Matches($source,[regex]::Escape($anchor)).Count -ne 1) { throw "Ancla no encontrada de forma unica: $anchor" }
    $nl = if ($source.Contains("`r`n")) { "`r`n" } else { "`n" }
    $block = ($block -replace '\r?\n', $nl).TrimEnd([char[]]"`r`n")
    return $source.Replace($anchor,$block + $nl + $anchor)
}
Write-Host '=== COMPROBACION PREVIA ==='
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
if ((Query-Db "SELECT state FROM ir_module_module WHERE name='pe_edi_sunat';") -ne 'installed') { throw 'Addon no instalado en base final.' }
if ((Query-Db "SELECT count(*) FROM account_move WHERE state='posted' AND name IN ('F001-00000001','B001-00000001');") -ne '2') { throw 'No se encontraron los dos comprobantes.' }
if ((Query-Db "SELECT count(*) FROM res_company WHERE l10n_pe_edi_environment='beta';") -ne '1') { throw 'La base final no esta en ambiente Beta.' }
$beforeMoves = Query-Db "SELECT id,name,state,amount_total,COALESCE(l10n_pe_edi_state,''),COALESCE(l10n_pe_edi_hash,''),COALESCE(l10n_pe_edi_xml_filename,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
$beforeAttachments = Query-Db "SELECT id,res_id,res_field,checksum,store_fname,file_size FROM ir_attachment WHERE res_model='account.move' AND res_field IN ('l10n_pe_edi_xml_file','l10n_pe_edi_cdr_file','l10n_pe_edi_qr_image') ORDER BY id;"
if (-not $beforeAttachments) { throw 'No se encontro el XML firmado esperado.' }
Assert-Mounted $model '/mnt/custom_addons/pe_edi_sunat/models/account_move.py'
Assert-Mounted $view '/mnt/custom_addons/pe_edi_sunat/views/account_move_views.xml'
$cfgText = docker compose config --format json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$cfg = ($cfgText | Out-String) | ConvertFrom-Json
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password.' }
$m = [IO.File]::ReadAllText($model)
$v = [IO.File]::ReadAllText($view)
if (-not $m.Contains("quote(self[filename_field] or attachment.name, safe='')")) { throw 'Falta la correccion del paso 05.' }
if (-not $v.Contains('name="action_l10n_pe_edi_generate_xml"')) { throw 'Falta el boton del paso 04.' }

$methodBlock = @'
    def action_l10n_pe_edi_generate_unsigned_xml(self):
        self.ensure_one()
        if not self.env.user.has_group('pe_edi_sunat.group_pe_edi_user'):
            raise UserError(self.env._("No tiene permiso para generar XML de prueba."))
        if not self.l10n_pe_edi_is_required or self.state != 'posted':
            raise UserError(self.env._("Registra un comprobante peruano antes de generar el XML."))
        if self.company_id.l10n_pe_edi_environment != 'beta':
            raise UserError(self.env._("La generacion de XML sin firma es solo para pruebas Beta."))
        if not self.l10n_pe_edi_issue_time:
            self.l10n_pe_edi_issue_time = fields.Datetime.context_timestamp(
                self, fields.Datetime.now()).strftime('%H:%M:%S')
        # Build from the accounting record, never modify a signed attachment.
        root = ubl_invoice_builder.build_xml_for_move(self)
        ns = ubl_invoice_builder.NS
        extensions = root.findall('{%s}UBLExtensions' % ns['ext'])
        if len(extensions) != 1:
            raise UserError(self.env._("No se encontro la extension UBL esperada."))
        extension = extensions[0]
        contents = extension.findall('.//{%s}ExtensionContent' % ns['ext'])
        if len(contents) != 1 or len(contents[0]) or (contents[0].text or '').strip():
            raise UserError(self.env._("La extension UBL no es un marcador vacio."))
        root.remove(extension)
        if root.findall('.//{%s}Signature' % ns['ds']):
            raise UserError(self.env._("El XML de prueba no debe contener una firma criptografica."))
        xml_bytes = etree.tostring(root, xml_declaration=True, encoding='UTF-8', standalone=False)
        serie, correlativo = self.l10n_pe_edi_series_number()
        filename = zip_helper.sunat_file_name(
            self.company_id.l10n_pe_edi_get_ruc(),
            self.l10n_latam_document_type_id.code, serie, correlativo)
        # Standard Odoo attachment, distinct from res_field=XML firmado.
        # Reuse the latest identical snapshot; retain earlier changed versions.
        domain = self._l10n_pe_edi_unsigned_attachment_domain()
        latest = self.env['ir.attachment'].with_context(bin_size=False).search(domain, order='id desc', limit=1)
        if not latest or base64.b64decode(latest.datas or b'') != xml_bytes or latest.name != filename:
            self.env['ir.attachment'].create({
                'name': filename,
                'description': 'pe_edi_sunat:xml_sin_firma_beta',
                'type': 'binary',
                'datas': base64.b64encode(xml_bytes),
                'mimetype': 'application/xml',
                'res_model': self._name,
                'res_id': self.id,
            })
            self.env['pe.edi.log'].create_log(
                self, 'generate', True, 'XML de diagnostico SIN FIRMA (Beta): %s' % filename)
        return True

    def _l10n_pe_edi_unsigned_attachment_domain(self):
        self.ensure_one()
        return [('res_model', '=', self._name), ('res_id', '=', self.id),
                ('res_field', '=', False), ('type', '=', 'binary'),
                ('description', '=', 'pe_edi_sunat:xml_sin_firma_beta')]

    def action_l10n_pe_edi_download_unsigned_xml(self):
        self.ensure_one()
        if not self.env.user.has_group('pe_edi_sunat.group_pe_edi_user'):
            raise UserError(self.env._("No tiene permiso para descargar XML de prueba."))
        if not self.l10n_pe_edi_is_required or self.state != 'posted':
            raise UserError(self.env._("Registra el comprobante antes de descargar el XML."))
        attachment = self.env['ir.attachment'].search(
            self._l10n_pe_edi_unsigned_attachment_domain(), order='id desc', limit=1)
        if not attachment:
            raise UserError(self.env._("Genera primero el XML de prueba sin firma."))
        return {
            'type': 'ir.actions.act_url',
            'url': '/web/content/%d/%s?download=true' % (attachment.id, quote(attachment.name, safe='')),
            'target': 'self',
        }

'@
$viewBlock = @'
                    <group string="XML de prueba sin firma (Beta)" groups="pe_edi_sunat.group_pe_edi_user"
                           invisible="state != 'posted'">
                        <button name="action_l10n_pe_edi_generate_unsigned_xml" type="object"
                                string="Generar XML sin firma (prueba)"/>
                        <button name="action_l10n_pe_edi_download_unsigned_xml" type="object"
                                string="Descargar XML sin firma" class="btn-link"/>
                    </group>
'@
$flags = @($m.Contains('def action_l10n_pe_edi_generate_unsigned_xml('),
           $m.Contains('def action_l10n_pe_edi_download_unsigned_xml('),
           $v.Contains('name="action_l10n_pe_edi_generate_unsigned_xml"'),
           $v.Contains('name="action_l10n_pe_edi_download_unsigned_xml"'))
$present = @($flags | Where-Object { $_ }).Count
if ($present -ne 0 -and $present -ne $flags.Count) { throw 'Hay una aplicacion parcial del paso 06. No modificar.' }
$changed = $present -eq 0
if ($changed) {
    $newModel = Insert-Before $m '    def action_l10n_pe_edi_download_xml(self):' $methodBlock
    $newView = Insert-Before $v '                    <group string="Error"' $viewBlock
    [xml]$parsed = $newView
    if ($parsed.SelectNodes("//button[@name='action_l10n_pe_edi_generate_unsigned_xml']").Count -ne 1 -or
        $parsed.SelectNodes("//button[@name='action_l10n_pe_edi_download_unsigned_xml']").Count -ne 1 -or
        $parsed.SelectNodes("//button[@name='action_l10n_pe_edi_generate_xml']").Count -ne 1) {
        throw 'Validacion de la vista fallo.'
    }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $backupModel = Join-Path $backupDir "account_move_antes_sin_firma_$stamp.py.bak"
    $backupView = Join-Path $backupDir "account_move_views_antes_sin_firma_$stamp.xml.bak"
    Copy-Item -LiteralPath $model -Destination $backupModel
    Copy-Item -LiteralPath $view -Destination $backupView
    try {
        [IO.File]::WriteAllText($model,$newModel,$encoding)
        [IO.File]::WriteAllText($view,$newView,$encoding)
    } catch {
        Copy-Item -LiteralPath $backupModel -Destination $model -Force
        Copy-Item -LiteralPath $backupView -Destination $view -Force
        throw
    }
    Write-Host "Respaldo modelo: $backupModel"
    Write-Host "Respaldo vista: $backupView"
} else { Write-Host 'El cambio ya esta presente; se verificara la actualizacion.' }

docker compose exec -T odoo python -c "import ast; from pathlib import Path; from lxml import etree; ast.parse(Path('/mnt/custom_addons/pe_edi_sunat/models/account_move.py').read_text(encoding='utf-8')); etree.parse('/mnt/custom_addons/pe_edi_sunat/views/account_move_views.xml'); print('Sintaxis Python y XML: OK')"
if ($LASTEXITCODE -ne 0) {
    if ($changed) {
        Copy-Item -LiteralPath $backupModel -Destination $model -Force
        Copy-Item -LiteralPath $backupView -Destination $view -Force
    }
    throw 'Fallo la comprobacion de sintaxis.'
}
Write-Host '=== ACTUALIZACION DEL ADDON SOLO EN BASE FINAL ==='
$common = @('--db_host=db','--db_port=5432','--db_user=odoo',$pgArg,
    '--data-dir=/var/lib/odoo','--addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons','--no-http','--stop-after-init')
docker compose exec -T odoo python odoo-bin -d $target @common -u pe_edi_sunat
if ($LASTEXITCODE -ne 0) {
    if ($changed) {
        Copy-Item -LiteralPath $backupModel -Destination $model -Force
        Copy-Item -LiteralPath $backupView -Destination $view -Force
    }
    throw 'Fallo actualizacion. Se restauraron los archivos si fueron modificados. Comparta el error.'
}
Write-Host '=== REINICIO PARA RECARGAR EL MODELO PYTHON ==='
docker compose restart odoo
if ($LASTEXITCODE -ne 0) { throw 'Fallo reinicio; comparta la salida.' }
if ((Query-Db "SELECT count(*) FROM ir_ui_view v JOIN ir_model_data x ON x.model='ir.ui.view' AND x.res_id=v.id WHERE x.module='pe_edi_sunat' AND x.name='view_move_form' AND v.arch_db::text LIKE '%action_l10n_pe_edi_generate_unsigned_xml%' AND v.arch_db::text LIKE '%action_l10n_pe_edi_download_unsigned_xml%';") -ne '1') { throw 'No se encontraron los dos botones.' }
$afterMoves = Query-Db "SELECT id,name,state,amount_total,COALESCE(l10n_pe_edi_state,''),COALESCE(l10n_pe_edi_hash,''),COALESCE(l10n_pe_edi_xml_filename,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
$afterAttachments = Query-Db "SELECT id,res_id,res_field,checksum,store_fname,file_size FROM ir_attachment WHERE res_model='account.move' AND res_field IN ('l10n_pe_edi_xml_file','l10n_pe_edi_cdr_file','l10n_pe_edi_qr_image') ORDER BY id;"
if ($beforeMoves -ne $afterMoves -or $beforeAttachments -ne $afterAttachments) { throw 'Se detectaron diferencias inesperadas en documentos o adjuntos previos.' }
Write-Host '=== XML SIN FIRMA HABILITADO ===' -ForegroundColor Green
Write-Host 'Comprobantes, XML firmados, QR y hashes anteriores conservados.'
Write-Host 'XML de prueba: adjuntos independientes y versiones distintas por contenido; sin nuevas columnas.'
Write-Host 'Ningun comprobante fue generado ni enviado. Recargue Odoo con Ctrl+F5 y abra la pestana SUNAT.'
