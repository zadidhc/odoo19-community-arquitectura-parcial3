# PASO 15A FINAL: respaldo PRIVADO PostgreSQL + filestore y fuentes auditadas.
# No subir al repositorio. La base contiene informacion privada y credenciales.
# No restaura, elimina ni modifica bases; no detiene ni reinicia Docker.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$root = (Get-Location).Path
$target = 'odoo_parcial4_final'
$addon = Join-Path $root 'custom_addons\pe_edi_sunat'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$privateRoot = Join-Path $env:USERPROFILE 'Documents\ODOO_PARCIAL4_RESPALDO_PRIVADO'
$private = Join-Path $privateRoot $stamp
$localZip = Join-Path $private 'odoo_parcial4_final_PRIVADO.zip'
$source = Join-Path $private 'custom_addons\pe_edi_sunat'
$dbDir = "/tmp/parcial4_pg_$stamp"
$dbSql = "$dbDir/dump.sql"
$odooDir = "/tmp/parcial4_zip_$stamp"
$odooSql = "$odooDir/dump.sql"
$tmp = "$odooDir/odoo_parcial4_final_PRIVADO.zip"
$localSql = Join-Path $private "dump_temporal_PRIVADO.sql"
if (Test-Path -LiteralPath $private) { throw 'Ya existe el directorio de respaldo.' }
if (-not (Test-Path -LiteralPath $addon -PathType Container)) { throw 'No se encontro addon local.' }
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$expected = @'
[
  {
    "relative": "__init__.py",
    "sha256": "37681e99642c31d837581f3ebc6017ffec354cc7703543f733d2322da303fc03",
    "bytes": 43
  },
  {
    "relative": "__manifest__.py",
    "sha256": "0045d1b2ca62ea42e36b5ebb8e50970e751e91c9791072b6db37d31ffecf219d",
    "bytes": 3131
  },
  {
    "relative": "models/__init__.py",
    "sha256": "921943c675e47f22efd2e5fdc67151fad788bc7a30e462204dcdbf8f11639f6a",
    "bytes": 212
  },
  {
    "relative": "models/account_journal.py",
    "sha256": "2fcecba3dd03b0a9f8debf21e30d7bd4bc3fbe12d120b5f272121d9e0c9f4f08",
    "bytes": 910
  },
  {
    "relative": "models/account_move.py",
    "sha256": "382e581e9dbeed2e2ae8cce4d6aa508bbfaf18b1c2ccddc150ffed448ace4e78",
    "bytes": 34242
  },
  {
    "relative": "models/pe_edi_certificate.py",
    "sha256": "859ef19cdc66d971f0910bfe32d36fa98ddf5de986b6887717db1a212c139882",
    "bytes": 5699
  },
  {
    "relative": "models/pe_edi_despatch.py",
    "sha256": "a5343bd38ccebc01697a4f838a9f984ffa2ef9b8464a51ee57c43f97e18bffdf",
    "bytes": 9460
  },
  {
    "relative": "models/pe_edi_log.py",
    "sha256": "16a3b719eb28ea7a196775e0595c24c7b90d0d5871f8e10c42a94400e5ea8aaf",
    "bytes": 1087
  },
  {
    "relative": "models/res_company.py",
    "sha256": "9e66fba375278e2e1284b5ff0d14b8fb1b22547e50abd072ade56a8e62e012c6",
    "bytes": 1755
  },
  {
    "relative": "models/res_config_settings.py",
    "sha256": "c4b25adf059421317c1db6d964d7921ef90ff22b3c392fb1054ea8ef291401f1",
    "bytes": 1040
  },
  {
    "relative": "report/pe_edi_invoice_report.xml",
    "sha256": "7a4468498917e95f1a1084781848c72d9b752ecf1f51329961b49f08bf50db0d",
    "bytes": 9426
  },
  {
    "relative": "security/ir.model.access.csv",
    "sha256": "2aeaec9541426955dc5a6ac2da6aac8162c98e500d8926af0ed22f35caa69241",
    "bytes": 794
  },
  {
    "relative": "security/pe_edi_groups.xml",
    "sha256": "64f8da8f9802efaaf56d7b0fa4bda483db6062107bcdd97508167cd90610b2a8",
    "bytes": 1737
  },
  {
    "relative": "tools/__init__.py",
    "sha256": "33de12df944a11a7452470ec75653d84c4a710a676228b07070cb021710f3823",
    "bytes": 148
  },
  {
    "relative": "tools/cdr_parser.py",
    "sha256": "4188d250c3c3e8ece7c303499b29b7a8e4cb7ace955ba38e5d95a3d05c832a79",
    "bytes": 1831
  },
  {
    "relative": "tools/numbers_to_words.py",
    "sha256": "20f00d9b10fe6d3788079f2e238a54967c2ef600056cda82c3228c52fb0cf315",
    "bytes": 2691
  },
  {
    "relative": "tools/qr_helper.py",
    "sha256": "b2e0dbd76e0f313263749d23815440d54d51db9beb1d096409507283d756cf91",
    "bytes": 958
  },
  {
    "relative": "tools/sunat_gre_client.py",
    "sha256": "fdff9346e5b3d562544b9ae9af12136c26b00fe23c4340ecbb86bc6cabd40095",
    "bytes": 4174
  },
  {
    "relative": "tools/sunat_soap_client.py",
    "sha256": "76e513f57c3bc141756f9d9d3c8b472132d81237ef8f309cc461dac47162a6d9",
    "bytes": 7118
  },
  {
    "relative": "tools/ubl_despatch_builder.py",
    "sha256": "3e0c13f46cc33414e16ff825cef2d18f22b2cc0bea63e733739bbd1918bf69ed",
    "bytes": 5511
  },
  {
    "relative": "tools/ubl_invoice_builder.py",
    "sha256": "7aa4b466babb824a79b70b2cb11f4095f06c5e81e65d1335b9854ab333f9a04b",
    "bytes": 17677
  },
  {
    "relative": "tools/xml_signer.py",
    "sha256": "86c3caf0a3a17ee49c5771176e2412d1a252d724312e91ad272a1a4fd89cbf64",
    "bytes": 8016
  },
  {
    "relative": "tools/zip_helper.py",
    "sha256": "ffecd179b34f62ab6fdc4d3355070066480d383157e86214d399080941c608bd",
    "bytes": 445
  },
  {
    "relative": "views/account_journal_views.xml",
    "sha256": "316ed5f5742caa75c7eb0e70a4054a1a9210741e3427d2a7a0b11c4e510f2bae",
    "bytes": 605
  },
  {
    "relative": "views/account_move_views.xml",
    "sha256": "e2ddc0fc98a6e2b1b40a2938be73296300c178b9c206087305cbebb053e12fab",
    "bytes": 7058
  },
  {
    "relative": "views/pe_edi_certificate_views.xml",
    "sha256": "dc74d1f772d762cba5b876ff33997c0086cf99691e1a08e7c9ee9e5f68616b3a",
    "bytes": 3029
  },
  {
    "relative": "views/pe_edi_despatch_views.xml",
    "sha256": "1518149552078066de6f9b5c59c67707ca115306550aa285081a761e4fc01472",
    "bytes": 5044
  },
  {
    "relative": "views/pe_edi_log_views.xml",
    "sha256": "d07f5ea50d1d1ec96f00e2776eef7ffadc1fd87dbebe206eb78580fbab557393",
    "bytes": 893
  },
  {
    "relative": "views/pe_edi_menus.xml",
    "sha256": "9283927e7dff8859a6ccf31b4883758eaaabdb1fb7ee073ffc4fc1127106de2b",
    "bytes": 1329
  },
  {
    "relative": "views/res_config_settings_views.xml",
    "sha256": "0961509dd31eb9812fbd6a4ad716d6922aaacaf336555bcdee5c1d6cc7f86f67",
    "bytes": 3029
  }
]
'@ | ConvertFrom-Json
Write-Host '=== PASO 15A FINAL / RESPALDO POSTGRESQL Y FILESTORE ==='
# Preflight real en el contenedor de PostgreSQL, sin credenciales en la consola.
docker compose exec -T db pg_dump --version
if ($LASTEXITCODE -ne 0) { throw 'No se encontro pg_dump en el servicio db. No se instalo nada.' }
$probe = @(docker compose exec -T db psql -X -q -A -t -w -v ON_ERROR_STOP=1 -U odoo -d $target -c 'SELECT current_database()')
if ($LASTEXITCODE -ne 0 -or $probe.Count -ne 1 -or $probe[0].Trim() -cne $target) { throw 'No se pudo confirmar la base por conexion local de PostgreSQL.' }
Write-Host 'POSTGRESQL_LOCAL_OK'
foreach ($f in $expected) {
    $p = Join-Path $addon ($f.relative.Replace('/','\'))
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Falta archivo auditado: $($f.relative)" }
    if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() -cne $f.sha256) { throw "Fuente diferente de la auditoria: $($f.relative)" }
}
Write-Host 'FUENTES_AUDITADAS_OK: 30/30'
New-Item -ItemType Directory -Path $private | Out-Null
# Save ONLY known add-on source, license/credit notices and description assets.
# Keep privately: the original add-on declares OPL-1; no public distribution.
foreach ($f in $expected) {
    $rel = $f.relative.Replace('/','\')
    $dest = Join-Path $source $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $addon $rel) -Destination $dest
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant() -cne $f.sha256) { throw "Copia diferente: $rel" }
}
foreach ($rel in @('COPYRIGHT','LICENSE','static\description\icon.png','static\description\banner.png','static\description\index.html')) {
    $p = Join-Path $addon $rel
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Falta licencia o recurso: $rel" }
    $dest = Join-Path $source $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Copy-Item -LiteralPath $p -Destination $dest
}
Write-Host 'COPIA_PRIVADA_FUENTES_OK'
# Keep the exact local deployment setup only in private backup; never share it.
foreach ($name in @('compose.yaml','compose.yml','docker-compose.yaml','docker-compose.yml','Dockerfile','.env','.dockerignore')) {
    $p = Join-Path $root $name
    if (Test-Path -LiteralPath $p -PathType Leaf) { Copy-Item -LiteralPath $p -Destination (Join-Path $private $name) }
}
# PostgreSQL has its native client; Odoo does not need pg_dump installed.
# The SQL is transported by Docker copy, never through the PowerShell text pipeline.
Write-Host 'Exportando SQL con pg_dump del contenedor db. No editar en Odoo durante el respaldo.'
$dbInfoQuery = @'
SELECT json_build_object(
 'db_name', current_database(),
 'pg_version_num', current_setting('server_version_num')::integer,
 'modules', (SELECT COALESCE(json_object_agg(name, latest_version ORDER BY name), '{}'::json) FROM ir_module_module WHERE state='installed'),
 'filestore_paths', (SELECT COALESCE(json_agg(store_fname ORDER BY store_fname), '[]'::json) FROM (SELECT DISTINCT store_fname FROM ir_attachment WHERE store_fname IS NOT NULL AND store_fname <> '') f)
)
'@
$dbInfoResult = @(docker compose exec -T db psql -X -q -A -t -w -v ON_ERROR_STOP=1 -U odoo -d $target -c $dbInfoQuery)
if ($LASTEXITCODE -ne 0 -or $dbInfoResult.Count -ne 1) { throw 'No se pudo obtener metadata y referencias del filestore.' }
$dbInfo = $dbInfoResult[0] | ConvertFrom-Json
if ($dbInfo.db_name -cne $target -or -not $dbInfo.modules.pe_edi_sunat -or @($dbInfo.filestore_paths).Count -lt 16) { throw 'Metadata de la base no coincide con el alcance auditado.' }
docker compose exec -T db mkdir -m 700 -- $dbDir
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear directorio temporal privado en db.' }
docker compose exec -T db pg_dump --no-owner --no-password --format=p -U odoo -d $target -f $dbSql
if ($LASTEXITCODE -ne 0) { throw 'Fallo pg_dump en db; no se modifico la base.' }
$hashLine = @(docker compose exec -T db sha256sum $dbSql)
if ($LASTEXITCODE -ne 0 -or $hashLine.Count -ne 1) { throw 'No se pudo verificar SHA256 del SQL en db.' }
$hashMatch = [regex]::Match($hashLine[0], '^([0-9a-f]{64})\s')
if (-not $hashMatch.Success) { throw 'Formato SHA256 de SQL inesperado.' }
$sqlHash = $hashMatch.Groups[1].Value
docker compose cp "db:$dbSql" $localSql
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $localSql -PathType Leaf)) { throw 'Fallo copia privada de SQL desde db.' }
if ((Get-FileHash -LiteralPath $localSql -Algorithm SHA256).Hash.ToLowerInvariant() -cne $sqlHash) { throw 'SQL copiado no coincide con PostgreSQL.' }
Write-Host 'PG_DUMP_SQL_OK'
docker compose exec -T odoo mkdir -m 700 -- $odooDir
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear directorio temporal privado en odoo.' }
docker compose cp $localSql "odoo:$odooSql"
if ($LASTEXITCODE -ne 0) { throw 'Fallo copia del SQL verificado al directorio privado de Odoo.' }
# Docker cp may assign root ownership to the copied file. Match the actual exec user.
$odooUid = @(docker compose exec -T odoo id -u)
if ($LASTEXITCODE -ne 0 -or $odooUid.Count -ne 1 -or $odooUid[0].Trim() -notmatch '^\d+$') { throw 'No se pudo identificar UID de Odoo.' }
$odooGid = @(docker compose exec -T odoo id -g)
if ($LASTEXITCODE -ne 0 -or $odooGid.Count -ne 1 -or $odooGid[0].Trim() -notmatch '^\d+$') { throw 'No se pudo identificar GID de Odoo.' }
$owner = $odooUid[0].Trim() + ':' + $odooGid[0].Trim()
docker compose exec -T -u root odoo chown $owner $odooSql
if ($LASTEXITCODE -ne 0) { throw 'No se pudo asignar la copia temporal al usuario Odoo.' }
docker compose exec -T odoo chmod 600 -- $odooSql
if ($LASTEXITCODE -ne 0) { throw 'No se pudo proteger el SQL temporal de Odoo.' }
Write-Host 'Construyendo ZIP con estructura de respaldo Odoo: dump.sql, manifest.json y filestore.'
$encodedInfo = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($dbInfoResult[0]))
$buildZip = @'
import base64, hashlib, json, os, sys, zipfile
from pathlib import Path, PurePosixPath
from odoo import release

