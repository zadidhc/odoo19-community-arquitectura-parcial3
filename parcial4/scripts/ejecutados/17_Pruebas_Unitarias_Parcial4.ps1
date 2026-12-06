# Pruebas unitarias reales del addon montado. Compatible con Windows PowerShell 5.1.
# No modifica Odoo, fuentes, base, comprobantes, conciliaciones ni certificados.
[CmdletBinding()]
param([string]$ProjectRoot = 'C:\PROYECTOS\ODOO_PARCIAL3')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not (Test-Path -LiteralPath $ProjectRoot -PathType Container)) {
    throw "No existe el proyecto: $ProjectRoot"
}
$stamp = (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '_' + ([guid]::NewGuid().ToString('N').Substring(0,8))
$localTemp = Join-Path ([IO.Path]::GetTempPath()) "parcial4_unit_$stamp"
$remote = "/tmp/parcial4_unit_$stamp"
$reportDir = Join-Path $ProjectRoot 'migracion_selectiva'
$reportPath = Join-Path $reportDir "17_Pruebas_Unitarias_$stamp.json"
$localTest = Join-Path $localTemp 'test_pe_edi_sunat.py'
$remoteCreated = $false
$pythonCode = @'
# -*- coding: utf-8 -*-
"""Pruebas unitarias externas del addon instalado (sin ORM ni base de datos).
No distribuye el addon. Carga los helpers y aísla dos métodos de su fuente real.
Los datos y certificados son sintéticos; no hay tráfico de red.
"""
import argparse
import ast
import base64
import codecs
import datetime as dt
import hashlib
import importlib.util
import io
import json
import pathlib
import re
import sys
import time
import types
import unittest
import zipfile

from lxml import etree

ADDON = None
FILES = (
    'tools/zip_helper.py', 'tools/numbers_to_words.py', 'tools/cdr_parser.py',
    'tools/qr_helper.py', 'tools/xml_signer.py', 'models/account_move.py',
)
CBC = 'urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2'
CAC = 'urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2'
EXT = 'urn:oasis:names:specification:ubl:schema:xsd:CommonExtensionComponents-2'
DS = 'http://www.w3.org/2000/09/xmldsig#'


def load_helper(name):
    # No se importa __init__.py del addon ni se inicia Odoo.
    spec = importlib.util.spec_from_file_location('_p4_unit_' + name, ADDON / 'tools' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def digest_sources():
    return {name: hashlib.sha256((ADDON / name).read_bytes()).hexdigest() for name in FILES}


class ZipTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.helper = load_helper('zip_helper')

    def test_names_six_series(self):
        for code, series in [('01', 'F001'), ('03', 'B001'), ('07', 'FC01'),
                             ('07', 'BC01'), ('08', 'FD01'), ('08', 'BD01')]:
            with self.subTest(series=series):
                self.assertEqual(self.helper.sunat_file_name('20000000000', code, series, '00000001'),
                                 f'20000000000-{code}-{series}-00000001.xml')

    def test_zip_extension(self):
        self.assertEqual(self.helper.sunat_file_name('20000000000', '01', 'F001', '00000001', 'zip'),
                         '20000000000-01-F001-00000001.zip')

    def test_zip_preserves_exact_bytes(self):
        data = codecs.BOM_UTF8 + '<Note>Lámpara</Note>'.encode()
        result = self.helper.zip_single_file('documento.xml', data)
        with zipfile.ZipFile(io.BytesIO(result)) as z:
            self.assertEqual(z.namelist(), ['documento.xml'])
            self.assertEqual(z.read('documento.xml'), data)
            self.assertEqual(z.getinfo('documento.xml').compress_type, zipfile.ZIP_DEFLATED)
            self.assertIsNone(z.testzip())


class AmountTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.helper = load_helper('numbers_to_words')

    def test_sale_amount(self):
        self.assertEqual(self.helper.amount_to_words(53.10), 'SON CINCUENTA Y TRES CON 10/100 SOLES')

    def test_credit_amount(self):
        self.assertEqual(self.helper.amount_to_words(23.60), 'SON VEINTITRES CON 60/100 SOLES')

    def test_remaining_balance(self):
        self.assertEqual(self.helper.amount_to_words(29.50), 'SON VEINTINUEVE CON 50/100 SOLES')

    def test_debit_amounts(self):
        self.assertEqual(self.helper.amount_to_words(5.90), 'SON CINCO CON 90/100 SOLES')
        self.assertEqual(self.helper.amount_to_words(3.54), 'SON TRES CON 54/100 SOLES')

    def test_zero(self):
        self.assertEqual(self.helper.amount_to_words(0), 'SON CERO CON 00/100 SOLES')

    def test_hundred_and_thousand(self):
        self.assertEqual(self.helper.amount_to_words(100), 'SON CIEN CON 00/100 SOLES')
        self.assertEqual(self.helper.amount_to_words(1000), 'SON MIL CON 00/100 SOLES')

    def test_million(self):
        self.assertEqual(self.helper.amount_to_words(1000000), 'SON UN MILLON CON 00/100 SOLES')

    def test_rounding_to_cents(self):
        self.assertEqual(self.helper.amount_to_words(12.346), 'SON DOCE CON 35/100 SOLES')

    def test_other_currencies(self):
        self.assertEqual(self.helper.amount_to_words(10, 'USD'), 'SON DIEZ CON 00/100 DOLARES AMERICANOS')
        self.assertEqual(self.helper.amount_to_words(10, 'EUR'), 'SON DIEZ CON 00/100 EUROS')


class CdrTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.helper = load_helper('cdr_parser')

    def package(self, content, name='R-demo.xml'):
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, 'w') as z:
            z.writestr(name, content)
        return buf.getvalue()

    def response(self, code, notes=()):
        root = etree.Element('{urn:oasis:names:specification:ubl:schema:xsd:ApplicationResponse-2}ApplicationResponse',
                             nsmap={'cbc': CBC, 'cac': CAC})
        for note in notes:
            etree.SubElement(root, '{%s}Note' % CBC).text = note
        response = etree.SubElement(etree.SubElement(root, '{%s}DocumentResponse' % CAC), '{%s}Response' % CAC)
        if code is not None:
            etree.SubElement(response, '{%s}ResponseCode' % CBC).text = code
        etree.SubElement(response, '{%s}Description' % CBC).text = 'Resultado sintético'
        return self.helper.parse_cdr_zip(self.package(etree.tostring(root)))

    def test_accepted_zero(self):
        result = self.response('0')
        self.assertTrue(result['accepted'])
        self.assertEqual(result['code'], '0')
        self.assertEqual(result['description'], 'Resultado sintético')
        self.assertEqual(result['xml_name'], 'R-demo.xml')

    def test_observation_range_in_this_addon(self):
        for code in ['4000', '4999']:
            with self.subTest(code=code):
                self.assertTrue(self.response(code)['accepted'])

    def test_rejected_boundary(self):
        for code in ['3999', '5000', '1010']:
            with self.subTest(code=code):
                self.assertFalse(self.response(code)['accepted'])

    def test_observations_are_retained(self):
        self.assertEqual(self.response('4001', ('Observación A', 'Observación B'))['notes'],
                         ['Observación A', 'Observación B'])

    def test_non_numeric_or_missing_code(self):
        for code in ['ABC', None]:
            with self.subTest(code=code):
                self.assertFalse(self.response(code)['accepted'])

    def test_no_response(self):
        self.assertFalse(self.helper.parse_cdr_zip(b'')['accepted'])

    def test_invalid_zip(self):
        result = self.helper.parse_cdr_zip(b'not a zip')
        self.assertFalse(result['accepted'])
        self.assertIsNone(result['xml_name'])

    def test_zip_without_xml(self):
        result = self.helper.parse_cdr_zip(self.package(b'x', 'readme.txt'))
        self.assertFalse(result['accepted'])
        self.assertIsNone(result['xml_name'])

    def test_malformed_xml(self):
        result = self.helper.parse_cdr_zip(self.package(b'<bad'))
        self.assertFalse(result['accepted'])
        self.assertEqual(result['xml_name'], 'R-demo.xml')


class QrTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.helper = load_helper('qr_helper')

    def test_qr_exact_fields(self):
        actual = self.helper.build_qr_data('20000000000', '01', 'F001', '00000001',
                                           8.1, 53.1, dt.date(2026, 12, 6), '6', '20000000028', 'HASH-DEMO')
        self.assertEqual(actual, '20000000000|01|F001|00000001|8.10|53.10|2026-12-06|6|20000000028|HASH-DEMO')
        self.assertEqual(len(actual.split('|')), 10)

    def test_qr_empty_optional_fields(self):
        actual = self.helper.build_qr_data('20000000000', '03', 'B001', '1',
                                           None, 0, '2026-12-06', None, None, None)
        self.assertEqual(actual, '20000000000|03|B001|1|0.00|0.00|2026-12-06|||')

    def test_qr_png_is_decodable_image(self):
        from PIL import Image
        raw = base64.b64decode(self.helper.build_qr_png_base64('UNIT-TEST|123'), validate=True)
        self.assertTrue(raw.startswith(b'\x89PNG\r\n\x1a\n'))
        with Image.open(io.BytesIO(raw)) as image:
            self.assertEqual(image.format, 'PNG')
            self.assertGreater(image.width, 0)
            self.assertEqual(image.width, image.height)
            image.verify()


class SignatureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes
        from cryptography.hazmat.primitives.asymmetric import rsa
        from cryptography.x509.oid import NameOID
        cls.helper = load_helper('xml_signer')
        cls.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, 'UNIT TEST ONLY')])
        def cert(serial):
            now = dt.datetime.now(dt.timezone.utc)
            return (x509.CertificateBuilder().subject_name(name).issuer_name(name)
                    .public_key(cls.key.public_key()).serial_number(serial)
                    .not_valid_before(now - dt.timedelta(days=1))
                    .not_valid_after(now + dt.timedelta(days=1)).sign(cls.key, hashes.SHA256()))
        cls.certificate = cert(1)
        cls.other_certificate = cert(2)

    def make_root(self):
        root = etree.Element('{urn:oasis:names:specification:ubl:schema:xsd:Invoice-2}Invoice',
                             nsmap={None: 'urn:oasis:names:specification:ubl:schema:xsd:Invoice-2',
                                    'ext': EXT, 'cbc': CBC})
        e = root
        for tag in ['UBLExtensions', 'UBLExtension', 'ExtensionContent']:
            e = etree.SubElement(e, '{%s}%s' % (EXT, tag))
        etree.SubElement(root, '{%s}ID' % CBC).text = 'F001-00000001'
        etree.SubElement(root, '{%s}Note' % CBC).text = 'Lámpara y devolución'
        return root

    def sign(self):
        return self.helper.sign_ubl_document_formatted(self.make_root(), self.key, self.certificate)

    def test_signature_roundtrip(self):
        data = self.sign()
        self.assertTrue(self.helper.verify_formatted_signature(data, self.certificate))
        root = etree.fromstring(data)
        self.assertEqual(len(root.findall('.//{%s}Signature' % DS)), 1)
        self.assertEqual(len(base64.b64decode(self.helper.get_signature_digest(root))), 32)

    def test_preserves_bom_and_unicode(self):
        data = self.sign()
        self.assertTrue(data.startswith(codecs.BOM_UTF8 + b'<?xml'))
        self.assertEqual(etree.fromstring(data).findtext('{%s}Note' % CBC), 'Lámpara y devolución')

    def test_tampered_document_rejected(self):
        data = self.sign().replace(b'F001-00000001', b'F001-00000002')
        with self.assertRaises(ValueError):
            self.helper.verify_formatted_signature(data, self.certificate)

    def test_tampered_signature_rejected(self):
        from cryptography.exceptions import InvalidSignature
        data = self.sign()
        def alter(match):
            first = b'B' if match.group(2)[:1] == b'A' else b'A'
            return match.group(1) + first + match.group(2)[1:] + match.group(3)
        data, count = re.subn(rb'(<ds:SignatureValue>)([^<]+)(</ds:SignatureValue>)', alter, data)
        self.assertEqual(count, 1)
        with self.assertRaises((InvalidSignature, ValueError)):
            self.helper.verify_formatted_signature(data, self.certificate)

    def test_different_certificate_rejected(self):
        with self.assertRaises(ValueError):
            self.helper.verify_formatted_signature(self.sign(), self.other_certificate)

    def test_preexisting_signature_rejected(self):
        root = self.make_root()
        self.helper.sign_ubl_document_formatted(root, self.key, self.certificate)
        with self.assertRaises(ValueError):
            self.helper.sign_ubl_document_formatted(root, self.key, self.certificate)


