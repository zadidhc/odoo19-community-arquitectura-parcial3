# PASO 11: selectores SUNAT de motivos en Beta, solo base final.
# No modifica el constructor UBL, la firma ni el transporte; valida motivo antes de generar.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$addon = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
$files = @('models/account_move.py','views/account_move_views.xml')
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
function Assert-Mounted([string]$relative) {
    $local = Join-Path $addon $relative
    if (-not (Test-Path -LiteralPath $local -PathType Leaf)) { throw "Falta $local" }
    $container = docker compose exec -T odoo sha256sum "/mnt/custom_addons/pe_edi_sunat/$relative"
    if ($LASTEXITCODE -ne 0 -or ($container -split '\s+')[0] -ne (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw "No coincide el archivo montado: $relative"
    }
}
Write-Host '=== COMPROBACION PREVIA ==='
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
if ((Query-Db "SELECT state FROM ir_module_module WHERE name='pe_edi_sunat';") -ne 'installed') { throw 'Addon no instalado en base final.' }
if ((Query-Db "SELECT count(*) FROM account_move m JOIN res_company c ON c.id=m.company_id WHERE m.state='posted' AND m.name IN ('F001-00000001','B001-00000001') AND c.l10n_pe_edi_environment='beta';") -ne '2') { throw 'No se confirmaron los dos comprobantes en Beta.' }
if ((Query-Db "SELECT count(*) FROM account_journal WHERE id IN (1,8) AND refund_sequence AND debit_sequence;") -ne '2') { throw 'Falta completar el paso 10.' }
if ((Query-Db "SELECT count(*) FROM ir_config_parameter WHERE key IN ('pe_edi_sunat.sequence_series.1','pe_edi_sunat.sequence_series.8');") -ne '2') { throw 'Falta mapeo de las seis series.' }
if ((Query-Db "SELECT count(*) FROM account_move WHERE id=5 AND name='F001-00000003' AND state='posted' AND reversed_entry_id=3 AND l10n_pe_edi_note_reason_code='07' AND amount_residual=0;") -ne '1') { throw 'La nota historica no coincide; revisar antes de aplicar.' }
$snapshotSql = @'
SELECT json_build_object(
'moves',(SELECT md5(COALESCE(string_agg((to_jsonb(t)-'write_date'-'write_uid')::text,'' ORDER BY t.id),'')) FROM account_move t),
'lines',(SELECT md5(COALESCE(string_agg((to_jsonb(t)-'write_date'-'write_uid')::text,'' ORDER BY t.id),'')) FROM account_move_line t),
'partial',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM account_partial_reconcile t),
'full',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM account_full_reconcile t),
'attachments',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM ir_attachment t WHERE res_model='account.move'),
'series',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM ir_config_parameter t WHERE key IN ('pe_edi_sunat.sequence_series.1','pe_edi_sunat.sequence_series.8')));
'@
$before = Query-Db $snapshotSql
foreach ($f in $files) { Assert-Mounted $f }
$cfg = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro --db_password en Compose.' }
$common = @('--db_host=db','--db_port=5432','--db_user=odoo',$pgArg,
    '--data-dir=/var/lib/odoo','--addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons','--no-http','--stop-after-init')
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$backups = @{}
foreach ($f in $files) {
    $dest = Join-Path $backupDir ("11_antes_" + ($f -replace '/', '_') + "_" + $stamp + ".bak")
    Copy-Item -LiteralPath (Join-Path $addon $f) -Destination $dest
    $backups[$f] = $dest
    Write-Host "Respaldo: $dest"
}
$patch = @'
from pathlib import Path
from lxml import etree
import ast
import base64
import hashlib
import json
import sys

base = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/mnt/custom_addons/pe_edi_sunat')
files = ('models/account_move.py', 'views/account_move_views.xml')
raw = {name: (base / name).read_bytes() for name in files}
model = raw[files[0]].decode('utf-8')
view = raw[files[1]].decode('utf-8')
marker = '# 11: Beta note reason selectors'
if '# 10: dedicated SUNAT series per document type' not in model or '# 09: UTF-8 BOM for Beta XML readers.' not in model:
    raise RuntimeError('Se requieren los pasos 09 y 10.')
if 'action_l10n_pe_edi_regenerate_beta_xml' not in view:
    raise RuntimeError('Se requiere la vista definitiva del paso 08.')

