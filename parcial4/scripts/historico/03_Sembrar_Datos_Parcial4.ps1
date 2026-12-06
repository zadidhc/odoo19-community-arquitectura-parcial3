# Seeder selectivo Odoo 19. Escribe exclusivamente en odoo_parcial4_final.
# No lee ni cambia la base original. Los identificadores originales se remapean.
$ErrorActionPreference = 'Stop'
Set-Location 'C:\PROYECTOS\ODOO_PARCIAL3'
$target = 'odoo_parcial4_final'
$folder = Join-Path (Get-Location).Path 'migracion_selectiva'
$marker = Join-Path $folder 'odoo_parcial4_final.preparacion.json'
if (-not (Test-Path -LiteralPath $marker)) { throw 'Primero ejecute el Paso 02.' }
$meta = Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
if ($meta.target -ne $target -or $meta.source -ne 'odoo_parcial3') { throw 'Destino no autorizado.' }
$source = Join-Path $folder $meta.export_file
if (-not (Test-Path -LiteralPath $source)) { throw 'No se encontro la exportacion original.' }
$hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
if ($hash -ne $meta.export_sha256) { throw 'La exportacion cambio. No se importara.' }
$src = Get-Content -LiteralPath $source -Raw | ConvertFrom-Json
if ($src.schema_version -ne 1 -or $src.source_db -ne 'odoo_parcial3' -or -not $src.read_only -or
    $src.company.source_id -ne 2 -or $src.users.Count -ne 3 -or $src.products.Count -ne 2 -or $src.orders.Count -ne 2) {
    throw 'La seleccion de origen no coincide.'
}
$config = docker compose config --format json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw 'No se pudo leer Docker Compose.' }
$pgArg = @($config.services.odoo.command) | Where-Object { $_ -like '--db_password=*' } | Select-Object -First 1
if (-not $pgArg) { throw 'No se encontro el argumento existente --db_password.' }
function Query-Db([string]$query) {
    $lines = docker compose exec -T db psql -X -q -A -t -v ON_ERROR_STOP=1 -U odoo -d "$target" -c $query
    if ($LASTEXITCODE -ne 0) { throw 'Fallo la verificacion de la base final.' }
    return (($lines | Out-String).Trim())
}
if ((Query-Db "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.base_limpia_verificada';") -ne $hash) {
    throw 'La base no tiene la verificacion del Paso 02.'
}
$seed = Query-Db "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.seed_sha256';"
if ($seed -and $seed -ne $hash) { throw 'La base tiene datos de otra exportacion.' }

$passwords = @{}
if (-not $seed) {
    Write-Host 'Se conservaran las cuentas y los permisos. Solo debes definir contrasenas para los dos usuarios adicionales.'
    foreach ($u in @($src.users | Where-Object { $_.source_id -ne 2 })) {
        do {
            $secret = Read-Host "Contrasena de $($u.name) (minimo 8 caracteres)" -AsSecureString
            $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
            try {
                $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
                $valid = $plain.Length -ge 8
                if ($valid) { $passwords[[string]$u.source_id] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($plain)) }
            } finally {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
                $plain = $null
                $secret = $null
            }
            if (-not $valid) { Write-Host 'Debe tener al menos 8 caracteres.' }
        } until ($valid)
    }
}
$passwordJson = $passwords | ConvertTo-Json -Compress
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$remote = "/tmp/p4_seeder_$stamp.json"
docker compose cp "$source" "odoo:${remote}"
if ($LASTEXITCODE -ne 0) { throw 'No se pudo enviar la exportacion al contenedor.' }

$code = @'
import json, base64
from datetime import datetime
from math import isclose
from odoo import Command

assert env.cr.dbname == "odoo_parcial4_final", "Destino incorrecto"
with open(EXPORT_PATH, encoding="utf-8") as f:
    src = json.load(f)
assert src["source_db"] == "odoo_parcial3"
assert src["read_only"] and src["schema_version"] == 1
passwords = json.loads(PASSWORDS_JSON)
params = env["ir.config_parameter"].sudo()
assert params.get_param("p4.migracion.base_limpia_verificada") == EXPORT_SHA256
seed_done = params.get_param("p4.migracion.seed_sha256")
assert not seed_done or seed_done == EXPORT_SHA256
companies = env["res.company"].sudo().search([])
assert len(companies) == 1, "La base final no tiene una sola empresa"
company = companies[0]
assert company.name == "Demo Parcial 3"
assert company.country_id.code == "PE" and company.currency_id.name == "PEN"
assert company.chart_template == "pe" and company.account_fiscal_country_id.code == "PE"
SOURCE_COMPANY = 2
ctx = dict(allowed_company_ids=[company.id], tracking_disable=True, mail_notrack=True,
           mail_create_nosubscribe=True, no_reset_password=True, bin_size=False, lang="en_US")
