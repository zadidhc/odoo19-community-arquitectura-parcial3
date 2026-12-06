# PASO 13B: representacion impresa y rotulos SUNAT, solo base final Beta.
# No modifica comprobantes, generacion XML, firma, envio ni historial de chatter.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$addon = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
$files = @('models/account_move.py','views/account_move_views.xml','report/pe_edi_invoice_report.xml')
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
if ((Query-Db "SELECT count(*) FROM account_move m JOIN res_company c ON c.id=m.company_id WHERE m.state='posted' AND m.id BETWEEN 1 AND 9 AND c.l10n_pe_edi_environment='beta';") -ne '9') { throw 'No se confirmaron los nueve comprobantes en Beta.' }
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
'chatter',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM mail_message t WHERE model='account.move'),
'tracking',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM mail_tracking_value t JOIN mail_message m ON m.id=t.mail_message_id WHERE m.model='account.move'),
'followers',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM mail_followers t WHERE res_model='account.move'),
'journals',(SELECT md5(COALESCE(string_agg(to_jsonb(t)::text,'' ORDER BY t.id),'')) FROM account_journal t),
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
    $dest = Join-Path $backupDir ("13B_antes_" + ($f -replace '/', '_') + "_" + $stamp + ".bak")
    Copy-Item -LiteralPath (Join-Path $addon $f) -Destination $dest
    $backups[$f] = $dest
    Write-Host "Respaldo: $dest"
}
$patch = @'
from pathlib import Path
from lxml import etree as E
import ast, base64, hashlib, json, sys

base = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/mnt/custom_addons/pe_edi_sunat')
files = ('models/account_move.py', 'views/account_move_views.xml', 'report/pe_edi_invoice_report.xml')
raw = {f: (base / f).read_bytes() for f in files}
model = raw[files[0]].decode('utf-8')
marker = '# 13: presentation only, final Beta database.'
assert '# 11: Beta note reason selectors' in model and '# 10: dedicated SUNAT series per document type' in model, 'Faltan pasos 10/11.'
before_ast = ast.parse(model)
classes = [c for c in before_ast.body if isinstance(c, ast.ClassDef) and c.name == 'AccountMove']
assert len(classes) == 1
cls = classes[0]

