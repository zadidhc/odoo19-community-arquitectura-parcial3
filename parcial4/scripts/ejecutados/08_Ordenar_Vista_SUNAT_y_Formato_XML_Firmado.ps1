# 08 DEFINITIVO: compatible con pasos 06/07 y con el 08 Windows ya instalado.
# Docker solo lectura; escribe en Windows. Conserva el flujo de envio SUNAT.
# No crea, regenera ni transmite comprobantes al instalar.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$addon = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
$files = @('tools/xml_signer.py','models/account_move.py','views/account_move_views.xml')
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
$movesSql = "SELECT id,name,state,amount_total,COALESCE(l10n_pe_edi_state,''),COALESCE(l10n_pe_edi_hash,''),COALESCE(l10n_pe_edi_xml_filename,''),COALESCE(l10n_pe_edi_cdr_code,'') FROM account_move WHERE name IN ('F001-00000001','B001-00000001') ORDER BY id;"
$attachmentsSql = "SELECT id,res_id,res_field,description,name,checksum,store_fname,file_size FROM ir_attachment WHERE res_model='account.move' AND (res_field IN ('l10n_pe_edi_xml_file','l10n_pe_edi_cdr_file','l10n_pe_edi_qr_image') OR description LIKE 'pe_edi_sunat:xml_%') ORDER BY id;"
$beforeMoves = Query-Db $movesSql
$beforeAttachments = Query-Db $attachmentsSql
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
    $dest = Join-Path $backupDir ("08_antes_" + ($f -replace '/', '_') + "_" + $stamp + ".bak")
    Copy-Item -LiteralPath (Join-Path $addon $f) -Destination $dest
    $backups[$f] = $dest
    Write-Host "Respaldo: $dest"
}
$patch = @'
from pathlib import Path
import ast
import sys
import base64
import hashlib
import json
from lxml import etree

base = Path(sys.argv[1]) if len(sys.argv)>1 else Path('/mnt/custom_addons/pe_edi_sunat')
signer_path = base / 'tools/xml_signer.py'
model_path = base / 'models/account_move.py'
view_path = base / 'views/account_move_views.xml'
signer = signer_path.read_text(encoding='utf-8')
model = model_path.read_text(encoding='utf-8')
original_model = model
view = etree.parse(str(view_path))
original_hashes = {str(p.relative_to(base)).replace('\\', '/'): hashlib.sha256(p.read_bytes()).hexdigest()
                   for p in (signer_path, model_path, view_path)}
marker = '# 08: formatted signature'
has_signer = marker in signer
has_regenerate = 'def action_l10n_pe_edi_regenerate_beta_xml(' in model
has_environment = 'l10n_pe_edi_environment_ui = fields.Selection(' in model
if any((has_signer, has_regenerate, has_environment)) and not all((has_signer, has_regenerate, has_environment)):
    raise RuntimeError('Paso 08 parcialmente aplicado. Revisar archivos antes de continuar.')
already_installed = all((has_signer, has_regenerate, has_environment))
def once(s, old, new):
    if s.count(old) != 1:
        raise RuntimeError('Ancla inesperada: ' + old[:120])
    return s.replace(old, new, 1)
if '07: pretty-print unsigned XML' not in model or 'action_l10n_pe_edi_download_unsigned_xml' not in model:
    raise RuntimeError('Se requiere completar pasos 06 y 07.')
if not all(a in signer for a in ['def sign_ubl_document(', 'def get_signature_digest(', 'ENVELOPED_ALGO', 'C14N_ALGO']):
    raise RuntimeError('Firmador original no reconocido.')
