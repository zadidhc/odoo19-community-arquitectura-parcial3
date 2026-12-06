# Arquitectura y despliegue

## Relación con el Parcial 3

El despliegue de Odoo 19 Community desde código fuente oficial sobre Docker y PostgreSQL 16 es la base preexistente. El Parcial 4 no crea un ERP nuevo: suma funcionalidad mediante el mecanismo de addons. El núcleo se incorpora en la imagen; el complemento se monta por separado. En el laboratorio coexistieron tres bases: `odoo_parcial3` (original), `odoo_parcial4_prueba` (prueba de numeración) y `odoo_parcial4_final` (reconstrucción selectiva).

La numeración de prueba incorrecta de la base original no se corrigió modificando datos históricos. Una factura se resecuenció manualmente para diagnóstico. La prueba en base limpia mostró F001 automático y la migración selectiva conservó usuarios, productos, plantilla, impuestos, contactos y órdenes necesarias sin incorporar todo el historial original.

## Adaptación a Odoo 19

| Elemento | Cambio funcional |
|---|---|
| Manifiesto | Versión compatible y dependencia explícita de stock por componentes existentes del addon. |
| Seguridad | Privilegios res.groups.privilege y asociación por privilege_id. |
| Vistas | Adaptación de acción de ajustes; controles de generación, descarga y presentación. |
| Numeración | Mapeo explícito tipo/serie por diario; secuencias separadas para NC y ND. |
| XML | Salida de diagnóstico sin firma exclusiva de Beta; salida firmada separada; serialización UTF-8 con BOM para compatibilidad probada; preservación del hash. |
| Presentación | Rótulos por tipo, fecha de emisión, identificación, referencias y motivos en formularios e impresión. |

Referencia de cambio mínimo de Compose (fragmento ilustrativo, no archivo autónomo):

```yaml
services:
  odoo:
    volumes:
      - ./custom_addons:/mnt/custom_addons:ro
    command:
      - --addons-path=/opt/odoo/addons,/opt/odoo/odoo/addons,/mnt/custom_addons
```

Integrar estos elementos con la configuración existente; no reemplazar el bloque command ni volumes completo. No incluir secretos en archivo versionado. Mantener los volúmenes pgdata y odoo-data, y el nombre del proyecto Compose.

## Flujo de comprobante

1. Operador selecciona cliente, tipo, diario y productos; registra documento y Odoo asigna numeración.
2. El addon construye XML UBL 2.1 correspondiente al tipo, con referencia y motivo cuando es una nota.
3. Firma XMLDSig con certificado de prueba; obtiene DigestValue, QR y adjunto.
4. El usuario descarga y prueba el XML firmado en el probador externo, con firmar desmarcado.
5. El estado EDI registrado sigue Por enviar; una respuesta DEMO externa no debe importarse como CDR oficial.
6. QWeb y wkhtmltopdf producen la representación impresa; su QR no sustituye la firma XML.

## Respaldo

El respaldo privado se obtuvo con pg_dump 16.15 en el servicio db porque el contenedor Odoo no tenía ese ejecutable. Se trasladó el SQL sin convertirlo a texto en PowerShell y se empaquetó con manifest.json y el filestore del servicio odoo; se verificaron los hashes del SQL y del ZIP, CRC y 484 referencias de filestore estables, incluidos 8 XML + 8 QR. No equivale a prueba de restauración.

## Fuentes

- Odoo, rama oficial 19.0: https://github.com/odoo/odoo/tree/19.0
- Odoo, documentación CLI 19.0: https://www.odoo.com/documentation/19.0/developer/reference/cli.html
- OASIS, UBL 2.1: https://docs.oasis-open.org/ubl/os-UBL-2.1/
- PostgreSQL 16, pg_dump: https://www.postgresql.org/docs/16/app-pgdump.html
- Repositorio base del addon (autoría Luis Salvador / Designweblp): https://github.com/luissalvador1987/l10n_pe_accounting_pro
- Evidencia propia del equipo: auditoría 14B, pruebas 09–13 y respaldo 15A, 5–6 de diciembre de 2026.


## Pruebas unitarias (paso 17)

[48/48 aprobadas sobre el addon montado](pruebas/README.md); helpers y métodos aislados con dobles, sin ORM ni acceso a SUNAT.