fields_code = r'''
    # 11: Beta note reason selectors
    # Non-stored interface fields: the existing Char remains the UBL source.
    _PE_REASON_NC = [
        ('01', '01 - Anulación de la operación'),
        ('02', '02 - Anulación por error en el RUC'),
        ('03', '03 - Corrección de descripción / atención de reclamo'),
        ('04', '04 - Descuento global'),
        ('05', '05 - Descuento por ítem'),
        ('06', '06 - Devolución total'),
        ('07', '07 - Devolución por ítem'),
        ('08', '08 - Bonificación'),
        ('09', '09 - Disminución en el valor'),
        ('10', '10 - Otros conceptos'),
        ('11', '11 - Ajuste de exportación (flujo especial pendiente)'),
        ('12', '12 - Ajuste de IVAP (flujo especial pendiente)'),
        ('13', '13 - Corrección de datos del pago al crédito (flujo especial pendiente)'),
    ]
    _PE_REASON_NC_BOLETA = [option for option in _PE_REASON_NC
                            if option[0] not in ('04', '05', '08', '13')]
    _PE_REASON_ND = [
        ('01', '01 - Intereses por mora'),
        ('02', '02 - Aumento en el valor'),
        ('03', '03 - Penalidades / otros conceptos (flujo especial pendiente)'),
        ('11', '11 - Ajuste de exportación (flujo especial pendiente)'),
        ('12', '12 - Ajuste de IVAP (flujo especial pendiente)'),
    ]
    l10n_pe_edi_reason_kind = fields.Char(compute='_compute_pe_reason_kind')
    l10n_pe_edi_reason_locked = fields.Boolean(compute='_compute_pe_reason_locked')
    l10n_pe_edi_reason_nc_invoice = fields.Selection(
        _PE_REASON_NC, string='Motivo SUNAT (Catálogo 09)',
        compute='_compute_pe_reason_selection', inverse='_inverse_pe_reason_nc_invoice')
    l10n_pe_edi_reason_nc_receipt = fields.Selection(
        _PE_REASON_NC_BOLETA, string='Motivo SUNAT (Catálogo 09)',
        compute='_compute_pe_reason_selection', inverse='_inverse_pe_reason_nc_receipt')
    l10n_pe_edi_reason_nd = fields.Selection(
        _PE_REASON_ND, string='Motivo SUNAT (Catálogo 10)',
        compute='_compute_pe_reason_selection', inverse='_inverse_pe_reason_nd')

    @api.depends('company_id.l10n_pe_edi_environment', 'company_id.account_fiscal_country_id.code',
                 'journal_id.type', 'journal_id.l10n_latam_use_documents', 'journal_id.l10n_pe_edi_series',
                 'l10n_latam_document_type_id.code', 'move_type')
    def _compute_pe_reason_kind(self):
        params = self.env['ir.config_parameter'].sudo()
        for move in self:
            kind = False
            code = move.l10n_latam_document_type_id.code
            journal = move.journal_id
            family = (journal.l10n_pe_edi_series or '')[:1]
            if (self.env.cr.dbname == 'odoo_parcial4_final'
                    and move.company_id.l10n_pe_edi_environment == 'beta'
                    and move.company_id.account_fiscal_country_id.code == 'PE'
                    and journal.type == 'sale' and journal.l10n_latam_use_documents
                    and family in ('F', 'B') and code in ('07', '08')
                    and move.move_type in ('out_invoice', 'out_refund')
                    and params.get_param('pe_edi_sunat.sequence_series.%s' % journal.id)):
                kind = ('nc_invoice' if family == 'F' else 'nc_receipt') if code == '07' else 'nd'
            move.l10n_pe_edi_reason_kind = kind

    @api.depends('state', 'l10n_pe_edi_state', 'l10n_pe_edi_xml_file',
                 'l10n_pe_edi_cdr_file', 'l10n_pe_edi_cdr_code')
    def _compute_pe_reason_locked(self):
        for move in self:
            move.l10n_pe_edi_reason_locked = bool(
                move.state not in ('draft', 'posted')
                or move.l10n_pe_edi_xml_file or move.l10n_pe_edi_cdr_file
                or move.l10n_pe_edi_cdr_code or move.l10n_pe_edi_state in ('sent', 'accepted'))

    @api.depends('l10n_pe_edi_reason_kind', 'l10n_pe_edi_note_reason_code')
    def _compute_pe_reason_selection(self):
        for move in self:
            code = move.l10n_pe_edi_note_reason_code
            kind = move.l10n_pe_edi_reason_kind
            move.l10n_pe_edi_reason_nc_invoice = code if kind == 'nc_invoice' and code in dict(self._PE_REASON_NC) else False
            move.l10n_pe_edi_reason_nc_receipt = code if kind == 'nc_receipt' and code in dict(self._PE_REASON_NC_BOLETA) else False
            move.l10n_pe_edi_reason_nd = code if kind == 'nd' and code in dict(self._PE_REASON_ND) else False

    def _inverse_pe_reason_nc_invoice(self):
        for move in self:
            if move.l10n_pe_edi_reason_kind == 'nc_invoice' and not move.l10n_pe_edi_reason_locked:
                move.l10n_pe_edi_note_reason_code = move.l10n_pe_edi_reason_nc_invoice or False

    def _inverse_pe_reason_nc_receipt(self):
        for move in self:
            if move.l10n_pe_edi_reason_kind == 'nc_receipt' and not move.l10n_pe_edi_reason_locked:
                move.l10n_pe_edi_note_reason_code = move.l10n_pe_edi_reason_nc_receipt or False

    def _inverse_pe_reason_nd(self):
        for move in self:
            if move.l10n_pe_edi_reason_kind == 'nd' and not move.l10n_pe_edi_reason_locked:
                move.l10n_pe_edi_note_reason_code = move.l10n_pe_edi_reason_nd or False

    def _l10n_pe_edi_check_beta_note_reason(self):
        self.ensure_one()
        kind = self.l10n_pe_edi_reason_kind
        if not kind:
            return
        # This selector covers the December 2026 academic environment.
        # Do not apply the old 2026 debit catalog to 2027 documents.
        if kind == 'nd' and (self.invoice_date or self.date) and (self.invoice_date or self.date).year >= 2027:
            raise UserError(self.env._('Revisar el catálogo 10 vigente desde 2027 antes de generar esta nota Beta.'))
        origin = self.debit_origin_id if kind == 'nd' else self.reversed_entry_id
        expected = '01' if self.journal_id.l10n_pe_edi_series.startswith('F') else '03'
        if (not origin or origin.l10n_latam_document_type_id.code != expected
                or origin.company_id != self.company_id or origin.state != 'posted'):
            raise UserError(self.env._('La nota debe referenciar una factura o boleta registrada de la misma empresa y familia de serie.'))
        options = {'nc_invoice': self._PE_REASON_NC, 'nc_receipt': self._PE_REASON_NC_BOLETA,
                   'nd': self._PE_REASON_ND}[kind]
        code = self.l10n_pe_edi_note_reason_code
        if code not in dict(options):
            raise UserError(self.env._('En la pestaña SUNAT seleccione un motivo válido del catálogo correspondiente.'))
        if code in ('11', '12', '13') or (kind == 'nd' and code == '03'):
            raise UserError(self.env._('Este motivo requiere un flujo especial aún no implementado en Beta. No se generó el XML.'))
        if not (self.l10n_pe_edi_note_reason_text or '').strip():
            raise UserError(self.env._('En la pestaña SUNAT ingrese el sustento del motivo antes de generar el XML.'))

'''
# The catalog list comprehension above uses a class variable as its iterable,
# evaluated in class scope; the comprehension body uses only the local option.
def get_class(s):
    return next(n for n in ast.parse(s).body if isinstance(n, ast.ClassDef) and n.name == 'AccountMove')