def model(name):
    return env[name].sudo().with_company(company).with_context(**ctx)

def scalar_values(model_name, data, fields):
    m = model(model_name)
    result = {}
    for k in fields:
        if k not in data or k not in m._fields:
            continue
        f = m._fields[k]
        if f.type not in ("char","text","html","boolean","integer","float","monetary","selection","date","datetime","binary"):
            continue
        # Do not assign read-only computed fields with no inverse.
        if f.compute and f.readonly and not f.inverse:
            continue
        value = data[k]
        if isinstance(value, str) and f.type == "datetime":
            value = datetime.fromisoformat(value).replace(tzinfo=None)
        result[k] = value
    return result

ids = {( "res.company", SOURCE_COMPANY): company.id,
       ("res.partner", src["company_partner"]["source_id"]): company.partner_id.id}
warnings = []
def remember(model_name, source_id, record):
    ids[(model_name, source_id)] = record.id
    mark = "p4_seed.%s_%s" % (model_name.replace(".","_"), source_id)
    old = env.ref(mark, raise_if_not_found=False)
    if old:
        assert old == record, "Identificador de migracion duplicado: " + mark
    else:
        model("ir.model.data").create({"module":"p4_seed","name":mark.split(".",1)[1],
            "model":model_name,"res_id":record.id,"noupdate":True})

def seeded(model_name, source_id):
    mark = "p4_seed.%s_%s" % (model_name.replace(".","_"), source_id)
    return env.ref(mark, raise_if_not_found=False)

def xmlref(ref):
    x = ref.get("xmlid")
    if x:
        r = env.ref(x, raise_if_not_found=False)
        if r and r._name == ref["model"]:
            return r
    return False

def related_company_ok(r):
    return "company_id" not in r._fields or not r.company_id or r.company_id.id == company.id

def resolve(r, required=True):
    if not r:
        return False
    mname, sid = r["model"], r["id"]
    if (mname,sid) in ids:
        return model(mname).browse(ids[(mname,sid)])
    if mname in ("res.company","res.partner","res.users","product.product","sale.order.template","account.tax"):
        if required:
            raise RuntimeError("Referencia seleccionada sin remapeo: %s #%s" % (mname,sid))
        return False
    m = model(mname)
    candidate = xmlref(r)
    if candidate and related_company_ok(candidate):
        return candidate
    if mname == "res.country":
        candidate = m.search([("code","=",r["code"])],limit=1)
    elif mname == "res.currency":
        candidate = m.with_context(active_test=False).search([("name","=",r["code"])],limit=1)
    elif mname == "res.country.state":
        candidate = m.search([("code","=",r["code"]),("country_id.code","=",r["country_code"])],limit=1)
    elif mname == "product.category":
        parent = False
        for part in r["name"].split(" / "):
            c = m.search([("name","=",part),("parent_id","=",parent.id if parent else False)],limit=1)
            if not c:
                c = m.create({"name":part,"parent_id":parent.id if parent else False})
            parent = c
        candidate = parent
    elif "name" in m._fields:
        domain = [("name","=",r["name"])]
        if "company_id" in m._fields:
            domain += [("company_id","in",[False,company.id])]
        found = m.search(domain,limit=2)
        candidate = found if len(found)==1 else False
    else:
        candidate = False
    if not candidate and required:
        raise RuntimeError("No se pudo resolver %s: %s" % (mname,r["name"]))
    return candidate

def add_relations(mname, data, values, fields, optional=()):
    m = model(mname)
    for k in fields:
        if k not in data or k not in m._fields:
            continue
        f = m._fields[k]
        if f.type == "many2one":
            r = resolve(data[k], required=k not in optional)
            if r or not data[k]:
                values[k] = r.id if r else False
            elif k in optional:
                warnings.append("Referencia opcional no copiada: " + mname + "." + k)
    return values

