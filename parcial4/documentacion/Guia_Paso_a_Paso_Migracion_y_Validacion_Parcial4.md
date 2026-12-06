# Guía de reproducción — Odoo 19, Parcial 4

**Procedimiento real en Windows / Docker Compose, 5–6 diciembre de 2026.**

No volver a ejecutar los scripts en comprobantes ya registrados. Los comandos reconstruyen el orden histórico; la reproducción debe realizarse en un entorno de prueba independiente y autorizado.

## 3.1 Paso 01 — inventario y extracción selectiva

El cambio de base se decidió después de comparar la numeración histórica de P3 con una factura nueva en una base de laboratorio. No se hizo una copia completa ni una restauración de la base antigua. Se conservaron tres bases independientes: odoo_parcial3 (origen), odoo_parcial4_prueba (laboratorio) y odoo_parcial4_final (destino de entrega).

### 1. Inventario antes de extraer

| Entidad de origen | Identificadores y criterio |
| --- | --- |
| Empresa | ID 2, Demo Parcial 3 |
| Usuarios | 2 Zadid admin; 7 Abdias; 8 Abigail |
| Productos | 56 ALN01 y 57 CNJ01, una variante por plantilla |
| Contactos | 46 y 51; referencias de las ventas |
| Ventas | 21 S00021 (draft), 22 S00022 (sale), S/ 53,10 cada una |
| Otros | 1 plantilla de cotización y 2 impuestos, configuración, grupos y fotos |

### 2. Ejecución desde PowerShell en Windows

 ```powershell
cd C:\PROYECTOS\ODOO_PARCIAL3
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\01_Exportar_Datos_Parcial3.ps1"
```

El script obtiene los parámetros del Compose local, entra al servicio odoo y ejecuta Odoo shell sobre la base de origen. Antes de consultar, revierte cualquier transacción previa, fija SET TRANSACTION READ ONLY y verifica SHOW transaction_read_only. Selecciona los registros exactos por IDs e identidad, con allowed_company_ids y lectura de binarios completos. No altera la numeración, no copia la contabilidad ni emite comprobantes.

 ```powershell
env.cr.rollback()
env.cr.execute("SET TRANSACTION READ ONLY")
env.cr.execute("SHOW transaction_read_only")
```

## 3.2 Paso 01 — selección, JSON y verificaciones

La extracción utiliza el ORM para serializar únicamente los campos autorizados. Los campos escalares conservan sus valores; las fechas se convierten al formato ISO; los binarios necesarios (logo y fotos) se codifican; las relaciones se expresan como referencias de modelo, ID, XMLID y nombre. País y moneda se identifican por código. El certificado queda limitado a metadatos; no se exportan su contenido ni las claves.

| Grupo | Contenido transferido | Verificación |
| --- | --- | --- |
| Empresa | Identidad, logo, configuración de informes | 1 empresa |
| Usuarios | Nombres, login, grupos, imágenes | 3 usuarios; 3 fotos; 0 grupos sin XMLID |
| Contactos | Entidades comerciales y direcciones referenciadas | 2 contactos seleccionados |
| Productos | Plantillas, variantes, códigos, precios y configuración | 2 productos; una variante cada uno |
| Impuestos y plantilla | Impuestos, plantilla y sus líneas | 2 impuestos; 1 plantilla |
| Ventas | S00021 y S00022 con líneas, estado y total | 2 ventas; ambas S/ 53,10 |

### 3. Resultado de la extracción

Se generó el archivo privado migracion_selectiva\parcial3_datos_20261205_173448.json (817 162 bytes). El script valida el resultado, copia el archivo desde el contenedor al equipo y elimina el temporal. La transacción de origen se revierte. El JSON no se comparte: aunque excluye contraseñas, certificados privados e historial contable, contiene datos de los perfiles y fotos. En la entrega se proporciona el PowerShell completo para explicar y repetir el procedimiento en un entorno autorizado.

Criterio de aceptación: el inventario y las cantidades coinciden con los registros seleccionados, se confirma la lectura exclusiva y la base original permanece intacta. No se presenta como migración integral de todos los registros del ERP.

## 3.3 Paso 02 — base limpia y localización peruana

