# Exportacion selectiva de Odoo 19. Solo lectura de odoo_parcial3.
# El JSON contiene fotos, nombres y configuracion privada: conservar localmente.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$config = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer la configuracion de Docker Compose.' }
$pgArg = @($config.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password en Compose. No se modifico nada.' }

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$remote = "/tmp/parcial3_exportacion_selectiva_$stamp.json"
$folder = Join-Path (Get-Location).Path 'migracion_selectiva'
New-Item -Path $folder -ItemType Directory -Force | Out-Null
$destination = Join-Path $folder "parcial3_datos_$stamp.json"

$codigo = @'
import json
from datetime import datetime, date
from decimal import Decimal

assert env.cr.dbname == "odoo_parcial3", "La base de origen no coincide"
env.cr.rollback()
env.cr.execute("SET TRANSACTION READ ONLY")
env.cr.execute("SHOW transaction_read_only")
assert env.cr.fetchone()[0] == "on"

COMPANY_ID = 2
USER_IDS = [2, 7, 8]
PRODUCT_IDS = [56, 57]
ORDER_IDS = [21, 22]
CLIENT_IDS = [46, 51]

company = env["res.company"].sudo().browse(COMPANY_ID).exists()
assert company and company.name == "Demo Parcial 3", "La empresa no coincide"

def model(name):
    return env[name].sudo().with_company(company).with_context(
        allowed_company_ids=[COMPANY_ID], bin_size=False
    )

def scalar(v):
    if isinstance(v, bytes):
        return v.decode("ascii")
    if isinstance(v, (date, datetime)):
        return v.isoformat()
    if isinstance(v, Decimal):
        return str(v)
    if isinstance(v, str):
        return str(v)
    return v

def ref(r):
    if not r:
        return None
    r.ensure_one()
    data = {"id": r.id, "model": r._name, "xmlid": r.get_external_id().get(r.id) or None,
            "name": str(r.display_name or "")}
    if r._name == "res.country":
        data["code"] = r.code
    elif r._name == "res.country.state":
        data["code"] = r.code
        data["country_code"] = r.country_id.code
    elif r._name == "res.currency":
        data["code"] = r.name
    elif r._name == "account.tax":
        data["company_id"] = r.company_id.id
    return data

def vals(r, fields, relations=()):
    data = {"source_id": r.id}
    for field in fields:
        f = r._fields.get(field)
        if f and f.type in ("char", "text", "html", "boolean", "integer", "float",
                            "monetary", "selection", "date", "datetime", "binary"):
            data[field] = scalar(r[field])
    for field in relations:
        f = r._fields.get(field)
        if not f:
            continue
        if f.type == "many2one":
            data[field] = ref(r[field])
        elif f.type in ("many2many", "one2many"):
            data[field] = [ref(x) for x in r[field]]
    return data

def exact(model_name, ids):
    rs = model(model_name).browse(ids).exists()
    assert set(rs.ids) == set(ids), "Faltan registros en " + model_name
    return rs

partner_fields = ("name", "company_type", "is_company", "type", "vat", "street", "street2",
    "city", "zip", "phone", "mobile", "email", "website", "lang", "comment",
    "ref", "image_1920", "function")
partner_relations = ("country_id", "state_id", "l10n_latam_identification_type_id", "parent_id")
def partner_data(p):
    return vals(p, partner_fields, partner_relations)

company = model("res.company").browse(COMPANY_ID)
users = exact("res.users", USER_IDS)
products = exact("product.product", PRODUCT_IDS)
orders = exact("sale.order", ORDER_IDS)
assert set(users.mapped("company_id").ids) == {COMPANY_ID}, "Hay usuarios de otra empresa"
assert set(products.mapped("default_code")) == {"ALN01", "CNJ01"}, "Codigos no coinciden"
assert set(orders.mapped("company_id").ids) == {COMPANY_ID}, "Hay ventas de otra empresa"
assert set(orders.mapped("name")) == {"S00021", "S00022"}, "Ventas no coinciden"

out = {"schema_version": 1, "source_db": env.cr.dbname,
       "exported_at": datetime.now().isoformat(), "read_only": True,
       "company": vals(company,
           ("name", "vat", "email", "phone", "website", "street", "street2", "city",
            "zip", "logo", "report_header", "report_footer", "font", "primary_color",
            "secondary_color", "layout_background", "layout_background_image",
            "invoice_terms", "invoice_terms_html", "terms_type",
            "fiscalyear_last_day", "fiscalyear_last_month"),
           ("country_id", "state_id", "currency_id", "account_fiscal_country_id",
            "external_report_layout_id", "paperformat_id")),
       "company_partner": partner_data(company.partner_id)}
out["users"] = []
for u in users:
    gfield = next((f for f in ("group_ids", "groups_id") if f in u._fields), None)
    if not gfield:
        raise RuntimeError("No se encontro el campo de grupos de res.users")
    data = vals(u, ("login", "name", "lang", "tz", "signature", "active"),
                ("company_id", "company_ids"))
    data["group_field"] = gfield
    data["groups"] = [ref(g) for g in u[gfield]]
    data["partner"] = partner_data(u.partner_id)
    out["users"].append(data)

clients = exact("res.partner", CLIENT_IDS)
for o in orders:
    clients |= o.partner_id | o.partner_invoice_id | o.partner_shipping_id
out["partners"] = [partner_data(p) for p in clients]

taxes = model("account.tax").browse([])
product_fields = ("name", "description", "description_sale", "description_purchase",
    "default_code", "barcode", "list_price", "standard_price", "type", "is_storable",
    "sale_ok", "purchase_ok", "invoice_policy", "tracking", "weight", "volume",
    "image_1920", "active")
product_relations = ("categ_id", "uom_id", "uom_po_id", "taxes_id", "supplier_taxes_id")
out["products"] = []
for p in products:
    data = vals(p, product_fields, product_relations)
    data["template_id"] = p.product_tmpl_id.id
    data["variant_count"] = p.product_tmpl_id.product_variant_count
    data["template"] = vals(p.product_tmpl_id, product_fields, product_relations)
    for field in ("taxes_id", "supplier_taxes_id"):
        if field in p._fields:
            taxes |= p[field].filtered(lambda t: t.company_id.id == COMPANY_ID)
    out["products"].append(data)

out["orders"] = []
template_ids = set()
for o in orders:
    data = vals(o, ("name", "state", "date_order", "validity_date", "commitment_date",
        "client_order_ref", "note", "origin", "amount_untaxed", "amount_tax", "amount_total"),
        ("partner_id", "partner_invoice_id", "partner_shipping_id", "user_id",
         "pricelist_id", "payment_term_id", "sale_order_template_id", "team_id", "currency_id"))
    if "sale_order_template_id" in o._fields and o.sale_order_template_id:
        template_ids.add(o.sale_order_template_id.id)
    data["lines"] = []
    for l in o.order_line:
        data["lines"].append(vals(l, ("name", "sequence", "display_type", "product_uom_qty",
                    "price_unit", "discount", "price_subtotal", "price_tax", "price_total"),
                    ("product_id", "product_uom", "product_uom_id", "tax_id", "tax_ids")))
        for field in ("tax_id", "tax_ids"):
            if field in l._fields:
                taxes |= l[field].filtered(lambda t: t.company_id.id == COMPANY_ID)
    data["source_picking_states"] = [p.state for p in o.picking_ids] if "picking_ids" in o._fields else []
    data["source_invoice_states"] = [p.state for p in o.invoice_ids] if "invoice_ids" in o._fields else []
    out["orders"].append(data)

out["templates"] = []
if "sale.order.template" in env:
    tm = model("sale.order.template")
    templates = tm.search([("name", "=", "Plantilla Comercial - L\u00e1mparas LED")])
    templates |= tm.browse(sorted(template_ids)).exists()
    for t in templates:
        data = vals(t, ("name", "note", "number_of_days", "require_signature", "require_payment",
            "prepayment_percent", "active"), ("company_id",))
        data["lines"] = [vals(l, ("name", "sequence", "display_type", "product_uom_qty"),
            ("product_id", "product_uom_id", "product_uom"))
            for l in t.sale_order_template_line_ids]
        data["optional_lines"] = []
        if "sale_order_template_option_ids" in t._fields:
            data["optional_lines"] = [vals(l, ("name", "sequence", "quantity"),
                ("product_id", "uom_id", "product_uom_id"))
                for l in t.sale_order_template_option_ids]
        out["templates"].append(data)

out["taxes"] = [vals(t, ("name", "amount", "amount_type", "type_tax_use", "tax_scope",
       "price_include", "price_include_override", "include_base_amount", "is_base_affected",
       "active", "description", "invoice_label"), ("tax_group_id",)) | {"reference": ref(t)}
       for t in taxes]

out["sales_journals"] = [vals(j, ("name", "code", "type", "l10n_latam_use_documents",
    "l10n_pe_edi_series", "refund_sequence", "payment_sequence")) for j in
    model("account.journal").search([("company_id", "=", COMPANY_ID), ("type", "=", "sale")])]
out["installed_modules"] = model("ir.module.module").search([("state", "=", "installed")]).mapped("name")
out["installed_apps"] = model("ir.module.module").search([("state", "=", "installed"), ("application", "=", True)]).mapped("name")
out["report_parameters"] = {k: model("ir.config_parameter").get_param(k)
    for k in ("report.url", "web.base.url", "web.base.url.freeze")}

# Report metadata only: do not copy the private key, PFX or passwords.
out["certificates"] = []
if "pe.edi.certificate" in env:
    cert_model = model("pe.edi.certificate")
    domain = [("company_id", "=", COMPANY_ID)] if "company_id" in cert_model._fields else []
    if domain:
        out["certificates"] = [vals(c, ("name", "state", "is_test", "active",
            "date_start", "date_end")) for c in cert_model.search(domain)]

assert len(out["users"]) == 3 and len(out["products"]) == 2 and len(out["orders"]) == 2

with open(EXPORT_PATH, "w", encoding="utf-8") as file:
    json.dump(out, file, ensure_ascii=True, indent=2, default=str)

print("=== EXPORTACION SELECTIVA COMPLETADA ===")
print("Base:", env.cr.dbname, "| Empresa:", company.name, "| Transaccion: SOLO LECTURA")
print("Usuarios:", len(out["users"]), "| Fotos:", sum(bool(u["partner"].get("image_1920")) for u in out["users"]))
print("Productos:", len(out["products"]), "| Contactos:", len(out["partners"]))
print("Plantillas:", len(out["templates"]), "| Impuestos:", len(out["taxes"]))
print("Ventas:", [(o["name"], o["state"], o["amount_total"]) for o in out["orders"]])
print("Diarios de ventas:", [(j["code"], j.get("l10n_pe_edi_series")) for j in out["sales_journals"]])
print("Aplicaciones instaladas:", ", ".join(sorted(out["installed_apps"])))
print("Grupos sin identificador externo:", sum(not g["xmlid"] for u in out["users"] for g in u["groups"]))
print("Variantes por producto:", [p["variant_count"] for p in out["products"]])
print("Entregas asociadas:", [o["source_picking_states"] for o in out["orders"]])
print("Facturas asociadas:", [o["source_invoice_states"] for o in out["orders"]])
print("Certificados (solo metadatos):", len(out["certificates"]))
env.cr.rollback()
'@

$codigo = "EXPORT_PATH = '$remote'`n" + $codigo
$codigo | docker compose exec -T odoo python odoo-bin shell -d odoo_parcial3 --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http
if ($LASTEXITCODE -ne 0) { throw 'La exportacion no finalizo correctamente. No se modifico la base.' }

docker compose cp "odoo:${remote}" "$destination"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $destination)) { throw 'No se pudo copiar el JSON al equipo.' }
$json = Get-Content -LiteralPath $destination -Raw | ConvertFrom-Json
if ($json.source_db -ne 'odoo_parcial3' -or -not $json.read_only -or $json.users.Count -ne 3 -or $json.orders.Count -ne 2) { throw 'El JSON no paso la validacion de origen y recuentos.' }
docker compose exec -T odoo rm -f -- "$remote"
Write-Host ""
Write-Host "Archivo local: $destination" -ForegroundColor Green
Write-Host "Bytes: $((Get-Item -LiteralPath $destination).Length)"
Write-Host 'No contiene contrasenas, PFX ni historial contable. Conserva el archivo en privado y comparte solo la salida de consola.'