partner_fields = ("name","is_company","type","vat","street","street2","city","zip","phone",
    "mobile","email","website","lang","comment","ref","image_1920","function")
def partner_values(data, allow_parent=False):
    values = scalar_values("res.partner",data,partner_fields)
    if values.get("lang") and not model("res.lang").search([("code","=",values["lang"])]):
        raise RuntimeError("Idioma de contacto no activo")
    add_relations("res.partner",data,values,("country_id","state_id","l10n_latam_identification_type_id"))
    if allow_parent and data.get("parent_id"):
        parent = resolve(data["parent_id"],required=False)
        if parent:
            values["parent_id"] = parent.id
    return values

def mapped_tax(data):
    m = model("account.tax")
    r = data["reference"]
    expected = (float(data["amount"]), data["type_tax_use"], data["amount_type"])
    def match(t):
        return bool(t) and t.company_id.id == company.id and (
            float(t.amount), t.type_tax_use, t.amount_type) == expected
    x = r.get("xmlid") or ""
    if x.startswith("account.%s_" % SOURCE_COMPANY):
        x = x.replace("account.%s_" % SOURCE_COMPANY,"account.%s_" % company.id,1)
    tax = env.ref(x,raise_if_not_found=False) if x else False
    if not match(tax):
        tax = False
        default = company.account_sale_tax_id if expected[1]=="sale" else company.account_purchase_tax_id
        if match(default):
            tax = default
        else:
            found = m.search([("company_id","=",company.id),("type_tax_use","=",expected[1]),
                ("amount","=",expected[0]),("amount_type","=",expected[2]),("active","=",True)])
            exact = found.filtered(lambda t: t.name==data["name"])
            if len(exact)==1:
                tax = exact
            elif len(found)==1:
                tax = found
    assert match(tax), "No hay un impuesto equivalente: %s" % data["name"]
    for f in ("price_include","include_base_amount","is_base_affected"):
        if f in data and f in tax._fields:
            assert bool(tax[f])==bool(data[f]), "Impuesto con comportamiento distinto: " + data["name"]
    ids[("account.tax",data["source_id"])] = tax.id
    return tax

def tax_refs(data, field):
    return [resolve(r).id for r in (data.get(field) or []) if r.get("company_id", SOURCE_COMPANY)==SOURCE_COMPANY]

def currency_pricelist(ref):
    if not ref:
        return False
    p = resolve(ref,required=False)
    if p and p.currency_id == company.currency_id:
        return p
    m = model("product.pricelist")
    found = m.search([("name","=",ref["name"]),("currency_id","=",company.currency_id.id),
        ("company_id","in",[False,company.id])],limit=1)
    if found:
        return found
    return m.create({"name":ref["name"],"currency_id":company.currency_id.id,"company_id":company.id})

def user_groups(u):
    field = next((f for f in ("group_ids","groups_id") if f in model("res.users")._fields),None)
    assert field, "No se encontro el campo de grupos"
    groups = []
    for g in u["groups"]:
        r = xmlref(g)
        assert r, "No se encontro el grupo: " + str(g.get("xmlid"))
        groups.append(r.id)
    return field, sorted(set(groups))

def line_vals(l, model_name, kind):
    m = model(model_name)
    fields = ("name","sequence","display_type","product_uom_qty","quantity")
    if kind=="order":
        fields += ("price_unit","discount")
    v = scalar_values(model_name,l,fields)
    if l.get("product_id"):
        v["product_id"] = resolve(l["product_id"]).id
        uom = l.get("product_uom_id") or l.get("product_uom") or l.get("uom_id")
        for f in ("product_uom_id","product_uom","uom_id"):
            if f in m._fields and uom:
                v[f] = resolve(uom).id
                break
    if kind=="order" and not l.get("display_type"):
        f = next((k for k in ("tax_ids","tax_id") if k in m._fields),None)
        if f:
            source_tax_field = "tax_ids" if "tax_ids" in l else "tax_id"
            v[f] = [Command.set(tax_refs(l,source_tax_field))]
    return v