methods = r"""
    # 13: presentation only, final Beta database.
    l10n_pe_edi_presentation_title = fields.Char(
        compute='_compute_pe_presentation_title', string='Tipo de comprobante electrónico')

    def _pe_presentation_applies(self):
        self.ensure_one()
        return bool(
            self.env.cr.dbname == 'odoo_parcial4_final'
            and self.company_id.l10n_pe_edi_environment == 'beta'
            and self.company_id.account_fiscal_country_id.code == 'PE'
            and self.journal_id.type == 'sale'
            and self.journal_id.l10n_latam_use_documents
            and (self.journal_id.l10n_pe_edi_series or '')[:1] in ('F', 'B')
            and self.move_type in ('out_invoice', 'out_refund')
            and self.l10n_latam_document_type_id.code in PE_DOC_CODES)

    def _pe_presentation_title(self):
        self.ensure_one()
        if not self._pe_presentation_applies():
            return False
        return {
            '01': 'Factura electrónica',
            '03': 'Boleta de venta electrónica',
            '07': 'Nota de crédito electrónica',
            '08': 'Nota de débito electrónica',
        }[self.l10n_latam_document_type_id.code]

    @api.depends('company_id.l10n_pe_edi_environment', 'company_id.account_fiscal_country_id.code',
                 'journal_id.type', 'journal_id.l10n_latam_use_documents',
                 'journal_id.l10n_pe_edi_series', 'move_type', 'l10n_latam_document_type_id.code')
    def _compute_pe_presentation_title(self):
        for move in self:
            move.l10n_pe_edi_presentation_title = move._pe_presentation_title()

    def _pe_presentation_report_title(self):
        self.ensure_one()
        title = self._pe_presentation_title()
        if not title:
            return False
        if self.state == 'draft':
            return 'BORRADOR DE ' + title.upper()
        if self.state == 'cancel':
            return title.upper() + ' CANCELADA'
        return title.upper()

    def _pe_presentation_identification_label(self):
        self.ensure_one()
        identity = self.partner_id.l10n_latam_identification_type_id
        code = identity.l10n_pe_vat_code
        return {'1': 'DNI', '6': 'RUC'}.get(code) or identity.name or 'Documento de identidad'

    def _pe_presentation_origin(self):
        self.ensure_one()
        code = self.l10n_latam_document_type_id.code
        return self.reversed_entry_id if code == '07' else self.debit_origin_id if code == '08' else self.env['account.move']

    def _pe_presentation_reason(self):
        self.ensure_one()
        code = self.l10n_pe_edi_note_reason_code
        options = self._PE_REASON_NC if self.l10n_latam_document_type_id.code == '07' else self._PE_REASON_ND
        # The PDF represents the recorded reason, even for historical documents.
        return dict(options).get(code, code) if code else False

    def _pe_presentation_subtype(self, original):
        self.ensure_one()
        if not original or not self._pe_presentation_applies():
            return original
        code = self.l10n_latam_document_type_id.code
        if code not in ('03', '07', '08'):
            return original
        for event in ('created', 'validated', 'paid'):
            if original == self.env.ref('account.mt_invoice_' + event):
                subtype = self.env.ref('pe_edi_sunat.mt_pe_' + code + '_' + event, raise_if_not_found=False)
                # Before the matching view/data is installed, keep native behavior.
                if subtype and subtype.internal == original.internal and subtype.track_recipients == original.track_recipients:
                    return subtype
        return original

    def _creation_subtype(self):
        self.ensure_one()
        return self._pe_presentation_subtype(super()._creation_subtype())

    def _creation_message(self):
        self.ensure_one()
        title = self._pe_presentation_title()
        return title + ' creada' if title else super()._creation_message()

    def _track_subtype(self, init_values):
        self.ensure_one()
        return self._pe_presentation_subtype(super()._track_subtype(init_values))

    def _notify_get_recipients(self, message, msg_vals=False, **kwargs):
        # New presentation subtypes are hidden and have no independent subscriptions.
        # Resolve recipients through the original subtype, preserving existing follower
        # preferences, internal visibility and author exclusion. Do not modify message.
        subtype_id = (msg_vals or {}).get('subtype_id', message.sudo().subtype_id.id if message else False)
        if self and len(self) == 1 and self._pe_presentation_applies():
            for code in ('03', '07', '08'):
                for event in ('created', 'validated', 'paid'):
                    subtype = self.env.ref('pe_edi_sunat.mt_pe_' + code + '_' + event, raise_if_not_found=False)
                    if subtype and subtype.id == subtype_id:
                        msg_vals = dict(msg_vals or {}, subtype_id=self.env.ref('account.mt_invoice_' + event).id)
                        return super()._notify_get_recipients(message, msg_vals=msg_vals, **kwargs)
        return super()._notify_get_recipients(message, msg_vals=msg_vals, **kwargs)

"""
already = marker in model
if not already:
    new_names = {n.name for n in ast.parse('class _Test:\n'+methods).body[0].body if isinstance(n, ast.FunctionDef)}
    assert not new_names.intersection(n.name for n in cls.body if isinstance(n, ast.FunctionDef)), 'Metodos de presentacion duplicados.'
    lines = model.splitlines(keepends=True)
    lines.insert(cls.end_lineno, '\n'+methods+'\n')
    model = ''.join(lines)
after_ast = ast.parse(model)
old_methods = {x.name: ast.dump(x, include_attributes=False) for x in cls.body if isinstance(x, ast.FunctionDef)}
after_cls = next(c for c in after_ast.body if isinstance(c, ast.ClassDef) and c.name == 'AccountMove')
new_methods = {x.name: ast.dump(x, include_attributes=False) for x in after_cls.body if isinstance(x, ast.FunctionDef)}
assert all(new_methods.get(k) == v for k,v in old_methods.items()), 'Cambio inesperado en metodos anteriores.'
compile(model, files[0], 'exec')

def one(r, expr):
    found = r.xpath(expr)
    assert len(found) == 1, (expr,len(found))
    return found[0]

def xmlbytes(r):
    return E.tostring(r, encoding='utf-8', xml_declaration=True, pretty_print=True)

def xp(parent, expr, position, body):
    node = E.SubElement(parent,'xpath',expr=expr,position=position)
    for e in E.fromstring(('<wrap>'+body+'</wrap>').encode('utf-8')):
        node.append(e)
    return node

