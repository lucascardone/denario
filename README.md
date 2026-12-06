<p align="center">
  <img src="docs/banner.png" alt="Denario: tus gastos de Mercado Pago, cargados en dos toques" width="100%">
</p>

<p align="center">
  <b>Control de gastos para Android, pensado para quien paga todo con Mercado Pago.</b><br>
  Sin cuentas, sin servidores y sin permiso de internet: tus datos no salen del teléfono.
</p>

---

## Cómo se usa

Pagás con Mercado Pago, tocás **Compartir comprobante** y elegís **Denario**. La app lee el comprobante en el teléfono (texto del PDF u OCR de la imagen), completa monto, fecha, contraparte, categoría y número de operación, y te deja guardarlo con un toque. Si el mismo comprobante llega dos veces, queda uno solo.

<p align="center">
  <img src="docs/screenshots/home.png" width="24%" alt="Inicio: gasto del mes y en qué se fue">
  <img src="docs/screenshots/list.png" width="24%" alt="Movimientos agrupados por día">
  <img src="docs/screenshots/add.png" width="24%" alt="Carga manual con teclado propio">
  <img src="docs/screenshots/wallets.png" width="24%" alt="Billeteras">
</p>

## Qué hace

| | |
|---|---|
| **Comprobantes de Mercado Pago** | Lee PDF e imágenes compartidas, sugiere la categoría y aprende de tus correcciones. El archivo se borra apenas se procesa. |
| **Revisar con MAGO** | Para lo que no compartiste: la app arma un pedido para MAGO, el asistente de Mercado Pago, y compara su respuesta (copiada o en capturas) con el mes. Te muestra lo que falta, lo que quedó distinto y la diferencia de saldo. |
| **Billeteras** | Mercado Pago, efectivo, bancos, tarjetas e inversiones, en pesos o en dólares. Las transferencias entre billeteras propias no cuentan como gasto. |
| **Inversiones** | Guardás el valor de la cartera y la app calcula la ganancia sin contar la plata que pusiste. Con Claude y su conector de IOL podés actualizar la cartera de InvertirOnline sin que la app se conecte a nada. |
| **Objetivos** | Escalones en dólares de hoy y una proyección de cuándo llegás a cada uno, según lo que ahorrás. |
| **Cierre de mes** | Un resumen para charlar con Claude sobre gastos o inversiones (por separado). Nada se manda solo: lo copiás vos. |
| **Backup** | Exportá e importá JSON, o exportá CSV, al archivo que elijas. Android no hace copia automática en la nube. |

<p align="center">
  <img src="docs/screenshots/mago.png" width="30%" alt="Revisar el mes con MAGO">
  <img src="docs/screenshots/invest.png" width="30%" alt="Billetera de inversiones">
  <img src="docs/screenshots/goals.png" width="30%" alt="Objetivos">
</p>

## Instalar

1. Descargá `Denario-x.y.z.apk` en el teléfono (Android 7 o más nuevo).
2. Abrilo y aceptá **instalar apps de origen desconocido** cuando Android lo pida.
3. Abrí Denario: viene con Mercado Pago y Efectivo creadas y con las categorías más comunes. Lo único que conviene hacer al principio es **Ajustes → cotización del dólar** si tenés algo en dólares, y poner el saldo real de cada billetera.

Para probarla sin tus datos, generá un backup de ejemplo (ver abajo) y cargalo en **Ajustes → Importar backup**.

## Compilar

Necesitás [Flutter](https://docs.flutter.dev/get-started/install) estable (3.47 o más nuevo, Dart 3.13) y el SDK de Android.

```bash
flutter pub get
flutter run                 # en un teléfono o emulador, modo debug
flutter test                # parsers, base de datos y pantallas
```

**APK de release.** Se firma con tu propio keystore, que queda fuera del repo:

```bash
keytool -genkeypair -v -keystore ~/keystores/denario-release.jks \
  -alias denario -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Denario"
```

Creá `android/key.properties` (está en `.gitignore`):

```properties
storeFile=/ruta/a/denario-release.jks
storePassword=...
keyAlias=denario
keyPassword=...
```

```bash
flutter build apk --release --target-platform android-arm,android-arm64
```

Usá siempre el mismo keystore: Android solo actualiza una app firmada con la misma clave.

**Datos de ejemplo.** `flutter test tool/demo_data_test.dart` genera `build/denario-demo.json` con movimientos inventados (los de las capturas).

**Ícono.** Se dibuja en código (`lib/core/branding/logo.dart`) y se regenera con `flutter test tool/generate_icons_test.dart`.

## Cómo está hecho

- **Flutter** con Material 3, **Riverpod** para el estado y **go_router** para la navegación.
- **Drift** (SQLite) con migraciones versionadas en `drift_schemas/`. Los montos se guardan en centavos.
- **ML Kit** y **pdfrx** para leer los comprobantes en el teléfono, sin conexión.
- **fl_chart** para los gráficos y **Bricolage Grotesque** para montos y títulos.

```
lib/
  core/      tema, rutas, formato de moneda y fechas, logo
  data/      tablas, DAOs, migraciones, backup
  domain/    lógica pura: categorías, MAGO, objetivos, inversiones
  ingest/    compartir → OCR/PDF → parser de comprobantes
  features/  pantallas
```

Las convenciones del proyecto y las decisiones de diseño están en [`CLAUDE.md`](CLAUDE.md).

## Privacidad

- La app no pide permiso de internet: no puede mandar nada a ningún lado.
- Los comprobantes compartidos se copian a la cache, se leen y se borran apenas terminan. Nunca se guardan.
- Lo que va a Claude o a MAGO lo copiás vos, y el informe para Claude oculta los nombres de personas por defecto.
- Sin backup automático de Android: los datos solo salen si exportás un backup.

---

<sub>Código bajo licencia [MIT](LICENSE). Denario no está afiliada a Mercado Pago, InvertirOnline ni Anthropic. Los nombres se usan solo para describir con qué se integra. Bricolage Grotesque se distribuye bajo la SIL Open Font License (`assets/fonts/OFL.txt`).</sub>