def sha256_file(p):
    h = hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda: f.read(1024*1024), b''):
            h.update(b)
    return h.hexdigest()

os.umask(0o077)
db, sql_path, zip_path, sql_hash = sys.argv[1:5]
meta = json.loads(base64.b64decode(encoded_info))
assert db == 'odoo_parcial4_final' == meta['db_name'], 'Base equivocada'
sql = Path(sql_path)
archive = Path(zip_path)
assert sql.parent == archive.parent and sql.parent.name.startswith('parcial4_zip_'), 'Directorio inesperado'
assert sql.name == 'dump.sql' and sql.is_file() and sql.stat().st_size > 0, 'SQL inexistente'
assert not archive.exists(), 'El ZIP ya existe'
assert sha256_file(sql) == sql_hash, 'SQL diferente en contenedor Odoo'
with sql.open('rb') as f:
    head = f.read(8192)
    f.seek(max(0, sql.stat().st_size-8192))
    tail = f.read()
assert b'PostgreSQL database dump' in head and b'PostgreSQL database dump complete' in tail, 'SQL incompleto'
root = Path('/var/lib/odoo/filestore') / db
assert root.is_dir(), 'Filestore no disponible'
refs = sorted(set(meta['filestore_paths']))
assert len(refs) >= 16, 'Faltan referencias auditadas'
for name in refs:
    p = PurePosixPath(name)
    assert not p.is_absolute() and '..' not in p.parts and len(p.parts) >= 2, 'Ruta filestore insegura'
    assert (root / p).is_file(), 'Referencia filestore ausente: '+name