# Prueba de unidad de métodos de modelo: se ejecuta el cuerpo original montado,
# con un entorno mínimo (dobles), sin inicializar el registro de Odoo.
class TestUserError(Exception):
    pass


def model_class():
    tree = ast.parse((ADDON / 'models/account_move.py').read_text(encoding='utf-8-sig'))
    return next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'AccountMove')


def method(name, namespace=None):
    node = next(n for n in model_class().body if isinstance(n, ast.FunctionDef) and n.name == name)
    node.decorator_list = []
    scope = {'UserError': TestUserError, **(namespace or {})}
    exec(compile(ast.Module(body=[node], type_ignores=[]), str(ADDON / 'models/account_move.py'), 'exec'), scope)
    return scope[name]


def ns(**kwargs):
    return types.SimpleNamespace(**kwargs)


class FakeEnv:
    def __init__(self, raw):
        self.raw = raw

    def __getitem__(self, key):
        if key != 'ir.config_parameter':
            raise AssertionError('Acceso inesperado: ' + key)
        return self

    def sudo(self):
        return self

    def get_param(self, key):
        if key != 'pe_edi_sunat.sequence_series.11':
            raise AssertionError('Configuración inesperada: ' + key)
        return self.raw

    def _(self, message):
        return message


def move_fixture(family='F', code='07'):
    stem = family + '001'
    main = '01' if family == 'F' else '03'
    mapping = {main: stem, '07': family + 'C01', '08': family + 'D01'}
    company = ns(account_fiscal_country_id=ns(code='PE'))
    origin = ns(l10n_latam_document_type_id=ns(code=main), company_id=company, state='posted')
    return ns(ensure_one=lambda: None, journal_id=ns(id=11, type='sale', l10n_latam_use_documents=True,
              l10n_pe_edi_series=stem), l10n_latam_document_type_id=ns(code=code),
              company_id=company, move_type='out_refund' if code == '07' else 'out_invoice',
              env=FakeEnv(json.dumps(mapping)), posted_before=False, name='/',
              reversed_entry_id=origin, debit_origin_id=origin, invoice_date=dt.date(2026, 12, 6),
              date=dt.date(2026, 12, 6))


class SeriesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # El conjunto de tipos es un dato de prueba (no una simulación del algoritmo).
        cls.select = staticmethod(method('_l10n_pe_edi_configured_series', {'PE_DOC_CODES': ('01', '03', '07', '08')}))

    def test_six_series(self):
        for family, code, expected in [('F', '01', 'F001'), ('B', '03', 'B001'), ('F', '07', 'FC01'),
                                       ('B', '07', 'BC01'), ('F', '08', 'FD01'), ('B', '08', 'BD01')]:
            with self.subTest(series=expected):
                self.assertEqual(self.select(move_fixture(family, code)), expected)

    def test_historic_series_preserved(self):
        move = move_fixture()
        move.posted_before = True
        move.name = 'F001-00000003'
        self.assertEqual(self.select(move, preserve_existing=True), 'F001')
        self.assertEqual(self.select(move), 'FC01')

    def test_duplicate_series_rejected(self):
        move = move_fixture()
        move.env.raw = json.dumps({'01': 'F001', '07': 'F001', '08': 'FD01'})
        with self.assertRaises(TestUserError):
            self.select(move)

    def test_malformed_configuration_rejected(self):
        move = move_fixture()
        move.env.raw = '{'
        with self.assertRaises(TestUserError):
            self.select(move)

    def test_wrong_origin_family_rejected(self):
        move = move_fixture()
        move.reversed_entry_id.l10n_latam_document_type_id.code = '03'
        with self.assertRaises(TestUserError):
            self.select(move)

    def test_no_mapping_uses_legacy_fallback(self):
        move = move_fixture()
        move.env.raw = None
        self.assertFalse(self.select(move))

    def test_non_peruvian_company_uses_legacy_fallback(self):
        move = move_fixture()
        move.company_id.account_fiscal_country_id.code = 'US'
        self.assertFalse(self.select(move))


class ReasonTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.check_reason = staticmethod(method('_l10n_pe_edi_check_beta_note_reason'))
        # Las opciones literales se leen de la clase real. Sólo se evalúa la
        # expresión declarativa del filtro de boleta, no el resto del modelo.
        wanted = {'_PE_REASON_NC', '_PE_REASON_NC_BOLETA', '_PE_REASON_ND'}
        scope = {}
        for node in model_class().body:
            if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name):
                name = node.targets[0].id
                if name in wanted:
                    if name == '_PE_REASON_NC_BOLETA':
                        scope[name] = eval(compile(ast.Expression(node.value), '<catalog-filter>', 'eval'),
                                           {'__builtins__': {}}, scope)
                    else:
                        scope[name] = ast.literal_eval(node.value)
        if set(scope) != wanted:
            raise AssertionError('Catálogos del modelo no encontrados')
        cls.catalogs = scope

    def note(self, kind='nc_invoice', reason='07', text='Motivo de prueba'):
        family = 'B' if kind == 'nc_receipt' else 'F'
        move = move_fixture(family, '08' if kind == 'nd' else '07')
        move.l10n_pe_edi_reason_kind = kind
        move.l10n_pe_edi_note_reason_code = reason
        move.l10n_pe_edi_note_reason_text = text
        for k, v in self.catalogs.items():
            setattr(move, k, v)
        return move

    def test_valid_credit_total_and_item(self):
        self.assertIsNone(self.check_reason(self.note(reason='06')))
        self.assertIsNone(self.check_reason(self.note(reason='07')))
        self.assertIsNone(self.check_reason(self.note(kind='nc_receipt', reason='07')))

    def test_valid_debit_increase(self):
        self.assertIsNone(self.check_reason(self.note(kind='nd', reason='02')))

    def test_receipt_catalog_filter(self):
        options = dict(self.catalogs['_PE_REASON_NC_BOLETA'])
        self.assertIn('07', options)
        for code in ['04', '05', '08', '13']:
            self.assertNotIn(code, options)

    def test_empty_reason_rejected(self):
        with self.assertRaises(TestUserError):
            self.check_reason(self.note(reason=False))

    def test_unknown_reason_rejected(self):
        with self.assertRaises(TestUserError):
            self.check_reason(self.note(reason='99'))

    def test_whitespace_sustento_rejected(self):
        with self.assertRaises(TestUserError):
            self.check_reason(self.note(text='  '))

    def test_special_flows_rejected(self):
        for kind, reason in [('nc_invoice', '11'), ('nc_invoice', '12'), ('nc_invoice', '13'), ('nd', '03')]:
            with self.subTest(kind=kind, reason=reason):
                with self.assertRaises(TestUserError):
                    self.check_reason(self.note(kind=kind, reason=reason))

    def test_wrong_origin_rejected(self):
        move = self.note()
        move.reversed_entry_id.l10n_latam_document_type_id.code = '03'
        with self.assertRaises(TestUserError):
            self.check_reason(move)

    def test_unposted_origin_rejected(self):
        move = self.note()
        move.reversed_entry_id.state = 'draft'
        with self.assertRaises(TestUserError):
            self.check_reason(move)

    def test_other_company_rejected(self):
        move = self.note()
        move.reversed_entry_id.company_id = ns(id=999)
        with self.assertRaises(TestUserError):
            self.check_reason(move)

    def test_debit_2027_requires_catalog_review(self):
        move = self.note(kind='nd', reason='02')
        move.invoice_date = dt.date(2027, 1, 1)
        with self.assertRaises(TestUserError):
            self.check_reason(move)