def methods(s):
    return {n.name: n for n in get_class(s).body if isinstance(n, ast.FunctionDef)}

def once(s, old, new):
    if s.count(old) != 1:
        raise RuntimeError('Ancla no única: ' + old[:100])
    return s.replace(old, new, 1)

def normalize(s):
    return s.replace('\r\n', '\n')

source = normalize(model)
vsource = normalize(view)
m = methods(source)
guarded = ('_l10n_pe_edi_generate_and_sign', 'action_l10n_pe_edi_generate_unsigned_xml')
if not all(x in m for x in guarded):
    raise RuntimeError('No se encontraron ambos generadores XML.')
already = marker in source
vmark = 'name="l10n_pe_edi_reason_nc_invoice"'
if already != (vmark in vsource):
    raise RuntimeError('Paso 11 aplicado parcialmente; revisar fuentes.')
if not already:
    anchor = '    l10n_pe_edi_note_reason_text = fields.Char(string="Sustento / Motivo")\n'
    candidate = once(source, anchor, anchor + fields_code)
    for name in guarded:
        anchor = '    def %s(self):\n        self.ensure_one()\n' % name
        candidate = once(candidate, anchor, anchor + '        self._l10n_pe_edi_check_beta_note_reason()\n')
    # Verify that the only edits to existing methods are the two guards.
    cm = methods(candidate)
    for name, old in m.items():
        new = cm[name]
        if name in guarded:
            stmt = new.body.pop(1)
            assert ast.unparse(stmt) == 'self._l10n_pe_edi_check_beta_note_reason()'
        assert ast.dump(old, include_attributes=False) == ast.dump(new, include_attributes=False), name
    # Restrict the XML change to the reason section and keep the rest unchanged.
    old = etree.fromstring(vsource.encode('utf-8'))
    group = old.xpath("//page[@name='pe_edi_sunat']/group[field[@name='l10n_pe_edi_note_reason_code']]")
    if len(group) != 1 or [n.get('name') for n in group[0]] != [
            'l10n_pe_edi_note_reason_code', 'l10n_pe_edi_note_reason_text']:
        raise RuntimeError('Grupo de motivos no reconocido.')
    group = group[0]
    import re
    pattern = r'(?m)^(?P<indent>[ \t]*)<field name="l10n_pe_edi_note_reason_code"\s*/>\s*<field name="l10n_pe_edi_note_reason_text"\s*/>'
    found = list(re.finditer(pattern, vsource))
    if len(found) != 1:
        raise RuntimeError('No se encontró el bloque exacto del motivo.')
    i = found[0].group('indent')
    lines = [
        '<field name="l10n_pe_edi_reason_kind" invisible="1"/>',
        '<field name="l10n_pe_edi_reason_locked" invisible="1"/>',
        '<field name="l10n_pe_edi_note_reason_code" invisible="l10n_pe_edi_reason_kind"/>',
    ]
    for field, kind in [('nc_invoice','nc_invoice'), ('nc_receipt','nc_receipt'), ('nd','nd')]:
        lines.append('<field name="l10n_pe_edi_reason_%s" invisible="l10n_pe_edi_reason_kind != \'%s\'" readonly="l10n_pe_edi_reason_locked"/>' % (field, kind))
    lines += [
        '<field name="l10n_pe_edi_note_reason_code" string="Código histórico registrado" readonly="1" invisible="not l10n_pe_edi_reason_kind or not l10n_pe_edi_note_reason_code or l10n_pe_edi_reason_nc_invoice or l10n_pe_edi_reason_nc_receipt or l10n_pe_edi_reason_nd"/>',
        '<field name="l10n_pe_edi_note_reason_text" readonly="l10n_pe_edi_reason_kind and l10n_pe_edi_reason_locked"/>',
    ]
    vnew = vsource[:found[0].start()] + '\n'.join(i + line for line in lines) + vsource[found[0].end():]