form = E.fromstring(raw[files[1]])
view = one(form,"//record[@id='view_move_form']")
arch = one(view,"field[@name='arch']")
report = E.fromstring(raw[files[2]])
template = one(report,"//template[@id='report_invoice_document']")
assert template.get('inherit_id') == 'account.report_invoice_document'
qrblock = one(template,".//div[@class='col-9']")
if not already:
    assert not form.xpath(".//field[@name='l10n_pe_edi_presentation_title']")
    # Separate inherit views keep previous view priorities and architectures intact.
    new_form = E.SubElement(form,'record',id='view_move_form_presentation',model='ir.ui.view')
    E.SubElement(new_form,'field',name='name').text='account.move.form.pe.edi.presentation'
    E.SubElement(new_form,'field',name='model').text='account.move'
    E.SubElement(new_form,'field',name='inherit_id',ref='account.view_move_form')
    E.SubElement(new_form,'field',name='priority',eval='90')
    arch = E.SubElement(new_form,'field',name='arch',type='xml')
    title_xpath = "//div[hasclass('oe_title')]//field[@name='move_type' and @widget='receipt_selector']"
    xp(arch,title_xpath,'before','<field name="l10n_pe_edi_presentation_title" readonly="1" nolabel="1" invisible="not l10n_pe_edi_presentation_title"/>')
    xp(arch,title_xpath,'attributes','<attribute name="invisible" add="l10n_pe_edi_presentation_title" separator=" or "/>')
    date_xpath = "(//label[@for='invoice_date'])[1]"
    xp(arch,date_xpath,'before','<label for="invoice_date" string="Fecha de emisión" style="font-weight:bold;" invisible="not l10n_pe_edi_presentation_title"/>')
    # Select the original first date label AFTER inserting a new label.
    xp(arch,"(//label[@for='invoice_date'])[2]",'attributes','<attribute name="invisible" add="l10n_pe_edi_presentation_title" separator=" or "/>')
    # Apply after account_debit_note and localization.
    template = E.SubElement(report,'template',id='report_invoice_document_presentation',
                            inherit_id='account.report_invoice_document',priority='90')
    title_expr = "//t[@t-set='layout_document_title']/t[@t-if='not proforma']"
    xp(template,title_expr,'before','<t t-if="o._pe_presentation_applies() and not proforma"><span t-out="o._pe_presentation_report_title()"/></t>')
    xp(template,title_expr,'attributes','<attribute name="t-if"/><attribute name="t-elif">not proforma</attribute>')
    for identity in ('partner_vat_address_not_same_as_shipping','partner_vat_address_same_as_shipping','partner_vat_no_shipping'):
        expr = "//div[@id='%s']/t[@id='inv_tax_id_label']" % identity
        xp(template,expr,'before','<t t-if="o._pe_presentation_applies()" t-out="o._pe_presentation_identification_label()"/>')
        xp(template,expr,'attributes','<attribute name="t-if"/><attribute name="t-elif">o.company_id.account_fiscal_country_id.vat_label</attribute>')
    # The debit-note localization contributes the first native branch.
    date_expr = "//div[@name='invoice_date']/t[@t-if]"
    xp(template,date_expr,'attributes','<attribute name="t-if"/><attribute name="t-elif">o.move_type == \'out_invoice\' and o.debit_origin_id</attribute>')
    xp(template,"//div[@name='invoice_date']/t[1]",'before','<t t-if="o._pe_presentation_applies()"><strong>Fecha de emisión</strong></t>')
    note = E.fromstring('''<div name="pe_note_details" class="mt-2" t-if="o._pe_presentation_applies() and o.l10n_latam_document_type_id.code in ('07','08')">
        <t t-set="pe_origin" t-value="o._pe_presentation_origin()"/>
        <div t-if="pe_origin"><strong>Comprobante modificado:</strong>
            <span t-out="pe_origin._pe_presentation_title() or pe_origin.l10n_latam_document_type_id.name"/> <span t-field="pe_origin.name"/>
        </div>
        <div t-if="o.l10n_pe_edi_note_reason_code"><strong>Motivo SUNAT:</strong> <span t-out="o._pe_presentation_reason()"/></div>
        <div t-if="o.l10n_pe_edi_note_reason_text"><strong>Sustento:</strong> <span t-field="o.l10n_pe_edi_note_reason_text"/></div>
    </div>'''.encode())
    note_xpath = E.SubElement(template,'xpath',
                              expr="//div[@class='col-9'][strong/span[contains(@t-if,'l10n_latam_document_type_id.code')]]/strong",
                              position='after')
    note_xpath.append(note)
    # Hidden custom message subtypes; use the original subtype for follower subscriptions.
    titles = {'03':'Boleta de venta electrónica','07':'Nota de crédito electrónica','08':'Nota de débito electrónica'}
    suffixes = {'created':' creada','validated':' validada','paid':' pagada'}
    for code,title in titles.items():
        for event,suffix in suffixes.items():
            rec = E.SubElement(report,'record',id='mt_pe_'+code+'_'+event,model='mail.message.subtype')
            for n,v in (('name',title+suffix),('description',title+suffix),('res_model','account.move')):
                E.SubElement(rec,'field',name=n).text=v
            for n,v in (('hidden','True'),('default','False')):
                E.SubElement(rec,'field',name=n,eval=v)
            for n in ('internal','track_recipients'):
                E.SubElement(rec,'field',name=n,model='mail.message.subtype',
                             eval="obj(ref('account.mt_invoice_%s')).%s" % (event,n))
