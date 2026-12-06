# Parcial 4 — Arquitectura plugin para facturación electrónica en Odoo 19

**Universidad Nacional Agraria de la Selva (UNAS) · Facultad de Ingeniería en Informática y Sistemas (FIIS) · Arquitectura de Software**

**Integrantes:** Zadid Huayllacayan Chagua · Abdias Loreña Castro · Abigail López Ávila

## Presentación y objetivo

El proyecto integra un **addon de facturación electrónica peruana (`pe_edi_sunat`)** al despliegue Docker de Odoo 19 Community construido en el [Parcial 3](https://github.com/zadidhc/odoo19-community-arquitectura-parcial3/tree/main), **sin modificar el núcleo de Odoo**. El addon, desarrollado originalmente para Odoo 18, se adaptó a Odoo 19, se instaló en una base limpia y se probó con ocho comprobantes: facturas, boletas, notas de crédito y notas de débito.

**Addon de origen y contribución del equipo.** El módulo `pe_edi_sunat` procede del repositorio [Luis Salvador / Designweblp](https://github.com/luissalvador1987/l10n_pe_accounting_pro), desarrollado originalmente para Odoo 18. Se reconoce la autoría del complemento base; el aporte académico de este equipo se centra en su adaptación a Odoo 19, la integración con el despliegue anterior, la migración selectiva, los ajustes de presentación y numeración, la automatización y la validación. Los scripts publicados documentan y automatizan esas adaptaciones; no constituyen una distribución completa del addon.

> **Alcance de la validación:** los XML UBL 2.1 se generaron y firmaron con un *certificado autofirmado de laboratorio* y un probador externo (NubeFact, modo SUNAT DEMO) respondió código 0 en los ocho. **No hubo envío real a SUNAT ni CDR oficial**, y las guías de remisión (GRE) quedaron fuera. Consulte los [resultados y límites de validación](#resultados-y-límites-de-validación).


> **Uso académico.** Los datos de ejemplo, incluidas denominaciones, identificaciones tributarias, personas, empresas y productos, se utilizaron exclusivamente en un laboratorio educativo y no representan operaciones comerciales reales. Cualquier coincidencia con datos reales es accidental y no intencional. Los comprobantes y respuestas DEMO no acreditan una operación fiscal.

---

## Documentación y evidencias

| Recurso | Contenido |
|---|---|
| **[Informe final (PDF)](parcial4/documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.pdf)** · [Word editable](parcial4/documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.docx) | Informe completo de arquitectura, implementación y pruebas. |
| **[Guía paso a paso de migración y validación](parcial4/documentacion/Guia_Paso_a_Paso_Migracion_y_Validacion_Parcial4.md)** | Procedimiento aplicado y evidencia cronológica. |
| [Arquitectura y despliegue](parcial4/ARQUITECTURA_Y_DESPLIEGUE.md) · [Diagrama de componentes](parcial4/documentacion/Diagrama_Arquitectura_Plugin_Odoo19.svg) | Especificación técnica del entorno. |
| [Scripts ejecutados](parcial4/scripts/ejecutados) · [Versiones históricas](parcial4/scripts/historico) | Automatización y alternativas de implementación. |
| [Suite de pruebas](parcial4/pruebas/README.md) · [Código Python](parcial4/pruebas/test_pe_edi_sunat.py) · [Resultado JSON](parcial4/evidencias/pruebas_unitarias/17_Resultado_Pruebas_Unitarias.json) | Pruebas unitarias y alcance. |
| [Casos y limitaciones](parcial4/CASOS_Y_LIMITACIONES.md) · [Resultados por comprobante](parcial4/RESULTADOS_COMPROBANTES.csv) | Ejemplos de negocio y resultados. |
| [Evidencias seleccionadas](parcial4/evidencias/README.md) · [Capturas DEMO](parcial4/evidencias/04_Capturas_DEMO) · [PDF originales de laboratorio](parcial4/evidencias/03_PDF_copias_anonimizadas) | Evidencias visuales y copias de revisión. |
| [Auditoría](parcial4/RESUMEN_AUDITORIA.json) · [Índice de integridad](parcial4/INDICE_SHA256.csv) | Resultados técnicos y huellas de los archivos de `parcial4/`, excluido el índice. |
| [Control de publicación](parcial4/CONTROL_DE_PUBLICACION.md) | Licencia, anonimización y exclusiones. |


La edición pública reúne 8 capturas DEMO, 6 capturas de Odoo, 12 capturas de proceso esenciales y la consola de las pruebas unitarias. El informe conserva sus figuras completas.

---

## Resultados del proyecto

| Comprobante | Tipo | Total (S/) | Respuesta DEMO |
|---|---|---:|:---:|
| F001-00000001 | 01 Factura | 29,50 | 0 |
| B001-00000001 | 03 Boleta | 23,60 | 0 |
| F001-00000002 | 01 Factura | 53,10 | 0 |
| B001-00000002 | 03 Boleta | 53,10 | 0 |
| FC01-00000001 | 07 Nota de crédito (devolución total, motivo 06) | 29,50 | 0 |
| BC01-00000001 | 07 Nota de crédito (devolución por ítem, motivo 07) | 23,60 | 0 |
| FD01-00000001 | 08 Nota de débito (aumento en el valor, motivo 02) | 5,90 | 0 |
| BD01-00000001 | 08 Nota de débito (aumento en el valor, motivo 02) | 3,54 | 0 |

Además: **48/48 pruebas unitarias** aprobadas, **152/152 controles de auditoría** conformes y **30/30 archivos de código montados** idénticos al código local. `F001-00000003` es un registro histórico sin XML, creado durante las pruebas de numeración; no forma parte de los ocho casos.

---

### Casos de negocio y criterio de uso

- **Factura (01):** documenta las ventas del cliente empresarial de laboratorio. **Boleta (03):** representa las ventas del cliente consumidor de laboratorio.
- **Nota de crédito (07):** reduce el importe de un comprobante previo. `FC01-00000001` corresponde a una devolución total de S/ 29,50 (motivo 06). `BC01-00000001` corresponde a la devolución de una línea por S/ 23,60 (motivo 07) en la boleta de S/ 53,10; saldo contable resultante S/ 29,50.
- **Nota de débito (08):** incrementa el importe de una operación ya documentada. Se probó el motivo 02, aumento en el valor: `FD01-00000001` añade S/ 5,00 más IGV (S/ 5,90); `BD01-00000001` añade S/ 3,00 más IGV (S/ 3,54). La línea de una ND representa la diferencia, no el valor completo de la venta original.

Los casos se documentan en [Casos y limitaciones](parcial4/CASOS_Y_LIMITACIONES.md). La validación de los catálogos fue funcional y acotada a esos motivos; los flujos especiales no se habilitaron para generar XML.

---

## Arquitectura plugin

![Diagrama de componentes del despliegue](parcial4/documentacion/Diagrama_Arquitectura_Plugin_Odoo19.png)

Odoo carga sus módulos desde una lista de rutas (`addons_path`). El núcleo de Odoo 19 vive dentro de la imagen Docker; el addon **no se mezcla con él**: se monta como volumen de solo lectura. Esta separación permite mantener el código del complemento independientemente de la imagen del núcleo; una actualización del módulo puede requerir una actualización de sus dependencias o de su registro en Odoo.

```mermaid
flowchart LR
  N["Navegador<br/>localhost:8070"] --> O
  subgraph C["Docker Compose · proyecto odoo-parcial3"]
    O["Servicio odoo<br/>Odoo 19 · Python 3.12"]
    D[("PostgreSQL 16<br/>servicio db")]
    F[("Volumen odoo-data<br/>filestore: XML, QR, PDF")]
    P["custom_addons/pe_edi_sunat<br/>montado :ro en /mnt/custom_addons"]
    O --> D
    O --> F
    P -. "addons_path" .-> O
  end
  O -. "XML descargado a mano" .-> X["Probador NubeFact<br/>modo SUNAT DEMO"]
```

El despliegue conserva el proyecto Docker Compose, sus puertos y volúmenes. La incorporación del addon se realiza mediante el montaje y la ampliación de `addons_path`. Fragmento ilustrativo de la configuración del servicio `odoo`, no un archivo completo:

```yaml
services:
  odoo:
    volumes:
      - ./custom_addons:/mnt/custom_addons:ro
    command:
      - --addons-path=/opt/odoo/addons,/opt/odoo/odoo/addons,/mnt/custom_addons
```

Estos elementos se integran en los bloques existentes, conservando el resto de la configuración del servicio.

**Mecanismos de extensión del núcleo:** `__manifest__.py` declara dependencias (`l10n_pe`, `account`, `stock`, …); `_inherit` agrega campos y acciones a `account.move`; `inherit_id` + XPath insertan la pestaña SUNAT en las vistas estándar; los servicios Python construyen el UBL 2.1, firman con XMLDSig (RSA-SHA256) y generan el QR; QWeb adapta la representación impresa.

### Adaptación Odoo 18 → 19 (cambios de compatibilidad)

| Cambio | Motivo |
|---|---|
| Versión `19.0.x` y dependencia `stock` en el manifiesto | el modelo de guías referencia `stock.picking` |
| Grupos de seguridad con `res.groups.privilege` / `privilege_id` | adaptación del modelo de grupos y privilegios en Odoo 19 |
| Se elimina `target="inline"` de una acción de ventana | valor ya no válido en Odoo 19 |

Sobre esa base se añadieron mejoras propias, documentadas en la cronología: botón de generación XML independiente, nombre técnico de descarga (`RUC-tipo-serie-correlativo.xml`), series separadas para notas, selectores de motivos (catálogos 09 y 10 de SUNAT) y rótulos de impresión.

---

## Pruebas unitarias y auditoría técnica

La ejecución de la suite `unittest` sobre el addon instalado produjo **48 pruebas aprobadas, 0 fallos, 0 errores y 0 omitidas**. Se comparó el SHA-256 de seis fuentes antes y después para comprobar que no se modificaron durante la ejecución.

| Grupo de pruebas | Cantidad | Cobertura de los casos |
|---|---:|---|
| ZIP | 3 | Nombre y extensión del archivo; conservación exacta de los bytes. |
| Importes en letras | 9 | Conversión y redondeo, importes de venta y ajustes. |
| CDR | 9 | Código de aceptación, observaciones, rechazos y respuestas inválidas. |
| QR | 3 | Estructura de los campos e imagen PNG. |
| Firma XML | 6 | Firma y verificación, BOM/Unicode y rechazo de firmas o documentos alterados. |
| Series | 7 | Seis series, configuración inválida, preservación histórica y fallback. |
| Motivos | 11 | Origen, sustento obligatorio, motivos admitidos y restricciones. |
| **Total** | **48** | **48 aprobadas** |

La suite utiliza helpers reales y métodos aislados con dobles; no realiza una prueba integral del ORM, ni accede a la base de datos, red o certificado real. Evidencia: [resultado JSON](parcial4/evidencias/pruebas_unitarias/17_Resultado_Pruebas_Unitarias.json) y [consola](parcial4/evidencias/pruebas_unitarias/17_Consola_48_pruebas.webp).

La auditoría corregida 14B verificó 9 registros (8 con XML firmado y 1 histórico sin XML), con **152/152 controles conformes** y **30/30 archivos montados sin diferencias**. El respaldo privado 15A comprobó 484 referencias del filestore y la integridad de su ZIP; no se ensayó su restauración. Los originales y el respaldo no forman parte de esta publicación.

---

## Resultados y límites de validación

| Verificación | Estado |
|---|---|
| Instalación del addon en base limpia de Odoo 19 | ✅ |
| Generación de XML UBL 2.1 y firma XMLDSig con certificado de laboratorio | ✅ |
| Validación local de estructura XSD OASIS en los casos de codificación documentados y controles de firma y digest | ✅ |
| Respuesta del probador externo NubeFact (modo DEMO), 8 de 8 con código 0 | ✅ |
| Numeración automática independiente por serie (F001, B001, FC01, BC01, FD01, BD01) | ✅ |
| 48 pruebas unitarias de helpers reales y métodos aislados con dobles (sin ORM, base de datos, red ni certificado real) | ✅ |
| Respaldo de PostgreSQL y filestore verificado (integridad) | ✅ |
| Restauración del respaldo | ❌ no probada |
| Envío directo a SUNAT Beta y recepción de CDR oficial | ❌ no probado |
| Guías de remisión electrónicas (GRE) | ❌ fuera de alcance |
| Otros motivos de los catálogos 09/10 en casos funcionales completos | ❌ no probados (la suite unitaria cubre controles adicionales) |
| Validez tributaria real | No acreditada: certificado de laboratorio y pruebas DEMO |

> Un código 0 del probador DEMO **no equivale** a una aceptación de SUNAT. Los ocho documentos permanecen en estado *Por enviar* dentro de Odoo.

---

## Decisiones de arquitectura y migración

El diagnóstico identificó un desacoplamiento entre la serie configurada y la secuencia histórica heredada: en `odoo_parcial3` apareció el número literal `F FFF-100012`. Una resecuenciación manual permitió diagnosticarlo, pero no resolvía la conveniencia de conservar una historia contable mezclada con las pruebas. En `odoo_parcial4_prueba`, la numeración automática de una base limpia permitió comprobar el comportamiento esperado. Se conservó el origen y se reconstruyó la información necesaria en una tercera base, `odoo_parcial4_final`.

La migración fue selectiva y por ORM: exportación de registros necesarios, inicialización de una base nueva, creación de registros de destino y remapeo de identificadores y relaciones. No se importaron contraseñas ni certificados privados, ni se restauró la base anterior sobre la final. Los procedimientos y sus controles están en la [guía de migración](parcial4/documentacion/Guia_Paso_a_Paso_Migracion_y_Validacion_Parcial4.md) y en los scripts 01–03.

- **Se reutilizó el despliegue del Parcial 3** (mismo proyecto Compose, puertos y volúmenes).
- **Tres bases independientes:** `odoo_parcial3` (origen, intacta), `odoo_parcial4_prueba` (laboratorio de diagnóstico) y `odoo_parcial4_final` (entrega). La tercera se creó después del diagnóstico de numeración, en el que se observó que la numeración histórica de P3 producía números como `F FFF-100012`, mientras una base limpia numeraba `F001-00000001` de forma automática.
- **Migración selectiva por ORM, no restauración:** se reconstruyeron empresa, usuarios, productos y ventas remapeando identificadores; no se copió el historial contable anterior.
- **Series separadas para notas** (`FC01`, `BC01`, `FD01`, `BD01`): son convenciones del proyecto, no se afirma que SUNAT las exija. Sin esa separación, una nota de crédito continuaba el correlativo de las facturas.
- **Codificación del XML:** se mantiene UTF-8; los caracteres mal mostrados («LÃ¡mpara») provinieron de leer el archivo con otra codificación, no del archivo. El BOM solo se comprobó con herramientas locales y NubeFact DEMO, no con SUNAT Beta.

---

## Cronología ejecutada

La numeración corresponde a la secuencia de trabajo del equipo y no a un procedimiento normativo de SUNAT. Los scripts constituyen el registro de la implementación; su reproducción requiere un entorno aislado y no debe realizarse sobre comprobantes ya registrados.

| Paso | Archivo | Finalidad |
|---|---|---|
| 01 | [01_Exportar_Datos_Parcial3.ps1](parcial4/scripts/ejecutados/01_Exportar_Datos_Parcial3.ps1) | Exportación selectiva de datos del Parcial 3, solo lectura |
| 02 | [02_Preparar_Base_Limpia.ps1](parcial4/scripts/ejecutados/02_Preparar_Base_Limpia.ps1) | Crear e inicializar la base `odoo_parcial4_final` |
| 03 | [03_Sembrar_Datos_Parcial4_Sin_Contrasenas.ps1](parcial4/scripts/ejecutados/03_Sembrar_Datos_Parcial4_Sin_Contrasenas.ps1) | Reconstrucción por ORM (sin importar contraseñas) |
| 04 | [04_Habilitar_Generacion_XML_Firmado.ps1](parcial4/scripts/ejecutados/04_Habilitar_Generacion_XML_Firmado.ps1) | Botón de generación de XML firmado |
| 05 | [05_Corregir_Nombre_Descarga_XML.ps1](parcial4/scripts/ejecutados/05_Corregir_Nombre_Descarga_XML.ps1) | Nombre técnico de descarga |
| 06 | [06_Habilitar_XML_Sin_Firma.ps1](parcial4/scripts/ejecutados/06_Habilitar_XML_Sin_Firma.ps1) | XML de diagnóstico sin firma |
| 07 | [07_Mejorar_Formato_XML_Sin_Firma.ps1](parcial4/scripts/ejecutados/07_Mejorar_Formato_XML_Sin_Firma.ps1) | Formato legible del XML sin firma |
| 08 | [08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado.ps1](parcial4/scripts/ejecutados/08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado.ps1) | Ordenar la pestaña SUNAT |
| 09 | [09_Mejorar_Compatibilidad_XML_UTF8_BOM.ps1](parcial4/scripts/ejecutados/09_Mejorar_Compatibilidad_XML_UTF8_BOM.ps1) | Codificación UTF-8 y BOM |
| 10 | [10_Separar_Series_SUNAT.ps1](parcial4/scripts/ejecutados/10_Separar_Series_SUNAT.ps1) | Series y correlativos separados |
| 11 | [11_Desplegables_Motivos_SUNAT.ps1](parcial4/scripts/ejecutados/11_Desplegables_Motivos_SUNAT.ps1) | Selectores de motivo (catálogos 09 y 10) |
| 12 | [Casos manuales](parcial4/CASOS_Y_LIMITACIONES.md) | Casos funcionales: notas de crédito y de débito; no hubo script |
| 13 | [Diagnóstico de impresión](parcial4/scripts/ejecutados/13_Diagnostico_Impresion_y_Rotulos.ps1) y [13_Corregir_Impresion_y_Rotulos.ps1](parcial4/scripts/ejecutados/13_Corregir_Impresion_y_Rotulos.ps1) | Diagnóstico y ajuste de impresión |
| 14B | [14B_Auditoria_Tecnica_Final_Corregida.ps1](parcial4/scripts/ejecutados/14B_Auditoria_Tecnica_Final_Corregida.ps1) | Auditoría de solo lectura (152/152) |
| 15A | [15A_Respaldo_PostgreSQL_y_Filestore.ps1](parcial4/scripts/ejecutados/15A_Respaldo_PostgreSQL_y_Filestore.ps1) | Respaldo privado verificado (no se incluye la copia) |
| 17 | [17_Pruebas_Unitarias_Parcial4.ps1](parcial4/scripts/ejecutados/17_Pruebas_Unitarias_Parcial4.ps1) | 48 pruebas unitarias |

**Intentos previos (en `scripts/historico/`, sustituidos o fallidos):** [03_Sembrar_Datos_Parcial4.ps1](parcial4/scripts/historico/03_Sembrar_Datos_Parcial4.ps1) (alternativa que pedía contraseñas, no usada), [04_Recuperar_Certificado_Prueba.ps1](parcial4/scripts/historico/04_Recuperar_Certificado_Prueba.ps1) (opcional, sin constancia de ejecución), `08_…_Windows.ps1` (primera versión), [14_Auditoria_Tecnica_Final.ps1](parcial4/scripts/historico/14_Auditoria_Tecnica_Final.ps1) (falso positivo `signed_attachment`), `15A_Respaldo_Privado_…` y `15A_Corregido_…` (fallaron por orden de argumentos y por falta de `pg_dump` en el contenedor).

---

## Estructura del repositorio y relación con el Parcial 3

```text
.
├── README.md                      # Portada técnica del Parcial 4
├── compose.yaml                   # Configuración base del Parcial 3
├── Dockerfile                     # Imagen de Odoo 19 del Parcial 3
├── documentacion/                 # Entrega anterior
└── parcial4/
    ├── README.md                  # Documentación técnica complementaria
    ├── documentacion/             # Informe, guía y diagrama
    ├── scripts/ejecutados/        # Implementación y validaciones
    ├── scripts/historico/         # Alternativas e intentos previos
    ├── pruebas/                   # Suite Python y procedimiento
    ├── evidencias/                # Resultados, capturas y copias de revisión
    └── INDICE_SHA256.csv            # Control de integridad de la entrega
```

La rama [`main`](https://github.com/zadidhc/odoo19-community-arquitectura-parcial3/tree/main) conserva la entrega original del Parcial 3. La rama `parcial4` es la rama predeterminada y conserva la base del despliegue más la documentación de la ampliación, sin fusionar ni eliminar `main`. La [documentación técnica complementaria](parcial4/README.md) permite consultar los archivos desde su propio directorio.

---

## Alcance de la publicación

**Contiene:** documentación, scripts propios, suite de pruebas, resultados y copias de revisión de las evidencias (capturas y PDF con identificaciones tributarias y QR originales de laboratorio; se protegen los correos personales). Los XML publicados conservan los elementos funcionales, pero **sin firma ni certificado**, por lo que no sirven para validación criptográfica ni para reenvío. El [índice de originales y copias](parcial4/evidencias/INDICE_XML_ORIGINALES_Y_COPIAS.csv) documenta sus huellas por separado; las copias XML sin firma no son idénticas a sus originales firmados.

**No contiene:** copias de base de datos o filestore, exportación privada de la migración, certificados `.pfx`, credenciales, `.env`, `compose` con secretos, ni el código fuente del addon.

### Licencia del addon

El complemento base `pe_edi_sunat` se atribuye a Luis Salvador / Designweblp. Su manifiesto y avisos indican **licencia propietaria OPL-1**, mientras que una documentación del repositorio de origen menciona LGPL-3. Mientras no se aclare, **no se redistribuye su código**; se publican los procedimientos y scripts propios de adaptación, junto con los resultados; la reproducción requiere una copia autorizada del addon.
Repositorio de origen: [Luis Salvador / Designweblp](https://github.com/luissalvador1987/l10n_pe_accounting_pro).

### Referencias técnicas

- [Odoo 19 Community — código fuente](https://github.com/odoo/odoo/tree/19.0).
- [Documentación de Odoo 19 — CLI y configuración](https://www.odoo.com/documentation/19.0/developer/reference/cli.html).
- [OASIS — especificación UBL 2.1](https://docs.oasis-open.org/ubl/os-UBL-2.1/).
- [SUNAT — documentación técnica y guías](https://cpe.sunat.gob.pe/guias-y-manuales).
- [PostgreSQL 16 — pg_dump](https://www.postgresql.org/docs/16/app-pgdump.html).

Las referencias normativas específicas y sus restricciones se desarrollan en el informe final.