else:
    candidate, vnew = source, vsource

compile(candidate, files[0], 'exec')
tree = etree.fromstring(vnew.encode('utf-8'))
original_tree = etree.fromstring(vsource.encode('utf-8'))
def without_reason(t):
    g = t.xpath("//page[@name='pe_edi_sunat']/group[field[@name='l10n_pe_edi_note_reason_code']]")
    assert len(g) == 1
    for child in list(g[0]):
        g[0].remove(child)
    return etree.tostring(t, method='c14n')
assert without_reason(tree) == without_reason(original_tree), 'Cambios fuera del grupo de motivos'
for n in guarded:
    assert candidate.count('def ' + n + '(') == 1
    assert ast.unparse(methods(candidate)[n].body[1]) == 'self._l10n_pe_edi_check_beta_note_reason()'
result = []
for name, orig, new in [(files[0], model, candidate), (files[1], view, vnew)]:
    if '\r\n' in orig: new = new.replace('\n', '\r\n')
    data = raw[name] if already else new.encode('utf-8')
    result.append({'path':name, 'before_sha256':hashlib.sha256(raw[name]).hexdigest(),
                   'after_sha256':hashlib.sha256(data).hexdigest(), 'data':base64.b64encode(data).decode('ascii')})
print('PATCH11_RESULT=' + json.dumps({'files':result,'already_installed':already}, separators=(',',':')))
'@
$test = @'
from datetime import date
from odoo.exceptions import UserError
import json

assert env.cr.dbname == 'odoo_parcial4_final'
M = env['account.move'].sudo()
D = env['l10n_latam.document.type'].sudo()
P = env['ir.config_parameter'].sudo()
def reject(move, contains):
    try:
        move._l10n_pe_edi_check_beta_note_reason()
    except UserError as exc:
        assert contains.lower() in str(exc).lower(), str(exc)
    else:
        raise AssertionError('Se aceptó una combinación no permitida: ' + contains)

