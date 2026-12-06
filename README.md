# Parcial 4 — Arquitectura plugin para facturación electrónica en Odoo 19

**Universidad Nacional Agraria de la Selva · FIIS · Arquitectura de Software**

**Integrantes:** Zadid Huayllacayan Chagua · Abdias Loreña Castro · Abigail López Ávila

## Presentación

El proyecto incorpora un addon de facturación electrónica peruana (`pe_edi_sunat`) al despliegue Docker de Odoo 19 Community del Parcial 3, sin modificar el núcleo de Odoo. La adaptación incluye compatibilidad con Odoo 19, migración selectiva de datos a una base limpia, generación y firma de XML UBL 2.1, series independientes para notas de crédito y débito, motivos de los catálogos SUNAT, representación impresa y pruebas de funcionamiento.

> **Uso académico.** Los datos de ejemplo, incluidas denominaciones, identificaciones tributarias, personas, empresas y productos, se utilizaron exclusivamente en un laboratorio educativo y no representan operaciones comerciales reales. Cualquier coincidencia con datos reales es accidental y no intencional. Los comprobantes y respuestas DEMO no acreditan una operación fiscal.

## Resultados de la validación

| Verificación | Resultado |
|---|---:|
| Comprobantes electrónicos con XML firmado de laboratorio y respuesta código 0 en NubeFact DEMO | 8/8 |
| Pruebas unitarias (helpers reales y métodos aislados) | 48/48 |
| Controles de auditoría técnica | 152/152 |
| Archivos montados comparados con las fuentes locales, sin diferencias | 30/30 |
| Respaldo privado PostgreSQL y filestore | Integridad verificada |

Los casos comprenden facturas, boletas, notas de crédito y notas de débito. El código 0 del probador externo es un resultado de laboratorio; no hubo envío oficial a SUNAT ni recepción de un CDR oficial. La restauración del respaldo no se probó y las guías de remisión quedaron fuera del alcance.

## Arquitectura

![Diagrama de componentes del despliegue Odoo 19 y el addon](parcial4/documentacion/Diagrama_Arquitectura_Plugin_Odoo19.png)

El complemento se carga por `addons_path` desde un volumen separado del núcleo. La integración utiliza dependencias del manifiesto, herencia de modelos y vistas, servicios XML y plantillas QWeb. Se reutilizaron el mismo proyecto Docker Compose y sus volúmenes. La migración selectiva por ORM evitó trasladar el historial de numeración problemático al entorno final.

## Documentación del Parcial 4

| Recurso | Contenido |
|---|---|
| **[Informe final (PDF)](parcial4/documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.pdf)** · [Word](parcial4/documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.docx) | Informe completo del proyecto. |
| **[README técnico](parcial4/README.md)** | Arquitectura, cronología de implementación, comprobantes y alcance. |
| [Guía paso a paso de migración y validación](parcial4/documentacion/Guia_Paso_a_Paso_Migracion_y_Validacion_Parcial4.md) | Procedimiento aplicado y evidencias de proceso. |
| [Scripts PowerShell ejecutados](parcial4/scripts/ejecutados) | Automatización de migración, adaptaciones, auditoría y pruebas. |
| [Pruebas unitarias](parcial4/pruebas/README.md) · [Resultado JSON](parcial4/evidencias/pruebas_unitarias/17_Resultado_Pruebas_Unitarias.json) | Suite de 48 casos aprobados. |
| [Evidencias seleccionadas](parcial4/evidencias/README.md) | Capturas, XML de revisión y PDF anonimizados. |
| [Casos de negocio y limitaciones](parcial4/CASOS_Y_LIMITACIONES.md) · [Auditoría técnica](parcial4/RESUMEN_AUDITORIA.json) | Resultados y límites de la validación. |

## Relación con el Parcial 3

La rama [`main`](https://github.com/zadidhc/odoo19-community-arquitectura-parcial3/tree/main) conserva la entrega original del Parcial 3. La rama [`parcial4`](https://github.com/zadidhc/odoo19-community-arquitectura-parcial3/tree/parcial4) contiene la ampliación y su documentación en el directorio [`parcial4/`](parcial4/). Ambas etapas del proyecto permanecen accesibles de forma independiente.

## Licencia y alcance de publicación

El repositorio incluye documentación, scripts propios, pruebas y evidencias anonimizadas. No redistribuye el código del addon base mientras subsista la discrepancia entre las referencias a OPL-1 y LGPL-3 de su origen. Tampoco incluye credenciales, certificados privados, volcados de base de datos ni filestore. La reproducción exige una copia autorizada del complemento y un entorno de laboratorio. Véase el [control de publicación](parcial4/CONTROL_DE_PUBLICACION.md).