def verify():
    print("=== VERIFICACION DEL SEEDER ===")
    for u in src["users"]:
        record = seeded("res.users",u["source_id"])
        assert record, "Usuario no registrado"
        assert record.login==u["login"] and record.name==u["name"]
        assert record.company_id==company and set(record.company_ids.ids)=={company.id}
        gfield,gids = user_groups(u)
        assert set(record[gfield].ids)==set(gids), "Permisos diferentes: " + u["name"]
        photo_expected = bool(u["partner"].get("image_1920"))
        assert bool(record.partner_id.with_context(bin_size=False).image_1920)==photo_expected
        print("Usuario:",record.name,"| ID:",record.id,"| Grupos:",len(gids),"| Foto:",photo_expected)
    for p in src["products"]:
        record = seeded("product.product",p["source_id"])
        assert record and record.default_code==p["default_code"]
        assert isclose(record.list_price,float(p["list_price"]),abs_tol=0.005)
        print("Producto:",record.default_code,"| ID:",record.id,"| Precio:",record.list_price)
    for t in src["templates"]:
        record = seeded("sale.order.template",t["source_id"])
        assert record and len(record.sale_order_template_line_ids)==len(t["lines"])
        print("Plantilla:",record.name,"| Lineas:",len(record.sale_order_template_line_ids))
    for o in src["orders"]:
        record = seeded("sale.order",o["source_id"])
        assert record and record.name==o["name"] and record.state==o["state"]
        assert record.currency_id.name=="PEN"
        assert isclose(record.amount_total,float(o["amount_total"]),abs_tol=0.005)
        assert isclose(record.amount_untaxed,float(o["amount_untaxed"]),abs_tol=0.005)
        assert isclose(record.amount_tax,float(o["amount_tax"]),abs_tol=0.005)
        assert len(record.order_line)==len(o["lines"]), "Cantidad de lineas distinta"
        print("Venta:",record.name,"| Estado:",record.state,"| Total:",record.amount_total,
              "| Entregas destino:",[p.state for p in record.picking_ids] if "picking_ids" in record._fields else [])
    for series in ("F001","B001"):
        js = model("account.journal").search([("company_id","=",company.id),("type","=","sale"),
            ("l10n_pe_edi_series","=",series)])
        assert len(js)==1 and js.l10n_latam_use_documents
        print("Diario:",js.name,"| Codigo:",js.code,"| Serie:",series)
    assert (company.vat or False)==(src["company"].get("vat") or False), "RUC de empresa distinto"
    assert bool(company.with_context(bin_size=False).logo)==bool(src["company"].get("logo")), "Logo no conservado"
    print("Empresa:",company.name,"| Pais:",company.country_id.code,"| Moneda:",company.currency_id.name,
          "| Logo:",bool(company.logo))
    print("Ambiente SUNAT:",company.l10n_pe_edi_environment)
    print("Contactos seleccionados:",len(src["partners"]))
    for p in src["partners"]:
        r = seeded("res.partner",p["source_id"])
        assert r and r.name==p["name"] and (r.vat or False)==(p.get("vat") or False)
    print("Movimientos contables:",model("account.move").search_count([]))
    print("Pedidos:",model("sale.order").search_count([]))
    print("Certificado digital: no importado en este paso")
    print("Advertencias:",warnings)

if seed_done:
    print("El mismo seeder ya fue completado. Solo se verifican los registros; no se duplican.")
    verify()
    env.cr.rollback()