class ReportResult(unittest.TextTestResult):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.events = []

    def addSuccess(self, test):
        super().addSuccess(test)
        self.events.append({'test': test.id(), 'status': 'OK'})

    def addFailure(self, test, err):
        super().addFailure(test, err)
        self.events.append({'test': test.id(), 'status': 'FAIL'})

    def addError(self, test, err):
        super().addError(test, err)
        self.events.append({'test': test.id(), 'status': 'ERROR'})

    def addSkip(self, test, reason):
        super().addSkip(test, reason)
        self.events.append({'test': test.id(), 'status': 'SKIP'})


def main():
    global ADDON
    parser = argparse.ArgumentParser()
    parser.add_argument('--addon-path', required=True)
    parser.add_argument('--report', required=True)
    parser.add_argument('--group', choices=['all', 'helpers'], default='all')
    args = parser.parse_args()
    ADDON = pathlib.Path(args.addon_path)
    before = digest_sources()
    classes = (ZipTests, AmountTests, CdrTests, QrTests, SignatureTests, SeriesTests, ReasonTests)
    if args.group == 'helpers':
        classes = classes[:3]
    suite = unittest.TestSuite(unittest.defaultTestLoader.loadTestsFromTestCase(c) for c in classes)
    expected = suite.countTestCases()
    started = time.monotonic()
    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2, resultclass=ReportResult).run(suite)
    after = digest_sources()
    success = (result.wasSuccessful() and not result.skipped and not result.expectedFailures
               and result.testsRun == expected and before == after)
    report = {
        'suite': '17 - Pruebas unitarias del addon instalado', 'group': args.group,
        'utc': dt.datetime.now(dt.timezone.utc).isoformat(),
        'expected': expected, 'executed': result.testsRun,
        'passed': sum(e['status'] == 'OK' for e in result.events),
        'failures': len(result.failures), 'errors': len(result.errors), 'skipped': len(result.skipped),
        'seconds': round(time.monotonic() - started, 3),
        'success': success, 'source_unchanged': before == after,
        'source_sha256': before, 'tests': result.events,
        'scope': 'Python unittest; helpers reales y métodos aislados con dobles; sin ORM, DB, red ni certificado real.',
    }
    pathlib.Path(args.report).write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f"TOTAL={report['executed']}/{expected} OK={report['passed']} FALLOS={report['failures']} ERRORES={report['errors']} OMITIDAS={report['skipped']}")
    print('FUENTES_SIN_CAMBIOS=' + str(report['source_unchanged']))
    return 0 if success else 1


