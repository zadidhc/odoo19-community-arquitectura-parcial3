# Copia el certificado autofirmado de laboratorio entre las dos bases locales.
# Origen de solo lectura. No imprime ni transfiere secretos fuera del contenedor.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$cfg = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer la configuracion de Compose.' }
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password.' }
$common = @('--db_host=db','--db_port=5432','--db_user=odoo',$pgArg,
    '--data-dir=/var/lib/odoo','--addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons','--no-http')

$seed = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d "$target" -c "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.seed_sha256';"
if ($LASTEXITCODE -ne 0 -or -not (($seed | Out-String).Trim() -match '^[A-Fa-f0-9]{64}$')) {
    throw 'No se confirmo una migracion selectiva completada en la base final.'
}

$tempDir = (docker compose exec -T odoo mktemp -d /tmp/p4-cert-XXXXXXXX | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $tempDir -notmatch '^/tmp/p4-cert-[A-Za-z0-9]+$') {
    throw 'No se pudo crear el directorio temporal privado.'
}
$tempPath = "$tempDir/certificate.json"

try {
    Write-Host '=== RECUPERAR EL CERTIFICADO EXISTENTE (ORIGEN SOLO LECTURA) ==='
    $extract = @'
import json, os
from cryptography.hazmat.primitives import hashes, serialization

assert env.cr.dbname == "odoo_parcial3", "Base origen incorrecta"
env.cr.rollback()
env.cr.execute("SET TRANSACTION READ ONLY")
env.cr.execute("SHOW transaction_read_only")
assert env.cr.fetchone()[0]=="on"
company=env["res.company"].sudo().browse(2).exists()
assert company and company.name=="Demo Parcial 3"
cert=company.l10n_pe_edi_certificate_id.sudo().with_context(bin_size=False)
assert cert and cert.company_id==company and cert.active, "No existe certificado activo de origen"
assert cert.is_test and company.l10n_pe_edi_environment=="beta", "Solo se admite certificado de laboratorio en Beta"
key,certificate=cert.get_private_key_and_certificate()
fingerprint=certificate.fingerprint(hashes.SHA256()).hex()
encoding=serialization.Encoding.DER
fmt=serialization.PublicFormat.SubjectPublicKeyInfo
assert key.public_key().public_bytes(encoding,fmt)==certificate.public_key().public_bytes(encoding,fmt), "Clave no coincide"
pfx=cert.pfx_file.decode("ascii") if isinstance(cert.pfx_file,bytes) else cert.pfx_file
assert pfx, "PFX vacio"
data={"source_db":env.cr.dbname,"source_company":company.name,"ruc":company.l10n_pe_edi_get_ruc(),
    "name":cert.name,"pfx_filename":cert.pfx_filename,"pfx":pfx,"password":cert.password or "",
    "fingerprint":fingerprint,"is_test":True}
assert data["ruc"], "RUC de la empresa origen no disponible"
fd=os.open(TEMP_FILE,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
with os.fdopen(fd,"w",encoding="utf-8") as f:
    json.dump(data,f,ensure_ascii=True)
print("Certificado de laboratorio localizado:",cert.name,"| Estado:",cert.state)
print("Origen verificado en modo de solo lectura. Clave y certificado coinciden.")
env.cr.rollback()
'@
    $payload = "TEMP_FILE = '$tempPath'`n" + $extract
    $payload | docker compose exec -T odoo python odoo-bin shell -d odoo_parcial3 @common
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo recuperar el certificado del origen.' }

    Write-Host '=== IMPORTAR Y VALIDAR EN LA BASE FINAL ==='
    $insert = @'
import json
from cryptography.hazmat.primitives import hashes, serialization
assert env.cr.dbname=="odoo_parcial4_final", "Base destino incorrecta"
assert env["ir.config_parameter"].sudo().get_param("p4.migracion.seed_sha256"), "Seeder no confirmado"
with open(TEMP_FILE,encoding="utf-8") as f:
    data=json.load(f)
assert data["source_db"]=="odoo_parcial3" and data["is_test"]
companies=env["res.company"].sudo().search([])
assert len(companies)==1 and companies.name==data["source_company"]
company=companies[0]
assert company.l10n_pe_edi_environment=="beta", "El destino no esta en Beta"
assert company.l10n_pe_edi_get_ruc()==data["ruc"], "El RUC de origen y destino no coincide"
model=env["pe.edi.certificate"].sudo().with_company(company).with_context(allowed_company_ids=[company.id],bin_size=False)
existing=model.search([("company_id","=",company.id),("name","=",data["name"])])
active=company.l10n_pe_edi_certificate_id
assert len(existing)<=1, "Hay certificados con nombre duplicado"
if active and (not existing or active.id!=existing.id):
    raise RuntimeError("Ya existe otro certificado activo. No se reemplazara.")
if existing:
    cert=existing
    assert cert.is_test, "El certificado existente no es de laboratorio"
else:
    cert=model.create({"name":data["name"],"company_id":company.id,"is_test":True,"active":True,
       "pfx_file":data["pfx"],"pfx_filename":data["pfx_filename"],"password":data["password"]})
key,certificate=cert.get_private_key_and_certificate()
assert certificate.fingerprint(hashes.SHA256()).hex()==data["fingerprint"], "La huella no coincide"
encoding=serialization.Encoding.DER
fmt=serialization.PublicFormat.SubjectPublicKeyInfo
assert key.public_key().public_bytes(encoding,fmt)==certificate.public_key().public_bytes(encoding,fmt)
cert.action_validate()
assert cert.state=="valid", "El certificado no queda vigente"
company.write({"l10n_pe_edi_certificate_id":cert.id})
env["ir.config_parameter"].sudo().set_param("p4.migracion.certificado_sha256",data["fingerprint"])
env.cr.commit()
print("=== CERTIFICADO RECUPERADO CORRECTAMENTE ===")
print("Base:",env.cr.dbname,"| Empresa:",company.name)
print("Certificado:",cert.name,"| Estado:",cert.state,"| De prueba:",cert.is_test)
print("Ambiente:",company.l10n_pe_edi_environment)
print("Mismo certificado que en origen (huella SHA-256 coincide): SI")
print("Clave privada correspondiente al certificado: SI")
print("Vigencia:",cert.date_start,"hasta",cert.date_end)
print("Certificado activo:",company.l10n_pe_edi_certificate_id.id==cert.id)
print("No se genero otro PFX ni se mostraron credenciales.")
'@
    $payload = "TEMP_FILE = '$tempPath'`n" + $insert
    $payload | docker compose exec -T odoo python odoo-bin shell -d "$target" @common
    if ($LASTEXITCODE -ne 0) { throw 'La importacion del certificado no se confirmo.' }
    Write-Host 'El certificado de prueba se conservo en el destino sin modificar el original.' -ForegroundColor Green
} finally {
    $payload = $null
    docker compose exec -T odoo rm -f -- "$tempPath"
    if ($LASTEXITCODE -ne 0) { Write-Warning "No se pudo retirar el archivo temporal privado: $tempPath" }
    docker compose exec -T odoo rmdir -- "$tempDir"
    if ($LASTEXITCODE -ne 0) { Write-Warning "No se pudo retirar el directorio temporal: $tempDir" }
}