### 4. Preparación del destino independiente

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\02_Preparar_Base_Limpia.ps1"
```

El script comprueba el archivo exportado y su SHA-256. Crea odoo_parcial4_final con PostgreSQL (template0, UTF8), inicializa base mediante Odoo sin datos de demostración y conserva las otras dos bases. Si encuentra un destino existente, comprueba el marcador de preparación y no lo reutiliza ciegamente.

 ```powershell
createdb -U odoo -T template0 -E UTF8 odoo_parcial4_final
# Inicialización mediante Odoo: -i base --without-demo=True --stop-after-init
```

Se configura la empresa Demo Parcial 3 en Perú, moneda PEN, país fiscal PE, localización contable pe y un impuesto de venta del 18 %. El administrador se configura con una contraseña local ingresada por separado. La contraseña de P3 no se migra.

| Conjunto | Módulos y control |
| --- | --- |
| Contabilidad y contactos | account, contacts, mail |
| Ventas e inventario | sale_management, stock |
| Localización y notas | l10n_pe, account_debit_note |
| Plugin | pe_edi_sunat |
| Control | 71 módulos cargados; 8 módulos objetivo instalados; 0 asientos y 0 ventas antes de sembrar |

Se habilitan los idiomas en_US y es_419. Se registra el marcador de preparación ligado al hash del JSON y se verifica la base limpia antes de permitir el siguiente paso.

## 3.4 Paso 02 — evidencia de inicialización y control

[Figura 3. Consola de verificación de la base limpia: localización, módulos y registros iniciales. Evidencia original del equipo.](../evidencias/capturas_revision_publica/image%2820261205-224211%29.webp)

### 5. Comprobación de que el destino no era una restauración

La empresa de origen tenía ID 2, mientras que la empresa nueva tiene ID 1. La localización genera sus propios registros e identificadores. Que ambos entornos tengan el mismo nombre comercial no implica que sean la misma base.

El marcador de preparación y el hash de origen impiden aplicar el seeder accidentalmente a la base de pruebas o a la base antigua. El proceso solo sigue si la base final es la prevista y está correctamente inicializada.

[Figura 4. Selector de Odoo con las tres bases independientes. Evidencia original del equipo.](../evidencias/capturas_revision_publica/image%2820261205-225649%29.webp)

Se observó una advertencia sobre la contraseña maestra del administrador de bases. Es una limitación de seguridad del laboratorio local que debe corregirse antes de exponer la instancia.

## 3.5 Paso 03 — reconstrucción por ORM: referencias

### 6. Ejecutar la versión corregida, sin contraseñas

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\03_Sembrar_Datos_Parcial4_Sin_Contrasenas.ps1"
```

Esta es la versión definitiva que se ejecutó localmente sobrescribiendo el nombre 03_Sembrar_Datos_Parcial4.ps1. No se debe confundir con la variante inicial que solicitaba contraseñas. El script verifica la identidad de la base final, los marcadores y el SHA-256 del JSON antes de comenzar.

### 7. Resolver relaciones sin reutilizar IDs de PostgreSQL

La función remember registra el mapa (modelo, ID de origen) al nuevo registro y crea un identificador externo en el espacio p4_seed con noupdate. La función resolve recupera referencias por mapa, XMLID o códigos de país/moneda; usa datos de categoría y nombres únicamente cuando la coincidencia es inequívoca. Los registros se crean por ORM, no mediante un INSERT de tablas copiadas.

| Objeto | Origen P3 | Destino P4 |
| --- | --- | --- |
| Empresa Demo Parcial 3 | 2 | 1 |
| Zadid admin | 2 | 2 |
| Abdias Usuario | 7 | 5 |
| Abigail Usuario | 8 | 6 |
| ALN01 | 56 | 1 |
| CNJ01 | 57 | 2 |

La tabla muestra por qué conservar los IDs numéricos de P3 habría sido incorrecto. Se conservan las identidades funcionales (nombre, código, XMLID y relaciones), no la posición de la fila en la base antigua. El mapa también facilita validar posteriormente los objetos migrados.

## 3.6 Paso 03 — empresa, clientes, usuarios y productos