def run():
    assert json.loads(P.get_param('pe_edi_sunat.sequence_series.1')) == {'01':'F001','07':'FC01','08':'FD01'}
    assert json.loads(P.get_param('pe_edi_sunat.sequence_series.8')) == {'03':'B001','07':'BC01','08':'BD01'}
    old = M.browse(5)
    assert old.name == 'F001-00000003' and old.state == 'posted'
    assert old.reversed_entry_id.id == 3 and old.l10n_pe_edi_note_reason_code == '07'
    assert old.l10n_pe_edi_reason_nc_invoice == '07'
    assert old.l10n_pe_edi_reason_kind == 'nc_invoice'
    assert old.l10n_pe_edi_note_reason_text
    old._l10n_pe_edi_check_beta_note_reason()
    assert round(old.amount_residual, 2) == 0.0 and round(M.browse(3).amount_residual, 2) == 29.50

    for ident, family, expect_nc in [(3, 'F', 'nc_invoice'), (4, 'B', 'nc_receipt')]:
        orig = M.browse(ident)
        for code, kind, selected in [('07',expect_nc,'07'), ('08','nd','02')]:
            dt = D.search([('code','=',code),('country_id.code','=','PE')], limit=1)
            assert dt
            vals = {'company_id':orig.company_id.id,'journal_id':orig.journal_id.id,
                    'l10n_latam_document_type_id':dt.id,
                    'move_type':'out_refund' if code=='07' else 'out_invoice',
                    'partner_id':orig.partner_id.id,'date':date(2026,12,6),
                    'invoice_date':date(2026,12,6),'state':'draft','name':'/','posted_before':False,
                    'l10n_pe_edi_note_reason_code':False,'l10n_pe_edi_note_reason_text':False}
            vals['reversed_entry_id' if code=='07' else 'debit_origin_id'] = orig.id
            rec = M.with_company(orig.company_id).new(vals)
            assert rec.l10n_pe_edi_reason_kind == kind, (family,code,rec.l10n_pe_edi_reason_kind)
            assert not rec.l10n_pe_edi_reason_locked
            reject(rec, 'motivo válido')
            field = 'l10n_pe_edi_reason_' + kind
            selection = dict(rec._fields[field]._description_selection(env))
            assert selected in selection
            if kind == 'nc_receipt':
                assert not set(selection).intersection({'04','05','08','13'})
            elif kind == 'nc_invoice':
                assert '13' in selection and '04' in selection
            else:
                assert set(selection) == {'01','02','03','11','12'}
            # Virtual record only: exercise inverse and actual UBL-source Char.
            rec[field] = selected
            getattr(rec, '_inverse_pe_reason_' + kind)()
            assert rec.l10n_pe_edi_note_reason_code == selected
            reject(rec,'sustento')
            rec.l10n_pe_edi_note_reason_text = 'Prueba virtual sin publicación'
            rec._l10n_pe_edi_check_beta_note_reason()
            rec.l10n_pe_edi_note_reason_code = '99'
            reject(rec,'motivo válido')
            rec.l10n_pe_edi_note_reason_code = '11'
            reject(rec,'flujo especial')
            rec.l10n_pe_edi_note_reason_code = selected
            if kind == 'nd':
                rec.invoice_date = date(2027,1,1)
                reject(rec,'2027')
            print('SELECTOR %s / TIPO %s / MOTIVO %s: OK' % (family,code,selected))
    for ident in (1,2,3,4):
        assert not M.browse(ident).l10n_pe_edi_reason_kind
    view = env.ref('pe_edi_sunat.view_move_form').arch_db
    for field in ('l10n_pe_edi_reason_nc_invoice','l10n_pe_edi_reason_nc_receipt','l10n_pe_edi_reason_nd'):
        assert field in view
    print('AUTOPRUEBA11_OK')

try:
    run()
finally:
    # No real accounting records were created or edited.
    env.cr.rollback()