manifest = {
    'odoo_dump': '1',
    'db_name': db,
    'version': release.version,
    'version_info': release.version_info,
    'major_version': release.major_version,
    'pg_version': '%d.%d' % divmod(meta['pg_version_num'] / 100, 100),
    'modules': meta['modules'],
}
assert str(manifest['major_version']) == '19.0', 'Version inesperada de Odoo'
with zipfile.ZipFile(archive, 'x', compression=zipfile.ZIP_DEFLATED, compresslevel=6, allowZip64=True) as z:
    z.write(sql, 'dump.sql')
    z.writestr('manifest.json', json.dumps(manifest, indent=4, ensure_ascii=True))
    for directory, dirs, files in os.walk(root, followlinks=False):
        dirs.sort()
        for name in dirs:
            assert not (Path(directory)/name).is_symlink(), 'Directorio simbolico inesperado'
        for name in sorted(files):
            p = Path(directory)/name
            assert p.is_file() and not p.is_symlink(), 'Archivo filestore no regular'
            z.write(p, 'filestore/'+p.relative_to(root).as_posix())
with zipfile.ZipFile(archive) as z:
    names = set(z.namelist())
    assert all('filestore/'+p in names for p in refs), 'ZIP sin todas las referencias'
    h = hashlib.sha256()
    with z.open('dump.sql') as f:
        for b in iter(lambda: f.read(1024*1024), b''):
            h.update(b)
    assert h.hexdigest() == sql_hash, 'SQL dentro de ZIP diferente'
