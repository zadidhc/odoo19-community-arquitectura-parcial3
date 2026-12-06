# PASO 14B: auditoria tecnica corregida / SOLO LECTURA
# No publica, anula, concilia, regenera ni transmite comprobantes.
# No modifica fuentes ni reinicia Docker. Solo genera un JSON local.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$root = (Get-Location).Path
$backupDir = Join-Path $root 'migracion_selectiva'
$addon = Join-Path $root 'custom_addons\pe_edi_sunat'
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
if (-not (Test-Path -LiteralPath $addon -PathType Container)) { throw 'No se encontro custom_addons\pe_edi_sunat.' }
$cfgText = docker compose config --format json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$cfg = ($cfgText -join "`n") | ConvertFrom-Json
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro --db_password en Compose.' }
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$py = @'
import base64, hashlib, json, os
from collections import Counter
from datetime import datetime, timezone
from decimal import Decimal
from pathlib import Path
from lxml import etree
from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding

CB = '{urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2}'
CA = '{urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2}'
DS = '{http://www.w3.org/2000/09/xmldsig#}'
C14N = 'http://www.w3.org/TR/2001/REC-xml-c14n-20010315'
RSA_SHA256 = 'http://www.w3.org/2001/04/xmldsig-more#rsa-sha256'
SHA256 = 'http://www.w3.org/2001/04/xmlenc#sha256'
ENVELOPED = 'http://www.w3.org/2000/09/xmldsig#enveloped-signature'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def c14n(node):
    return etree.tostring(node, method='c14n', exclusive=False, with_comments=False)

def parse(data):
    return etree.fromstring(data, parser=etree.XMLParser(remove_blank_text=False, resolve_entities=False, no_network=True))

def amt(v):
    return Decimal(str(v)).quantize(Decimal('0.01'))

def inspect_xml(data, code):
    root = parse(data)
    sigs = root.findall('.//' + DS + 'Signature')
    if len(sigs) != 1:
        raise ValueError('Expected exactly one ds:Signature')
    sig = sigs[0]
    info = sig.find(DS+'SignedInfo')
    refs = info.findall(DS+'Reference')
    if len(refs) != 1:
        raise ValueError('Expected exactly one signature reference')
    ref = refs[0]
    algorithms_ok = (
        info.find(DS+'CanonicalizationMethod').get('Algorithm') == C14N
        and info.find(DS+'SignatureMethod').get('Algorithm') == RSA_SHA256
        and ref.get('URI') == ''
        and ref.find(DS+'DigestMethod').get('Algorithm') == SHA256
        and [t.get('Algorithm') for t in ref.findall(DS+'Transforms/'+DS+'Transform')] == [ENVELOPED]
    )
    if not algorithms_ok:
        raise ValueError('Unexpected signature profile')
    digest = ref.findtext(DS+'DigestValue')
    cert = x509.load_der_x509_certificate(base64.b64decode(sig.findtext(DS+'KeyInfo/'+DS+'X509Data/'+DS+'X509Certificate'), validate=True))
    signature_ok = True
    try:
        cert.public_key().verify(base64.b64decode(sig.findtext(DS+'SignatureValue'),validate=True), c14n(info), padding.PKCS1v15(), hashes.SHA256())
    except Exception:
        signature_ok = False
    clone = parse(data)
    stripped = clone.find('.//'+DS+'Signature')
    parent, prev, tail = stripped.getparent(), stripped.getprevious(), stripped.tail or ''
    if prev is None:
        parent.text = (parent.text or '') + tail
    else:
        prev.tail = (prev.tail or '') + tail
    parent.remove(stripped)
    recalculated = base64.b64encode(hashlib.sha256(c14n(clone)).digest()).decode('ascii')
    total = root.find(CA+('RequestedMonetaryTotal' if code=='08' else 'LegalMonetaryTotal'))
    return {'root':etree.QName(root).localname, 'ubl':root.findtext(CB+'UBLVersionID'),
            'customization':root.findtext(CB+'CustomizationID'), 'id':root.findtext(CB+'ID'),
            'invoice_type':root.findtext(CB+'InvoiceTypeCode'), 'currency':root.findtext(CB+'DocumentCurrencyCode'),
            'date':root.findtext(CB+'IssueDate'), 'base':str(amt(total.findtext(CB+'LineExtensionAmount'))),
            'tax':str(amt(root.findtext(CA+'TaxTotal/'+CB+'TaxAmount'))), 'total':str(amt(total.findtext(CB+'PayableAmount'))),
            'origin':root.findtext(CA+'BillingReference/'+CA+'InvoiceDocumentReference/'+CB+'ID'),
            'origin_type':root.findtext(CA+'BillingReference/'+CA+'InvoiceDocumentReference/'+CB+'DocumentTypeCode'),
            'reason':root.findtext(CA+'DiscrepancyResponse/'+CB+'ResponseCode'),
            'reason_text':root.findtext(CA+'DiscrepancyResponse/'+CB+'Description'),
            'sha256':sha(data), 'bytes':len(data), 'bom':data.startswith(b'\xef\xbb\xbf'),
            'digest':digest, 'digest_ok':digest==recalculated, 'signature_ok':signature_ok}