'@
$written = $false
$upgradeStarted = $false
try {
    Write-Host '=== VALIDACION DEL PARCHE EN DOCKER (SOLO LECTURA) ==='
    $response = @($patch | docker compose exec -T odoo python -)
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la validacion del parche.' }
    $prefix = 'PATCH11_RESULT='
    $payload = @($response | Where-Object { $_.StartsWith($prefix) })
    if ($payload.Count -ne 1) { throw 'Docker no devolvio un paquete de parche unico.' }
    $package = $payload[0].Substring($prefix.Length) | ConvertFrom-Json
    $entries = @($package.files)
    if ($entries.Count -ne $files.Count) { throw 'Paquete incompleto.' }
    $candidates = @{}
    $changed = @{}
    foreach ($entry in $entries) {
        $f = [string]$entry.path
        if ($files -cnotcontains $f -or $candidates.ContainsKey($f)) { throw 'Ruta inesperada o repetida en el parche.' }
        $localPath = Join-Path $addon $f
        $currentSha = (Get-FileHash -LiteralPath $localPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $backupSha = (Get-FileHash -LiteralPath $backups[$f] -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($currentSha -cne $entry.before_sha256 -or $backupSha -cne $currentSha) { throw "Archivo cambiado desde el respaldo: $f" }
        $bytes = [Convert]::FromBase64String([string]$entry.data)
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        try { $candidateSha = ([BitConverter]::ToString($sha256.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
        finally { $sha256.Dispose() }
        if ($bytes.Length -eq 0 -or $candidateSha -cne $entry.after_sha256) { throw "Integridad del parche incorrecta: $f" }
        $candidates[$f] = $bytes
        $changed[$f] = ($entry.before_sha256 -cne $entry.after_sha256)
    }
    Write-Host 'Sintaxis Python/XML, metodos de firma y transporte, vista fuera de motivos: OK'
    Write-Host '=== ESCRITURA EN LOS ARCHIVOS DE WINDOWS ==='
    foreach ($f in $files) {
        if ($changed[$f]) {
            [IO.File]::WriteAllBytes((Join-Path $addon $f), [byte[]]$candidates[$f])
            $written = $true
            Write-Host "Actualizado: $f"
        } else { Write-Host "Sin cambios: $f" }
    }
    foreach ($f in $files) { Assert-Mounted $f }
    Write-Host '=== ACTUALIZACION DEL ADDON SOLO EN BASE FINAL ==='
    $upgradeStarted = $true
    docker compose exec -T odoo python odoo-bin -d $target @common -u pe_edi_sunat
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la actualizacion del addon.' }
    Write-Host '=== AUTOPRUEBA DE SELECTORES EN ODOO (REGISTROS VIRTUALES) ==='
    $response = @($test | docker compose exec -T odoo python odoo-bin shell -d $target --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http)
    $testExit = $LASTEXITCODE
    $response | ForEach-Object { Write-Host $_ }
    if ($testExit -ne 0 -or @($response | Where-Object { $_.Trim() -eq 'AUTOPRUEBA11_OK' }).Count -ne 1) { throw 'Fallo la autoprueba de selectores.' }
    if ($before -cne (Query-Db $snapshotSql)) { throw 'Se detecto una diferencia inesperada en comprobantes, lineas, conciliaciones, adjuntos o series.' }
    Write-Host '=== REINICIO Y VERIFICACION POSTERIOR ==='
    docker compose restart odoo
    if ($LASTEXITCODE -ne 0) { throw 'Fallo el reinicio.' }
    if ($before -cne (Query-Db $snapshotSql)) { throw 'Se detecto una diferencia inesperada despues del reinicio.' }
} catch {
    if ($written -or $upgradeStarted) {
        foreach ($f in $files) {
            Copy-Item -LiteralPath $backups[$f] -Destination (Join-Path $addon $f) -Force
        }
        Write-Warning 'Fuentes anteriores restauradas.'
        if ($upgradeStarted) {
            docker compose exec -T odoo python odoo-bin -d $target @common -u pe_edi_sunat
            if ($LASTEXITCODE -ne 0) { Write-Warning 'No se pudo restaurar la vista. No operar hasta revisar la salida.' }
        }
        docker compose restart odoo
    }
    throw
}
Write-Host '=== PASO 11: SELECTORES DE MOTIVOS SUNAT EN BETA ===' -ForegroundColor Green
Write-Host 'Catalogo 09 para NC, Catalogo 10 para ND; filtro de NC de boleta.'
Write-Host 'Motivo y sustento obligatorios al generar XML; flujos especiales pendientes no habilitados para generar.'
Write-Host 'Comprobantes, series, lineas, conciliaciones, XML, CDR y adjuntos anteriores conservados.'
Write-Host 'No se creo, publico, genero ni envio ningun comprobante durante la instalacion.'
Write-Host 'Recargue Odoo con Ctrl+F5. No cree otra NC sobre la devolucion ya registrada.'