print('FILESTORE_REFERENCES_OK='+str(len(refs)))
print('DB_DUMP_OK')
'@
$zipInput = "encoded_info = '$encodedInfo'`n$buildZip"
$buildResult = @($zipInput | docker compose exec -T odoo python - $target $odooSql $tmp $sqlHash)
$buildExit = $LASTEXITCODE
Write-Host ($buildResult -join "`n")
if ($buildExit -ne 0 -or 'DB_DUMP_OK' -notin $buildResult) { throw 'Fallo construccion del respaldo. No se modifico la base; copias temporales conservadas.' }
# Confirm the list of referenced attachments and installed modules did not change during the copy.
$dbAfter = @(docker compose exec -T db psql -X -q -A -t -w -v ON_ERROR_STOP=1 -U odoo -d $target -c $dbInfoQuery)
if ($LASTEXITCODE -ne 0 -or $dbAfter.Count -ne 1 -or $dbAfter[0] -cne $dbInfoResult[0]) { throw 'Cambiaron referencias de filestore o modulos durante la copia. ZIP privado temporal conservado para revision.' }
Write-Host 'REFERENCIAS_FILESTORE_ESTABLES_OK'
$verify = @'
import hashlib, json, sys, zipfile
archive=sys.argv[1]
expected=json.loads(r'''{"a7e35a5ff0fe6111115387bba8bcc081bcbe1fd4":{"sha256":"2018fc5b1dc9af12c2dc1a6384d413b5b017d62d10ecfbae4e718dd542b0350f","label":"F001-00000001 XML","size":8870},"3de3bcbef0d0d495e8d168c342b33327dde68d10":{"sha256":"bf861566262fec53ee9e60af2318a72434b9d17a1cd88900395b469a77c2226e","label":"F001-00000001 QR","size":1208},"8a60b596e1f557704071cc55b4af23663d14cbd5":{"sha256":"0e128e4f0000a8ba25d3669295f89062d55a703443247f01ae80ba4edd531a0c","label":"B001-00000001 XML","size":8861},"fb97634b0028986533059711f2c572d7f0a1bf03":{"sha256":"e8a4be18d9b6510c815d046eebfc77ec30d0f086826e1655688a100b202b1e77","label":"B001-00000001 QR","size":979},"6f9e875e907d4eccee52441fc612b202bbb5e566":{"sha256":"16b8369571848e13bdd2ed05456c3e92ecc5744e030dde15dcedfbc9a00e3a52","label":"F001-00000002 XML","size":10550},"c2aa3469a2d4d11cdba707e9efe99d17006b2b52":{"sha256":"325fb93a4b871f8d2968f855d40b15a08db0cd70ac0122a65fee09b6dacf663d","label":"F001-00000002 QR","size":1180},"b95578019d851abc402fc09fe32e9d69b6c574c1":{"sha256":"6feb85fdded7532762689781594f58f676ba72a1245740e5d64f04d89a4ff5b7","label":"B001-00000002 XML","size":10542},"9aa4ddab0bd828094f4328b2798e1e7000102f61":{"sha256":"ee3dfae38a2826f427ff323a2717637c921a164f1a4909fb69ea9dd5ab1753f8","label":"B001-00000002 QR","size":994},"5a254d5db54c8b552b7b08b2db25896a393ed01d":{"sha256":"76ae06c2dc4f4d9b9d8214764af4aafc5922ee9a2a070dc8ce32a6c1f8e39c17","label":"FC01-00000001 XML","size":9201},"15ea5b37d5e6ee1f5970cfdbf726ee1b50a51bf5":{"sha256":"a046a9d3971d08ece348eabd96ff25ac8abceac158fa6d1d4f379bf7d24f592d","label":"FC01-00000001 QR","size":1167},"2d73f1c5b848a55d4b66e1ee79945fb1cf9fddb1":{"sha256":"223327f3df4a0763e3aa4ff540142e6aab3bebae02987a2c1d8e60ce54cab1ba","label":"BC01-00000001 XML","size":9219},"faf751b6e2ef5739c00eaa2a6d330a229452d63f":{"sha256":"d93a9a8c5733c3e762c4b4b21ec84040995bb779d180743d5f042b6a652918b6","label":"BC01-00000001 QR","size":980},"0409a22fb9023403406760c34c603a6daecd1a3c":{"sha256":"0953254665bd92a761da5d1deedc273fb1061bca593e8e948635791f4d49181b","label":"FD01-00000001 XML","size":9029},"a33f5d4c1a9e1d665110f5372ba80eaef8ac14ad":{"sha256":"fde88c30caa311838dc9856124cf87f10aa9e1928e2e272a3b96004c7c633215","label":"FD01-00000001 QR","size":1161},"5a189e13d656cc7aa6fde00811becd841d4bd054":{"sha256":"125008597b1cb740e0346321f16a37501e4f5b94ebcda4978614952e7e7f1554","label":"BD01-00000001 XML","size":9019},"baa2a6d7977120ed8e4c76fa67c838c4553d884b":{"sha256":"a16244605c422d13661ecdda7717c32b867867bcb87c8c4cb17b2deedc61b273","label":"BD01-00000001 QR","size":997}}''')
with zipfile.ZipFile(archive) as z:
    names=z.namelist()
    assert len(names)==len(set(names)), 'Duplicate ZIP entries'
    assert 'dump.sql' in names and z.getinfo('dump.sql').file_size>0, 'Missing SQL dump'
    assert 'manifest.json' in names, 'Missing manifest'
    manifest=json.loads(z.read('manifest.json'))
    assert manifest.get('db_name')=='odoo_parcial4_final', 'Wrong database'
    assert z.testzip() is None, 'ZIP CRC failed'
    results=[]
    for checksum, info in expected.items():
        name='filestore/'+checksum[:2]+'/'+checksum
        assert name in names, 'Missing file: '+info['label']
        data=z.read(name)
        assert hashlib.sha1(data).hexdigest()==checksum and hashlib.sha256(data).hexdigest()==info['sha256'] and len(data)==info['size'], 'Different file: '+info['label']
        results.append(info['label'])
    print('ZIP_VERIFIED=16')
    print('FILESTORE_FILES='+str(sum(n.startswith('filestore/') and not n.endswith('/') for n in names)))
    print('SQL_BYTES='+str(z.getinfo('dump.sql').file_size))