### 8. Empresa y contactos (bloques A–B)

El seeder actualiza la empresa local y su contacto relacionado, el logotipo, el layout y los parámetros de presentación, además de su configuración Beta. Reconstruye los contactos seleccionados y luego sus referencias jerárquicas y comerciales. No copia el certificado con clave privada; se carga manualmente después del seeder.

### 9. Usuarios y permisos (bloque C)

Se actualiza el administrador existente, conservando su contraseña local. Se asignan grupos mediante XMLID y Command.set; las fotografías se recuperan desde las imágenes de los contactos asociados. Abdias y Abigail se crean sin contraseña y sin envío de invitaciones. Se valida la ausencia de contraseña de estos dos usuarios mediante una comprobación booleana, no mediante lectura o impresión de hashes.

| Usuario | Grupos | Foto | Acceso |
| --- | --- | --- | --- |
| Zadid admin | 7 | Sí | Contraseña local conservada |
| Abdias Usuario | 5 | Sí | Sin contraseña / invitación |
| Abigail Usuario | 5 | Sí | Sin contraseña / invitación |

### 10. Impuestos y catálogo (bloque D)

Se resuelven los impuestos de la empresa destino usando equivalencia de XMLID (prefijo de empresa), tasa, tipo de uso y comportamiento. Luego se reconstruyen plantillas, variantes, categorías, unidades y referencias internas. Resultado: ALN01 a S/ 25,00 y CNJ01 a S/ 20,00, ambos con una variante. Se comprueba que el impuesto y el producto pertenezcan a la configuración correcta de la nueva empresa.

## 3.7 Paso 03 — cotizaciones, ventas y diarios

### 11. Plantilla y órdenes (bloques E–F)

Se crea una plantilla de cotización y sus dos líneas con Command.create. Se reconstruyen las órdenes a partir de los campos permitidos, las relaciones remapeadas y las líneas comerciales; se conservan los números S00021 y S00022 y las fechas comerciales, no la fecha técnica de creación. Se recalculan bases, impuestos y totales.

| Orden | Estado conservado | Base | IGV | Total |
| --- | --- | --- | --- | --- |
| S00021 | draft (cotización) | 45,00 | 8,10 | 53,10 |
| S00022 | sale (confirmada) | 45,00 | 8,10 | 53,10 |

S00022 se confirma mediante action_confirm(), que genera una nueva entrega asignada en el flujo local de Inventario. No se copia ni valida una entrega histórica. Cuando es aplicable, el script avanza el contador sale.order a 23 para evitar colisiones. No crea facturas ni trasladan asientos contables de las ventas.

### 12. Separación contable de diarios (bloque G)

Se configura el diario INV (facturas F001) y el diario BOL (boletas B001), con tipo de venta, cuenta de ingresos local y documentos LATAM. El operador selecciona el diario BOL al emitir boletas. Se comprueba la correspondencia antes de generar documentos. Esta separación prepara los correlativos que se prueban después.

### 13. Commit condicionado y reejecución

Antes de confirmar la transacción, el script comprueba las identidades y cantidades esperadas, estados de venta, total S/ 53,10 de cada orden, permisos, productos y diarios. Guarda p4.migracion.seed_sha256. Si se vuelve a ejecutar con el mismo JSON, verifica la siembra previa en lugar de duplicar registros. El origen queda sin modificaciones.

## 3.8 Paso 03 — contraste antes y después

| Entidad/control | P3 seleccionado | P4 después de la siembra |
| --- | --- | --- |
| Empresa | Demo Parcial 3, ID 2 | Demo Parcial 3, ID 1 |
| Usuarios con foto | 3 | 3 |
| Productos con variante | 2 | 2 |
| Contactos | 2 seleccionados | 2 reconstruidos |
| Plantilla de cotización | 1, 2 líneas | 1, 2 líneas |
| Impuestos | 2 seleccionados | 2 resueltos |
| Ventas | S00021 / S00022 | S00021 / S00022 |
| TOTALES | S/ 53,10 por venta | S/ 53,10 por venta |
| Asientos históricos | No seleccionados | 0 después del seeder |
| Entregas históricas | No seleccionadas | Nueva entrega de S00022 |
| Certificado privado | No exportado | Carga manual posterior |