# Only saved test records. No posting, reconciliation, rendering, sending, or certificate loading from Odoo.
EXPECTED = [
    (1,'F001-00000001','01','25.00','4.50','29.50','0.00',None,None,None,'2018fc5b1dc9af12c2dc1a6384d413b5b017d62d10ecfbae4e718dd542b0350f'),
    (2,'B001-00000001','03','20.00','3.60','23.60','23.60',None,None,None,'0e128e4f0000a8ba25d3669295f89062d55a703443247f01ae80ba4edd531a0c'),
    (3,'F001-00000002','01','45.00','8.10','53.10','29.50',None,None,None,'16b8369571848e13bdd2ed05456c3e92ecc5744e030dde15dcedfbc9a00e3a52'),
    (4,'B001-00000002','03','45.00','8.10','53.10','29.50',None,None,None,'6feb85fdded7532762689781594f58f676ba72a1245740e5d64f04d89a4ff5b7'),
    (5,'F001-00000003','07','20.00','3.60','23.60','0.00','F001-00000002','01','07',None),
    (6,'FC01-00000001','07','25.00','4.50','29.50','0.00','F001-00000001','01','06','76ae06c2dc4f4d9b9d8214764af4aafc5922ee9a2a070dc8ce32a6c1f8e39c17'),
    (7,'BC01-00000001','07','20.00','3.60','23.60','0.00','B001-00000002','03','07','223327f3df4a0763e3aa4ff540142e6aab3bebae02987a2c1d8e60ce54cab1ba'),
    (8,'FD01-00000001','08','5.00','0.90','5.90','5.90','F001-00000002','01','02','0953254665bd92a761da5d1deedc273fb1061bca593e8e948635791f4d49181b'),
    (9,'BD01-00000001','08','3.00','0.54','3.54','3.54','B001-00000001','03','02','125008597b1cb740e0346321f16a37501e4f5b94ebcda4978614952e7e7f1554'),
]
MAPPINGS = {1:{'01':'F001','07':'FC01','08':'FD01'},8:{'03':'B001','07':'BC01','08':'BD01'}}