if __name__ == '__main__':
    sys.exit(main())
'@

# Native commands on Windows PowerShell 5.1 may write progress to stderr.
# Check real exit codes without redirecting stderr or using PS7-only options.
function Invoke-CheckedDocker {
    param([string[]]$DockerArgs, [string]$Operation)
    $ErrorActionPreference = 'Continue'
    & docker @DockerArgs
    $code = $LASTEXITCODE
    if ($code -ne 0) { throw "$Operation fallo (exit=$code)." }
}

Push-Location -LiteralPath $ProjectRoot
try {
    Write-Host '=== PASO 17 / PRUEBAS UNITARIAS DEL ADDON INSTALADO ===' -ForegroundColor Cyan
    Write-Host 'Sin ORM, SQL, red, claves reales ni cambios en comprobantes.'
    New-Item -ItemType Directory -Path $localTemp -ErrorAction Stop | Out-Null
    New-Item -ItemType Directory -Path $reportDir -Force | Out-Null
    [IO.File]::WriteAllText($localTest, $pythonCode, [Text.UTF8Encoding]::new($false))
    Invoke-CheckedDocker -DockerArgs @('compose','exec','-T','odoo','mkdir','-m','700',$remote) -Operation 'Creacion temporal'
    $remoteCreated = $true
    Invoke-CheckedDocker -DockerArgs @('compose','cp',$localTest,"odoo:$remote/test_pe_edi_sunat.py") -Operation 'Copia del ejecutor'
    Write-Host 'Ejecutando 48 pruebas unittest sobre las fuentes montadas...'
    $previousPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & docker compose exec -T odoo python3 -B "$remote/test_pe_edi_sunat.py" --addon-path '/mnt/custom_addons/pe_edi_sunat' --report "$remote/report.json"
        $testExit = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousPreference
    }
    Write-Host "UNITTEST_EXIT=$testExit"
    # Copy the report even when a test failed. Never mark a failed run as OK.
    Invoke-CheckedDocker -DockerArgs @('compose','cp',"odoo:$remote/report.json",$reportPath) -Operation 'Copia del informe JSON'
    $result = Get-Content -LiteralPath $reportPath -Encoding UTF8 -Raw | ConvertFrom-Json
    Write-Host "Informe: $reportPath"
    Write-Host "Pruebas: $($result.passed)/$($result.expected) aprobadas; fallos=$($result.failures); errores=$($result.errors); omitidas=$($result.skipped)"
    if ($testExit -ne 0 -or -not $result.success -or $result.expected -ne 48 -or $result.passed -ne 48 -or -not $result.source_unchanged) {
        Write-Warning 'PRUEBAS_UNITARIAS17_REVISAR: adjunte la consola y el JSON. No publique todavia.'
        throw 'La suite no ha aprobado completamente.'
    }
    Write-Host 'PRUEBAS_UNITARIAS17_OK' -ForegroundColor Green
    Write-Host '48/48 pruebas reales; seis fuentes verificadas antes y despues.'
    Write-Host 'Adjunte el JSON y una captura de esta consola para incorporar la evidencia al informe.'
} finally {
    if ($remoteCreated) {
        try {
            Invoke-CheckedDocker -DockerArgs @('compose','exec','-T','odoo','rm','-rf','--',$remote) -Operation 'Limpieza temporal'
        } catch { Write-Warning "No se pudo limpiar la carpeta temporal propia: $remote" }
    }
    if (Test-Path -LiteralPath $localTemp) {
        Remove-Item -LiteralPath $localTemp -Recurse -Force
    }
    Pop-Location
    Write-Host 'No se reinicio Odoo ni se genero, publico, modifico o envio comprobante alguno.'
}