if not already_installed:
    signer += '''

# 08: formatted signature for Beta account.move only. Keep legacy signer for production and GRE.
def _enveloped_digest(root):
    # The enveloped transform removes the signature node, not its tail text.
    # Reparse to preserve exactly the namespace and whitespace context of bytes.
    clone = etree.fromstring(etree.tostring(root, pretty_print=False),
                             parser=etree.XMLParser(remove_blank_text=False, resolve_entities=False, no_network=True))
    signatures = clone.findall('.//{%s}Signature' % DS_NS)
    if len(signatures) != 1:
        raise ValueError("Se esperaba exactamente una firma digital.")
    signature = signatures[0]
    parent = signature.getparent()
    tail = signature.tail or ''
    previous = signature.getprevious()
    if previous is None:
        parent.text = (parent.text or '') + tail
    else:
        previous.tail = (previous.tail or '') + tail
    parent.remove(signature)
    return base64.b64encode(hashlib.sha256(_c14n(clone)).digest()).decode('ascii')


def sign_ubl_document_formatted(xml_root, private_key, certificate):
    # Build the original compatible signature skeleton, then format and resign
    # the complete tree BEFORE serialization. No changes after the final sign.
    if xml_root.findall('.//{%s}Signature' % DS_NS):
        raise ValueError("El XML de origen ya contiene firma digital.")
    sign_ubl_document(xml_root, private_key, certificate)
    signature = xml_root.find('.//{%s}Signature' % DS_NS)
    info = signature.find('{%s}SignedInfo' % DS_NS)
    reference = info.find('{%s}Reference' % DS_NS)
    # Preserve the original transform list and algorithms exactly.
    etree.indent(xml_root, space='  ')
    reference.find('{%s}DigestValue' % DS_NS).text = _enveloped_digest(xml_root)
    signature.find('{%s}SignatureValue' % DS_NS).text = base64.b64encode(
        private_key.sign(_c14n(info), padding.PKCS1v15(), hashes.SHA256())
    ).decode('ascii')
    data = etree.tostring(xml_root, xml_declaration=True, encoding='UTF-8',
                          standalone=False, pretty_print=False)
    verify_formatted_signature(data, certificate)
    return data


def verify_formatted_signature(data, certificate):
    # Verify the actual serialized bytes, not only the unpersisted tree.
    root = etree.fromstring(data, parser=etree.XMLParser(remove_blank_text=False,
                            resolve_entities=False, no_network=True))
    signature = root.find('.//{%s}Signature' % DS_NS)
    info = signature.find('{%s}SignedInfo' % DS_NS)
    ref = info.find('{%s}Reference' % DS_NS)
    if ref.findtext('{%s}DigestValue' % DS_NS) != _enveloped_digest(root):
        raise ValueError("DigestValue no coincide con los bytes XML finales.")
    certificate_b64 = signature.findtext('{%s}KeyInfo/{%s}X509Data/{%s}X509Certificate' % (DS_NS, DS_NS, DS_NS))
    if base64.b64decode(certificate_b64, validate=True) != certificate.public_bytes(serialization.Encoding.DER):
        raise ValueError("Certificado incluido no coincide.")
    certificate.public_key().verify(
        base64.b64decode(signature.findtext('{%s}SignatureValue' % DS_NS), validate=True),
        _c14n(info), padding.PKCS1v15(), hashes.SHA256())
    return True
'''
    model = once(model, "    l10n_pe_edi_is_required = fields.Boolean(compute='_compute_l10n_pe_edi_is_required')",
        "    l10n_pe_edi_is_required = fields.Boolean(compute='_compute_l10n_pe_edi_is_required')\n"
        "    l10n_pe_edi_environment_ui = fields.Selection(related='company_id.l10n_pe_edi_environment', readonly=True)")
    model = once(model, """            xml_signer.sign_ubl_document(xml_root, private_key, x509_cert)
            signed_bytes = etree.tostring(xml_root, xml_declaration=True, encoding='UTF-8', standalone=False)""",
        """            if self.company_id.l10n_pe_edi_environment == 'beta':
                signed_bytes = xml_signer.sign_ubl_document_formatted(xml_root, private_key, x509_cert)
            else:
                xml_signer.sign_ubl_document(xml_root, private_key, x509_cert)
                signed_bytes = etree.tostring(xml_root, xml_declaration=True, encoding='UTF-8', standalone=False)""")
    anchor = '    def _l10n_pe_edi_generate_and_sign(self):'
    method = '''    def action_l10n_pe_edi_regenerate_beta_xml(self):
        # Preserve exact previously signed bytes. No accepted/sent document
        # may be regenerated via this operation.
        self.ensure_one()
        if not self.env.user.has_group('pe_edi_sunat.group_pe_edi_user'):
            raise UserError(self.env._("No tiene permiso para regenerar el XML."))
        if (self.company_id.l10n_pe_edi_environment != 'beta'
                or not self.l10n_pe_edi_is_required or self.state != 'posted'
                or self.l10n_pe_edi_state != 'to_send'
                or self.l10n_pe_edi_cdr_file or self.l10n_pe_edi_cdr_code
                or not self.l10n_pe_edi_xml_file):
            raise UserError(self.env._("Solo se permite regenerar un XML Beta pendiente y sin CDR."))
        if self.env['pe.edi.log'].sudo().search_count([
                ('res_model', '=', self._name), ('res_id', '=', self.id),
                ('operation', '=', 'send')], limit=1):
            raise UserError(self.env._("Existe un registro de envio previo. No se regenerara."))
        move = self.with_context(bin_size=False)
        previous = move.l10n_pe_edi_xml_file
        if not move.l10n_pe_edi_xml_filename:
            raise UserError(self.env._("Falta el nombre del XML anterior."))
        attachment_model = self.env['ir.attachment'].with_context(bin_size=False)
        domain = [('res_model', '=', self._name), ('res_id', '=', self.id),
                  ('res_field', '=', False), ('type', '=', 'binary'),
                  ('description', '=', 'pe_edi_sunat:xml_firmado_beta_anterior')]
        for old in attachment_model.search(domain):
            if base64.b64decode(old.datas or b'') == base64.b64decode(previous):
                break
        else:
            attachment_model.create({
                'name': 'ANTERIOR-' + move.l10n_pe_edi_xml_filename,
                'description': 'pe_edi_sunat:xml_firmado_beta_anterior',
                'res_model': self._name, 'res_id': self.id,
                'type': 'binary', 'mimetype': 'application/xml', 'datas': previous,
            })
        move._l10n_pe_edi_generate_and_sign()
        return True

'''
    model = once(model, anchor, method+anchor)