with open(archive,'rb') as f:
    digest=hashlib.sha256()
    for block in iter(lambda:f.read(1024*1024),b''):
        digest.update(block)
print('ZIP_SHA256='+digest.hexdigest())
'@
$result = @($verify | docker compose exec -T odoo python - $tmp)
if ($LASTEXITCODE -ne 0) { throw "Fallo verificacion ZIP. Copia temporal conservada: $tmp" }
$shaLine = @($result | Where-Object { $_ -like 'ZIP_SHA256=*' })
if ($shaLine.Count -ne 1 -or 'ZIP_VERIFIED=16' -notin $result) { throw 'No se recibio verificacion completa del respaldo.' }
$expectedHash = $shaLine[0].Substring('ZIP_SHA256='.Length)
docker compose cp "odoo:$tmp" $localZip
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $localZip -PathType Leaf)) { throw "Fallo copia a Windows. Respaldo temporal conservado: $tmp" }
$localHash = (Get-FileHash -LiteralPath $localZip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($localHash -cne $expectedHash) { throw "La copia no coincide. Respaldo temporal conservado: $tmp" }
# Only remove temporary copies generated by this execution, after verified ZIP on Windows.
# No destructive operation against PostgreSQL or the live filestore.
docker compose exec -T db rm -f -- $dbSql
if ($LASTEXITCODE -ne 0) { Write-Warning 'SQL temporal en db conservado.' }
docker compose exec -T db rmdir -- $dbDir
if ($LASTEXITCODE -ne 0) { Write-Warning 'Directorio temporal db conservado.' }
docker compose exec -T odoo rm -f -- $tmp $odooSql
if ($LASTEXITCODE -ne 0) { Write-Warning 'Copias temporales Odoo conservadas.' }
docker compose exec -T odoo rmdir -- $odooDir
if ($LASTEXITCODE -ne 0) { Write-Warning 'Directorio temporal Odoo conservado.' }
try { Remove-Item -LiteralPath $localSql -Force -ErrorAction Stop } catch { Write-Warning "SQL temporal privado conservado en Windows." }
$meta = [PSCustomObject]@{database=$target;archive=(Split-Path -Leaf $localZip);bytes=(Get-Item -LiteralPath $localZip).Length;sha256=$localHash;verified_xml_qr=16;audited_source_files=30;zip_integrity='OK';backup_method='pg_dump_db_container_plus_odoo_filestore';sql_sha256=$sqlHash;verified_filestore_references=@($dbInfo.filestore_paths).Count;restoration_tested=$false;classification='PRIVADO_NO_SUBIR'}
$meta | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $private '15A_Resumen_Respaldo.json') -Encoding UTF8
Write-Host ($result -join "`n")
Write-Host 'RESPALDO15A_OK' -ForegroundColor Green
Write-Host "Respaldo privado: $private"
Write-Host 'No suba ni adjunte el ZIP de base, fuentes propietarias, .env ni Compose privado.'
Write-Host 'ZIP de estructura Odoo creado por separado; no se ha probado una restauracion.'
Write-Host 'Envie solo la captura de esta consola o el resumen JSON 15A, nunca el ZIP.'
