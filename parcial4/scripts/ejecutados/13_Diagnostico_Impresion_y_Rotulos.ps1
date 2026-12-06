# Paso 13A: diagnostico sin modificaciones. Solo lee la base final y las vistas.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
$cfg = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro --db_password en Compose.' }
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$py = @'
import base64, json, inspect
from lxml import etree
from pathlib import Path
env.cr.rollback()
env.cr.execute("SET TRANSACTION READ ONLY")
assert env.cr.dbname == 'odoo_parcial4_final'
V = env['ir.ui.view'].with_context(lang='es_419')
def info_view(xmlid):
    v = env.ref(xmlid, raise_if_not_found=False)
    if not v:
        return {'exists': False}
    v = V.browse(v.id)
    out = {'id': v.id, 'name': v.name, 'active': v.active, 'arch': v.arch_db}
    try:
        a = v._get_combined_arch()
        out['combined'] = etree.tostring(a, encoding='unicode', pretty_print=True) if not isinstance(a, str) else a
    except Exception as ex:
        out['combined_error'] = str(ex)
    children = V.search([('inherit_id', '=', v.id)])
    xids = children.get_external_id()
    out['children'] = [{'xmlid': xids.get(c.id), 'name': c.name, 'priority': c.priority, 'active': c.active} for c in children]
    return out

xmlids = [
    'account.report_invoice_document', 'pe_edi_sunat.report_invoice_document',
    'account.report_invoice', 'account.report_invoice_with_payments',
    'account.view_move_form', 'pe_edi_sunat.view_move_form',
    'web.external_layout', 'web.external_layout_boxed', 'web.address_layout',
]
out = {'database': env.cr.dbname, 'views': {x: info_view(x) for x in xmlids}}
M = env['account.move']
out['source'] = {}
for n in ['_creation_subtype', '_track_subtype', '_compute_display_name', 'action_post', 'action_invoice_print', '_get_invoice_report_filename', '_get_name_invoice_report', '_get_invoice_report']:
    candidates = []
    for cls in type(M).__mro__:
        if n not in cls.__dict__:
            continue
        try:
            f = cls.__dict__[n]
            candidates.append({'class': cls.__module__, 'code': inspect.getsource(f), 'file': inspect.getsourcefile(f)})
        except (TypeError, OSError):
            pass
    if candidates:
        out['source'][n] = candidates
subtypes = env['mail.message.subtype'].with_context(lang='es_419').search([('res_model', '=', 'account.move')])
xids = subtypes.get_external_id()
out['subtypes'] = [{'xmlid': xids.get(s.id), 'name_es': s.name, 'description_es': s.description, 'name_en': s.with_context(lang='en_US').name, 'description_en': s.with_context(lang='en_US').description} for s in subtypes]
reports = env['ir.actions.report'].search([('model','=','account.move')])
xids = reports.get_external_id()
out['reports'] = [{'xmlid': xids.get(r.id), **{k: r[k] for k in ('name','report_name','report_type','print_report_name','attachment','attachment_use') if k in r._fields}} for r in reports]
out['moves'] = []
for m in M.browse(range(1,10)).exists():
    t = m.l10n_latam_document_type_id
    d = {'id': m.id, 'number': m.name, 'type': t.code, 'move_type': m.move_type, 'state': m.state, 'edi_state': m.l10n_pe_edi_state, 'has_signed_xml': bool(m.l10n_pe_edi_xml_file), 'layout': m.company_id.external_report_layout_id.key, 'has_cached_invoice_pdf': bool(m.invoice_pdf_report_id) if 'invoice_pdf_report_id' in m._fields else None}
    if 'l10n_latam_identification_type_id' in m.partner_id._fields:
        it = m.partner_id.l10n_latam_identification_type_id
        d['partner_identification_type'] = it.name
        d['partner_identification_code'] = it.l10n_pe_vat_code if 'l10n_pe_vat_code' in it._fields else None
    out['moves'].append(d)
out['addon_report_source'] = Path('/mnt/custom_addons/pe_edi_sunat/report/pe_edi_invoice_report.xml').read_text(encoding='utf-8')
env.cr.rollback()
print('DIAG13_BASE64=' + base64.b64encode(json.dumps(out, ensure_ascii=False, indent=2, default=str).encode('utf-8')).decode('ascii'))
'@
Write-Host '=== DIAGNOSTICO DE IMPRESION Y ROTULOS / SOLO LECTURA ==='
$resp = @($py | docker compose exec -T odoo python odoo-bin shell -d $target --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http)
if ($LASTEXITCODE -ne 0) { throw 'Fallo el diagnostico; no se modifico el proyecto.' }
$line = @($resp | Where-Object { $_ -like 'DIAG13_BASE64=*' })
if ($line.Count -ne 1) { throw 'No se recibio el diagnostico.' }
$bytes = [Convert]::FromBase64String($line[0].Substring('DIAG13_BASE64='.Length))
$output = Join-Path $backupDir '13_Diagnostico_Impresion_y_Rotulos.json'
[System.IO.File]::WriteAllBytes($output, $bytes)
Write-Host "Archivo generado: $output" -ForegroundColor Green
Write-Host 'No se modificaron fuentes, archivos PDF ni comprobantes. No se reinicio Odoo.'
Write-Host 'Adjunte el archivo JSON para preparar el parche exacto.'