### 14. Verificación manual en Odoo

El operador abrió la base final en el selector, revisó el menú de Ventas, verificó S00021 y S00022, los importes y el vendedor. Revisó perfiles, imágenes y roles. La comprobación del nuevo correlativo F001 no se obtuvo de los asientos de P3: se ensayó en P4_prueba y posteriormente en P4_final.

Se conserva el origen como respaldo de continuidad y como fuente de comparación. El JSON de extracción, los marcadores y las claves permanecen en el equipo. Los scripts de exportación y siembra, las capturas originales y los resultados reproducibles son los anexos de la entrega académica.

## 4.2 Pasos 04–06 — generación, descarga y pruebas

### 15. Configuración manual antes de emitir

En la base final se cargó el certificado digital autofirmado de laboratorio desde la interfaz del plugin y se eligió ambiente Beta. Se comprobó su vigencia. Se corrigió la advertencia de listas de precios habilitando esa opción de Ventas. No se ejecutó el script opcional de recuperación de certificado.

### 16. Botón de generación independiente (04)

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\04_Habilitar_Generacion_XML_Firmado.ps1"
```

Se añadió el botón Generar XML firmado en la pestaña SUNAT reutilizando la generación del plugin; se conservó el flujo combinado. La actualización se limitó a pe_edi_sunat. Se generó el XML de boleta y se visualizaron hash y QR; CDR vacío y estado Por enviar.

### 17. Nombre de descarga (05)

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\05_Corregir_Nombre_Descarga_XML.ps1"
```

La primera descarga se llamaba l10n_pe_edi_xml_file.xml. Se ajustó la acción de descarga para usar el nombre almacenado por el plugin, con el patrón RUC-tipo-serie-correlativo.xml. Se conservó el XML y el estado del documento.

### 18. XML de prueba sin firma (06)

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\06_Habilitar_XML_Sin_Firma.ps1"
```

Se separó el flujo de prueba sin firma del firmado: generar/descargar el XML de laboratorio no reemplaza el archivo firmado ni la constancia. Se utilizaron ambos flujos para distinguir estructura XML de firma digital.

## 4.3 Pasos 07–09 — diagnóstico y compatibilidad

### 19. Corregir formato XML sin firma (07)

El XML de prueba se formatea para facilitar lectura y revisión de estructura. Se vuelve a validar externamente sin confundir el resultado con producción.

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\07_Mejorar_Formato_XML_Sin_Firma.ps1"
```

### 20. Ordenar la vista y el XML firmado (08)

Se reorganiza la pestaña SUNAT en secciones Envío, QR, XML firmado y XML de prueba sin firma. La primera variante del script tuvo una incidencia de compatibilidad en Windows; se ejecutó la edición Windows corregida. Se trabajó sobre la generación para no reformatear el XML después de firmarlo y romper su integridad.

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado_Windows.ps1"
```

### 21. Compatibilidad UTF-8/BOM (09)

El diagnóstico comparó variantes de codificación de los XML. Se aplicó el paso 09 para mejorar la lectura en herramientas Windows y el probador externo, sin confundir una marca de codificación con el contenido canónico firmado. Se verificaron nuevas facturas y boletas de dos productos y se compararon estructuras con los esquemas UBL 2.1 de OASIS. Se preservaron los comprobantes previos.

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\09_Mejorar_Compatibilidad_XML_UTF8_BOM.ps1"
```

Resultado: XML descargable, firma verificable técnicamente y aceptación observada en DEMO. La aceptación no acredita emisión en producción; el CDR reportado por el probador no se incorporó automáticamente a Odoo.

## 5.1 Pasos 10–12 — series y casos de ajuste

