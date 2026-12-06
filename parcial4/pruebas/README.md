# Paso 17. Pruebas unitarias del addon instalado

**Resultado de la ejecución en Docker del equipo:** 6 de diciembre de 2026, 07:27:57 (Perú), 48/48 aprobadas; 0 fallos, 0 errores, 0 omitidas; 0,63 s en el informe JSON. Seis fuentes montadas conservaron sus SHA-256 antes y después. No se emplearon datos reales ni claves privadas.

| Clase | Función | Casos |
|---|---|---:|
| ZipTests | Nombre y empaquetado ZIP | 3 |
| AmountTests | Importes en letras y redondeo | 9 |
| CdrTests | Interpretación de CDR, límites y errores | 9 |
| QrTests | Campos y PNG | 3 |
| SignatureTests | Firma, BOM, unicode, integridad y rechazo de alteraciones | 6 |
| SeriesTests | Selección de series y conservación de históricas | 7 |
| ReasonTests | Catálogos, origen y sustento obligatorio | 11 |
| **Total** | | **48** |

- [Ejecutor Windows](../scripts/ejecutados/17_Pruebas_Unitarias_Parcial4.ps1)
- [Código de pruebas Python](test_pe_edi_sunat.py)
- [Resultado JSON](../evidencias/pruebas_unitarias/17_Resultado_Pruebas_Unitarias.json)
- [Captura original de consola](../evidencias/pruebas_unitarias/17_Consola_48_pruebas.webp)

El JSON es una copia textual del resultado compartido por el equipo; la captura es el archivo original de evidencia. La suite utiliza unittest de Python, carga cinco helpers desde el addon montado y ejecuta dos métodos de account.move extraídos de su fuente real con dobles de objetos. Verifica también las opciones del selector leídas del modelo. Genera en memoria una clave y un certificado de ensayo, altera XML sintéticos para verificar rechazo y compara hashes de seis fuentes. No instancia ORM, no usa una base de datos, no utiliza un certificado real y no envía documentos a SUNAT.

## Reproducción

Requiere el despliegue original del Parcial 3 y una copia autorizada del addon adaptado; la fuente OPL-1 no se redistribuye. El ejecutor es independiente: incluye el código Python, lo copia temporalmente al servicio odoo, lo ejecuta contra /mnt/custom_addons/pe_edi_sunat y recupera el JSON. No modifica comprobantes ni fuentes.

```powershell
cd C:\PROYECTOS\ODOO_PARCIAL3
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\17_Pruebas_Unitarias_Parcial4.ps1"
```

El resultado aprobado no constituye cobertura exhaustiva, pruebas ORM de Odoo, homologación SUNAT ni prueba de un envío real.
