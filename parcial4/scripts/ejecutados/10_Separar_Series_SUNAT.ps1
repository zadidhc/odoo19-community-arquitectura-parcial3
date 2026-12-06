# PASO 10: series separadas SUNAT, exclusivamente en base final Beta.
# Preserva el asiento 5, su numeracion historica y conciliacion.
# No genera XML, no publica comprobantes, no envia, no actualiza modulos.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$relative = 'models/account_move.py'
$local = Join-Path (Get-Location).Path 'custom_addons\pe_edi_sunat\models\account_move.py'
$backupDir = Join-Path (Get-Location).Path 'migracion_selectiva'
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
function Query-Db([string]$sql) {
    $r = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d $target -c $sql
    if ($LASTEXITCODE -ne 0) { throw 'Fallo consulta de verificacion.' }
    return (($r | Out-String).Trim())
}
function Assert-Mounted {
    $container = docker compose exec -T odoo sha256sum "/mnt/custom_addons/pe_edi_sunat/$relative"
    if ($LASTEXITCODE -ne 0 -or ($container -split '\s+')[0] -ne (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant()) {
        throw 'El codigo Windows no coincide con el codigo montado.'
    }
}
Write-Host '=== COMPROBACION PREVIA ==='
if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) { throw 'No se encontro migracion_selectiva.' }
if ((Query-Db "SELECT state FROM ir_module_module WHERE name='pe_edi_sunat';") -ne 'installed') { throw 'Addon no instalado en base final.' }
if ((Query-Db "SELECT count(*) FROM account_move m JOIN res_company c ON c.id=m.company_id WHERE m.id IN (1,2,3,4,5) AND m.state='posted' AND c.l10n_pe_edi_environment='beta';") -ne '5') { throw 'No se confirmaron los cinco comprobantes Beta.' }
Assert-Mounted
$cfg = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($cfg.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro --db_password en Compose.' }
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$backup = Join-Path $backupDir "10_antes_models_account_move_${stamp}.py.bak"
Copy-Item -LiteralPath $local -Destination $backup
Write-Host "Respaldo: $backup"
$settingsSql = "SELECT json_build_object('diarios',(SELECT json_agg(json_build_object('id',j.id,'refund_sequence',j.refund_sequence,'debit_sequence',to_jsonb(j)->>'debit_sequence') ORDER BY j.id) FROM account_journal j WHERE j.id IN (1,8)), 'parametros',(SELECT json_agg(json_build_object('key',key,'value',value) ORDER BY key) FROM ir_config_parameter WHERE key IN ('pe_edi_sunat.sequence_series.1','pe_edi_sunat.sequence_series.8')));"
$priorSettings = Query-Db $settingsSql
$settingsBackup = Join-Path $backupDir "10_antes_configuracion_${stamp}.json"
[IO.File]::WriteAllText($settingsBackup, $priorSettings, (New-Object System.Text.UTF8Encoding($false)))
Write-Host "Respaldo configuracion: $settingsBackup"
$patch = @'
from pathlib import Path
import ast
import hashlib
import base64
import json
import sys

base = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('/mnt/custom_addons/pe_edi_sunat')
path = base / 'models/account_move.py'
raw = path.read_bytes()
source = raw.decode('utf-8')
nl = '\r\n' if '\r\n' in source else '\n'
marker = '# 10: dedicated SUNAT series per document type'
if '# 09: UTF-8 BOM for Beta XML readers.' not in source:
    raise RuntimeError('Se requiere el paso 09 instalado.')

def methods(s):
    cls = next(n for n in ast.parse(s).body if isinstance(n, ast.ClassDef) and n.name == 'AccountMove')
    return {n.name: n for n in cls.body if isinstance(n, ast.FunctionDef)}

new_methods = r'''
    # 10: dedicated SUNAT series per document type
    def _l10n_pe_edi_configured_series(self, preserve_existing=False):
        """Use database-local series configuration; other databases keep legacy behavior."""
        self.ensure_one()
        import json
        import re
        journal = self.journal_id
        code = self.l10n_latam_document_type_id.code
        if not (journal and journal.type == 'sale'
                and journal.l10n_latam_use_documents
                and self.company_id.account_fiscal_country_id.code == 'PE'
                and self.move_type in ('out_invoice', 'out_refund')
                and code in PE_DOC_CODES):
            return False
        raw = self.env['ir.config_parameter'].sudo().get_param(
            'pe_edi_sunat.sequence_series.%s' % journal.id)
        if not raw:
            return False
        try:
            mapping = json.loads(raw)
            family = journal.l10n_pe_edi_series
            main_code = {'F': '01', 'B': '03'}[family[0]]
            if set(mapping) != {main_code, '07', '08'} or mapping[main_code] != family:
                raise ValueError('mapping must match the journal base series')
            if len(set(mapping.values())) != 3 or any(
                not isinstance(x, str) or not re.fullmatch(family[0] + '[A-Z0-9]{3}', x)
                for x in mapping.values()
            ):
                raise ValueError('expected three distinct four-character series')
            series = mapping[code]
        except (ValueError, TypeError, KeyError, IndexError):
            raise UserError(self.env._(
                'La configuracion de series SUNAT del diario no coincide con el tipo de comprobante.'))
        # Do not change the chain of a previously numbered historic entry.
        if preserve_existing and self.posted_before and self.name and re.fullmatch(
                family[0] + r'[A-Z0-9]{3}-[0-9]{1,8}', self.name):
            return self.name.split('-', 1)[0]
        if code in ('07', '08'):
            origin = self.reversed_entry_id if code == '07' else self.debit_origin_id
            if origin and origin.l10n_latam_document_type_id.code in ('01', '03'):
                expected = 'F' if origin.l10n_latam_document_type_id.code == '01' else 'B'
                if expected != series[0]:
                    raise UserError(self.env._(
                        'La serie de la nota debe corresponder a factura (F) o boleta (B) de origen.'))
        return series

    def _get_last_sequence_domain(self, relaxed=False):
        # Keep Odoo's native sequence allocation and locking; choose the exact
        # chain by journal and configured prefix, with no annual reset.
        series = self._l10n_pe_edi_configured_series(preserve_existing=True)
        if not series:
            return super()._get_last_sequence_domain(relaxed=relaxed)
        if not self.date:
            return "WHERE FALSE", {}
        return (
            "WHERE journal_id = %(journal_id)s AND name != '/' "
            "AND sequence_prefix = %(pe_prefix)s AND name ~ %(pe_name_pattern)s",
            {'journal_id': self.journal_id.id, 'pe_prefix': series + '-',
             'pe_name_pattern': '^' + series + '-[0-9]{1,8}$'}
        )

'''
old = methods(source)
if marker not in source:
    if '_get_last_sequence_domain' in old or '_l10n_pe_edi_configured_series' in old:
        raise RuntimeError('Ya existe una personalizacion de secuencias; revisar.')
    n = old['_get_starting_sequence']
    old_start = ''.join(source.splitlines(keepends=True)[n.lineno-1:n.end_lineno])
    if 'return "%s-00000000" % self.journal_id.l10n_pe_edi_series' not in old_start:
        raise RuntimeError('No se reconoce el metodo original de Luis.')
    header = '    def _get_starting_sequence(self):' + nl
    if source.count(header) != 1:
        raise RuntimeError('Ancla inesperada.')
    injected = new_methods.lstrip('\n').replace('\n', nl) + header + (
        '        series = self._l10n_pe_edi_configured_series()' + nl +
        '        if series:' + nl +
        '            return "%s-00000000" % series' + nl)
    candidate = source.replace(header, injected, 1)
else:
    candidate = source
new = methods(candidate)
expected_new = {'_get_last_sequence_domain', '_l10n_pe_edi_configured_series'}
assert expected_new <= set(new)
assert all(ast.dump(old[k], include_attributes=False) == ast.dump(new[k], include_attributes=False)
           for k in old if k != '_get_starting_sequence')
if marker not in source:
    assert set(new) - set(old) == expected_new
    # Verify the original method is preserved after the three new statements.
    assert all(ast.dump(a, include_attributes=False) == ast.dump(b, include_attributes=False)
               for a, b in zip(old['_get_starting_sequence'].body, new['_get_starting_sequence'].body[2:]))
compile(candidate, str(path), 'exec')
data = candidate.encode('utf-8')
print('PATCH10_RESULT=' + json.dumps({'before_sha256':hashlib.sha256(raw).hexdigest(),
       'after_sha256':hashlib.sha256(data).hexdigest(),'data':base64.b64encode(data).decode('ascii')}))
'@
$configure = @'
import json
from datetime import date

assert env.cr.dbname == 'odoo_parcial4_final', 'Base distinta de final'
J = env['account.journal'].sudo()
M = env['account.move'].sudo()
P = env['ir.config_parameter'].sudo()
D = env['l10n_latam.document.type'].sudo()

def snapshot():
    env.flush_all()
    result = []
    for table in ('account_move', 'account_move_line', 'account_partial_reconcile',
                  'account_full_reconcile', 'ir_attachment'):
        # The table names come exclusively from this fixed tuple.
        env.cr.execute("SELECT md5(COALESCE(string_agg(to_jsonb(t)::text, '' ORDER BY t.id), '')) FROM " + table + " t")
        result.append(env.cr.fetchone()[0])
    return result

def run():
    expected = {1: ('F001-00000001', '01', 1), 2: ('B001-00000001', '03', 8),
                3: ('F001-00000002', '01', 1), 4: ('B001-00000002', '03', 8),
                5: ('F001-00000003', '07', 1)}
    for ident, values in expected.items():
        rec = M.browse(ident).exists()
        assert rec and rec.state == 'posted', 'Comprobante de prueba no reconocido'
        assert (rec.name, rec.l10n_latam_document_type_id.code, rec.journal_id.id) == values
        assert rec.company_id.l10n_pe_edi_environment == 'beta', 'No es Beta'
    assert M.search_count([('journal_id', 'in', [1, 8])]) == 5, 'Hay otros comprobantes; revisar antes de aplicar'
    assert M.browse(5).reversed_entry_id.id == 3
    assert (round(M.browse(3).amount_residual, 2), round(M.browse(5).amount_residual, 2)) == (29.50, 0.00)
    assert 'refund_sequence' in J._fields and 'debit_sequence' in J._fields
    before = snapshot()
    configuration = {1: {'01': 'F001', '07': 'FC01', '08': 'FD01'},
                     8: {'03': 'B001', '07': 'BC01', '08': 'BD01'}}
    prior = {}
    for ident, mapping in configuration.items():
        journal = J.browse(ident)
        root_code = '01' if ident == 1 else '03'
        assert journal.type == 'sale' and journal.l10n_latam_use_documents
        assert journal.l10n_pe_edi_series == mapping[root_code]
        assert journal.company_id == M.browse(1 if ident == 1 else 2).company_id
        assert not journal.is_self_billing
        assert not journal.sequence_override_regex
        key = 'pe_edi_sunat.sequence_series.%s' % ident
        old = P.get_param(key)
        assert not old or json.loads(old) == mapping, 'Ya hay configuracion de series distinta'
        prior[str(ident)] = {'mapping':old or False, 'refund_sequence':journal.refund_sequence,
                             'debit_sequence':journal.debit_sequence}
        P.set_param(key, json.dumps(mapping, sort_keys=True))
        journal.write({'refund_sequence': True, 'debit_sequence': True})
    env.flush_all()
    for ident in configuration:
        journal = J.browse(ident)
        assert journal.refund_sequence and journal.debit_sequence

    # Probe the installed Odoo sequence engine with virtual records only.
    for ident, mapping in configuration.items():
        journal = J.browse(ident)
        original = M.browse(3 if ident == 1 else 4)
        for code, series in mapping.items():
            doc = original.l10n_latam_document_type_id if code in ('01','03') else D.search([
                ('code', '=', code), ('country_id.code', '=', 'PE')], limit=1)
            assert doc, 'Tipo de documento no encontrado: ' + code
            vals = {'company_id':journal.company_id.id, 'journal_id':journal.id,
                    'l10n_latam_document_type_id':doc.id,
                    'move_type':'out_refund' if code == '07' else 'out_invoice',
                    'partner_id':original.partner_id.id, 'date':date(2026,12,6),
                    'invoice_date':date(2026,12,6), 'state':'draft', 'posted_before':False, 'name':'/'}
            if code == '07':
                vals['reversed_entry_id'] = original.id
            if code == '08':
                vals['debit_origin_id'] = original.id
            probe = M.with_company(journal.company_id).new(vals)
            assert probe._l10n_pe_edi_configured_series() == series
            assert probe._get_starting_sequence() == series + '-00000000'
            expected_last = {'F001':'F001-00000003', 'B001':'B001-00000002'}.get(series)
            last = probe._get_last_sequence()
            assert (last or False) == (expected_last or False), (series, last, expected_last)
            assert (probe._get_last_sequence(relaxed=True) or False) == (last or False)
            fmt, values = probe._get_next_sequence_format()
            # Format the next number using the same native template. Do not
            # call _set_next_sequence: it writes and reserves numbers.
            n = int(last.split('-')[1]) + 1 if last else 1
            values = dict(values, seq=n)
            next_name = fmt.format(**values)
            assert next_name == '%s-%08d' % (series, n), (series, next_name)
            print('SERIE %s / TIPO %s / SIGUIENTE %s' % (series, code, next_name))
    assert M.browse(5)._l10n_pe_edi_configured_series(preserve_existing=True) == 'F001'
    assert snapshot() == before, 'Se detectaron cambios en comprobantes, lineas, conciliaciones o adjuntos'
    print('CONFIG10_ANTES=' + json.dumps(prior, sort_keys=True))
    env.cr.commit()
    print('CONFIG10_OK')

try:
    run()
except Exception:
    env.cr.rollback()
    raise
'@
$written = $false
$committed = $false
try {
    Write-Host '=== VALIDACION DEL PARCHE EN DOCKER (SOLO LECTURA) ==='
    $response = @($patch | docker compose exec -T odoo python -)
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la validacion de codigo.' }
    $result = @($response | Where-Object { $_.StartsWith('PATCH10_RESULT=') })
    if ($result.Count -ne 1) { throw 'Resultado de parche no reconocido.' }
    $entry = $result[0].Substring('PATCH10_RESULT='.Length) | ConvertFrom-Json
    $currentSha = (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($currentSha -cne $entry.before_sha256 -or (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash.ToLowerInvariant() -cne $currentSha) { throw 'El codigo cambio desde el respaldo.' }
    $bytes = [Convert]::FromBase64String([string]$entry.data)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $candidateSha = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
    if ($candidateSha -cne $entry.after_sha256) { throw 'Integridad incorrecta.' }
    Write-Host 'Sintaxis y preservacion de funciones XML, firma, transporte: OK'
    if ($currentSha -cne $candidateSha) {
        $written = $true
        [IO.File]::WriteAllBytes($local, $bytes)
        Assert-Mounted
        Write-Host "Actualizado: $relative"
    } else { Write-Host 'Codigo ya instalado.' }

    Write-Host '=== CONFIGURACION Y AUTOPRUEBA DE ODOO (SOLO BASE FINAL) ==='
    $payload = "exec(__import__('base64').b64decode('" + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($configure)) + "'))"
    $out = @($payload | docker compose exec -T odoo python odoo-bin shell -d $target --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http)
    $shellExit = $LASTEXITCODE
    $out | ForEach-Object { Write-Host $_ }
    $committed = (@($out | Where-Object { $_.Trim() -eq 'CONFIG10_OK' }).Count -eq 1)
    if ($shellExit -ne 0 -or -not $committed) { throw 'No se confirmo la configuracion y la autoprueba.' }
    Write-Host '=== REINICIO PARA RECARGAR PYTHON ==='
    docker compose restart odoo
    if ($LASTEXITCODE -ne 0) { throw 'Fallo el reinicio de Odoo.' }
    Assert-Mounted
    if ((Query-Db "SELECT count(*) FROM account_journal WHERE id IN (1,8) AND refund_sequence AND debit_sequence;") -ne '2') { throw 'Verificacion de secuencias del diario fallo.' }
    if ((Query-Db "SELECT count(*) FROM ir_config_parameter WHERE key IN ('pe_edi_sunat.sequence_series.1','pe_edi_sunat.sequence_series.8');") -ne '2') { throw 'Faltan configuraciones de series.' }
} catch {
    # If the DB has not changed, restoring the file is safe. In the event of
    # an ambiguous/committed configuration never restore half the installation.
    $canRestore = $false
    try { $canRestore = ((Query-Db $settingsSql) -eq $priorSettings) } catch { }
    if ($written -and $canRestore -and -not $committed) {
        Copy-Item -LiteralPath $backup -Destination $local -Force
        Write-Warning 'Codigo restaurado. La autoprueba no confirmo cambios de configuracion.'
        docker compose restart odoo
    } elseif ($written -or $committed) {
        Write-Warning 'Configuracion posiblemente confirmada. No emitir nuevos comprobantes hasta revisar la salida.'
    }
    throw
}
Write-Host '=== PASO 10: SEIS SERIES SUNAT CONFIGURADAS ===' -ForegroundColor Green
Write-Host 'Facturas F001 / Boletas B001 / NC FC01 BC01 / ND FD01 BD01'
Write-Host 'F001-00000003 (nota anterior) conservada; siguiente factura F001-00000004.'
Write-Host 'Comprobantes, lineas, conciliaciones, XML, CDR y adjuntos anteriores sin cambios.'
Write-Host 'No se genero, publico ni envio ningun comprobante durante la instalacion.'
Write-Host 'Recargue Odoo con Ctrl+F5. No cree otra nota sobre la misma devolucion.'