else:
    assert model("account.move").search_count([])==0, "Hay movimientos contables, se cancela"
    assert model("sale.order").search_count([])==0, "Hay pedidos previos, se cancela"
    assert not model("product.product").search([("default_code","in",["ALN01","CNJ01"])]), "Hay productos seleccionados previos"
    assert passwords.keys()=={str(u["source_id"]) for u in src["users"] if u["source_id"]!=2}
    print("FASE A: empresa y configuracion de logotipo y documentos")
    company.partner_id.with_context(**ctx).write(partner_values(src["company_partner"]))
    vals = scalar_values("res.company",src["company"],("name","logo","report_header","report_footer",
        "font","primary_color","secondary_color","layout_background","layout_background_image",
        "invoice_terms","invoice_terms_html","terms_type","fiscalyear_last_day","fiscalyear_last_month"))
    add_relations("res.company",src["company"],vals,("external_report_layout_id","paperformat_id"))
    vals["l10n_pe_edi_environment"]="beta"
    company.with_context(**ctx).write(vals)
    remember("res.company",SOURCE_COMPANY,company)
    remember("res.partner",src["company_partner"]["source_id"],company.partner_id)
    for k,value in src["report_parameters"].items():
        if value is not False and value is not None and k in ("report.url","web.base.url","web.base.url.freeze"):
            params.set_param(k,value)

    print("FASE B: contactos seleccionados")
    for p in src["partners"]:
        vals = partner_values(p)
        # Do not silently reuse a system contact or write over a different contact.
        exist = model("res.partner").search([("name","=",p["name"])],limit=1)
        assert not exist, "Ya hay un contacto con el nombre seleccionado: " + p["name"]
        record = model("res.partner").create(vals)
        remember("res.partner",p["source_id"],record)
    for p in src["partners"]:
        if p.get("parent_id"):
            parent = resolve(p["parent_id"],required=False)
            if parent:
                model("res.partner").browse(ids[("res.partner",p["source_id"])]).write({"parent_id":parent.id})
            else:
                warnings.append("Contacto con padre no seleccionado: " + p["name"])

    print("FASE C: usuarios, fotos y permisos")
    for u in src["users"]:
        vals = scalar_values("res.users",u,("name","login","lang","tz","signature","active"))
        field,gids = user_groups(u)
        vals.update({"company_id":company.id,"company_ids":[Command.set([company.id])],field:[Command.set(gids)]})
        if vals.get("lang"):
            assert model("res.lang").search([("code","=",vals["lang"])]), "Idioma del usuario no activo"
        if u["source_id"]==2:
            record = env.ref("base.user_admin").sudo().with_company(company).with_context(**ctx)
            assert record.login==u["login"], "El administrador no coincide con el paso 02"
            record.write(vals)
        else:
            assert not model("res.users").with_context(active_test=False).search([("login","=",u["login"])]), "Login ya existente"
            vals["password"]=base64.b64decode(passwords[str(u["source_id"])]).decode("utf-8")
            record=model("res.users").create(vals)
        record.partner_id.with_context(**ctx).write(partner_values(u["partner"],allow_parent=True))
        remember("res.users",u["source_id"],record)
        remember("res.partner",u["partner"]["source_id"],record.partner_id)
    passwords.clear()

    print("FASE D: impuestos y productos")
    for t in src["taxes"]:
        mapped_tax(t)
    for p in src["products"]:
        assert p["variant_count"]==1, "Solo se admite un producto de una variante en este seeder"
        t = p["template"]
        vals = scalar_values("product.template",t,("name","description","description_sale","description_purchase",
            "list_price","type","is_storable","sale_ok","purchase_ok","invoice_policy","tracking",
            "weight","volume","image_1920","active"))
        add_relations("product.template",t,vals,("categ_id","uom_id","uom_po_id"))
        vals["company_id"]=company.id
        for tf in ("taxes_id","supplier_taxes_id"):
            if tf in t and tf in model("product.template")._fields:
                vals[tf]=[Command.set(tax_refs(t,tf))]
        tmpl = model("product.template").create(vals)
        assert len(tmpl.product_variant_ids)==1
        variant = tmpl.product_variant_id.with_company(company).with_context(**ctx)
        v = scalar_values("product.product",p,("default_code","barcode","standard_price","weight","volume","active"))
        if p.get("image_1920") and p["image_1920"] != t.get("image_1920") and "image_variant_1920" in variant._fields:
            v["image_variant_1920"]=p["image_1920"]
        variant.write(v)
        remember("product.product",p["source_id"],variant)
        ids[("product.template",p["template_id"])]=tmpl.id

    print("FASE E: plantilla comercial")
    for t in src["templates"]:
        vals = scalar_values("sale.order.template",t,("name","note","number_of_days","require_signature",
            "require_payment","prepayment_percent","active"))
        if "company_id" in model("sale.order.template")._fields:
            vals["company_id"]=company.id
        vals["sale_order_template_line_ids"]=[Command.create(line_vals(l,"sale.order.template.line","template")) for l in t["lines"]]
        if t.get("optional_lines"):
            f = model("sale.order.template")._fields.get("sale_order_template_option_ids")
            assert f, "No existe el modelo de productos opcionales"
            vals["sale_order_template_option_ids"]=[Command.create(line_vals(l,f.comodel_name,"template")) for l in t["optional_lines"]]
        rec=model("sale.order.template").create(vals)
        remember("sale.order.template",t["source_id"],rec)

    print("FASE F: cotizacion y pedido confirmados por flujo ORM")
    for o in sorted(src["orders"],key=lambda data: data["source_id"]):
        vals=scalar_values("sale.order",o,("name","date_order","validity_date","commitment_date","client_order_ref","note","origin"))
        vals["company_id"]=company.id
        add_relations("sale.order",o,vals,("partner_id","partner_invoice_id","partner_shipping_id","user_id",
            "payment_term_id","sale_order_template_id","team_id"),optional=("team_id",))
        if "pricelist_id" in model("sale.order")._fields and o.get("pricelist_id"):
            pl=currency_pricelist(o["pricelist_id"])
            vals["pricelist_id"]=pl.id
        vals["order_line"]=[Command.create(line_vals(l,"sale.order.line","order")) for l in o["lines"]]
        order=model("sale.order").create(vals)
        assert isclose(order.amount_total,float(o["amount_total"]),abs_tol=0.005), (
            "El total no coincide antes de confirmar",o["name"],order.amount_total,o["amount_total"])
        if o["state"]=="sale":
            order.action_confirm()
            # Preserve the initial commercial date, not the day of migration.
            dates=scalar_values("sale.order",o,("date_order","validity_date","commitment_date"))
            order.write(dates)
        elif o["state"] not in ("draft","sent"):
            raise RuntimeError("Estado no contemplado: " + o["state"])
        elif o["state"]=="sent":
            order.write({"state":"sent"})
        remember("sale.order",o["source_id"],order)
        if "picking_ids" in order._fields and len(order.picking_ids)!=len(o["source_picking_states"]):
            warnings.append("Entrega nueva generada por el flujo normal de " + order.name + "; no se valida ni copia historial.")
        assert not order.invoice_ids, "No se debian crear facturas al migrar una venta"

    # Ensure subsequent commercial folios do not collide with the reconstructed names.
    sequences=model("ir.sequence").search([("code","=","sale.order"),("company_id","in",[False,company.id])])
    for sequence in sequences:
        if not sequence.use_date_range and sequence.number_next_actual<23:
            sequence.write({"number_next":23})

    print("FASE G: diarios separados para facturas y boletas")
    journals=model("account.journal")
    j=journals.search([("company_id","=",company.id),("type","=","sale"),("code","=","INV")])
    assert len(j)==1 and not j.l10n_pe_edi_series, "Diario inicial no esperado"
    j.write({"name":"Ventas - Facturas F001","l10n_latam_use_documents":True,"l10n_pe_edi_series":"F001"})
    income_account = j.default_account_id or company.income_account_id
    assert income_account, "No se encontro la cuenta de ingresos del plan peruano"
    if not j.default_account_id:
        j.write({"default_account_id":income_account.id})
    assert not journals.search([("company_id","=",company.id),("code","=","BOL")])
    journals.create({"name":"Ventas - Boletas B001","code":"BOL","type":"sale","company_id":company.id,
        "default_account_id":income_account.id,"l10n_latam_use_documents":True,"l10n_pe_edi_series":"B001"})
    # No post/copy any historical invoice, credit/debit note or transport document.
    assert model("account.move").search_count([])==0
    assert model("sale.order").search_count([])==2
    verify()
    params.set_param("p4.migracion.seed_sha256",EXPORT_SHA256)
    env.cr.commit()
    print("=== SEEDER FINALIZADO Y CONFIRMADO ===")
'@

$payload = "EXPORT_PATH = '$remote'`nEXPORT_SHA256 = '$hash'`nPASSWORDS_JSON = '$passwordJson'`n" + $code
try {
    $payload | docker compose exec -T odoo python odoo-bin shell -d "$target" --db_host=db --db_port=5432 --db_user=odoo $pgArg --data-dir=/var/lib/odoo --addons-path=/opt/odoo/odoo/addons,/opt/odoo/addons,/mnt/custom_addons --no-http
    if ($LASTEXITCODE -ne 0) { throw 'El seeder no finalizo. No se debe ejecutar manualmente una importacion parcial.' }
    if ((Query-Db "SELECT value FROM ir_config_parameter WHERE key='p4.migracion.seed_sha256';") -ne $hash) {
        throw 'No se confirmo la transaccion del seeder.'
    }
    Write-Host 'Migracion selectiva completada. Las bases anteriores se conservan.' -ForegroundColor Green
} finally {
    $passwords.Clear()
    $passwordJson=$null
    $payload=$null
    docker compose exec -T odoo rm -f -- "$remote"
}