# Surgical view change. Leave original SUNAT send/retry buttons and badge
# in their exact locations, with unchanged attributes and permissions.
record = view.xpath("//record[@id='view_move_form']")
if len(record)!=1:
    raise RuntimeError('Vista heredada inesperada.')
header = record[0].xpath(".//xpath[@expr='//header']")
page = record[0].xpath(".//page[@name='pe_edi_sunat']")
if len(header)!=1 or len(page)!=1:
    raise RuntimeError('No se encuentran cabecera y pagina SUNAT.')
header, page = header[0], page[0]
def unique(node, xpath):
    found = node.xpath(xpath)
    if len(found) != 1:
        raise RuntimeError('Nodo inesperado: ' + xpath)
    return found[0]

send_buttons = [unique(header, './button[@name="%s"]' % name) for name in
                ('action_l10n_pe_edi_generate_and_send','action_l10n_pe_edi_send')]
state_badge = unique(header, './field[@name="l10n_pe_edi_state"]')
preserved_nodes = send_buttons + [state_badge, unique(page, './/button[@name="action_l10n_pe_edi_download_cdr"]')]
preserved = [(node, node.getparent(), dict(node.attrib)) for node in preserved_nodes]
generate = unique(record[0], './/button[@name="action_l10n_pe_edi_generate_xml"]')
download = unique(page, './/button[@name="action_l10n_pe_edi_download_xml"]')
unsigned_generate = unique(page, './/button[@name="action_l10n_pe_edi_generate_unsigned_xml"]')
unsigned_download = unique(page, './/button[@name="action_l10n_pe_edi_download_unsigned_xml"]')
unsigned_parent = unsigned_generate.getparent()
if unsigned_parent is not unsigned_download.getparent():
    raise RuntimeError('Controles XML sin firma no reconocidos.')
unsigned_group = unsigned_parent if unsigned_parent.tag == 'group' else unsigned_parent.getparent()
if unsigned_group.tag != 'group' or unsigned_group.getparent() is not page:
    raise RuntimeError('Grupo XML sin firma no reconocido.')