### 22. Separación de series y motivos

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\10_Separar_Series_SUNAT.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\11_Desplegables_Motivos_SUNAT.ps1"
```

El paso 10 separó las series de notas por tipo del documento origen. El 11 incorporó los desplegables del catálogo 09 para crédito y 10 para débito, con filtro de boleta, sustento obligatorio y bloqueo de los flujos especiales pendientes. Los documentos anteriores no se renumeraron.

### 23. Paso 12: notas de crédito

En F001-00000001 se abrió Nota de crédito, se indicó la devolución total, se mantuvo ALN01 (único ítem) y se seleccionó motivo 06. En B001-00000002 se abrió Nota de crédito → Revertir; en el borrador se eliminó la línea ALN01 de la nota, no de la boleta original, conservando CNJ01. Se seleccionó 07 y sustento de devolución de CNJ01; se confirmó, generó y descargó el XML.

### 24. Paso 12: notas de débito

En F001-00000002 y B001-00000001 se abrió Nota de débito, se indicó ajuste de precio y se dejó Copiar líneas desmarcado. En cada borrador se agregó el producto afectado con cantidad 1 y solo el incremento del precio: S/ 5,00 (ALN01) y S/ 3,00 (CNJ01), respectivamente. En SUNAT se eligió motivo 02 y sustento, se confirmó y se generó el XML.

Las cuatro notas resultantes son FC01-00000001, BC01-00000001, FD01-00000001 y BD01-00000001. Las evidencias y respuesta DEMO de cada una están en el capítulo siguiente. No se crea otra nota ni se vuelve a alterar la operación original para reproducir estas capturas.

## 8.2 Pasos 13–15A — diagnóstico, auditoría y respaldo

### 25. Corrección de presentación (13)

 ```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\13_Diagnostico_Impresion_y_Rotulos.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\13_Corregir_Impresion_y_Rotulos.ps1"
```

Primero se generó un diagnóstico JSON de solo lectura. El parche ajustó cabecera y fecha del formulario, títulos del PDF, identificación, referencia y motivo de notas, y mensajes automáticos futuros. Conservó histórico y adjuntos. La autoprueba HTML revisó nueve documentos; luego se descargaron los seis PDF finales y se revisaron visualmente.

### 26. Auditoría de solo lectura (14 y 14B)

La primera auditoría reportó una advertencia signed_attachment en los ocho XML firmados. No se regeneró ningún comprobante. La auditoría corregida verificó la relación real entre Binary y los adjuntos y obtuvo AUDITORIA14B_OK: nueve documentos revisados, ocho XML firmados, treinta archivos de código montados comparados, cero diferencias. F001-00000003 es un registro histórico tipo 07 sin XML y no cuenta como caso electrónico validado.

### 27. Respaldo privado (15A)

El primer intento con odoo-bin db dump falló por posición de argumentos; el segundo por falta de pg_dump en el contenedor odoo. Se resolvió usando pg_dump 16.15 del contenedor db, exportación SQL, manifest.json y filestore de Odoo. El resultado fue RESPALDO15A_OK, con 484 referencias/archivos filestore y 21 011 565 bytes SQL. Se verificó el ZIP; no se ensayó restauración. No se comparte el respaldo privado.

Los PowerShell de intentos fallidos se conservan aparte para rastrear la corrección; el procedimiento final usa 14B_Auditoria_Tecnica_Final_Corregida.ps1 y 15A_Respaldo_PostgreSQL_y_Filestore.ps1.

## 8.3 Entrega reproducible y repositorio Git

La documentación y los archivos propios se organizan en una carpeta parcial4/ del repositorio de continuidad de P3. El docente debe poder leer el informe y el paso a paso, consultar cada PowerShell, abrir capturas originales y descargar los PDF y XML de prueba. No debe recibir una copia indiscriminada del entorno de ejecución.

 ```powershell
parcial4/
  README.md
  documentacion/
  scripts/ejecutados/
  scripts/historico/
  evidencias/ (capturas, PDF, XML y respuestas DEMO)
  INDICE_SHA256.csv
