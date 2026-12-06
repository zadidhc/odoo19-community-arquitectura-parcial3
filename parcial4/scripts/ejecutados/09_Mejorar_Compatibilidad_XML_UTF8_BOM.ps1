# 09: UTF-8 con BOM para XML nuevos de account.move en Beta (requiere 08).
# Docker solo lectura; escribe en Windows. Conserva el flujo de envio SUNAT.
# No crea, regenera ni transmite comprobantes al instalar.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$addon = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
$files = @('tools/xml_signer.py','models/account_move.py')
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
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$backups = @{}
foreach ($f in $files) {
    $dest = Join-Path $backupDir ("09_antes_" + ($f -replace '/', '_') + "_" + $stamp + ".bak")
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
from datetime import datetime, timezone, timedelta
from cryptography import x509
from cryptography.x509.oid import NameOID
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives import hashes

base = Path(sys.argv[1]) if len(sys.argv)>1 else Path('/mnt/custom_addons/pe_edi_sunat')
paths = (base / 'tools/xml_signer.py', base / 'models/account_move.py')
raw = [p.read_bytes() for p in paths]
sources = [b.decode('utf-8') for b in raw]
signer, model = sources
BOM = b'\xef\xbb\xbf'
marker = '# 09: UTF-8 BOM for Beta XML readers.'
if '# 08: formatted signature' not in signer or 'def action_l10n_pe_edi_regenerate_beta_xml(' not in model:
    raise RuntimeError('Se requiere el paso 08 definitivo.')
if '# 07: pretty-print unsigned XML' not in model:
    raise RuntimeError('Se requiere el paso 07.')
if "if self.company_id.l10n_pe_edi_environment == 'beta':" not in model or 'xml_signer.sign_ubl_document_formatted(xml_root, private_key, x509_cert)' not in model:
    raise RuntimeError('No se reconoce la rama Beta del paso 08.')

# Only two exact insertions, inside the expected methods.
def method(s, name):
    found = [n for n in ast.walk(ast.parse(s)) if isinstance(n, ast.FunctionDef) and n.name == name]
    if len(found) != 1:
        raise RuntimeError('Metodo inesperado: ' + name)
    n = found[0]
    return ''.join(s.splitlines(keepends=True)[n.lineno-1:n.end_lineno])

def change(s, name, old, new, guard):
    nl = '\r\n' if '\r\n' in s else '\n'
    old, new = [t.replace('\n', nl) for t in (old, new)]
    part = method(s, name)
    if guard not in part:
        raise RuntimeError('Proteccion o contexto no reconocido: ' + name)
    if marker in part:
        if part.count(new) != 1:
            raise RuntimeError('Paso 09 incompleto: ' + name)
        return s
    if s.count(old) != 1 or part.count(old) != 1:
        raise RuntimeError('Ancla de serializacion no reconocida: ' + name)
    result = s.replace(old, new, 1)
    ast.parse(result)
    if method(result, name).count(new) != 1:
        raise RuntimeError('No se aplico la insercion esperada: ' + name)
    return result

flags = [marker in s for s in sources]
if any(flags) and not all(flags):
    raise RuntimeError('Paso 09 parcialmente aplicado. Revisar antes de continuar.')
signed_old = "    verify_formatted_signature(data, certificate)"
signed_new = "    " + marker + "\n    data = b'\\xef\\xbb\\xbf' + data\n" + signed_old
unsigned_old = "        etree.fromstring(xml_bytes)"
unsigned_new = "        " + marker + "\n        xml_bytes = b'\\xef\\xbb\\xbf' + xml_bytes\n" + unsigned_old
signer = change(signer, 'sign_ubl_document_formatted', signed_old, signed_new, "encoding='UTF-8'")
model = change(model, 'action_l10n_pe_edi_generate_unsigned_xml', unsigned_old, unsigned_new, "self.company_id.l10n_pe_edi_environment != 'beta'")

# Verify every other function's AST is identical, including the legacy signer,
# the send/retry methods, regeneration/archive, and download methods.
def functions(s, exclude):
    return {n.name: ast.dump(n, include_attributes=False) for n in ast.walk(ast.parse(s))
            if isinstance(n, ast.FunctionDef) and n.name != exclude}
assert functions(sources[0], 'sign_ubl_document_formatted') == functions(signer, 'sign_ubl_document_formatted')
assert functions(sources[1], 'action_l10n_pe_edi_generate_unsigned_xml') == functions(model, 'action_l10n_pe_edi_generate_unsigned_xml')

# Transient fixture with accented text. Verify actual serialized bytes.
ns = {}
exec(compile(signer, '<candidate signer>', 'exec'), ns)
key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, 'Prueba local temporal')])
now = datetime.now(timezone.utc)
cert = x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key()).serial_number(x509.random_serial_number()).not_valid_before(now-timedelta(days=1)).not_valid_after(now+timedelta(days=1)).sign(key, hashes.SHA256())
expected = 'L\u00e1mpara de Hu\u00e1nuco; ni\u00f1o'
sample_text = '<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2" xmlns:ext="urn:oasis:names:specification:ubl:schema:xsd:CommonExtensionComponents-2"><ext:UBLExtensions><ext:UBLExtension><ext:ExtensionContent/></ext:UBLExtension></ext:UBLExtensions><Name>'+expected+'</Name></Invoice>'
sample = etree.fromstring(sample_text.encode('utf-8'))
data = ns['sign_ubl_document_formatted'](sample, key, cert)
assert data.startswith(BOM+b'<?xml') and expected.encode('utf-8') in data and b'\n  ' in data
assert etree.fromstring(data).findtext('{*}Name') == expected
assert ns['verify_formatted_signature'](data, cert)
assert ns['verify_formatted_signature'](data[len(BOM):], cert)
assert ns['_c14n'](etree.fromstring(data)) == ns['_c14n'](etree.fromstring(data[len(BOM):]))
try:
    ns['verify_formatted_signature'](data.replace(expected.encode('utf-8'), b'Alterado'), cert)