if already_installed:
    regenerate = unique(page, './/button[@name="action_l10n_pe_edi_regenerate_beta_xml"]')
    row = generate.getparent()
    signed_group = row.getparent()
    if (row.tag != 'div' or signed_group.tag != 'group' or signed_group.getparent() is not page
            or download.getparent() is not row or regenerate.getparent() is not row
            or len(row) != 3 or len(signed_group) != 1):
        raise RuntimeError('Vista del 08 anterior no reconocida.')
    unique(page, './field[@name="l10n_pe_edi_environment_ui"]')
else:
    if generate.getparent() is not header:
        raise RuntimeError('Boton de generacion inicial fuera de la cabecera esperada.')
    if page.xpath('.//button[@name="action_l10n_pe_edi_regenerate_beta_xml"]'):
        raise RuntimeError('Vista del 08 parcialmente aplicada.')
    signed_group = etree.Element('group', string='XML firmado')
    row = etree.SubElement(signed_group, 'div', colspan='2', attrib={'class':'d-flex flex-wrap gap-2 align-items-center'})
    regenerate = etree.SubElement(row, 'button', name='action_l10n_pe_edi_regenerate_beta_xml',
        type='object', string='Regenerar XML firmado (Beta)',
        groups='pe_edi_sunat.group_pe_edi_user',
        attrib={'class':'btn btn-secondary',
                'confirm':'Se conservará el XML anterior como adjunto. Se actualizarán el hash y QR de la versión Beta; no se enviará a SUNAT.'})
    page.insert(page.index(unsigned_group), signed_group)
    unsigned_group.set('invisible', "(%s) or l10n_pe_edi_environment_ui != 'beta'" % (unsigned_group.get('invisible') or 'False'))
    page.insert(0, etree.Element('field', name='l10n_pe_edi_environment_ui', invisible='1'))
    if not record[0].xpath('.//field[@name="l10n_pe_edi_cdr_file"]'):
        page.insert(0, etree.Element('field', name='l10n_pe_edi_cdr_file', invisible='1'))

# Explicit mutually-exclusive conditions: generate only if new; regenerate only
# if an existing signed Beta is pending, without CDR (server also checks send log).
generate.set('string', 'Generar XML firmado')
generate.set('groups', 'pe_edi_sunat.group_pe_edi_user')
generate.set('invisible', "not l10n_pe_edi_is_required or state != 'posted' or l10n_pe_edi_xml_file or l10n_pe_edi_state == 'accepted' or l10n_pe_edi_cdr_file or l10n_pe_edi_cdr_code")
generate.set('class', 'btn btn-primary')
regenerate.set('string', 'Regenerar XML firmado (Beta)')
regenerate.set('invisible', "not l10n_pe_edi_is_required or l10n_pe_edi_environment_ui != 'beta' or state != 'posted' or l10n_pe_edi_state != 'to_send' or not l10n_pe_edi_xml_file or l10n_pe_edi_cdr_file or l10n_pe_edi_cdr_code")
regenerate.set('class', 'btn btn-primary')
download.set('class', 'btn btn-secondary')
download.set('string', 'Descargar XML firmado')
row.set('class', 'd-flex flex-wrap gap-2 align-items-center')
# Append existing elements in order; lxml moves them, without duplication.
for node in (generate, regenerate, download):
    row.append(node)

# Unsigned test XML: same horizontal layout, always generation before download.
# Existing server-side check requires generating before downloading an attachment.
if unsigned_parent is unsigned_group:
    if list(unsigned_group) != [unsigned_generate, unsigned_download]:
        raise RuntimeError('Contenido del grupo XML sin firma inesperado.')
    unsigned_row = etree.SubElement(unsigned_group, 'div', colspan='2')
else:
    unsigned_row = unsigned_parent
    if (unsigned_row.tag != 'div' or len(unsigned_group) != 1
            or list(unsigned_row) != [unsigned_generate, unsigned_download]):
        raise RuntimeError('Fila XML sin firma inesperada.')
