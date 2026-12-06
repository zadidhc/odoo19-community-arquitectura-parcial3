# Parcial 4 — Arquitectura plugin y facturación electrónica Odoo 19

**Entrega pública en la rama `parcial4` del repositorio del Parcial 3.** El trabajo se documenta cronológicamente; el despliegue y la base final se distinguen del repositorio de evidencias. El historial de `main` se conserva. No ejecutar los scripts sobre comprobantes ya registrados.

- [Repositorio y rama de entrega](https://github.com/zadidhc/odoo19-community-arquitectura-parcial3/tree/parcial4)
- [Alcance de la revisión pública y omisiones](CONTROL_DE_PUBLICACION.md)

> **Aviso de uso académico y datos de laboratorio.** Los datos de ejemplo utilizados en las pruebas se emplearon exclusivamente en un entorno de laboratorio educativo; no corresponden a operaciones comerciales reales. Si una denominación, identificación tributaria, nombre de persona, empresa o producto de prueba coincide accidentalmente con datos reales, dicha coincidencia es fortuita y no intencional. Los comprobantes y respuestas DEMO no acreditan una operación fiscal real.

## Leer primero — ruta de revisión recomendada

1. [Arquitectura y despliegue](ARQUITECTURA_Y_DESPLIEGUE.md) y [diagrama de componentes](documentacion/Diagrama_Arquitectura_Plugin_Odoo19.svg).
2. [Código de adaptación y migración selectiva](scripts/ejecutados) (véase la tabla cronológica).
3. [Guía paso a paso](documentacion/Guia_Paso_a_Paso_Migracion_y_Validacion_Parcial4.md).
4. [48 pruebas unitarias: código y resultados](pruebas/README.md).
5. [Informe completo PDF (54 páginas)](documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.pdf) y [Word editable](documentacion/Informe_Parcial4_Arquitectura_Plugin_FINAL.docx).
6. [Casos y limitaciones](CASOS_Y_LIMITACIONES.md), [resultados por comprobante](RESULTADOS_COMPROBANTES.csv) y [evidencias seleccionadas](evidencias/README.md).

Se mantienen ocho capturas del probador DEMO, seis capturas de Odoo, doce capturas esenciales de la guía y la consola de pruebas unitarias. El informe PDF mantiene todas sus figuras. Se retiraron las copias independientes de capturas de proceso no referenciadas para facilitar la revisión.

[Índice SHA-256 del contenido vigente](INDICE_SHA256.csv).

## Cronología ejecutada

| Paso | Archivo real | Resultado o finalidad |
| --- | --- | --- |
| 01 | [01_Exportar_Datos_Parcial3.ps1](scripts/ejecutados/01_Exportar_Datos_Parcial3.ps1) | Exportación selectiva de P3, solo lectura |
| 02 | [02_Preparar_Base_Limpia.ps1](scripts/ejecutados/02_Preparar_Base_Limpia.ps1) | Inicialización de base final limpia |
| 03 | [03_Sembrar_Datos_Parcial4_Sin_Contrasenas.ps1](scripts/ejecutados/03_Sembrar_Datos_Parcial4_Sin_Contrasenas.ps1) | Reconstrucción por ORM; sin contraseñas para usuarios adicionales |
| 04 | [04_Habilitar_Generacion_XML_Firmado.ps1](scripts/ejecutados/04_Habilitar_Generacion_XML_Firmado.ps1) | Activar generación XML firmado |
| 05 | [05_Corregir_Nombre_Descarga_XML.ps1](scripts/ejecutados/05_Corregir_Nombre_Descarga_XML.ps1) | Corregir nombre descargado |
| 06 | [06_Habilitar_XML_Sin_Firma.ps1](scripts/ejecutados/06_Habilitar_XML_Sin_Firma.ps1) | Opción diagnóstica XML sin firma |
| 07 | [07_Mejorar_Formato_XML_Sin_Firma.ps1](scripts/ejecutados/07_Mejorar_Formato_XML_Sin_Firma.ps1) | Formato XML sin firma |
| 08 | [08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado.ps1](scripts/ejecutados/08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado.ps1) | Ordenar pestaña y formato firmado |
| 09 | [09_Mejorar_Compatibilidad_XML_UTF8_BOM.ps1](scripts/ejecutados/09_Mejorar_Compatibilidad_XML_UTF8_BOM.ps1) | Compatibilidad de codificación UTF-8 y BOM |
| 10 | [10_Separar_Series_SUNAT.ps1](scripts/ejecutados/10_Separar_Series_SUNAT.ps1) | Separar series y correlativos |
| 11 | [11_Desplegables_Motivos_SUNAT.ps1](scripts/ejecutados/11_Desplegables_Motivos_SUNAT.ps1) | Selectores de motivos |
| 13 | [13_Corregir_Impresion_y_Rotulos.ps1](scripts/ejecutados/13_Corregir_Impresion_y_Rotulos.ps1) | Diagnóstico/ajuste de impresión |
| 13 | [13_Diagnostico_Impresion_y_Rotulos.ps1](scripts/ejecutados/13_Diagnostico_Impresion_y_Rotulos.ps1) | Diagnóstico/ajuste de impresión |
| 14B | [14B_Auditoria_Tecnica_Final_Corregida.ps1](scripts/ejecutados/14B_Auditoria_Tecnica_Final_Corregida.ps1) | Auditoría corregida |
| 15A | [15A_Respaldo_PostgreSQL_y_Filestore.ps1](scripts/ejecutados/15A_Respaldo_PostgreSQL_y_Filestore.ps1) | Respaldo privado verificado, no incluye copia |
| 12 | [Casos funcionales](CASOS_Y_LIMITACIONES.md) | Operación manual, no hubo script 12 |
| 17 | [17_Pruebas_Unitarias_Parcial4.ps1](scripts/ejecutados/17_Pruebas_Unitarias_Parcial4.ps1) | 48/48 pruebas unitarias aprobadas |

## Pruebas unitarias

[Suite, metodología y resultados](pruebas/README.md): 48 pruebas unittest ejecutadas sobre el addon instalado; 0 fallos, 0 errores, 0 omitidas. El resultado JSON y la captura demuestran la ejecución, con seis fuentes sin cambios. No son pruebas ORM ni envíos a SUNAT.

## Intentos previos y archivos históricos

- [03_Sembrar_Datos_Parcial4.ps1](scripts/historico/03_Sembrar_Datos_Parcial4.ps1): Alternativa anterior no ejecutada como migración final.
- [04_Recuperar_Certificado_Prueba.ps1](scripts/historico/04_Recuperar_Certificado_Prueba.ps1): Herramienta opcional, no consta ejecución.
- [08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado_Windows.ps1](scripts/historico/08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado_Windows.ps1): Primer intento, sustituido por definitiva.
- [14_Auditoria_Tecnica_Final.ps1](scripts/historico/14_Auditoria_Tecnica_Final.ps1): Auditoría inicial: falso positivo signed_attachment.
- [15A_Respaldo_Privado_Parcial4.ps1](scripts/historico/15A_Respaldo_Privado_Parcial4.ps1): Intento fallido por posición de argumentos.
- [15A_Corregido_Respaldo_Privado_Parcial4.ps1](scripts/historico/15A_Corregido_Respaldo_Privado_Parcial4.ps1): Intento fallido por pg_dump ausente en Odoo.

## Resultado y límites

El despliegue es el de P3, manteniendo el Compose y el núcleo. La base de entrega es independiente (odoo_parcial4_final), creada después de detectar el problema de numeración histórica. Se migraron registros seleccionados mediante ORM, no la base completa. Los ocho XML originales, conservados en privado, obtuvieron código 0 en el probador DEMO; no hay CDR de producción ni envío directo validado. El movimiento F001-00000003 es histórico y no integra las ocho pruebas. El respaldo privado fue construido y verificado, pero no restaurado.

Esta rama contiene copias de las evidencias preparadas para una revisión pública. No incluye copia de BD/filestore, exportación privada de migración, PFX, credenciales, .env, Compose con secretos o fuente completa de terceros. Los scripts propios documentan las adaptaciones; para reproducirlas es necesario disponer de una copia autorizada del addon base. La revisión de los catálogos y vigencias está documentada en el informe.

Repositorio previo del Parcial 3: https://github.com/zadidhc/odoo19-community-arquitectura-parcial3
Destino de revisión: rama pública parcial4 del repositorio del Parcial 3. La publicación se verifica comparando el commit local y remoto.

**Privacidad y verificabilidad:** los XML públicos conservan los elementos funcionales con datos de identificación enmascarados; se omite firma/certificado, de modo que estas copias no sirven para validación criptográfica. La auditoría se realizó sobre los originales; se incluye su huella SHA-256. Los PDF y capturas son copias de revisión con identificadores y QR enmascarados cuando procede. No constituyen nuevos comprobantes.