else:
    assert len(form.xpath(".//field[@name='l10n_pe_edi_presentation_title']")) == 1
    assert len(report.xpath(".//div[@name='pe_note_details']")) == 1
    assert len(report.xpath("./record[starts-with(@id,'mt_pe_')]")) == 9

out = {files[0]:model.encode('utf-8'),files[1]:xmlbytes(form),files[2]:xmlbytes(report)}
if already:
    out = raw
for f in files[1:]:
    E.fromstring(out[f])
result=[]
for f in files:
    result.append({'path':f,'before_sha256':hashlib.sha256(raw[f]).hexdigest(),
                   'after_sha256':hashlib.sha256(out[f]).hexdigest(),
                   'data':base64.b64encode(out[f]).decode('ascii')})
print('PATCH13_RESULT='+json.dumps({'files':result},separators=(',',':')))
'@
$test = @'
from lxml import etree, html

def run():
    assert env.cr.dbname == 'odoo_parcial4_final'
    M = env['account.move'].with_context(lang='es_419')
    R = env['ir.actions.report'].with_context(lang='es_419')
    rows = [
        (1,'F001-00000001','01','RUC',None,None),
        (2,'B001-00000001','03','DNI',None,None),
        (3,'F001-00000002','01','RUC',None,None),
        (4,'B001-00000002','03','DNI',None,None),
        (5,'F001-00000003','07','RUC','F001-00000002','07'),
        (6,'FC01-00000001','07','RUC','F001-00000001','06'),
        (7,'BC01-00000001','07','DNI','B001-00000002','07'),
        (8,'FD01-00000001','08','RUC','F001-00000002','02'),
        (9,'BD01-00000001','08','DNI','B001-00000001','02'),
    ]
    titles = {'01':'FACTURA ELECTRÓNICA','03':'BOLETA DE VENTA ELECTRÓNICA',
              '07':'NOTA DE CRÉDITO ELECTRÓNICA','08':'NOTA DE DÉBITO ELECTRÓNICA'}
    view = env.ref('account.view_move_form').with_context(lang='es_419')._get_combined_arch()
    if isinstance(view, str):
        view = etree.fromstring(view.encode())
    assert len(view.xpath("//field[@name='l10n_pe_edi_presentation_title']")) == 1
    assert len(view.xpath("//label[@for='invoice_date' and @string='Fecha de emisión']")) == 1
    for code in ('03','07','08'):
        for event in ('created','validated','paid'):
            new = env.ref('pe_edi_sunat.mt_pe_'+code+'_'+event)
            old = env.ref('account.mt_invoice_'+event)
            assert new.internal == old.internal and new.track_recipients == old.track_recipients
            assert new.hidden and not new.default
    for ident,number,code,vat,origin,reason in rows:
        m = M.browse(ident).exists()
        assert m and m.name == number and m.state == 'posted' and m.l10n_latam_document_type_id.code == code
        assert m._pe_presentation_report_title() == titles[code]
        assert m.l10n_pe_edi_presentation_title.upper() == titles[code]
        assert m._pe_presentation_identification_label() == vat
        # Read-only rendering to memory (no PDF attachment, no XML generation).
        content, _ = R.with_company(m.company_id)._render_qweb_html('account.account_invoices', [m.id])
        root = html.fromstring(content)
        text = ' '.join(root.text_content().split())
        assert any(titles[code] in ' '.join(h.text_content().split()) and number in ' '.join(h.text_content().split()) for h in root.xpath('//h2')), (number,'titulo')
        assert number in text and 'Fecha de emisión' in text, (number,'numero/fecha')
        vat_blocks = root.xpath("//div[starts-with(@id,'partner_vat_')]")
        assert vat_blocks and any(vat+':' in ' '.join(n.text_content().split()) or vat+' :' in ' '.join(n.text_content().split()) for n in vat_blocks), (number,'identificacion')
        if origin:
            assert m._pe_presentation_origin().name == origin and m.l10n_pe_edi_note_reason_code == reason
            details = root.xpath("//div[@name='pe_note_details']")
            assert len(details)==1
            detail = ' '.join(details[0].text_content().split())
            assert origin in detail and m._pe_presentation_reason() in detail, (number,'referencia/motivo')
            assert m.l10n_pe_edi_note_reason_text and ' '.join(m.l10n_pe_edi_note_reason_text.split()) in detail
        if m.l10n_pe_edi_xml_file:
            assert m.l10n_pe_edi_hash and m.l10n_pe_edi_hash in text, (number,'hash')
            assert m.l10n_pe_edi_qr_image and root.xpath("//img[starts-with(@src,'data:image/')]"), (number,'QR')
        if code in ('03','08'):
            assert m._creation_subtype() == env.ref('pe_edi_sunat.mt_pe_'+code+'_created')
        if code in ('03','07','08'):
            assert m._track_subtype({'state':'draft'}) == env.ref('pe_edi_sunat.mt_pe_'+code+'_validated')
            assert m._creation_message().capitalize().startswith(m.l10n_pe_edi_presentation_title.capitalize())
            # Compare recipient computation without posting a message or sending mail.
            sample = m.message_ids[:1]
            if sample:
                native = env.ref('account.mt_invoice_validated')
                custom = env.ref('pe_edi_sunat.mt_pe_'+code+'_validated')
                old_recipients = m._notify_get_recipients(sample, msg_vals={'subtype_id': native.id})
                new_recipients = m._notify_get_recipients(sample, msg_vals={'subtype_id': custom.id})
                assert old_recipients == new_recipients, (number,'seguidores')
            if m.payment_state == 'paid':
                assert m._track_subtype({'payment_state':'not_paid'}) == env.ref('pe_edi_sunat.mt_pe_'+code+'_paid')
        print('PRESENTACION %s / TIPO %s / %s: OK' % (number,code,vat))
    print('AUTOPRUEBA13_OK')