unsigned_row.set('class','d-flex flex-wrap gap-2 align-items-center')
unsigned_generate.set('string','Generar XML sin firma')
unsigned_generate.set('class','btn btn-primary')
unsigned_download.set('class','btn btn-secondary')
unsigned_row.append(unsigned_generate)
unsigned_row.append(unsigned_download)

# Check the order and visibility rules before any write.
assert list(row) == [generate, regenerate, download]
assert list(unsigned_row) == [unsigned_generate, unsigned_download]
def visible(button, values):
    return not bool(eval(button.get('invisible','False'), {"__builtins__":{}}, values))
def check_buttons(expected, **changes):
    values = dict(l10n_pe_edi_is_required=True, state='posted',
                  l10n_pe_edi_xml_file=False, l10n_pe_edi_state=False,
                  l10n_pe_edi_environment_ui='beta', l10n_pe_edi_cdr_file=False,
                  l10n_pe_edi_cdr_code=False)
    values.update(changes)
    result = tuple(visible(b, values) for b in (generate, regenerate, download))
    if result != expected:
        raise RuntimeError('Visibilidad de botones incorrecta: ' + repr(result))
check_buttons((True,False,False))
check_buttons((False,False,False), state='draft')
check_buttons((False,True,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='to_send')
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='accepted')
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='to_send', l10n_pe_edi_cdr_file=True)
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='to_send', l10n_pe_edi_cdr_code='0')
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='to_send', l10n_pe_edi_environment_ui='production')
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='error')
check_buttons((False,False,True), l10n_pe_edi_xml_file=True, l10n_pe_edi_state='rejected')
# Assert that the pre-existing send methods and buttons have remained intact.
for node, parent, attrs in preserved:
    if node.getparent() is not parent or dict(node.attrib) != attrs:
        raise RuntimeError('Se detecto un cambio no autorizado en el flujo de envio.')
def get_send_methods(source):
    tree = ast.parse(source)
    wanted = ('action_l10n_pe_edi_generate_and_send','action_l10n_pe_edi_send','_l10n_pe_edi_send')
    found = {n.name: ast.dump(n, include_attributes=False) for n in ast.walk(tree)
             if isinstance(n, ast.FunctionDef) and n.name in wanted}
    if set(found)!=set(wanted):
        raise RuntimeError('Metodos de envio incompletos.')
    return found
if get_send_methods(original_model) != get_send_methods(model):
    raise RuntimeError('El flujo de envio debe quedar intacto.')
etree.indent(view, space='    ')
view_bytes = etree.tostring(view, xml_declaration=True, encoding='utf-8', pretty_print=True)
ast.parse(signer); ast.parse(model); etree.fromstring(view_bytes)
# Test candidate signer using a transient synthetic key; no company data.
from datetime import datetime, timezone, timedelta
from cryptography import x509
from cryptography.x509.oid import NameOID
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives import hashes
ns = {}
exec(compile(signer, '<candidate signer>', 'exec'), ns)
key = rsa.generate_private_key(public_exponent=65537,key_size=2048)
name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME,'Prueba local temporal')])
now = datetime.now(timezone.utc)
cert = x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key()).serial_number(x509.random_serial_number()).not_valid_before(now-timedelta(days=1)).not_valid_after(now+timedelta(days=1)).sign(key,hashes.SHA256())
sample = etree.fromstring(b'<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2" xmlns:ext="urn:oasis:names:specification:ubl:schema:xsd:CommonExtensionComponents-2"><ext:UBLExtensions><ext:UBLExtension><ext:ExtensionContent/></ext:UBLExtension></ext:UBLExtensions><Name>Prueba</Name></Invoice>')
data = ns['sign_ubl_document_formatted'](sample,key,cert)
assert b'\n  ' in data and ns['verify_formatted_signature'](data,cert)
try:
    ns['verify_formatted_signature'](data.replace(b'>Prueba<',b'>Alterado<'),cert)
except ValueError:
    pass
else:
    raise RuntimeError('Autoprueba no detecto alteracion de datos')