```

La carpeta de revisión incluye información de laboratorio y perfiles de integrantes; se recomienda repositorio privado y acceso autorizado al docente. No se publican bases de datos, archivo JSON de migración, contraseñas, PFX, claves privadas, configuración privada ni fuentes de terceros cuya redistribución no esté autorizada.

Repositorio de continuidad: https://github.com/zadidhc/odoo19-community-arquitectura-parcial3. La ruta esperada, una vez realizado y verificado el push, es /tree/main/parcial4. La presencia de esta URL no implica que ya esté publicada. El README registra el orden real, las variantes fallidas y los límites del entorno.

Se conservan las capturas en su formato y resolución original en el repositorio. En el informe se incorporan con compresión sin pérdida; los PDF de los documentos se adjuntan como archivos originales, no como imágenes de sustitución. Los hashes del índice permiten comprobar la integridad de los archivos.


## Precisiones de ejecución

El paso 08 Windows fue seguido de la versión definitiva de igual nombre original, que preservó firmador/modelo y ajustó la vista. Véase scripts/ejecutados/08_Ordenar_Vista_SUNAT_y_Formato_XML_Firmado.ps1.

## Secuencia visual adicional

### Anexo C · Prueba de numeración en la base de laboratorio

- [Tipo 01, cliente de laboratorio y número aún vacío en borrador.](../evidencias/capturas_revision_publica/image%2820261205-221329%29.webp)
- [Registro de factura: número F001-00000001 asignado automáticamente.](../evidencias/capturas_revision_publica/image%2820261205-222026%29.webp)

### Anexo C · Configuración inicial y generación

- [Configuración Beta/Homologación y selección del certificado digital activo.](../evidencias/capturas_revision_publica/image%2820261206-000026%29.webp)
- [Boleta con XML firmado generado: hash y QR visibles, CDR vacío.](../evidencias/capturas_revision_publica/image%2820261206-003345%29.webp)

### Anexo C · Parche 08 y diagnóstico de codificación

- [Vista SUNAT definitiva con generación/regeneración y descargas separadas.](../evidencias/capturas_revision_publica/image%2820261206-034616%29.webp)
- [Prueba que identificó alteración de caracteres en la lectura de XML; se corrigió la lectura UTF-8.](../evidencias/capturas_revision_publica/image%2820261206-034858%29.webp)

### Anexo C · Devolución parcial de boleta

- [Asistente de reversión con motivo de devolución de CNJ01.](../evidencias/capturas_revision_publica/image%2820261206-060447%29.webp)
- [Catálogo 09, devolución por ítem (07) y sustento de la nota.](../evidencias/capturas_revision_publica/image%2820261206-060828%29.webp)

### Anexo C · Incremento de valor en factura

- [Asistente de nota de débito: ajuste de precio de ALN01; Copiar líneas desmarcado.](../evidencias/capturas_revision_publica/image%2820261206-061549%29.webp)
- [Motivo 02, aumento en el valor, y sustento con incremento de S/ 5,00.](../evidencias/capturas_revision_publica/image%2820261206-061952%29.webp)

## Arquitectura plugin y fuentes de los catálogos

El despliegue sigue siendo el del Parcial 3, con sus servicios y volúmenes. La base final es una base nueva dentro de PostgreSQL, no otro despliegue. Véase el [diagrama](Diagrama_Arquitectura_Plugin_Odoo19.svg) y el capítulo 2 del informe.

El catálogo 09 código 13 está documentado en la [R.S. 193-2020, Anexo III, p. 1](https://www.sunat.gob.pe/legislacion/superin/2020/anexo3-193-2020.pdf). El [Anexo IX de R.S. 000048-2026, p. 14](https://www.sunat.gob.pe/legislacion/superin/2026/anexo-000048-2026.pdf#page=14) distingue en catálogo 10 los códigos 03 y 13. Según [R.S. 000143-2026, art. 3.4](https://busquedas.elperuano.pe/dispositivo/NL/2538547-1), su entrada en vigor general se difirió al 1/1/2027. No se probó ese cambio; solo se ensayaron NC 06/07 y ND 02. BOM comprobado únicamente en herramientas locales y DEMO, no en SUNAT Beta oficial.


## Paso 17 — Pruebas unitarias

Se ejecutó [17_Pruebas_Unitarias_Parcial4.ps1](../scripts/ejecutados/17_Pruebas_Unitarias_Parcial4.ps1) en el despliegue Docker existente. 48/48 aprobadas, sin fallos, errores ni omisiones; seis fuentes sin cambios. [Procedimiento, fuente y evidencias](../pruebas/README.md).