try:
    run()
finally:
    env.cr.rollback()
'@
$written = $false
$upgradeStarted = $false
try {
    Write-Host '=== VALIDACION DEL PARCHE EN DOCKER (SOLO LECTURA) ==='
    $response = @($patch | docker compose exec -T odoo python -)
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la validacion del parche.' }
    $prefix = 'PATCH13_RESULT='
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
    Write-Host 'Sintaxis Python/XML y preservacion de todos los metodos anteriores: OK'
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
    Write-Host '=== AUTOPRUEBA DE PRESENTACION EN ODOO (HTML EN MEMORIA) ==='
    $response = @($test | docker compose exec -T odoo python odoo-bin shell -d $target --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http)
    $testExit = $LASTEXITCODE
    $response | ForEach-Object { Write-Host $_ }
    if ($testExit -ne 0 -or @($response | Where-Object { $_.Trim() -eq 'AUTOPRUEBA13_OK' }).Count -ne 1) { throw 'Fallo la autoprueba de presentacion.' }
    if ($before -cne (Query-Db $snapshotSql)) { throw 'Se detecto una diferencia inesperada en comprobantes, lineas, conciliaciones, adjuntos, series o historial de chatter.' }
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
Write-Host '=== PASO 13B: IMPRESION Y ROTULOS CORREGIDOS EN BETA ===' -ForegroundColor Green
Write-Host 'Cabecera y fecha del formulario; titulos de PDF, identificacion, referencia y motivo de notas.'
Write-Host 'Nuevos mensajes automaticos diferenciados; historial y preferencias de seguidores conservados.'
Write-Host 'Autoprueba de nueve comprobantes por HTML; falta revision visual de los PDF.'
Write-Host 'No se creo, publico, regenero ni envio ningun comprobante.'
Write-Host 'Recargue Odoo con Ctrl+F5. Abra los documentos existentes e imprima; no cree otros.'
