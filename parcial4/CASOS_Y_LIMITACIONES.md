# Casos de negocio y límites

| Documento | Cuándo se usa | Caso académico ejecutado |
|---|---|---|
| Factura 01 | Comprobante de venta, normalmente para adquirentes identificados con RUC; los requisitos tributarios reales se revisan según régimen. | F001-00000001: ALN01, S/ 29,50. F001-00000002: dos productos, S/ 53,10. |
| Boleta 03 | Venta a consumidor final. | B001-00000001: CNJ01, S/ 23,60. B001-00000002: dos productos, S/ 53,10. |
| NC 07, motivo 06 | Compensa/reduce una venta previa por devolución total. | FC01-00000001 sobre F001-00000001; devuelve ALN01 por S/ 29,50. |
| NC 07, motivo 07 | Compensa una devolución por ítem; se conservan en la nota las líneas devueltas. | BC01-00000001 sobre B001-00000002; solo CNJ01, S/ 23,60. Residual contable del original S/ 29,50. |
| ND 08, motivo 02 | Aumento justificado del valor en una operación ya documentada. | FD01-00000001 sobre F001-00000002: incremento base S/ 5,00 + IGV 0,90. BD01-00000001 sobre B001-00000001: incremento base S/ 3,00 + IGV 0,54. |

En las notas de débito se registra exclusivamente la diferencia, no todo el precio nuevo; en las notas de crédito por ítem se conserva el producto devuelto y se retiran del borrador los productos no devueltos, nunca de la factura original. Con motivo y sustento concordantes, la referencia identifica el comprobante afectado.

El estado Pago parcial de F001/B001-00000002 responde a la compensación de S/ 23,60 mediante una nota/reversión de S/ 23,60 frente al total S/ 53,10. No implica pago de efectivo. La cinta Pagado de una nota de crédito también puede resultar de conciliación; no es indicador de estado tributario.

## Niveles de evidencia distintos

- XML bien formado y XSD UBL 2.1: verifica estructura.
- XMLDSig y digest: verifica integridad y firma con la clave pública del certificado incorporado, no confianza de una autoridad.
- NubeFact modo SUNAT DEMO: respuesta externa de prueba código 0.
- Envío SUNAT real / CDR auténtico: no comprobado.
- PDF: representación visual; no equivale a XML firmado.
- Auditoría 14B: confirma datos, referencias, adjuntos y archivos de código de la instalación.
- Respaldo 15A: contenido e integridad del ZIP comprobados; no restauración.

El movimiento F001-00000003 (tipo 07) se conserva, sin convertirlo en evidencia electrónica ni modificar datos históricos. Los ocho restantes están Por enviar. No están probados todos los motivos de los catálogos, contingencias, GRE, anulaciones tributarias, aceptación productiva, ni firma con certificado de confianza. Los identificadores y precios son de laboratorio; no realizar operaciones tributarias reales con estos datos.


## Pruebas unitarias (paso 17)

[48/48 aprobadas sobre el addon montado](pruebas/README.md); helpers y métodos aislados con dobles, sin ORM ni acceso a SUNAT.