except ValueError:
    pass
else:
    raise RuntimeError('Autoprueba no detecto una alteracion de datos.')
# Test actual unsigned serialization statements extracted from candidate method.
unsigned_method = method(model, 'action_l10n_pe_edi_generate_unsigned_xml')
lines = unsigned_method.splitlines()
selection = [line.strip() for line in lines if line.strip().startswith(('xml_bytes = etree.tostring(root,', "xml_bytes = b'\\xef", 'etree.fromstring(xml_bytes)'))]
assert len(selection) == 3
test = {'etree': etree, 'root': etree.fromstring(sample_text.encode('utf-8'))}
exec('\n'.join(selection), test)
u = test['xml_bytes']
assert u.startswith(BOM+b'<?xml') and expected.encode('utf-8') in u
assert etree.fromstring(u).findtext('{*}Name') == expected
assert not etree.fromstring(u).findall('.//{%s}Signature' % ns['DS_NS'])

result = []
for path, before, after in zip(paths, raw, (signer, model)):
    data = after.encode('utf-8')
    result.append({'path': str(path.relative_to(base)).replace('\\','/'),
                   'before_sha256': hashlib.sha256(before).hexdigest(),
                   'after_sha256': hashlib.sha256(data).hexdigest(),
                   'data': base64.b64encode(data).decode('ascii')})
print('PATCH09_RESULT=' + json.dumps({'files': result, 'already_installed': all(flags)}, separators=(',', ':')))
'@
try {
    Write-Host '=== VALIDACION DEL PARCHE EN DOCKER (SOLO LECTURA) ==='
    $response = @($patch | docker compose exec -T odoo python -)
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la validacion del parche.' }
    $prefix = 'PATCH09_RESULT='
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

    Write-Host 'UTF-8 BOM, tildes, sangria, firma y digest: OK'
    Write-Host 'Firmador de produccion, descarga, envio, reintento y archivo historico: SIN CAMBIOS'
    if ($package.already_installed) { Write-Host '09 ya instalado; no se duplicara el BOM.' }
    Write-Host '=== ESCRITURA EN LOS ARCHIVOS DE WINDOWS ==='
    $written = @()
    foreach ($f in $files) {
        if (-not $candidates.ContainsKey($f)) { throw "Falta candidato: $f" }
        if ($changed[$f]) {
            $written += $f
            [IO.File]::WriteAllBytes((Join-Path $addon $f), [byte[]]$candidates[$f])
            Write-Host "Actualizado: $f"
        } else { Write-Host "Sin cambios: $f" }
    }
    foreach ($f in $files) { Assert-Mounted $f }
    Write-Host '=== REINICIO PARA RECARGAR PYTHON (SIN ACTUALIZAR MODULOS) ==='
    docker compose restart odoo
    if ($LASTEXITCODE -ne 0) { throw 'Fallo el reinicio de Odoo.' }
    foreach ($f in $files) { Assert-Mounted $f }
} catch {
    if ($written) {
        foreach ($f in $written) { Copy-Item -LiteralPath $backups[$f] -Destination (Join-Path $addon $f) -Force }
        Write-Warning 'Archivos cambiados restaurados; reiniciando Odoo.'
        docker compose restart odoo
    }
    throw
}
if ($beforeMoves -ne (Query-Db $movesSql) -or $beforeAttachments -ne (Query-Db $attachmentsSql)) { throw 'Se detectaron diferencias inesperadas. No regenerar hasta revisar.' }
Write-Host '=== PASO 09: UTF-8 CON BOM HABILITADO EN BETA ===' -ForegroundColor Green
Write-Host 'Los XML nuevos y regenerados en Beta incluiran EF BB BF; no se recodifican adjuntos anteriores.'
Write-Host 'Comprobantes, XML anteriores, hashes, QR y CDR conservados.'
Write-Host 'Sin cambios en la vista, el transporte SUNAT, la firma de produccion o GRE.'
Write-Host 'Recargue Odoo. Regenerar solo en Beta pendiente y sin CDR; descargar despues.'
Write-Host 'No se genero ni envio ningun comprobante durante la instalacion.'