def run_audit(env):
    env.cr.rollback()
    env.cr.execute('SET TRANSACTION READ ONLY')
    env.cr.execute('SHOW transaction_read_only')
    assert env.cr.fetchone()[0] == 'on'
    assert env.cr.dbname == 'odoo_parcial4_final'
    M = env['account.move'].sudo().with_context(bin_size=False,lang='es_419',active_test=False)
    A = env['ir.attachment'].sudo().with_context(bin_size=False)
    P = env['ir.config_parameter'].sudo()
    out = {'database':env.cr.dbname, 'utc':datetime.now(timezone.utc).isoformat(), 'read_only':True,
           'checks':[], 'documents':[], 'series':[], 'addon_source':[]}
    def check(label, ok):
        out['checks'].append({'check':label, 'ok':bool(ok)})
    installed = env['ir.module.module'].sudo().search([('name','=','pe_edi_sunat')],limit=1)
    out['addon'] = {'state':installed.state or '', 'version':installed.latest_version or ''}
    check('addon_installed',installed.state=='installed')
    check('nine_expected_documents_exist',len(M.browse([x[0] for x in EXPECTED]).exists())==9)
    scope=[('move_type','in',['out_invoice','out_refund']),('l10n_latam_document_type_id.code','in',['01','03','07','08'])]
    out['sales_documents_count']=M.search_count(scope)
    check('expected_document_count',out['sales_documents_count']==9)
    out['inventory']={'active_users':env['res.users'].sudo().search_count([('active','=',True)]),
                      'products_ALN01_CNJ01':env['product.product'].sudo().search_count([('default_code','in',['ALN01','CNJ01'])]),
                      'sale_orders':env['sale.order'].sudo().search_count([])}
    check('two_demo_products_exist',out['inventory']['products_ALN01_CNJ01']==2)
    for jid, expected_mapping in MAPPINGS.items():
        j=env['account.journal'].sudo().browse(jid).exists()
        try:
            mapping=json.loads(P.get_param('pe_edi_sunat.sequence_series.%d'%jid) or '{}')
        except (ValueError,TypeError):
            mapping={}
        rec={'journal_id':jid,'series_mapping':mapping,'refund_sequence':bool(j and j.refund_sequence),'debit_sequence':bool(j and j.debit_sequence)}
        out['series'].append(rec)
        check('series_mapping_%d'%jid,mapping==expected_mapping and rec['refund_sequence'] and rec['debit_sequence'])
    for ident, number, code, base, tax, total, residual, origin, origin_type, reason, file_hash in EXPECTED:
        m=M.browse(ident).exists()
        start=len(out['checks'])
        def ck(label,ok): check(number+':'+label,ok)
        row={'id':ident,'expected_number':number,'historical':file_hash is None}
        out['documents'].append(row)
        if not m:
            ck('exists',False); row['ok']=False; continue
        doccode=m.l10n_latam_document_type_id.code
        src=m.reversed_entry_id if code=='07' else m.debit_origin_id if code=='08' else False
        signed=bool(m.l10n_pe_edi_xml_file)
        cdr=bool(m.l10n_pe_edi_cdr_file)
        row.update(number=m.name,type=doccode,state=m.state,payment_state=m.payment_state,edi_state=m.l10n_pe_edi_state or None,
                   environment=m.company_id.l10n_pe_edi_environment,base=str(amt(m.amount_untaxed)),tax=str(amt(m.amount_tax)),
                   total=str(amt(m.amount_total)),residual=str(amt(m.amount_residual)),origin=src.name if src else None,
                   reason=m.l10n_pe_edi_note_reason_code or None,signed=signed,cdr=cdr,
                   qr=bool(m.l10n_pe_edi_qr_image),certificate_configured=bool(m.company_id.l10n_pe_edi_certificate_id))
        ck('identity_and_state',m.name==number and doccode==code and m.state=='posted' and m.currency_id.name=='PEN')
        ck('beta',row['environment']=='beta')
        ck('amounts',(row['base'],row['tax'],row['total'],row['residual'])==(base,tax,total,residual))
        ck('origin_reason',row['origin']==origin and (not origin or (row['reason']==reason and src.l10n_latam_document_type_id.code==origin_type and bool(m.l10n_pe_edi_note_reason_text))))
        ck('no_cdr',not cdr and not m.l10n_pe_edi_cdr_code)
        ck('signed_presence',signed==bool(file_hash))
        ck('certificate_configured',row['certificate_configured'])
        # Odoo 19 _search implicitly excludes binary-field attachments unless
        # the domain explicitly specifies res_field (even with sudo).
        domain=[('res_model','=','account.move'),('res_id','=',ident)]
        regular=A.search(domain+[('res_field','=',False)])
        binary=A.search(domain+[('res_field','!=',False)])
        signed_attachments=A.search(domain+[('res_field','=','l10n_pe_edi_xml_file')])
        qr_attachments=A.search(domain+[('res_field','=','l10n_pe_edi_qr_image')])
        row['attachment_counts']={'signed_xml':len(signed_attachments),
                                  'unsigned_beta':len(regular.filtered(lambda a:a.description=='pe_edi_sunat:xml_sin_firma_beta')),
                                  'qr':len(qr_attachments),
                                  'total':len(regular)+len(binary)}
        def attachment_evidence(records, field_value):
            result=[]
            for a in records:
                entry={'id':a.id,'file_size':a.file_size,'filestore':bool(a.store_fname),
                       'checksum_sha1':a.checksum or None}
                try:
                    data=base64.b64decode(a.datas,validate=True)
                    field_data=base64.b64decode(field_value,validate=True) if field_value else b''
                    entry.update(sha256=sha(data), same_as_field=data==field_data,
                                 checksum_ok=hashlib.sha1(data).hexdigest()==a.checksum,
                                 size_ok=len(data)==a.file_size)
                except Exception as exc:
                    entry['error']=type(exc).__name__
                result.append(entry)
            return result
        row['signed_attachment_details']=attachment_evidence(signed_attachments,m.l10n_pe_edi_xml_file)
        row['qr_attachment_details']=attachment_evidence(qr_attachments,m.l10n_pe_edi_qr_image)
        def valid_attachment(details):
            return len(details)==1 and all(details[0].get(k) for k in ('same_as_field','checksum_ok','size_ok'))
        if file_hash:
            ck('pending_send',row['edi_state']=='to_send')
            ck('qr_present',row['qr'])
            ck('signed_attachment',valid_attachment(row['signed_attachment_details']))
            ck('qr_attachment',valid_attachment(row['qr_attachment_details']))
            if signed:
                try:
                    raw=base64.b64decode(m.l10n_pe_edi_xml_file,validate=True)
                    x=inspect_xml(raw,code); row['xml']=x
                    ck('exact_saved_xml_sha256',x['sha256']==file_hash)
                    ck('signature_and_digest',x['signature_ok'] and x['digest_ok'] and x['digest']==m.l10n_pe_edi_hash)
                    ck('xml_type_and_identity',x['root']=={'01':'Invoice','03':'Invoice','07':'CreditNote','08':'DebitNote'}[code] and x['id']==number and x['ubl']=='2.1' and x['customization']=='2.0' and x['currency']=='PEN' and x['bom'] and x['date']==str(m.invoice_date) and (code not in ('01','03') or x['invoice_type']==code))
                    ck('xml_amounts',(x['base'],x['tax'],x['total'])==(base,tax,total))
                    # Residual is deliberately not compared to PayableAmount: subsequent credit notes can reduce it.
                    ck('xml_note_reason_origin',not origin or (x['origin'],x['origin_type'],x['reason'],x['reason_text'])==(origin,origin_type,reason,m.l10n_pe_edi_note_reason_text))
                    expected_name='%s-%s-%s.xml'%(m.company_id.l10n_pe_edi_get_ruc(),code,number)
                    ck('filename',m.l10n_pe_edi_xml_filename==expected_name)
                except Exception as exc:
                    row['xml_error']=type(exc).__name__
                    ck('xml_inspection',False)
        else:
            ck('historical_no_qr',not row['qr'])
            ck('historical_no_binary_xml_qr',not signed_attachments and not qr_attachments)
        row['ok']=all(c['ok'] for c in out['checks'][start:])
    # Inspect only counts of technical events; no message bodies or credential values.
    logs=env['pe.edi.log'].sudo().search([('res_model','=','account.move'),('res_id','in',[r[0] for r in EXPECTED])])
    out['technical_log_counts']=dict(Counter('%s:%s'%(r.operation,'ok' if r.success else 'error') for r in logs))
    root=Path('/mnt/custom_addons/pe_edi_sunat')
    for p in sorted(root.rglob('*')):
        if p.is_file() and not p.is_symlink() and p.suffix.lower() in {'.py','.xml','.csv','.js','.scss','.css','.po'} and '__pycache__' not in p.parts:
            out['addon_source'].append({'relative':p.relative_to(root).as_posix(),'sha256':sha(p.read_bytes()),'bytes':p.stat().st_size})
    check('mounted_source_found',bool(out['addon_source']))
    out['summary']={'documents_checked':len(out['documents']),'signed_xml_count':sum(bool(r.get('signed')) for r in out['documents']),
                    'passed_checks':sum(c['ok'] for c in out['checks']),'failed_checks':sum(not c['ok'] for c in out['checks'])}
    env.cr.rollback()
    return out