# Docker's addon mount is read-only. Emit verified candidate bytes, not writes.
# The Windows host validates the complete package before replacing any source.
result = []
for path, data in ((signer_path, signer_path.read_bytes() if already_installed else signer.encode('utf-8')),
                   (model_path, model_path.read_bytes() if already_installed else model.encode('utf-8')), (view_path, view_bytes)):
    relative = str(path.relative_to(base)).replace('\\', '/')
    result.append({'path': relative, 'before_sha256': original_hashes[relative],
                   'after_sha256': hashlib.sha256(data).hexdigest(),
                   'data': base64.b64encode(data).decode('ascii')})
print('PATCH08_RESULT=' + json.dumps({'files': result, 'already_installed': already_installed}, separators=(',', ':')))
'@
try {
    Write-Host '=== VALIDACION DEL PARCHE EN DOCKER (SOLO LECTURA) ==='
    $response = @($patch | docker compose exec -T odoo python -)
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la validacion del parche.' }
    $prefix = 'PATCH08_RESULT='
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
    Write-Host 'Sintaxis Python/XML, firma, digest y deteccion de alteracion: OK'
    Write-Host 'Orden y visibilidad de botones (nuevo, generado, aceptado, CDR, produccion): OK'
    if ($package.already_installed) { Write-Host '08 anterior detectado. Se conserva el firmador y el modelo instalados.' }
    Write-Host 'Metodos y botones originales de envio SUNAT: SIN CAMBIOS'
    Write-Host '=== ESCRITURA EN LOS ARCHIVOS DE WINDOWS ==='
    foreach ($f in $files) {
        if (-not $candidates.ContainsKey($f)) { throw "Falta candidato: $f" }
        if ($changed[$f]) {
            [IO.File]::WriteAllBytes((Join-Path $addon $f), [byte[]]$candidates[$f])
            Write-Host "Actualizado: $f"
        } else { Write-Host "Sin cambios: $f" }
    }
    foreach ($f in $files) { Assert-Mounted $f }
    Write-Host '=== ACTUALIZACION DEL ADDON SOLO EN BASE FINAL ==='
    docker compose exec -T odoo python odoo-bin -d $target @common -u pe_edi_sunat
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la actualizacion del addon.' }
} catch {
    foreach ($f in $files) { Copy-Item -LiteralPath $backups[$f] -Destination (Join-Path $addon $f) -Force }
    Write-Warning 'Archivos fuente restaurados. Si el upgrade llego a iniciarse, revisar el registro antes de reintentar.'
    throw
}
Write-Host '=== REINICIO Y VERIFICACION POSTERIOR ==='
docker compose restart odoo
if ($LASTEXITCODE -ne 0) { throw 'Fallo reinicio. Comparta salida.' }
if ((Query-Db "SELECT count(*) FROM ir_ui_view v JOIN ir_model_data x ON x.model='ir.ui.view' AND x.res_id=v.id WHERE x.module='pe_edi_sunat' AND x.name='view_move_form' AND strpos(v.arch_db::text,'action_l10n_pe_edi_generate_xml') > 0 AND strpos(v.arch_db::text,'action_l10n_pe_edi_regenerate_beta_xml') > strpos(v.arch_db::text,'action_l10n_pe_edi_generate_xml') AND strpos(v.arch_db::text,'action_l10n_pe_edi_download_xml') > strpos(v.arch_db::text,'action_l10n_pe_edi_regenerate_beta_xml');") -ne '1') { throw 'No se encontro la nueva vista en la base final.' }
if ($beforeMoves -ne (Query-Db $movesSql) -or $beforeAttachments -ne (Query-Db $attachmentsSql)) { throw 'Se detectaron diferencias inesperadas. No regenerar hasta revisar.' }
Write-Host '=== PASO 08 DEFINITIVO: VISTA XML Y FIRMA BETA ===' -ForegroundColor Green
Write-Host 'XML, hashes, QR y adjuntos anteriores conservados.'
Write-Host 'Envio SUNAT, reintento, CDR y firmador de produccion sin cambios.'
Write-Host 'Recargue Odoo con Ctrl+F5. Generar si no existe XML; regenerar solo en Beta pendiente y sin CDR; luego descargar.'
Write-Host 'No se genero ni envio ningun comprobante durante la instalacion.'