if 'env' in globals():
    result=run_audit(env)
    print('AUDIT14_BASE64='+base64.b64encode(json.dumps(result,ensure_ascii=True,indent=2).encode('utf-8')).decode('ascii'))
'@
Write-Host '=== PASO 14B / AUDITORIA CORREGIDA SOLO LECTURA ==='
$resp = @($py | docker compose exec -T odoo python odoo-bin shell -d $target --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http)
if ($LASTEXITCODE -ne 0) { throw 'Fallo la auditoria. No se modifico el proyecto.' }
$line = @($resp | Where-Object { $_ -like 'AUDIT14_BASE64=*' })
if ($line.Count -ne 1) { throw 'No se recibio la auditoria.' }
$decoded = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($line[0].Substring('AUDIT14_BASE64='.Length)))
$data = $decoded | ConvertFrom-Json
$mount = @()
foreach ($f in $data.addon_source) {
    $rel = [string]$f.relative
    if ($rel -match '(^/|\\|(^|/)\.\.(/|$)|:)' ) { throw 'Ruta inesperada en inventario del addon.' }
    $path = Join-Path $addon ($rel.Replace('/','\'))
    $match = $false
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $match = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $f.sha256
    }
    $mount += [PSCustomObject]@{relative=$rel;matches=$match}
}
$mountIncomplete = @($mount | Where-Object { -not $_.matches }).Count
$data | Add-Member -NotePropertyName 'host_mounted_source_checks' -NotePropertyValue $mount
$data | Add-Member -NotePropertyName 'host_mounted_source_mismatches' -NotePropertyValue $mountIncomplete
# Local report only; no passwords, PFX, full XML bytes or log messages exported.
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$output = Join-Path $backupDir "14B_Auditoria_Tecnica_Final_Corregida_$stamp.json"
[System.IO.File]::WriteAllText($output, ($data | ConvertTo-Json -Depth 30), (New-Object System.Text.UTF8Encoding($false)))
foreach ($d in $data.documents) {
    $mark = if ($d.ok) { 'OK' } else { 'REVISAR' }
    $kind = if ($d.historical) { 'HISTORICO SIN XML' } elseif ($d.signed) { 'XML FIRMADO' } else { 'SIN XML' }
    Write-Host ("{0} / TIPO {1} / {2} / {3}" -f $d.expected_number,$d.type,$kind,$mark)
}
Write-Host ("Documentos revisados: {0}; XML firmados: {1}" -f $data.summary.documents_checked,$data.summary.signed_xml_count)
Write-Host ("Archivos de codigo montados comparados: {0}; diferencias: {1}" -f $mount.Count,$mountIncomplete)
$bad = @($data.checks | Where-Object { -not $_.ok })
foreach ($b in $bad) { Write-Warning $b.check }
if ($bad.Count -eq 0 -and $mountIncomplete -eq 0) {
    Write-Host 'AUDITORIA14B_OK' -ForegroundColor Green
} else {
    Write-Warning 'AUDITORIA14B_REVISAR: adjunte el JSON. No corrija ni regenere comprobantes.'
}
Write-Host "Archivo generado: $output" -ForegroundColor Green
Write-Host 'No se modificaron fuentes, comprobantes, adjuntos, conciliaciones ni estados. No se reinicio Odoo.'
Write-Host 'No se realizaron envios ni se exportaron contrasenas o claves privadas.'
Write-Host 'Adjunte el archivo JSON y la captura de la consola.'
